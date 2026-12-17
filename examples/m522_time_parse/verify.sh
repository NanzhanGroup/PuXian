#!/usr/bin/env bash
# ============================================================
# m522_time_parse —— 缺陷 1105（剩余 4 项）：%I/%p 被丢、%z 缺偏移静默本地、闰秒 60 折叠
# ------------------------------------------------------------
# 病史（修前 0.2.521）：time_format(t,"…%I:%M:%S %p","UTC") 用 "%I:%M:%S %p" 解回 ⇒ null
#   （%I 等同 %H、%p 落 default 未知指令）；time_parse("…T10:00:00","…%H:%M:%S%z") 静默按本地；
#   "23:59:60" 被放行并 +1s 进位到次日。
# 修法（bi_time_parse）：%I 独立 1..12 校验 · %p 识别 AM/PM（大小写不敏感）·
#   循环后 %I/%p 折算（12AM⇒0、12PM⇒12、PM 且 <12 ⇒ +12）· %z 缺偏移 ⇒ null · sec>59 ⇒ null。
# 判据：C1 %p 往返 = 0 · C2a 12AM ⇒ 00:00 · C2b 12PM ⇒ 12:00 · C3 %I=13 ⇒ null ·
#       C4a/C4b 尾部多余 ⇒ null · C5 %z 缺偏移 ⇒ null · C6 闰秒 60 ⇒ null ·
#       C7a/C7b/C7c 正控（月13 / 2月30 / 时99）· C8 合法偏移精确值 · C9 仅时分秒 ·
#       C10 省略 tz = local · C11 %H 往返 · C12 examples/m28 示例 rc=0 · 两轨一致。
# 用法：bash examples/m522_time_parse/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m522_time_parse
TMP=$(mktemp -d /tmp/m522_tp.XXXXXX)
trap 'rm -rf "$TMP"; rm -rf "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

rm -rf "$ROOT/$D/build"
( cd "$TMP" && "$PX" run "$ROOT/$D/time_parse.px" ) > "$TMP/interp.out" 2>&1; IRC=$?
if ( cd "$ROOT" && "$PX" build "$D/time_parse.px" ) > "$TMP/build.log" 2>&1 \
   && [ -x "$ROOT/$D/build/time_parse" ]; then
    "$ROOT/$D/build/time_parse" > "$TMP/c.out" 2>&1; CRC=$?
else
    CRC=99; : > "$TMP/c.out"; tail -3 "$TMP/build.log" | sed 's/^/     /'
fi
sed 's/^/   interp /' "$TMP/interp.out" | head -20
sed 's/^/   c      /' "$TMP/c.out" | head -20

want() { # tag expected(desc)
    local k="$1" e="$2"
    for tr in interp c; do
        f="$TMP/$tr.out"
        local l; l=$(grep -m1 "^$k = " "$f")
        if [ "$l" = "$k = $e" ]; then ok "$tr $k = $e"; else bad "$tr $k 期望 [$e] 实得 [${l#*= }]"; fi
    done
}

[ "$IRC" = 0 ] || bad "interp 轨 rc=$IRC"
[ "$CRC" = 0 ] || bad "C 轨 rc=$CRC"

want C1 0
want C2a 00:00
want C2b 12:00
want C3 null
want C4a null
want C4b null
want C5 null
want C6 null
want C7a null
want C7b null
want C7c null
want C8 1709890245
want C9 34245
want C10 0
want C11 0

echo "── 仓内既有用例（兼容面）──"
if ( cd "$TMP" && "$PX" run "$ROOT/examples/m28_time_sqlite.px" ) > "$TMP/m28.out" 2>&1; then
    if grep -q "time_parse OK" "$TMP/m28.out"; then ok "C12 examples/m28 rc=0 且 time_parse OK"; else bad "C12 m28 无 time_parse OK"; fi
else
    bad "C12 examples/m28 失败"
fi

echo "── 静态守卫 ──"
grep -q "case 'I': if (!px_read_int" "$ROOT/runtime/runtime.c" && ok "S1 %I 独立分支在位" || bad "S1 缺 %I 分支"
grep -q "case 'p': case 'P':" "$ROOT/runtime/runtime.c" && ok "S2 %p 分支在位" || bad "S2 缺 %p 分支"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M522-TIME-PARSE-OK"; exit 0; }
echo "M522-TIME-PARSE-RED"; exit 1
