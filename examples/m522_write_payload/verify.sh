#!/usr/bin/env bash
# ============================================================
# m522_write_payload —— 缺陷 1120：写盘族 data 实参静默 str() 串化
# ------------------------------------------------------------
# 病史（修前 0.2.521，两轨一致）：write_bytes(p, null) ⇒ true 且落 4 字节 "null" ·
#   (p,255) 落 "255" · write_at(p,0,null) 落 "null" · write_file(p,null) 落 "null"。
#   根因：写盘族 data 实参 else 分支走 px_to_string，无类型守卫。
# 修法：data 实参只收 str/bytes，其余 ⇒ R1002（write_file / write_file_opt / append_file /
#   append_file_opt / write_at / write_bytes 六处同轮同口径，文案点名函数）。
# 判据：W1-W6 必须 R1002 响亮 · P1-P5 正控（bytes / str 两条合法通路 + 返回值）·
#       X1/X2 回读逐字节一致（前提自证：测的是真写盘路径）· 两轨一致。
# 用法：bash examples/m522_write_payload/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m522_write_payload
TMP=$(mktemp -d /tmp/m522_wpay.XXXXXX)
trap 'rm -rf "$TMP"; rm -rf "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

rm -rf "$ROOT/$D/build"
mkdir -p "$TMP/iw" "$TMP/cw"
( cd "$TMP/iw" && "$PX" run "$ROOT/$D/write_payload.px" ) > "$TMP/interp.out" 2>&1; IRC=$?
if ( cd "$ROOT" && "$PX" build "$D/write_payload.px" ) > "$TMP/build.log" 2>&1 \
   && [ -x "$ROOT/$D/build/write_payload" ]; then
    ( cd "$TMP/cw" && "$ROOT/$D/build/write_payload" ) > "$TMP/c.out" 2>&1; CRC=$?
else
    CRC=99; : > "$TMP/c.out"; tail -3 "$TMP/build.log" | sed 's/^/     /'
fi
sed 's/^/   interp /' "$TMP/interp.out" | head -20
sed 's/^/   c      /' "$TMP/c.out" | head -20

for tr in interp c; do
    f="$TMP/$tr.out"
    [ "$tr" = interp ] && rc=$IRC || rc=$CRC
    [ "$rc" = 0 ] || { bad "$tr 轨 rc=$rc"; continue; }
    echo "── $tr 轨 ──"
    for k in W1 W2 W3 W4 W5 W6; do
        l=$(grep -m1 "^$k|" "$f")
        if [[ "$l" == *"|ERR|"* ]] && [[ "$l" == *R1002* ]]; then ok "$k loud（R1002）"; else bad "$k 应 R1002 实得 [$l]"; fi
    done
    grep -q '^P1|OK|true$' "$f" && ok "$tr P1 write_bytes(bytes)" || bad "$tr P1 实得 [$(grep -m1 '^P1|' "$f")]"
    grep -q '^P2|OK|true$' "$f" && ok "$tr P2 write_bytes(str)"  || bad "$tr P2 实得 [$(grep -m1 '^P2|' "$f")]"
    grep -q '^P3|OK|null$' "$f" && ok "$tr P3 write_file(str)"   || bad "$tr P3 实得 [$(grep -m1 '^P3|' "$f")]"
    grep -q '^P4|OK|null$' "$f" && ok "$tr P4 write_file(bytes)" || bad "$tr P4 实得 [$(grep -m1 '^P4|' "$f")]"
    grep -q '^P5|OK|2$'    "$f" && ok "$tr P5 write_at(str) = 2" || bad "$tr P5 实得 [$(grep -m1 '^P5|' "$f")]"
    grep -q '^X1|OK|4142$' "$f" && ok "$tr X1 回读 4142"         || bad "$tr X1 实得 [$(grep -m1 '^X1|' "$f")]"
    grep -q '^X2|OK|hi$'   "$f" && ok "$tr X2 回读 hi"           || bad "$tr X2 实得 [$(grep -m1 '^X2|' "$f")]"
done

echo "── 静态守卫 ──"
grep -q 'write_bytes 的内容需要 字符串或 bytes' "$ROOT/runtime/runtime.c" \
    && ok "S1 write_bytes 类型守卫在位" || bad "S1 缺 write_bytes 守卫"
grep -q 'write_file 的内容需要 字符串或 bytes' "$ROOT/runtime/runtime.c" \
    && ok "S2 write_file 类型守卫在位" || bad "S2 缺 write_file 守卫"
grep -q 'write_at 的内容需要 字符串或 bytes' "$ROOT/runtime/runtime.c" \
    && ok "S3 write_at 类型守卫在位" || bad "S3 缺 write_at 守卫"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M522-WRITE-PAYLOAD-OK"; exit 0; }
echo "M522-WRITE-PAYLOAD-RED"; exit 1
