#!/usr/bin/env bash
# ============================================================
# m522_sv_range —— 缺陷 1113：std.semver 的范围算子被静默吞掉
# ------------------------------------------------------------
# 病史（修前 0.2.521）：sv_satisfies("1.2.3", ">=1.2.3") ⇒ false（<2.0.0 / <= / = /
#   连字符区间 / 空格 AND / || 同）。根因 stdlib/semver.px：sv_range_parse 返回 null 时
#   `return false` 把「范围语法不认识」与「版本不满足」压成同一个 false。
#   （同库 sv_cmp 对非法版本早已 panic = R2001 —— 自相矛盾；tools/pxpkg 拿到 null 报
#     「找不到满足 >=1.0.0 的版本」把人引向错误方向）
# 修法：sv_satisfies / sv_best 在 sv_range_parse 为 null 时 panic（R2001，点名范围语法非法）；
#   不新增语义（比较算子是功能增量，另案）。子集内（^ ~ 精确 x * 空串）不变。
# 判据：C1-C6c 八种子集外写法必须响亮（ERR 含 R 码）· C7-C12 子集内正控不许回退 ·
#       C13 sv_cmp 非法版本仍响亮 · C14 ^0.2.3 边界 · C15 sv_best 正控。
# 用法：bash examples/m522_sv_range/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m522_sv_range
TMP=$(mktemp -d /tmp/m522_sv.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

( cd "$TMP" && "$PX" run "$ROOT/$D/sv_range.px" ) > "$TMP/out.txt" 2>&1; RC1=$?
( cd "$TMP" && "$PX" run "$ROOT/$D/sv_range2.px" ) > "$TMP/out2.txt" 2>&1; RC2=$?
sed 's/^/   /' "$TMP/out.txt" | head -20
sed 's/^/   /' "$TMP/out2.txt" | head -10
[ "$RC1" = 0 ] && [ "$RC2" = 0 ] || { bad "探针 rc=$RC1/$RC2"; echo "════ PASS=$pass FAIL=$fail ════"; echo M522-SV-RANGE-RED; exit 1; }
nl=$(wc -l < "$TMP/out.txt")
[ "$nl" -ge 15 ] || { bad "前提不成立（输出 $nl 行 < 15）"; exit 3; }

line() { grep -m1 "^$1 = " "$TMP/out.txt"; }
loud() {
    local l; l=$(line "$1")
    if [[ "$l" == *" ERR R"* ]]; then ok "$2 响亮"; else bad "$2 未响亮：$l"; fi
}
quiet() {
    local l; l=$(line "$1")
    if [[ "$l" == *" OK $2" ]]; then ok "$3 = $2"; else bad "$3 期望 OK $2，实得：$l"; fi
}

loud c1_ge "C1 >= 算子"
loud c2_gt "C2 > 算子"
loud c3_lt "C3 < 算子"
loud c4_le "C4 <= 算子"
loud c5_eq "C5 = 算子"
loud c6_hyphen "C6 连字符区间"
loud c6b_and "C6b 空格 AND"
loud c6c_or "C6c || 或集"

quiet c7_exact true "C7 精确版本"
quiet c8_caret true "C8 ^ 算子"
quiet c9_tilde true "C9 ~ 算子"
quiet c10_x true "C10 x 通配"
quiet c11_star true "C11 * 全范围"
quiet c12_empty true "C12 空串全范围"

grep -q '^c13_cmp_bad = ERR R' "$TMP/out.txt" && ok "C13 sv_cmp 非法版本仍响亮" || bad "C13 sv_cmp 未响亮"
grep -q '^caret_029 = true$'  "$TMP/out2.txt" && ok "C14 ^0.2.3 命中 0.2.9" || bad "C14 未命中 0.2.9"
grep -q '^caret_030 = false$' "$TMP/out2.txt" && ok "C14b ^0.2.3 不命中 0.3.0" || bad "C14b 越界命中 0.3.0"
grep -q '^best = 1.2.0$'     "$TMP/out2.txt" && ok "C15 sv_best 正控 = 1.2.0" || bad "C15 sv_best 实得 [$(grep -m1 '^best' "$TMP/out2.txt")]"

echo "── 静态守卫 ──"
grep -q 'sv_satisfies: 范围语法非法' "$ROOT/stdlib/semver.px" \
    && ok "S1 semver.px sv_satisfies panic 在位" || bad "S1 缺 sv_satisfies panic"
grep -q 'sv_best: 范围语法非法' "$ROOT/stdlib/semver.px" \
    && ok "S2 semver.px sv_best panic 在位" || bad "S2 缺 sv_best panic"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M522-SV-RANGE-OK"; exit 0; }
echo "M522-SV-RANGE-RED"; exit 1
