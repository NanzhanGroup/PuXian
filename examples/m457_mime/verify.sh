#!/usr/bin/env bash
# ============================================================
# M457（956）· examples/m457_mime 的真断言（判据执行体）
# ------------------------------------------------------------
# 存在理由（同 M451/M452/M453/M456）：examples/ 单元若只是「能跑」，m421 记 UNLISTED、
#   m250 的 native 覆盖台账看不见这一面。本文件是 std.mailparse 的**真断言**：
#   双轨（解释 + 编译）跑同一份 43 条断言逐字比对，外加负控自证。
#
# 判据：
#   C1 解释轨：px run mail_parse_test.px → M457_MIME: 43P/0F 且 rc=0
#   C2 编译轨：px build + 运行 → 同一计数行（双模式一致）
#   N1 负控：副本里把「顶层段数 4」改成 5 ⇒ 计数行必不再是 43P/0F（证明断言有牙）
#   N2 前提自证：负控副本与原文件确实不同
#   C3 静态：断言数 ≥40（防被删剩几条仍绿）
# 依赖：tools/px。缺 ⇒ rc=3 ENV。
# 纪律：只在 $W 里构建，不改真树（缺陷 961）。
# ============================================================
set -uo pipefail
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M457] 门级互斥锁 source 失败" >&2; exit 2; }
cd "$(dirname "$0")/../.." || exit 1
ROOT=$PWD
PX="${PX:-$ROOT/tools/px}"
[ -x "$PX" ] || { echo "❌ [M457] ENV：缺 $PX（自举编译器）⇒ rc=3"; exit 3; }
SRC="$ROOT/examples/m457_mime/mail_parse_test.px"
[ -f "$SRC" ] || { echo "❌ [M457] ENV：缺 $SRC ⇒ rc=3"; exit 3; }

P=0; F=0
chk() { if [ "$2" = "$3" ]; then echo "  ✅ $1"; P=$((P+1)); else echo "  ❌ $1（want [$3] got [$2]）"; F=$((F+1)); fi; }
W=$(mktemp -d "${TMPDIR:-/tmp}/m457-mime.XXXXXX") || { echo "❌ ENV：mktemp 失败 ⇒ rc=3"; exit 3; }
trap 'rm -rf "$W"' EXIT
WANT="M457_MIME: 43P/0F"

# ── C3 静态：断言数 ──
n_ck=$(grep -c '^    ck(\|^        ck(\|    ck(' "$SRC" 2>/dev/null || echo 0)
chk "C3 断言数 ≥40（防被删剩几条仍绿）" "$([ "${n_ck:-0}" -ge 40 ] && echo yes || echo no)" yes

# ── C1 解释轨 ──
( cd "$ROOT" && "$PX" run "$SRC" ) > "$W/run.log" 2>&1
rc_run=$?
chk "C1 解释轨 rc=0" "$rc_run" 0
chk "C1b 解释轨计数行 $WANT" "$(grep -c "^$WANT\$" "$W/run.log" || true)" 1

# ── C2 编译轨（同一份源码，双模式一致）──
cp "$SRC" "$W/mail_parse_test.px"
( cd "$ROOT" && "$PX" build "$W/mail_parse_test.px" ) > "$W/build.log" 2>&1
chk "C2 编译成功" "$([ -x "$W/build/mail_parse_test" ] && echo yes || echo no)" yes
if [ -x "$W/build/mail_parse_test" ]; then
    ( "$W/build/mail_parse_test" ) > "$W/bin.log" 2>&1
    rc_bin=$?
    chk "C2b 编译轨 rc=0" "$rc_bin" 0
    chk "C2c 编译轨计数行与解释轨一致" "$(grep -c "^$WANT\$" "$W/bin.log" || true)" 1
else
    F=$((F+2)); echo "  ❌ C2b/C2c 跳过（编译产物不存在）"
fi

# ── N1 负控：把「扁平段数 = 4」改成 5 ⇒ 必红 ──
sed 's/ck("M1b 扁平段数 = 4", len(ps), 4)/ck("M1b 扁平段数 = 4", len(ps), 5)/' "$SRC" > "$W/neg.px"
chk "N2 前提自证：负控副本真的被改了" "$(cmp -s "$SRC" "$W/neg.px" && echo no || echo yes)" yes
( cd "$ROOT" && "$PX" run "$W/neg.px" ) > "$W/neg.log" 2>&1
chk "N1 负控：期望值被改 ⇒ 计数行不再是 $WANT" "$(grep -c "^$WANT\$" "$W/neg.log" || true)" 0
chk "N1b 负控红的正是 M1b" "$(grep -c '❌ M1b' "$W/neg.log" || true)" 1

echo "----------------------------------------"
echo "M457_MIME_VERIFY pass=$P fail=$F"
[ "$F" = 0 ] || exit 1
exit 0
