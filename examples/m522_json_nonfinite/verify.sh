#!/usr/bin/env bash
# ============================================================
# m522_json_nonfinite —— 缺陷 1087 + 1091：JSON 数值非有限两侧都静默
# ------------------------------------------------------------
# 病史（修前 0.2.521，两轨一致地错）：
#   D1091 `json_parse("1e999")` ⇒ +inf rc=0；再 json_stringify 产出 `inf`（非法 JSON）。
#   D1087 `json_stringify_go(±Inf/NaN)` ⇒ `null` rc=0（文档契约「对齐 Go encoding/json」，
#         Go 是 error；null 是合法且有语义的 JSON 值 ⇒ 下游读成「字段缺失」不可见丢数据）。
# 修法：读侧 strtod 后 !isfinite ⇒ px_error；写侧 json_stringify_go 的 PX_FLOAT 非有限 ⇒
#   px_error「R1006: json_stringify_go: 无法序列化非有限数值 +Inf/-Inf/NaN」。
# 判据：C1/C1b 越界读取必须 loud（含 R 码）· C2/C2b/C2c 非有限序列化必须 loud 且点明 +Inf/-Inf/NaN ·
#       C3 闭合（不再出现 inf 非法 JSON）· P1-P8 正控（1e308 / -1e-308 / 123 / 1.5 / null 保留 /
#       [1,2] / 大整数 / 往返）· 两轨同结论。
# 用法：bash examples/m522_json_nonfinite/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m522_json_nonfinite
TMP=$(mktemp -d /tmp/m522_jsonnf.XXXXXX)
trap 'rm -rf "$TMP"; rm -rf "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

( cd "$TMP" && "$PX" run "$ROOT/$D/json_nonfinite.px" ) > "$TMP/interp.out" 2>&1
IRC=$?
rm -rf "$ROOT/$D/build"
if ( cd "$ROOT" && "$PX" build "$D/json_nonfinite.px" ) > "$TMP/build.log" 2>&1 \
   && [ -x "$ROOT/$D/build/json_nonfinite" ]; then
    "$ROOT/$D/build/json_nonfinite" > "$TMP/c.out" 2>&1; CRC=$?
else
    CRC=99; : > "$TMP/c.out"; tail -3 "$TMP/build.log" | sed 's/^/     /'
fi
sed 's/^/   interp /' "$TMP/interp.out" | head -20
sed 's/^/   c      /' "$TMP/c.out" | head -20

line() { grep -m1 "^$2|" "$1"; }
loud_msg() { # file key substr desc
    local l; l=$(line "$1" "$2")
    if [[ "$l" == *"|ERR|"* ]] && [[ "$l" == *"$3"* ]]; then ok "$4 loud（${l#*|ERR|}）"; else bad "$4 应 ERR 含[$3]，实得 [$l]"; fi
}
loud_r() { # file key substr desc
    local l; l=$(line "$1" "$2")
    if [[ "$l" == *"|ERR|"* ]] && [[ "$l" == *R100* || "$l" == *R200* ]] && [[ "$l" == *"$3"* ]]; then
        ok "$4 loud（${l#*|ERR|}）"
    else bad "$4 应 ERR/R 码含[$3]，实得 [$l]"; fi
}
okkey() { # file key desc
    local l; l=$(line "$1" "$2")
    if [[ "$l" == *"|OK|"* ]]; then ok "$3 正控 OK"; else bad "$3 应 OK，实得 [$l]"; fi
}

for tr in interp c; do
    f="$TMP/$tr.out"
    [ "$tr" = interp ] && rc=$IRC || rc=$CRC
    if [ "$rc" != 0 ]; then bad "$tr 轨 rc=$rc"; continue; fi
    echo "── $tr 轨 ──"
    loud_msg "$f" C1  "超出可表示范围" "C1 json_parse 1e999"
    loud_msg "$f" C1b "超出可表示范围" "C1b 嵌套越界"
    loud_r   "$f" C2  "+Inf" "C2 json_stringify_go(+Inf)"
    loud_r   "$f" C2b "NaN"  "C2b json_stringify_go(NaN)"
    loud_r   "$f" C2c "-Inf" "C2c json_stringify_go(-Inf)"
    loud_msg "$f" C3  "超出可表示范围" "C3 闭合（parse 即拒）"
    for k in P1 P2 P3 P4 P5 P6 P7 P8; do okkey "$f" "$k" "$tr $k"; done
done
# 正控逐字节核（防「全 OK 但值错」）
for tr in interp c; do
    f="$TMP/$tr.out"
    grep -q '^P3|OK|123$' "$f" && ok "$tr P3 = 123" || bad "$tr P3 值不符"
    grep -q '^P4|OK|1.5$' "$f" && ok "$tr P4 = 1.5" || bad "$tr P4 值不符"
    grep -q '^P5|OK|{"a":null}$' "$f" && ok "$tr P5 = {\"a\":null}" || bad "$tr P5 值不符"
    grep -q '^P6|OK|\[1,2\]$' "$f" && ok "$tr P6 = [1,2]" || bad "$tr P6 值不符"
    grep -q '^P7|OK|9007199254740993$' "$f" && ok "$tr P7 大整数不转浮点" || bad "$tr P7 值不符"
    grep -q '^P8|OK|1.5$' "$f" && ok "$tr P8 往返闭合" || bad "$tr P8 值不符"
done

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M522-JSON-NONFINITE-OK"; exit 0; }
echo "M522-JSON-NONFINITE-RED"; exit 1
