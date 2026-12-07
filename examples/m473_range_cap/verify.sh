#!/usr/bin/env bash
# ============================================================
# m473_range_cap —— 缺陷 D1128：range 无元素上限（急切物化已登记，缺的是闸）
# ------------------------------------------------------------
# 契约（为什么是缺陷）：
#   · docs/MINI_SUBSET.md:168 已登记「range() 物化为 list」⇒ 物化本身不是缺陷
#   · docs/ERROR_CODES.md:104 R1006 词条含「长度上限（数值型）」⇒ 应有上限诊断
#   · 同族 bytes_zeros 有 64MiB 上限（R1002）⇒ 缺的是一致性
#   · 真实事故：2026-12-08 03:00 一个 len(range(0,1e11)) 把整机吃满（RSS 6.9GB/D 态 81min）
# 判据：
#   C0 前提自证：px 可执行
#   C1 同族锚点：bytes_zeros 超限有 R1002（证明「上限」在本仓是既有能力）
#   C2 缺陷面：超长 range 不得以「无 R 码的致命内存不足」收场
#   C3–C6 正控：上限内的 range 行为不变（长度/step/负 step/空区间）
#   C7 量面自证：仓内确有 range 调用面（为 0 则判据失去意义）
# ============================================================
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
. "$ROOT/selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败" >&2; exit 2; }
PX="$ROOT/tools/px"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok(){ echo "PASS $*"; pass=$((pass+1)); }
no(){ echo "FAIL $*"; fail=$((fail+1)); }
run_lim(){ local lim="$1" f="$2"; ( ulimit -v "$lim"; exec timeout 30 "$PX" run "$f" ) 2>&1; }

"$PX" --version >/dev/null 2>&1 && ok "C0 px 可执行" || no "C0 px 不可执行"

printf 'print(len(bytes_zeros(100000000)))\n' > "$T/bz.px"
out=$(run_lim 800000 "$T/bz.px")
echo "$out" | grep -q "R1002" && ok "C1 锚点：bytes_zeros 超限报 R1002" || no "C1 锚点缺失：$out"

printf 'print(len(range(0, 100000000000)))\n' > "$T/r1.px"
out=$(run_lim 1572864 "$T/r1.px")
if echo "$out" | grep -qE "R100[0-9]"; then ok "C2 超长 range 有 R 码诊断"
elif echo "$out" | grep -q "内存不足"; then no "C2 超长 range 直接致命「内存不足」（无 R 码、不可捕获）"
else no "C2 未知结局：$out"; fi

printf 'print(len(range(0, 100000)))\n' > "$T/r2.px"
out=$(run_lim 1572864 "$T/r2.px" | tail -1)
[ "$out" = "100000" ] && ok "C3 range(0,100000) 正常" || no "C3 range(0,100000) ⇒ $out"

printf 'print(str(range(0, 10, 3)))\n' > "$T/r3.px"
out=$(run_lim 1572864 "$T/r3.px" | tail -1)
echo "$out" | grep -q "0, 3, 6, 9" && ok "C4 range(0,10,3) = [0,3,6,9]" || no "C4 step 控制失败：$out"

printf 'print(str(range(9, 0, -3)))\n' > "$T/r4.px"
out=$(run_lim 1572864 "$T/r4.px" | tail -1)
echo "$out" | grep -q "9, 6, 3" && ok "C5 range(9,0,-3) = [9,6,3]" || no "C5 负 step 控制失败：$out"

printf 'print(len(range(0, 0)))\n' > "$T/r5.px"
out=$(run_lim 1572864 "$T/r5.px" | tail -1)
[ "$out" = "0" ] && ok "C6 range(0,0) = []" || no "C6 空区间 ⇒ $out"

# C7 量面：相对路径（避免门依赖本机绝对路径，M405）
n=$(cd "$ROOT" && grep -rn "range(" --include=*.px examples selfhost tools 2>/dev/null | wc -l)
[ "$n" -gt 0 ] && ok "C7 量面：仓内 range( 调用 $n 处" || no "C7 量面为 0（扫描失效）"

echo "---- m473_range_cap: PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ]
