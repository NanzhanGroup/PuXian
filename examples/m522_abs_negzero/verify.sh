#!/usr/bin/env bash
# ============================================================
# m522_abs_negzero —— 缺陷 1090：abs(-0.0) 解释轨给 -0.0（与编译轨 +0.0 分叉）
# ------------------------------------------------------------
# 病史（修前 0.2.521）：解释轨 `abs(-0.0)` ⇒ -0.0（`1.0/abs(-0.0)` = -inf），C 轨 ⇒ +0.0
#   （runtime.c bi_abs 用 fabs，正确）。根因 ibuiltin_num.px float 分支 `if args[0] < 0.0`
#   对 -0.0 为 false ⇒ 原样返回。负零符号位没被清掉 ⇒ 同表达式两轨不同结果。
# 修法：解释轨 float 分支**按位清符号位**（float64_bits / bits_to_float64），与 fabs 同口径。
# 判据：A1 两轨 abs(-0.0) == 0.0 · A2 两轨 1.0/abs(-0.0) == inf · P1-P3 正控不误伤
#       （-2.5 / 3 / 0.0）· S1 静态守卫（解释轨按位清位在位）。
# 用法：bash examples/m522_abs_negzero/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m522_abs_negzero
TMP=$(mktemp -d /tmp/m522_absnz.XXXXXX)
trap 'rm -rf "$TMP"; rm -rf "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

# 解释轨
( cd "$TMP" && "$PX" run "$ROOT/$D/abs_negzero.px" ) > "$TMP/interp.out" 2>&1
IRC=$?
# C 轨（px build 产物）
rm -rf "$ROOT/$D/build"
if ( cd "$ROOT" && "$PX" build "$D/abs_negzero.px" ) > "$TMP/build.log" 2>&1 \
   && [ -x "$ROOT/$D/build/abs_negzero" ]; then
    "$ROOT/$D/build/abs_negzero" > "$TMP/c.out" 2>&1; CRC=$?
else
    CRC=99; : > "$TMP/c.out"
    tail -3 "$TMP/build.log" | sed 's/^/     /'
fi
sed 's/^/   interp /' "$TMP/interp.out"
sed 's/^/   c      /' "$TMP/c.out"

val() { grep -m1 "^$2 " "$1" | sed "s/^$2 //"; }
chk_track() { # tag file label
    local tr="$1" f="$2"
    [ "$([ "$tr" = interp ] && echo $IRC || echo $CRC)" = 0 ] || { bad "$tr 轨 rc≠0"; return; }
    [ "$(val "$f" A1)" = "0.0" ] && ok "$tr A1 abs(-0.0) = 0.0" || bad "$tr A1 abs(-0.0) 实得 [$(val "$f" A1)]"
    [ "$(val "$f" A2)" = "inf" ] && ok "$tr A2 1.0/abs(-0.0) = inf" || bad "$tr A2 实得 [$(val "$f" A2)]"
    [ "$(val "$f" P1)" = "2.5" ] && ok "$tr P1 abs(-2.5) = 2.5" || bad "$tr P1 实得 [$(val "$f" P1)]"
    [ "$(val "$f" P2)" = "3" ]   && ok "$tr P2 abs(3) = 3" || bad "$tr P2 实得 [$(val "$f" P2)]"
    [ "$(val "$f" P3)" = "0.0" ] && ok "$tr P3 abs(0.0) = 0.0" || bad "$tr P3 实得 [$(val "$f" P3)]"
}
chk_track interp "$TMP/interp.out"
chk_track c      "$TMP/c.out"

if cmp -s <(grep -E '^A[12] ' "$TMP/interp.out") <(grep -E '^A[12] ' "$TMP/c.out"); then
    ok "X1 两轨 A1/A2 逐字节一致"
else
    bad "X1 两轨 A1/A2 不一致"
fi

echo "── 静态守卫（修前件必红）──"
grep -q 'float64_bits(args\[0\])' "$ROOT/selfhost/ibuiltin_num.px" \
    && ok "S1 解释轨按位清符号位在位" || bad "S1 selfhost/ibuiltin_num.px 缺按位清位"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M522-ABS-NEGZERO-OK"; exit 0; }
echo "M522-ABS-NEGZERO-RED"; exit 1
