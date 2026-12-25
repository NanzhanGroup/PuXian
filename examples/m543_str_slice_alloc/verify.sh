#!/usr/bin/env bash
# m543_str_slice_alloc（缺陷 1034 · M543）· px_slice 单 rune 结果池化 + 一次分配
#   用法：bash examples/m543_str_slice_alloc/verify.sh
#   病（缺陷 1034 · 语言层税）：`s[i:i+1]` 逐字符扫描是通用写法，而每次切片都产出一条新对象
#     （+ 临时缓冲）⇒ 1MB 串扫 10 万次 = 10 万条对象 / 19MB。M462 只把 stdlib 六个热点
#     出口改成 native；应用方手写的 `s[i:i+n]` 仍是分配炸弹。
#   修（runtime/runtime.c · px_slice 的 str 分支）：
#     ① 单 rune 结果 → 走既有池（px_char1 / px_rune_pool，与 px_index 同一批钉住对象）⇒ 零分配
#     ② 其余 → 结果直接写进 LXObject 内联 data（一次分配，修前 xmalloc 临时缓冲 + px_str_len 再拷）
#     逃生口 PX_NO_STR_SLICE_POOL=1（只关 ①）供负控。
#
#   判据（逐组可单独变红）：
#     [1] 静态形状：px_slice 里 pool_off 逃生口 · px_char1 / px_rune_pool 调用 · 一次分配
#         （不得再出现 px_str_len(out, oi) 旧写法）· PX_NO_STR_SLICE_POOL 在位
#     [2] 语义等价：解释 · VM · C 三轨跑 equiv.px 输出逐字节一致；且各自 cases=2641 fail=0
#         （fail=0 里含独立判据：s[i:i+1] == s[i] · len==1 · 逐位置拼回 == s）
#     [3] 分配锚点：alloc1（1MB 串逐位置切单字符 100000 次 + CJK 50000 次）总对象 ≤ 2000
#         （修前 100371 / 150393 量级）· VM 与 C 轨都测
#     [4] 负控：同一二进制 PX_NO_STR_SLICE_POOL=1 ⇒ 总对象 ≥ 100000（池化真在起作用）
#     [5] 前提自证：负控 / 正面 ≥ 10×（不是一次空转的正控）
#         另：alloc2（切 8 字符 × 10000 次）总对象 ≤ 12000 ⇒ 多字符切片仍「每片 1 个对象」（未退化）
#   退出码：0 = 绿 · 1 = 红 · 2 = 环境不成立
set -u
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
W="$(mktemp -d /tmp/m543slice.XXXXXX)" || { echo "❌ ENV rc=2 mktemp 失败"; exit 2; }
trap 'rm -rf "$W"; rm -rf "$DIR/build"' EXIT
PASS=0; FAIL=0
ok(){ echo "  ✅ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ❌ $1"; FAIL=$((FAIL+1)); }
tot_of(){ sed -n 's/^\[px-alloc-stats\] total=\([0-9][0-9]*\).*/\1/p' "$1" | head -1; }

[ -x "$ROOT/tools/px" ] && [ -x "$ROOT/bootstrap/pxi" ] || { echo "❌ ENV rc=2 缺 tools/px 或 bootstrap/pxi"; exit 2; }

echo "══ m543_str_slice_alloc · px_slice 单 rune 池化 + 一次分配（缺陷 1034） ══"

echo "[1/5] 静态形状"
SLICE_FN=$(awk '/^LXValue px_slice\(LXValue obj/,/^}/' "$ROOT/runtime/runtime.c")
grep -q 'px_slice_pool_off' <<< "$SLICE_FN" \
  && ok "px_slice 走 px_slice_pool_off 逃生口" || bad "px_slice 未见 px_slice_pool_off"
grep -q 'px_char1((unsigned char)data\[b0\])' <<< "$SLICE_FN" \
  && ok "单 rune（1 字节）走 px_char1 池" || bad "单 rune 1 字节分支没走 px_char1"
grep -q 'px_rune_pool(data + b0, cl)' <<< "$SLICE_FN" \
  && ok "单 rune（2..4 字节）走 px_rune_pool 池" || bad "单 rune 多字节分支没走 px_rune_pool"
grep -q 'LXObject\* so = xmalloc(sizeof(LXObject) + (size_t)total + 1)' <<< "$SLICE_FN" \
  && ok "结果直接写进 LXObject 内联 data（一次分配）" || bad "未见一次分配写法"
if grep -q 'px_str_len(out, oi)' <<< "$SLICE_FN"; then
  bad "px_slice 里仍有 px_str_len(out, oi) 旧写法（二次分配）"
else
  ok "旧写法 px_str_len(out, oi) 已清零"
fi
grep -q 'PX_NO_STR_SLICE_POOL' "$ROOT/runtime/runtime.c" \
  && ok "逃生口 PX_NO_STR_SLICE_POOL 在位（供 [4] 负控）" || bad "缺逃生口 PX_NO_STR_SLICE_POOL"

echo "[2/5] 语义等价（解释 · VM · C 三轨 + 独立判据 fail=0）"
timeout 300 "$ROOT/bootstrap/pxi" "$DIR/equiv.px" > "$W/pxi.out" 2> "$W/pxi.err"
if [ $? = 0 ] && [ "$(tail -1 "$W/pxi.out" 2>/dev/null)" = "cases=2641 fail=0" ]; then
  ok "解释轨 $(tail -1 "$W/pxi.out")"
else
  bad "解释轨（$(tail -1 "$W/pxi.out" 2>/dev/null) / $(tail -1 "$W/pxi.err" 2>/dev/null)）"
fi

rm -rf "$DIR/build"
if ( cd "$W" && timeout 600 "$ROOT/tools/px" build "$DIR/equiv.px" > "$W/vm_build.log" 2>&1 ) && [ -x "$DIR/build/equiv" ]; then
  timeout 300 "$DIR/build/equiv" > "$W/vm.out" 2>&1
  if cmp -s "$W/pxi.out" "$W/vm.out"; then ok "VM 轨与解释轨逐字节一致"; else bad "VM 轨与解释轨不一致"; fi
else
  bad "VM 轨构建（$(tail -2 "$W/vm_build.log" 2>/dev/null)）"
fi

rm -rf "$DIR/build"
if ( cd "$W" && PX_BUILD_ENGINE=c timeout 600 "$ROOT/tools/px" build "$DIR/equiv.px" > "$W/c_build.log" 2>&1 ) && [ -x "$DIR/build/equiv" ]; then
  timeout 300 "$DIR/build/equiv" > "$W/c.out" 2>&1
  if cmp -s "$W/pxi.out" "$W/c.out"; then ok "C 轨与解释轨逐字节一致"; else bad "C 轨与解释轨不一致"; fi
  # 旧路径同结果（只关池化）：等价性不由池化承担
  PX_NO_STR_SLICE_POOL=1 timeout 300 "$DIR/build/equiv" > "$W/c_nopool.out" 2>&1
  if cmp -s "$W/pxi.out" "$W/c_nopool.out"; then ok "PX_NO_STR_SLICE_POOL=1（旧路径）结果一致"; else bad "逃生口改变了结果"; fi
else
  bad "C 轨构建（$(tail -2 "$W/c_build.log" 2>/dev/null)）"
fi

echo "[3/5] 分配锚点（alloc1：1MB 串单字符切片 100000 次 + CJK 50000 次）"
rm -rf "$DIR/build"
if ( cd "$W" && timeout 600 "$ROOT/tools/px" build "$DIR/alloc1.px" > "$W/a1_build.log" 2>&1 ) && [ -x "$DIR/build/alloc1" ]; then
  PX_GC_ALLOC_STATS=1 timeout 300 "$DIR/build/alloc1" > "$W/a1.out" 2>&1
  T1=$(tot_of "$W/a1.out")
  cp "$DIR/build/alloc1" "$W/alloc1_vm"
  grep -q '^ascii=100000$' "$W/a1.out" && grep -q '^cjk=50000' "$W/a1.out" \
    && ok "VM 轨结果正确（ascii=100000 · cjk=50000）" || bad "VM 轨结果不对（$(head -2 "$W/a1.out" | tr '\n' ' ')）"
  if [ -n "${T1:-}" ] && [ "$T1" -le 2000 ]; then
    ok "VM 轨总对象 ${T1} ≤ 2000（修前 100371 量级 · 零分配池）"
  else
    bad "VM 轨总对象 ${T1:-未取到} > 2000（池化没生效？）"
  fi
else
  bad "alloc1 VM 轨构建（$(tail -2 "$W/a1_build.log" 2>/dev/null)）"
  T1=""
fi

rm -rf "$DIR/build"
if ( cd "$W" && PX_BUILD_ENGINE=c timeout 600 "$ROOT/tools/px" build "$DIR/alloc1.px" > "$W/a1c_build.log" 2>&1 ) && [ -x "$DIR/build/alloc1" ]; then
  PX_GC_ALLOC_STATS=1 timeout 300 "$DIR/build/alloc1" > "$W/a1c.out" 2>&1
  T1C=$(tot_of "$W/a1c.out")
  cp "$DIR/build/alloc1" "$W/alloc1_c"
  if [ -n "${T1C:-}" ] && [ "$T1C" -le 2000 ]; then
    ok "C 轨总对象 ${T1C} ≤ 2000（VM 轨一致）"
  else
    bad "C 轨总对象 ${T1C:-未取到} > 2000"
  fi
else
  bad "alloc1 C 轨构建（$(tail -2 "$W/a1c_build.log" 2>/dev/null)）"
  T1C=""
fi

# alloc2：多字符切片仍「每片 1 个对象」（未退化）
rm -rf "$DIR/build"
if ( cd "$W" && timeout 600 "$ROOT/tools/px" build "$DIR/alloc2.px" > "$W/a2_build.log" 2>&1 ) && [ -x "$DIR/build/alloc2" ]; then
  PX_GC_ALLOC_STATS=1 timeout 300 "$DIR/build/alloc2" > "$W/a2.out" 2>&1
  T2=$(tot_of "$W/a2.out")
  if [ -n "${T2:-}" ] && [ "$T2" -le 12000 ] && [ "$T2" -ge 9000 ]; then
    ok "alloc2（切 8 字符 × 10000）总对象 ${T2} ∈ [9000,12000]（每片 1 条对象）"
  else
    bad "alloc2 总对象 ${T2:-未取到} 不在 [9000,12000]（多了=退化 / 少了=判据不对）"
  fi
else
  bad "alloc2 构建（$(tail -2 "$W/a2_build.log" 2>/dev/null)）"
fi

echo "[4/5] 负控：PX_NO_STR_SLICE_POOL=1（同一 VM 二进制，只关池化）"
if [ -x "$W/alloc1_vm" ]; then
  PX_NO_STR_SLICE_POOL=1 PX_GC_ALLOC_STATS=1 timeout 300 "$W/alloc1_vm" > "$W/a1_neg.out" 2>&1
  TN=$(tot_of "$W/a1_neg.out")
  if [ -n "${TN:-}" ] && [ "$TN" -ge 100000 ]; then
    ok "负控总对象 ${TN} ≥ 100000（池化确实在起作用）"
  else
    bad "负控总对象 ${TN:-未取到} < 100000（判据可能空转）"
  fi
  cmp -s <(grep -E '^(ascii|cjk)=' "$W/a1.out") <(grep -E '^(ascii|cjk)=' "$W/a1_neg.out") \
    && ok "逃生口只影响分配数、不影响结果" || bad "逃生口改变了结果"
else
  bad "缺 VM 轨 alloc1 产物，负控无法执行"
  TN=""
fi

echo "[5/5] 前提自证：负控 / 正面 ≥ 10×"
if [ -n "${TN:-}" ] && [ -n "${T1:-}" ] && [ "$T1" -gt 0 ]; then
  R=$((TN / T1))
  echo "     负控 ${TN} / 正面 ${T1} = ${R}×（下限 10×）"
  [ "$R" -ge 10 ] && ok "负控与正面差 ≥ 10×（扰动真发生）" || bad "比值 ${R}× < 10×"
else
  bad "缺数值，无法做前提自证"
fi

echo "── PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
echo "✅ m543_str_slice_alloc 门通过"
