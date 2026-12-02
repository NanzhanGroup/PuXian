#!/usr/bin/env bash
# ============================================================
# selfhost/check_m458_std_import_failclosed.sh —— std.* 缺失模块不许 fail-open（M458 · 缺陷 1018）
# ------------------------------------------------------------
# 病史（清歌 2026-12-01 20:54 · 用户 12-01 23:24 追问）：
#   `import std.nosuchmodule` 编译 **rc=0**、只打一行警告、产物照出，
#   跑到那条路径才 R1001；而 `import nosuchpkg`（非 std 前缀）是 fail-closed。
#   根因：M453（缺陷 979）立的标准是「除安装布局差异外一律编译错误」，但代码**只判前缀 std**
#   ⇒ stdlib 装着、纯属模块名拼错也照样放行。理由不成立而判据照旧 ⇒ 缺陷。
#   修法：要求 `dir == null`（stdlib 真没找到）才宽容；逃生舱 PX_LENIENT_MODULE=1 不变。
#
# 判据：
#   C1 静态锚点：宽容分支绑定 stdlib_missing（dir==null），而不是只判前缀
#   C2 编译轨：stdlib 在场 + import std.nosuchmodule（**不调用**）⇒ rc≠0 · E3005 · 无产物
#   C3 解释轨：同一文件 px run ⇒ rc≠0 · E3005
#   C4 逃生舱：PX_LENIENT_MODULE=1 ⇒ rc=0 且仍有警告（迁移期口径未被破坏）
#   C5 安装布局差异：把编译器放到**没有 stdlib 的隔离目录**跑 ⇒ rc=0 仅警告
#      （证明宽容分支真实存在且可达 —— 不是把 std* 一律判死）
#   N1 测试侧负控：把 C2 的期望 rc 改成 0 ⇒ 必红且点名 C2
#   N2 前提自证：C5 的隔离目录里确实没有 stdlib（否则 C5 测的是另一条分支）
# 退出码：0 全过 / 1 有违例 / 3 环境不成立
# ============================================================
set -uo pipefail
cd "$(cd "$(dirname "$0")/.." && pwd)"
PX="./tools/px"
PASS=0; FAIL=0
ok()  { echo "  ✅ $1"; PASS=$((PASS+1)); }
bad() { echo "  ❌ $1"; FAIL=$((FAIL+1)); }
C2_EXPECT="${M458_C2_RC:-1}"

echo "=== m458_std_import_failclosed · std.* 缺失模块 fail-closed（缺陷 1018）==="
[ -f "$PX" ] || { echo "❌ 环境不成立：$PX 不存在" >&2; exit 3; }
[ -d stdlib ] || { echo "❌ 环境不成立：仓库 stdlib/ 不存在" >&2; exit 3; }

# ── C1 静态锚点 ──
SEG="$(sed -n '/def cg_load_module/,/^def /p' selfhost/cg_module.px 2>/dev/null)"
if grep -q 'stdlib_missing' selfhost/cg_module.px; then
    ok "C1a 宽容分支绑定 stdlib_missing（不是只判前缀 std）"
else
    bad "C1a 仍按「前缀 std 就放行」判（fail-open 未修）"
fi
grep -q 'stdlib_missing = stdmod and dir == null' selfhost/cg_module.px \
    && ok "C1b 宽容条件 = std 前缀 **且** stdlib 真缺失" \
    || bad "C1b 宽容条件不是 dir==null 口径"

# ── 夹具 ──
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
printf 'import std.nosuchmodule\ndef main():\n    print("hi")\n' > "$W/a.px"

# ── C2 编译轨 ──
( cd "$W" && bash "$OLDPWD/$PX" build a.px >b.out 2>b.err ); RC=$?
[ "$RC" -ne 0 ] && [ "$C2_EXPECT" = "1" ] && ok "C2a 编译轨 rc=$RC（缺失模块现在报错）" \
                || { [ "$C2_EXPECT" = "0" ] && bad "C2a 编译轨 rc=$RC（负控期望 0）" || bad "C2a 编译轨 rc=$RC（期望非 0）"; }
grep -q 'E3005' "$W/b.err" "$W/b.out" && ok "C2b 报 E3005（可定位的编译错误）" || bad "C2b 没报 E3005"
if [ -e "$W/build/a" ] || [ -e "$W/a/build/a" ]; then bad "C2c 仍出了产物（fail-open 残留）"; else ok "C2c 无产物"; fi

# ── C3 解释轨 ──
( cd "$W" && bash "$OLDPWD/$PX" run a.px >r.out 2>r.err ); RC3=$?
[ "$RC3" -ne 0 ] && ok "C3 解释轨 rc=$RC3（同一源同一口径）" || bad "C3 解释轨 rc=0（两轨口径不一致）"

# ── C4 逃生舱 ──
( cd "$W" && PX_LENIENT_MODULE=1 bash "$OLDPWD/$PX" build a.px >l.out 2>l.err ); RC4=$?
[ "$RC4" -eq 0 ] && ok "C4a PX_LENIENT_MODULE=1 ⇒ rc=0（迁移期逃生舱有效）" \
                || bad "C4a 逃生舱失效：rc=$RC4"
grep -q '警告' "$W/l.err" && ok "C4b 逃生舱下仍有警告（不是静默）" || bad "C4b 逃生舱下没有警告"

# ── C5 安装布局差异（stdlib 真缺失 ⇒ 仍宽容）──
mkdir -p "$W/iso/bin"
cp -f bootstrap/pxc "$W/iso/bin/pxc" 2>/dev/null
cp -f bootstrap/pxvm "$W/iso/bin/pxvm" 2>/dev/null
[ -x "$W/iso/bin/pxc" ] || { echo "❌ 环境不成立：取不到 bootstrap/pxc" >&2; exit 3; }
( cd "$W/iso" && printf 'import std.nosuchmodule\ndef main():\n    print("hi")\n' > a.px && ./bin/pxc a.px >c.out 2>c.err ); RC5=$?
# N2 前提自证：隔离目录下确实找不到 stdlib
ISO_STD="$(cd "$W/iso" && ls -d ../stdlib stdlib ../../stdlib 2>/dev/null | head -1)"
[ -z "$ISO_STD" ] && ok "N2 前提自证：隔离目录里确实没有 stdlib（C5 测的是缺失分支）" \
                  || bad "N2 前提不成立：隔离目录里发现了 $ISO_STD"
[ "$RC5" -eq 0 ] && grep -q '警告' "$W/iso/c.err" \
    && ok "C5 stdlib 真缺失 ⇒ rc=0 仅警告（安装布局差异仍受宽容）" \
    || bad "C5 安装布局差异被误判为错误（rc=$RC5）：$(tail -1 "$W/iso/c.err" 2>/dev/null)"

# ── N1 测试侧负控：期望 rc=0 ⇒ 必红且点名 C2 ──
if [ -z "${M458_NO_SELFTEST:-}" ]; then
    nout="$(M458_NO_SELFTEST=1 M458_C2_RC=0 bash "$0" 2>&1)"; nrc=$?
    if [ "$nrc" -ne 0 ] && grep -q '❌ C2a 编译轨 rc=' <<< "$nout"; then
        ok "N1 负控：把期望 rc 改成 0 后当场变红且点名 C2（判据有牙）"
    else
        bad "N1 负控失效：rc=$nrc 或红点不在 C2"
    fi
fi

echo "---"
echo "m458_std_import_failclosed: ${PASS}P / ${FAIL}F"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
