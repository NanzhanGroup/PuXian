#!/usr/bin/env bash
# ============================================================
# m473_range_overflow —— 缺陷 D1129：range 的 i += step 有符号溢出 ⇒ 单元素区间死循环
# ------------------------------------------------------------
# 病根：runtime.c bi_range 的 `for (int64_t i = start; i < end; i += step)`
#   start=INT64_MAX-1, end=INT64_MAX, step=2 ⇒ 第二次 +=2 回绕为负 ⇒ 条件恒真。
#   实测（0.2.472）：800MB 限制下推到 ≥33M 元素后 OOM；编译轨同形。
# 判据：
#   C0 正控：range(0,10,3) 长度 4
#   C1 前提自证：同边界 step=1 必须正常结束（证明限流不影响本用例）
#   C2 缺陷面：step=2 必须终止（1 个元素 或 带 R 码报错）
#   C3 正控：负 step 正常
# ============================================================
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
. "$ROOT/selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败" >&2; exit 2; }
PX="$ROOT/tools/px"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok(){ echo "PASS $*"; pass=$((pass+1)); }
no(){ echo "FAIL $*"; fail=$((fail+1)); }
run_lim(){ local lim="$1" f="$2"; ( ulimit -v "$lim"; exec timeout 20 "$PX" run "$f" ) 2>&1; }

printf 'print(len(range(0, 10, 3)))\n' > "$T/p1.px"
out=$(run_lim 800000 "$T/p1.px" | tail -1)
[ "$out" = "4" ] && ok "C0 正控 range(0,10,3) 长度 4" || no "C0 正控失败：$out"

printf 'print(len(range(9223372036854775806, 9223372036854775807, 1)))\n' > "$T/p2.px"
out=$(run_lim 800000 "$T/p2.px" | tail -1)
[ "$out" = "1" ] && ok "C1 前提自证：step=1 同边界返回 1" || no "C1 前提自证失败：$out"

printf 'print(len(range(9223372036854775806, 9223372036854775807, 2)))\n' > "$T/p3.px"
out=$(run_lim 800000 "$T/p3.px" | tail -2)
if echo "$out" | grep -qE "^1$"; then ok "C2 溢出边界返回 1"
elif echo "$out" | grep -qE "R100[0-9]"; then ok "C2 溢出边界有 R 码报错"
elif echo "$out" | grep -q "内存不足"; then no "C2 单元素区间变成无限循环（反复扩容到内存不足）"
else no "C2 未知结局：$out"; fi

printf 'print(str(range(9, 0, -3)))\n' > "$T/p4.px"
out=$(run_lim 800000 "$T/p4.px" | tail -1)
echo "$out" | grep -q "9, 6, 3" && ok "C3 负 step 正常" || no "C3 负 step 失败：$out"

echo "---- m473_range_overflow: PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ]
