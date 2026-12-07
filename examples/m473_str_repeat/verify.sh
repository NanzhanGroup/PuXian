#!/usr/bin/env bash
# ============================================================
# m473_str_repeat —— 缺陷 D1130：字符串重复乘数被截成 int32 + 总量无上限
# ------------------------------------------------------------
# 病根：runtime.c px_mul 调用 px_str_repeat(..., (int)b.as.i)：
#   "a" * 4294967296 ⇒ n 截断为 0 ⇒ 空串（静默错答案）
#   "a" * 10000000000 ⇒ 截断成 1410065408 ⇒ 试图分配 1.41GB ⇒ 致命
#   "a" * 1000000000  ⇒ 1GB 分配成功（无上限）
# 契约：同族 bytes_zeros 有 64MiB 上限（R1002）；ERROR_CODES R1006 含「长度上限（数值型）」
# 判据：
#   C0 正控：ab*3=6 / a*0=0 / a*-1=0
#   C1 缺陷面：2^32 乘数不得静默变空串（要么正确长度、要么 R 码、要么响亮失败）
#   C2 缺陷面：1e10 不得以「无 R 码致命内存不足」收场
#   C3 前提自证：同族 bytes_zeros 有上限
#   C4 量面自证：仓内确有 * <数字> 用法
# ============================================================
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
. "$ROOT/selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败" >&2; exit 2; }
PX="$ROOT/tools/px"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok(){ echo "PASS $*"; pass=$((pass+1)); }
no(){ echo "FAIL $*"; fail=$((fail+1)); }
run_lim(){ local lim="$1" f="$2"; ( ulimit -v "$lim"; exec timeout 20 "$PX" run "$f" ) 2>&1; }

printf 'print(len("ab" * 3), len("a" * 0), len("a" * -1))\n' > "$T/p0.px"
out=$(run_lim 800000 "$T/p0.px" | tail -1)
[ "$out" = "6 0 0" ] && ok "C0 正控 ab*3=6 / a*0=0 / a*-1=0" || no "C0 正控失败：$out"

printf 'print(len("a" * 4294967296))\n' > "$T/p1.px"
out=$(run_lim 800000 "$T/p1.px" | tail -2)
if echo "$out" | grep -qE "^0$"; then no "C1 \"a\" * 2^32 静默返回空串（乘数被截断）"
elif echo "$out" | grep -qE "R100[0-9]"; then ok "C1 巨大乘数有 R 码拒绝"
elif echo "$out" | grep -q "内存不足"; then ok "C1 至少是响亮失败（内存不足）而不是静默空串"
else no "C1 未知结局：$out"; fi

printf 'print(len("a" * 10000000000))\n' > "$T/p2.px"
out=$(run_lim 1048576 "$T/p2.px" | tail -2)
if echo "$out" | grep -qE "R100[0-9]"; then ok "C2 超长重复有 R 码诊断"
elif echo "$out" | grep -q "内存不足"; then no "C2 超长重复直接致命「内存不足」（截断后仍试图分配 1.41GB）"
else no "C2 未知结局：$out"; fi

printf 'print(len(bytes_zeros(100000000)))\n' > "$T/p3.px"
out=$(run_lim 800000 "$T/p3.px")
echo "$out" | grep -q "R1002" && ok "C3 同族锚点 bytes_zeros 有 64MiB 上限" || no "C3 锚点缺失：$out"

n=$(cd "$ROOT" && grep -rn '\* *[0-9]' --include=*.px examples selfhost tools 2>/dev/null | wc -l)
[ "$n" -gt 0 ] && ok "C4 量面：含 * <数字> 的行 $n 处（粗筛）" || no "C4 量面为 0（扫描失效）"

echo "---- m473_str_repeat: PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ]
