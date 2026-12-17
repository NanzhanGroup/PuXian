#!/usr/bin/env bash
# ============================================================
# m522_bytes_concat —— 缺陷 1121：bytes_concat 静默串化非 bytes 实参
# ------------------------------------------------------------
# 病史（修前 0.2.521）：`bytes_concat(bytes("a"), "b")` ⇒ 6162（str→字节）·
#   `(…,5)` ⇒ 6135 · `(…,null)` ⇒ 616e756c6c（把 "null" 写进帧）—— 而运算符面
#   `bytes + string` 早就是 R1002（CHEATSHEET 事实 267「不隐式转换」）。
#   根因 runtime.c bi_bytes_concat 走 bdata/blen（任意值 → 文本兜底）。
# 修法：只收 bytes（任意实参非 bytes ⇒ R1002，文案点名 bytes_concat 与实得类型）；
#   解释轨 selfhost/ibuiltin_cont.px 同轮同口径（先守卫再转发）。
# 判据：C1 str · C2 int · C3 null 必须 R1002（C4 运算符面仍响亮 = 契约前提）·
#       P1-P4 正控（bytes 拼接逐字节 / 空串 / 运算符一致 / 多参）· 两轨一致。
# 用法：bash examples/m522_bytes_concat/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m522_bytes_concat
TMP=$(mktemp -d /tmp/m522_bc.XXXXXX)
trap 'rm -rf "$TMP"; rm -rf "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

rm -rf "$ROOT/$D/build"
( cd "$TMP" && "$PX" run "$ROOT/$D/bytes_concat.px" ) > "$TMP/interp.out" 2>&1; IRC=$?
if ( cd "$ROOT" && "$PX" build "$D/bytes_concat.px" ) > "$TMP/build.log" 2>&1 \
   && [ -x "$ROOT/$D/build/bytes_concat" ]; then
    "$ROOT/$D/build/bytes_concat" > "$TMP/c.out" 2>&1; CRC=$?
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
    for k in C1 C2 C3 C4; do
        l=$(grep -m1 "^$k|" "$f")
        if [[ "$l" == *"|ERR|"* ]] && [[ "$l" == *R1002* ]]; then ok "$k loud（R1002）"; else bad "$k 应 R1002 实得 [$l]"; fi
    done
    grep -q '^P1|OK|6162$'   "$f" && ok "$tr P1 bytes+bytes = 6162" || bad "$tr P1 实得 [$(grep -m1 '^P1|' "$f")]"
    grep -q '^P2|OK|0$'      "$f" && ok "$tr P2 空串拼接" || bad "$tr P2 实得 [$(grep -m1 '^P2|' "$f")]"
    grep -q '^P3|OK|6162$'   "$f" && ok "$tr P3 运算符 bytes+bytes = 6162" || bad "$tr P3 实得 [$(grep -m1 '^P3|' "$f")]"
    grep -q '^P4|OK|616263$' "$f" && ok "$tr P4 三参拼接 = 616263" || bad "$tr P4 实得 [$(grep -m1 '^P4|' "$f")]"
done

echo "── 静态守卫 ──"
grep -q 'bytes_concat 的实参需要 bytes' "$ROOT/runtime/runtime.c" \
    && ok "S1 runtime.c 守卫在位" || bad "S1 runtime.c 缺守卫"
grep -q 'bytes_concat 的实参需要 bytes' "$ROOT/selfhost/ibuiltin_cont.px" \
    && ok "S2 解释轨同文案守卫在位" || bad "S2 解释轨缺守卫"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M522-BYTES-CONCAT-OK"; exit 0; }
echo "M522-BYTES-CONCAT-RED"; exit 1
