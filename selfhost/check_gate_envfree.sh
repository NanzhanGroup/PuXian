#!/usr/bin/env bash
# ============================================================
# selfhost/check_gate_envfree.sh —— 门的判据自足：不依赖运行器导出的环境（M524 · 缺陷 1100）
# ------------------------------------------------------------
# 病史（2026-12-07 实测 · 20261207-D1100-GATE-ENV/PROPOSAL.md）：
#   selfhost/run_gates.sh `export PX_DEFCHK="${PX_DEFCHK:-warn}"` 把「门内诊断夹具默认 warn」
#   这条前提修在**运行器**里，而不是门里。文档写法独立跑
#     bash examples/m392_try_catch/verify.sh   ⇒ 通过 16 · 失败 6
#   根因：px build 的入口 defchk（M444 · 缺陷 932）默认 error，把夹具里「故意引用未定义名」
#   的用例拦成编译失败（`E L002: 未定义变量: 'nope6'`）⇒ 同一条判据两种结论，
#   门给出的红/绿取决于「谁调用它」。CI 靠 ci.yml 顶层 env 兜，同样不是门自己的事。
#
# 修法（M524）：受影响的门在门头自己声明 `export PX_DEFCHK="${PX_DEFCHK:-warn}"`
#   —— `:-` 保留显式 `PX_DEFCHK=error` 的覆盖权（N2 守它）。
#
# 判据：
#   P1 前提：run_gates.sh 仍有统一导出（模型靠它；缺 ⇒ rc=3）
#   P2 扫面：夹具引用未定义名的门 ≥30（防提取器塌缩），且**每一扇**门头都有自足 export
#      （行形：export PX_DEFCHK="${PX_DEFCHK:-warn}"；缺一即红并指名）
#   C1 scrubbed env：抽 6 门在 env -i（只给 PATH/HOME/TMPDIR/LC_ALL）下独立跑 ⇒ rc=0
#   N1 负控：临时删掉 m392_try_catch 的门头 export ⇒ 同一 scrubbed env 下必红（trap 还原）
#   N2 负控：显式 PX_DEFCHK=error 传入 ⇒ m392 必红（变量真在起作用，覆盖优先）
# 退出码：0 全过 / 1 有违例 / 3 前提不成立
# ============================================================
set -uo pipefail
cd "$(cd "$(dirname "$0")/.." && pwd)" || exit 3
ROOT=$PWD
SAMPLE="m392_try_catch m401_default_args m520_read_at m520_io_nonreg m522_exec_errno m472_errno_parity"
SANDBOX_PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
PASS=0; FAIL=0; SKIPN=0
ok()   { echo "  ✅ $*"; PASS=$((PASS+1)); }
bad()  { echo "  ❌ $*"; FAIL=$((FAIL+1)); }
skip() { echo "  ⏭  $*"; SKIPN=$((SKIPN+1)); }

[ -f "$ROOT/selfhost/run_gates.sh" ] || { echo "❌ 环境不成立：缺 selfhost/run_gates.sh" >&2; exit 3; }
command -v gcc >/dev/null 2>&1 || { echo "❌ 环境不成立：缺 gcc" >&2; exit 3; }

# ── P1 前提：运行器仍有统一导出（本门的模型建立在它上面）──
if grep -q 'export PX_DEFCHK="${PX_DEFCHK:-warn}"' "$ROOT/selfhost/run_gates.sh"; then
    ok "P1 前提：run_gates.sh 仍有统一导出 export PX_DEFCHK=\${PX_DEFCHK:-warn}"
else
    echo "❌ 前提不成立：run_gates.sh 里找不到 PX_DEFCHK 统一导出（模型失效，不装绿）" >&2
    exit 3
fi

# ── P2 扫面：受影响门 ≥30 且逐门门头自足 ──
mapfile -t AFF < <(grep -lE "nope|undefined_var|未定义变量" "$ROOT"/examples/*/verify.sh 2>/dev/null | sort)
if [ "${#AFF[@]}" -ge 30 ]; then
    ok "P2a 扫面锚点：夹具引用未定义名的门 = ${#AFF[@]}（≥30，防提取器塌缩）"
else
    bad "P2a 扫面锚点塌缩：只找到 ${#AFF[@]} 门（应 ≥30）"
fi
miss=""
for f in "${AFF[@]}"; do
    grep -q 'export PX_DEFCHK="${PX_DEFCHK:-warn}"' "$f" || miss="$miss $(basename "$(dirname "$f")")"
done
if [ -z "$miss" ]; then
    ok "P2b 逐门自足：${#AFF[@]}/${#AFF[@]} 门头都有 export PX_DEFCHK=\${PX_DEFCHK:-warn}"
else
    bad "P2b 门头缺自足 export：${miss# }"
fi

# ── C1 scrubbed env 抽样 ──
TMP=$(mktemp -d "${TMPDIR:-/tmp}/gatenvfree.XXXXXX")
RESTORE=""
restore_file() {
    if [ -n "$RESTORE" ] && [ -f "$TMP/neg.bak" ]; then
        cp -f "$TMP/neg.bak" "$RESTORE"
    fi
}
trap 'restore_file; rm -rf "$TMP"' EXIT

c1_ok=0; c1_n=0
for g in $SAMPLE; do
    v="$ROOT/examples/$g/verify.sh"
    [ -f "$v" ] || { bad "C1 抽样门不存在：$g"; continue; }
    c1_n=$((c1_n+1))
    # PX_GATE_LOCK 指到私有锁：全量门/复跑持有全局锁时，scrubbed env 会丢掉
    # PX_GATE_LOCK_HELD ⇒ 嵌套 verify 抢 /tmp/.px_gate_lock 被 rc=2 挡下（缺陷 1244，全量门实测）
    env -i PATH="$SANDBOX_PATH" HOME="$TMP" TMPDIR="$TMP" LC_ALL=C PX_GATE_LOCK="$TMP/gl.$g" \
        timeout 600 bash "$v" > "$TMP/$g.log" 2>&1
    rc=$?
    if [ "$rc" = 0 ]; then
        c1_ok=$((c1_ok+1)); echo "  ✅ C1 $g：scrubbed env 独立跑 rc=0"
    else
        bad "C1 $g：scrubbed env 独立跑 rc=$rc（尾：$(tail -2 "$TMP/$g.log" | tr '\n' ' ' | cut -c1-160)）"
    fi
done
if [ "$c1_n" -ge 5 ] && [ "$c1_ok" = "$c1_n" ]; then
    ok "C1 汇总：$c1_ok/$c1_n 门 scrubbed env 全绿（≥5）"
elif [ "$c1_n" -lt 5 ]; then
    bad "C1 抽样面为 ${c1_n}（应 ≥5）"
fi

# ── N1 负控：删掉 m392 的门头 export ⇒ scrubbed env 下必红 ──
M392="$ROOT/examples/m392_try_catch/verify.sh"
cp -f "$M392" "$TMP/neg.bak"
RESTORE="$M392"
grep -v '^export PX_DEFCHK=' "$M392" > "$TMP/neg.new" && cp -f "$TMP/neg.new" "$M392"
if grep -q '^export PX_DEFCHK=' "$M392"; then
    bad "N1 前提失败：export 行没删掉（负控无效）"
else
    env -i PATH="$SANDBOX_PATH" HOME="$TMP" TMPDIR="$TMP" LC_ALL=C PX_GATE_LOCK="$TMP/gl.n1" \
        timeout 600 bash "$M392" > "$TMP/n1.log" 2>&1
    rc=$?
    if [ "$rc" != 0 ] && grep -q '未定义变量' "$TMP/n1.log"; then
        ok "N1 负控：删掉门头 export ⇒ m392 scrubbed rc=$rc（判据有牙，因未定义变量诊断红）"
    elif [ "$rc" != 0 ]; then
        bad "N1 负控红因不对：rc=$rc 但输出无「未定义变量」（疑似锁/环境红，非 PX_DEFCHK 判据）"
    else
        bad "N1 负控失败：删掉门头 export 后 m392 仍 rc=0（本门判据是空的）"
    fi
fi
restore_file
if grep -q 'export PX_DEFCHK="${PX_DEFCHK:-warn}"' "$M392"; then
    ok "N1 还原：m392 门头 export 已还原"
else
    bad "N1 还原失败：m392 门头 export 未还原（请手工 git checkout）"
fi
RESTORE=""

# ── N2 负控：显式 PX_DEFCHK=error 仍须拒（覆盖优先，变量真在起作用）──
PX_DEFCHK=error PX_GATE_LOCK="$TMP/gl.n2" timeout 600 bash "$M392" > "$TMP/n2.log" 2>&1
rc=$?
if [ "$rc" != 0 ] && grep -q '未定义变量' "$TMP/n2.log"; then
    ok "N2 负控：显式 PX_DEFCHK=error ⇒ m392 rc=$rc（覆盖优先，因未定义变量诊断红）"
elif [ "$rc" != 0 ]; then
    bad "N2 负控红因不对：rc=$rc 但输出无「未定义变量」（疑似锁/环境红）"
else
    bad "N2 负控失败：PX_DEFCHK=error 下 m392 仍 rc=0（变量没在起作用）"
fi

echo
echo "════ m524_gate_envfree: 通过 $PASS · 失败 $FAIL · 跳过 $SKIPN ════"
[ "$FAIL" -eq 0 ] || exit 1
echo "M524-GATE-ENVFREE-OK"
exit 0
