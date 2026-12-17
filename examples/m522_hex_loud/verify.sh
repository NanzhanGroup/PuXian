#!/usr/bin/env bash
# ============================================================
# m522_hex_loud —— 缺陷 1092：hex_to_bytes 对畸形输入静默 null（文档说报错）
# ------------------------------------------------------------
# 病史（修前 0.2.521）：hex_to_bytes("zz") ⇒ null rc=0、hex_to_bytes("abc")（奇数长度）⇒ null；
#   而文档（CHEATSHEET 事实 54 / stdlib/strings.px 头注）都写着「运行时错误」。
#   更糟的是 null 会被下一层当字符串 "null" 交给 sha256 ⇒ sha256("null") 正常返回一个摘要。
# 修法：畸形输入 ⇒ R1002 响亮（奇数长度 / 非法 hex 字符，带位置）；空串仍返回 0 字节（M129 不变）。
# 判据：C1 非 hex ⇒ R1002 · C2 奇数长度 ⇒ R1002 · C3 sha256(hex_to_bytes("abc")) 不再算出 'null' 的摘要 ·
#       P1 合法 hex 往返 · P2 空串 0 字节 · P3 剥空白 · P4 大写 hex · 两轨一致。
# 用法：bash examples/m522_hex_loud/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m522_hex_loud
TMP=$(mktemp -d /tmp/m522_hexloud.XXXXXX)
trap 'rm -rf "$TMP"; rm -rf "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

( cd "$TMP" && "$PX" run "$ROOT/$D/hex_loud.px" ) > "$TMP/interp.out" 2>&1
IRC=$?
rm -rf "$ROOT/$D/build"
if ( cd "$ROOT" && "$PX" build "$D/hex_loud.px" ) > "$TMP/build.log" 2>&1 \
   && [ -x "$ROOT/$D/build/hex_loud" ]; then
    "$ROOT/$D/build/hex_loud" > "$TMP/c.out" 2>&1; CRC=$?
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
    for k in C1 C2 C3; do
        l=$(grep -m1 "^$k|" "$f")
        if [[ "$l" == *"|ERR|"* ]] && [[ "$l" == *R1002* ]]; then ok "$k loud（R1002）"; else bad "$k 应 R1002 实得 [$l]"; fi
    done
    grep -q '^P1|OK|hello$' "$f" && ok "$tr P1 合法 hex 往返" || bad "$tr P1 实得 [$(grep -m1 '^P1|' "$f")]"
    grep -q '^P2|OK|0$'     "$f" && ok "$tr P2 空串 0 字节" || bad "$tr P2 实得 [$(grep -m1 '^P2|' "$f")]"
    grep -q '^P3|OK|410042$' "$f" && ok "$tr P3 剥空白" || bad "$tr P3 实得 [$(grep -m1 '^P3|' "$f")]"
    grep -q '^P4|OK|hello$' "$f" && ok "$tr P4 大写 hex" || bad "$tr P4 实得 [$(grep -m1 '^P4|' "$f")]"
done

echo "── 静态守卫 ──"
grep -q 'hex_to_bytes: 奇数长度的 hex 串' "$ROOT/runtime/runtime.c" \
    && ok "S1 runtime.c 奇数长度响亮在位" || bad "S1 runtime.c 缺奇数长度响亮"
grep -q 'hex_to_bytes: 非法 hex 字符' "$ROOT/runtime/runtime.c" \
    && ok "S2 runtime.c 非法字符响亮在位" || bad "S2 runtime.c 缺非法字符响亮"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M522-HEX-LOUD-OK"; exit 0; }
echo "M522-HEX-LOUD-RED"; exit 1
