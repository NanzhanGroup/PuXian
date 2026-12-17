#!/usr/bin/env bash
# ============================================================
# m522_pow_overflow —— 缺陷 1116：pow(int,int) 整数快速路径会回绕，且指数无上限
# ------------------------------------------------------------
# 病史（修前 0.2.521，两轨一致）：pow(2,63) = -9223372036854775808 · pow(2,64) = 0 ·
#   pow(10,20) = 7766279631452241920 · pow(2,10^12) 挂死（线性循环无上限）。
#   根因 runtime.c bi_pow 的 `for(i<exp) r *= base` + selfhost/ival.px int ** 分支同源。
# 修法：**精确可表示才返回 int**（__builtin_mul_overflow / 除法预判）；溢出或指数 > 63 ⇒
#   落 float 路径（pow(2.0,64) 同口径）；base ∈ {0,1,-1} 特判防大指数空转。
#   判据接受两种正确收敛：响亮 R 码 或 float；**不接受 int 类型 + 与数学值不符**。
# 判据：C1 pow(2,62) 精确 · C2/C3/C4/C5 溢出组不得为错值 int · C6 pow(2,10^12) 10s 内有结局 ·
#       P1-P5 正控 · X1 前提自证（INT64_MAX+1 真回绕）· 两轨（解释 / C）同判。
# 用法：bash examples/m522_pow_overflow/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m522_pow_overflow
TMP=$(mktemp -d /tmp/m522_pow.XXXXXX)
trap 'rm -rf "$TMP"; rm -rf "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

rm -rf "$ROOT/$D/build"
( cd "$TMP" && "$PX" run "$ROOT/$D/pow_probe.px" ) > "$TMP/interp.out" 2>&1; IRC=$?
if ( cd "$ROOT" && "$PX" build "$D/pow_probe.px" ) > "$TMP/build.log" 2>&1 \
   && [ -x "$ROOT/$D/build/pow_probe" ]; then
    "$ROOT/$D/build/pow_probe" > "$TMP/c.out" 2>&1; CRC=$?
else
    CRC=99; : > "$TMP/c.out"; tail -3 "$TMP/build.log" | sed 's/^/     /'
fi

tf() { awk -F'|' -v k="$1" '$1==k{print $2; exit}' "$2"; }
v3() { awk -F'|' -v k="$1" '$1==k{out=$3; for(i=4;i<=NF;i++) out=out"|"$i; print out; exit}' "$2"; }

judge_ovf() {
    local key="$1" tr="$2" out="$3" t v
    t=$(tf "$key" "$out"); v=$(v3 "$key" "$out")
    case "$t" in
        err) ok "[$tr] $key 响亮拒绝" ;;
        float) if [[ "$v" == -* ]]; then bad "[$tr] $key 负 float：$v"; else ok "[$tr] $key 走 float：$v"; fi ;;
        int) bad "[$tr] $key 返回 int $v —— 静默回绕（应响亮或走 float）" ;;
        *) bad "[$tr] $key 异常输出：type=$t v=$v" ;;
    esac
}

judge_track() {
    local tr="$1" out="$2" t v
    t=$(tf MIN "$out"); v=$(v3 MIN "$out")
    [ "$t" = "int" ] && [ "$v" = "-9223372036854775808" ] \
        && ok "[$tr] X1 INT64_MAX+1 = INT64_MIN（前提）" || bad "[$tr] X1 前提不成立：$t $v"
    t=$(tf P62 "$out"); v=$(v3 P62 "$out")
    [ "$t" = "int" ] && [ "$v" = "4611686018427387904" ] \
        && ok "[$tr] C1 pow(2,62) 精确" || bad "[$tr] C1 pow(2,62) ⇒ $t $v"
    judge_ovf P63   "$tr" "$out"
    judge_ovf P64   "$tr" "$out"
    judge_ovf P1019 "$tr" "$out"
    judge_ovf P1020 "$tr" "$out"
    t=$(tf P0 "$out"); v=$(v3 P0 "$out")
    [ "$t" = "int" ] && [ "$v" = "1" ] && ok "[$tr] P1 pow(2,0)=1" || bad "[$tr] P1 ⇒ $t $v"
    t=$(tf P10 "$out"); v=$(v3 P10 "$out")
    [ "$t" = "int" ] && [ "$v" = "1024" ] && ok "[$tr] P2 pow(2,10)=1024" || bad "[$tr] P2 ⇒ $t $v"
    t=$(tf PNEG "$out"); v=$(v3 PNEG "$out")
    [ "$t" = "int" ] && [ "$v" = "-8" ] && ok "[$tr] P3 pow(-2,3)=-8" || bad "[$tr] P3 ⇒ $t $v"
    t=$(tf PHALF "$out"); v=$(v3 PHALF "$out")
    [ "$t" = "float" ] && [ "$v" = "0.5" ] && ok "[$tr] P4 pow(2,-1)=0.5" || bad "[$tr] P4 ⇒ $t $v"
    t=$(tf PFINF "$out"); v=$(v3 PFINF "$out")
    [ "$t" = "float" ] && [ "$v" = "inf" ] && ok "[$tr] P5 pow(2.0,1024)=inf" || bad "[$tr] P5 ⇒ $t $v"
}

[ "$IRC" = 0 ] || bad "interp 轨 rc=$IRC"
[ "$CRC" = 0 ] || bad "C 轨 rc=$CRC"
judge_track interp "$TMP/interp.out"
judge_track c      "$TMP/c.out"

# C6 巨指数：10s 内必须有结局（两轨）
for tr in interp c; do
    if [ "$tr" = interp ]; then
        timeout 10 "$PX" run "$ROOT/$D/pow_big.px" > "$TMP/big.$tr" 2>&1; rc=$?
    else
        if ( cd "$ROOT" && "$PX" build "$D/pow_big.px" ) > "$TMP/bigbuild.log" 2>&1 \
           && [ -x "$ROOT/$D/build/pow_big" ]; then
            timeout 10 "$ROOT/$D/build/pow_big" > "$TMP/big.$tr" 2>&1; rc=$?
        else rc=99; fi
    fi
    if [ "$rc" = 124 ]; then
        bad "[$tr] C6 pow(2,10^12) 10s 未返回 —— 指数无上限"
    elif [ "$rc" = 0 ] || [ "$rc" != 99 ]; then
        ok "[$tr] C6 pow(2,10^12) 10s 内有结局（rc=$rc）"
    else
        bad "[$tr] C6 构建/运行失败（rc=$rc）"
    fi
done

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M522-POW-OVERFLOW-OK"; exit 0; }
echo "M522-POW-OVERFLOW-RED"; exit 1
