#!/usr/bin/env bash
# ============================================================
# tests/win32/w14_coop_check.sh —— W14 协作式安全点：正控 + 负控
# ------------------------------------------------------------
# 被测：是否真能把「纯计算中的其他线程」停下来（而不是 5s 超时跳过）。
# 判据（三条同时成立才算绿）：
#   ① 正控：PX_GC_COOP=1                      gc_ms  < 1500
#   ② 负控：PX_GC_COOP=1 + PX_GC_NO_SP=1       gc_ms  >= 4000   ← 关掉安全点必须退化成 5s 超时
#   ③ 前提自证：两侧 sum_ok 都是 true            （回收没有误伤活对象）
# 为什么负控是「关掉安全点」而不是「换个参数」：本判据测的就是安全点本身，
#   拔掉它必须变红，否则这个门永远绿（东月 playbook 第 6 条：判据要对着实际输出写）。
# 用法：tests/win32/w14_coop_check.sh            （Linux 侧）
#       tests/win32/w14_coop_check.sh --win      （Windows 产物 + wine）
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
SRC="tests/win32/probe/w14_stop_latency.px"
OUT="tests/win32/.out"
mkdir -p "$OUT"

mode="linux"
[ "${1:-}" = "--win" ] && mode="win"

if [ "$mode" = "win" ]; then
  ./tools/px build --target x86_64-windows "$SRC" >"$OUT/w14_lat.win.build.log" 2>&1 || { echo "✗ Windows 构建失败"; tail -5 "$OUT/w14_lat.win.build.log"; exit 1; }
  BIN="$(dirname "$SRC")/build/$(basename "$SRC" .px).exe"
  RUN="pxwin $BIN"
else
  ./tools/px build "$SRC" >"$OUT/w14_lat.linux.build.log" 2>&1 || { echo "✗ Linux 构建失败"; tail -5 "$OUT/w14_lat.linux.build.log"; exit 1; }
  BIN="$(dirname "$SRC")/build/$(basename "$SRC" .px)"
  RUN="$BIN"
fi

get_ms() { echo "$1" | awk '/^gc_ms /{print $2}'; }

echo "── ① 正控：PX_GC_COOP=1（协作式安全点）"
pos_out=$(PX_GC_COOP=1 $RUN 2>"$OUT/w14_lat.pos.err")
pos_ms=$(get_ms "$pos_out")
echo "$pos_out" | sed 's/^/     /'
[ -n "$pos_ms" ] || { echo "✗ 没拿到 gc_ms"; exit 1; }
ok_pos=0; [ "$pos_ms" -lt 1500 ] && ok_pos=1

echo "── ② 负控：PX_GC_COOP=1 + PX_GC_NO_SP=1（拔掉安全点）"
neg_out=$(PX_GC_COOP=1 PX_GC_NO_SP=1 $RUN 2>"$OUT/w14_lat.neg.err")
neg_ms=$(get_ms "$neg_out")
echo "$neg_out" | sed 's/^/     /'
[ -n "$neg_ms" ] || { echo "✗ 没拿到 gc_ms"; exit 1; }
ok_neg=0; [ "$neg_ms" -ge 4000 ] && ok_neg=1

echo "── ③ 前提自证：两侧 sum_ok"
ok_sum=1
echo "$pos_out" | grep -q "sum_ok true" || ok_sum=0
echo "$neg_out" | grep -q "sum_ok true" || ok_sum=0

echo "───────────────────────────────────────────────────────"
echo "gc_ms 正控=$pos_ms（<1500 期望）  负控=$neg_ms（>=4000 期望）  sum_ok=$ok_sum"
if [ "$ok_pos" = 1 ] && [ "$ok_neg" = 1 ] && [ "$ok_sum" = 1 ]; then
  echo "W14 COOP CHECK: PASS"
  exit 0
else
  echo "W14 COOP CHECK: FAIL（正控=$ok_pos 负控=$ok_neg 前提=$ok_sum）"
  exit 1
fi
