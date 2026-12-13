#!/usr/bin/env bash
. "$(dirname "$0")/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
# ============================================================
# M511 门 · 解释轨字符串切片：源串 > 16 MiB 不再逐字符取索引（缺陷 1227）
# ------------------------------------------------------------
# 病根（晨曦报告 · 东月本机复核）：解释轨 i_slice 的 string 分支逐字符 `v[idxs[ii]]`，
#   而 px_index 对 > PX_STR_OFFS_MAX（16 MiB，M106-S3 内存护栏）的串**不建**偏移表
#   ⇒ 每次取索引回落线性走查 O(i) ⇒ 切 cut 个字符 ≈ O(cut×start)，从 0 起切 ≈ O(cut²)。
#   实测：2^24+1 字节串切 100K = 4.2 s、200K = 15.7 s；stdlib/io.px 的 write_all
#   首轮 data[0:n] 同路径 ⇒ 解释轨写 17 MB 挂死。
# 修：string 分支成功路径委托 C 轨 px_slice（native __str_slice）⇒ 三轨同源、一次成型；
#   配套 px_slice 无表回退只建到 maxi+2（不再每次建整串全表：O(len)+4×len 内存）。
#
# 判据（5 组，逐组可单独变红）：
#   [1] 静态形状：ival 委托 native 且保留逐字符回退 · runtime 有 bi_str_slice · 建表范围 maxi+2
#   [2] 语义等价：解释 · VM · C 三轨跑同一语料（ASCII/多字节/负界/步长/边界/17MB 切片）逐字节一致
#   [3] 性能（解释轨）：17 MB 串切 100K 字符 < 1 s
#   [4] 负控：PX_NO_STR_SLICE_NATIVE=1（同一二进制只切路径）⇒ 同一用例 ≥ 200 ms
#       下限来历：2026-12-13 CI（4 vCPU）实测 691 ms、本机 1.58 s，原下限 1 s 在 CI 上
#       属纯墙钟裕度（非结构红，见 ci_known_red.tsv 2026-12-13 条）。用户 2026-12-14 授权
#       东月自决 ⇒ 下限放到 200 ms（CI 实测仍 3.45× 余量）；[5] 相对 ≥5× **不动**，
#       真正的「扰动是否发生」由 [5] 判（若逃生口空转，负控会回落到与正面同量级 ⇒ 比值塌）。
#   [5] 前提自证：负控/正面 ≥ 5× ⇒ [4] 不是空转（正面 <1us 时按 1us 计，比值是下界）
# 用法：bash selfhost/check_m511_str_slice_big.sh
# 退出码：0 = 绿 · 1 = 红 · 2 = 环境不成立
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)
PXI=./bootstrap/pxi
PX=./tools/px
CASE=selfhost/probes/m511_str_slice.px
PERF=selfhost/probes/m511_str_slice_perf.px
export LC_ALL=C LANG=C
for f in "$PXI" "$PX" "$CASE" "$PERF"; do
  [ -e "$f" ] || { echo "❌ ENV rc=2 缺 $f"; exit 2; }
done
W=$(mktemp -d /tmp/m511s.XXXXXX) || { echo "❌ ENV rc=2 mktemp 失败"; exit 2; }
trap 'rm -rf "$W"' EXIT
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

echo "== M511 门 · 解释轨字符串切片 16 MiB 护栏（缺陷 1227） =="

echo "[1/5] 静态形状"
grep -q '__str_slice' selfhost/ival.px \
  && ok "ival.px string 分支委托 native __str_slice" || bad "ival.px 未见 __str_slice 委托"
grep -q '__str_slice_off' selfhost/ival.px \
  && ok "ival.px 保留逃生口分支（供 [4] 负控）" || bad "ival.px 缺 __str_slice_off 逃生口分支"
SLICE_FN=$(awk '/^LXValue px_slice\(LXValue obj/,/^}/' runtime/runtime.c)
BI_FN=$(sed -n '/LXValue bi_str_slice(LXValue\* args/,/^}/p' runtime/runtime.c)
grep -q 'LXValue bi_str_slice(LXValue\* args' runtime/runtime.c \
  && ok "runtime.c 有 bi_str_slice（委托 px_slice）" || bad "runtime.c 缺 bi_str_slice"
grep -q 'return px_slice(args\[0\], args\[1\], args\[2\], args\[3\]);' <<< "$BI_FN" \
  && ok "bi_str_slice 直接委托 px_slice（三轨同源）" || bad "bi_str_slice 未委托 px_slice"
grep -q 'int need = (int)maxi64 + 2;' <<< "$SLICE_FN" \
  && ok "px_slice 无表回退只建到 maxi+2（不再整串全表）" || bad "px_slice 建表范围未按 maxi+2 收窄"
grep -q 'PX_NO_STR_SLICE_NATIVE' runtime/runtime.c \
  && ok "逃生口 PX_NO_STR_SLICE_NATIVE 在位" || bad "缺逃生口 PX_NO_STR_SLICE_NATIVE"

echo "[2/5] 语义等价三轨（解释 · VM · C）"
timeout 180 "$PXI" "$CASE" > "$W/interp.out" 2> "$W/interp.err"
rc=$?
[ "$rc" = 0 ] && ok "解释轨 rc=0" || { bad "解释轨 rc=$rc"; tail -3 "$W/interp.err" | sed 's/^/     /'; }
# 耗时行不参与对拍（三轨速度本就不同）
strip_time() { grep -vE '^(BIG_SLICE_MS|BIG_US)=' "$1"; }
cp "$CASE" "$W/s.px"
rm -rf "$W/build"
if timeout 600 "$PX" build "$W/s.px" > "$W/vm.log" 2>&1 && [ -x "$W/build/s" ]; then
  timeout 180 "$W/build/s" > "$W/vm.out" 2>&1
  if diff <(strip_time "$W/interp.out") <(strip_time "$W/vm.out") >/dev/null; then
    ok "VM 轨与解释轨逐字节一致"
  else
    bad "VM 轨与解释轨不一致"; diff <(strip_time "$W/interp.out") <(strip_time "$W/vm.out") | head -6 | sed 's/^/     /'
  fi
else
  bad "VM 轨编译失败"; tail -3 "$W/vm.log" | sed 's/^/     /'
fi
rm -rf "$W/build"
if timeout 900 "$PX" build --c "$W/s.px" > "$W/c.log" 2>&1 && [ -x "$W/build/s" ]; then
  timeout 180 "$W/build/s" > "$W/c.out" 2>&1
  if diff <(strip_time "$W/interp.out") <(strip_time "$W/c.out") >/dev/null; then
    ok "C 轨与解释轨逐字节一致"
  else
    bad "C 轨与解释轨不一致"; diff <(strip_time "$W/interp.out") <(strip_time "$W/c.out") | head -6 | sed 's/^/     /'
  fi
else
  bad "C 轨编译失败"; tail -3 "$W/c.log" | sed 's/^/     /'
fi
grep -q '^FAIL ' "$W/interp.out" && bad "语料自报 FAIL" || ok "语料自报 0 FAIL"

echo "[3/5] 性能（解释轨 · 2^24+1 字节串切 50000 字符）"
cp "$PERF" "$W/p.px"
timeout 300 "$PXI" "$W/p.px" > "$W/perf_fast.out" 2> "$W/perf_fast.err"
fast_us=$(grep -oE '^BIG_US=[0-9]+' "$W/perf_fast.out" | head -1 | cut -d= -f2)
echo "     正面实测：${fast_us:-?}us（上限 100000）"
if [ -n "${fast_us:-}" ] && [ "$fast_us" -le 100000 ]; then
  ok "17 MB 串切 50K 字符 ≤ 100ms（${fast_us}us）"
else
  bad "17 MB 串切 50K = ${fast_us:-?}us（> 100000us 或无比数据）"
  tail -3 "$W/perf_fast.err" | sed 's/^/     /'
fi

echo "[4/5] 负控：PX_NO_STR_SLICE_NATIVE=1（同一二进制，回落逐字符路径）"
PX_NO_STR_SLICE_NATIVE=1 timeout 600 "$PXI" "$W/p.px" > "$W/perf_slow.out" 2> "$W/perf_slow.err"
slow_us=$(grep -oE '^BIG_US=[0-9]+' "$W/perf_slow.out" | head -1 | cut -d= -f2)
echo "     负控实测：${slow_us:-?}us（下限 200000）"
if [ -n "${slow_us:-}" ] && [ "$slow_us" -ge 200000 ]; then
  ok "负控下同一用例 ≥ 200ms（判据有牙：测的是摊还路径）"
else
  bad "负控下 = ${slow_us:-?}us（< 200000us ⇒ 判据在空转）"
fi
# 逃生口只影响快慢、不影响结果
if [ -n "${fast_us:-}" ] && [ -n "${slow_us:-}" ]; then
  grep -vE '^(BIG_US|BIG_SLICE_MS)=' "$W/perf_fast.out" > "$W/f.mask"
  grep -vE '^(BIG_US|BIG_SLICE_MS)=' "$W/perf_slow.out" > "$W/s.mask"
  diff "$W/f.mask" "$W/s.mask" >/dev/null \
    && ok "逃生口只影响快慢、不影响结果" || bad "逃生口改变了结果（语义被破坏）"
else
  bad "缺负控/正面耗时数据，无法做结果一致性对比"
fi

echo "[5/5] 前提自证：负控确实慢下来（≥5×）"
if [ -n "${fast_us:-}" ] && [ -n "${slow_us:-}" ]; then
  denom=$fast_us; [ "$denom" -gt 0 ] || denom=1
  ratio=$((slow_us / denom))
  echo "     负控/正面 = ${slow_us}us / ${fast_us}us ≈ ${ratio}×（分母取 max(t,1) ⇒ 下界）"
  [ "$ratio" -ge 5 ] && ok "负控与正面差 ≥${ratio}×（扰动真发生）" || bad "负控/正面仅 ${ratio}×（扰动不明显）"
else
  bad "缺耗时数据，无法自证（fast=${fast_us:-无} slow=${slow_us:-无}）"
fi

echo
echo "── 小计：通过 $pass · 失败 $fail ──"
[ "$fail" -gt 0 ] && { echo "❌ M511 字符串切片门失败"; exit 1; }
echo "✅ M511 字符串切片门通过"
exit 0
