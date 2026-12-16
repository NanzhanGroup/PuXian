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
# 退出码：0 = 绿 · 1 = 代码回归（判据有牙）· 2 = 环境不成立（本机不可判，不记红也不冒充绿）
#   W14-CI（2026-12-16）：两条环境前提 ——
#     ① --win 缺 pxwin / x86_64-w64-mingw32-gcc ⇒ rc=2（同 run_w18 口径；此前误判红）
#     ② 本判据只对 VM 轨（解释轨，vm.c 每 1024 tick 调 px_gc_safepoint）成立；
#        C 轨（aarch64 宿主自动落 C 轨 / PX_BUILD_ENGINE=c）纯计算循环里没有安全点调用点
#        ⇒ 负控 PX_GC_NO_SP 拔不掉任何东西（实测 gc_skips=0 gc_runs=1）⇒ 判据对象不存在 ⇒ rc=2。
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
SRC="tests/win32/probe/w14_stop_latency.px"
OUT="tests/win32/.out"
mkdir -p "$OUT"

mode="linux"
[ "${1:-}" = "--win" ] && mode="win"

if [ "$mode" = "win" ]; then
  command -v pxwin >/dev/null 2>&1 || { echo "缺 pxwin（环境不成立）⇒ rc=2"; exit 2; }
  command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1 || { echo "缺 x86_64-w64-mingw32-gcc（环境不成立）⇒ rc=2"; exit 2; }
fi
# 构建轨自证（W14-CI）：engine 非 vm ⇒ C 轨纯计算循环无协作安全点，判据对象不存在
if [ "$mode" = "win" ]; then
  ENGINE=$(./tools/px build --print-plan --target x86_64-windows "$SRC" 2>/dev/null | sed -n 's/^plan: engine=//p' | head -1)
else
  ENGINE=$(./tools/px build --print-plan "$SRC" 2>/dev/null | sed -n 's/^plan: engine=//p' | head -1)
fi
if [ -n "$ENGINE" ] && [ "$ENGINE" != "vm" ]; then
  echo "⚠ W14 COOP：本机 px build 走 ${ENGINE} 轨（非 VM 轨）—— C 轨纯计算循环里没有协作安全点调用点，"
  echo "   负控 PX_GC_NO_SP 无可拔 ⇒ 判据对象不存在 ⇒ ENV（rc=2，不记红也不冒充绿）"
  exit 2
fi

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
get_ready() { echo "$1" | awk '/^worker_ready /{print $2}'; }
# W24 前提自证：PX_GC_M409STAT=1 在进程退出时打一行 `... gc_skips=<n> · gc_runs=<n>`（stderr）
#   正控的正确证据是 gc_runs≥1（真收了）；负控（拔掉安全点）的正确证据是 gc_skips≥1
#   （真因缺安全点而放弃）——两者都证明「本轮 GC 真的走到了这一步」。
get_runs()  { grep -o 'gc_runs=[0-9]*'  "$1" 2>/dev/null | tail -1 | cut -d= -f2; }
get_skips() { grep -o 'gc_skips=[0-9]*' "$1" 2>/dev/null | tail -1 | cut -d= -f2; }

echo "── ① 正控：PX_GC_COOP=1（协作式安全点）"
pos_out=$(PX_GC_COOP=1 PX_GC_M409STAT=1 $RUN 2>"$OUT/w14_lat.pos.err")
pos_ms=$(get_ms "$pos_out")
pos_ready=$(get_ready "$pos_out")
pos_runs=$(get_runs "$OUT/w14_lat.pos.err")
echo "$pos_out" | sed 's/^/     /'
echo "     自证: worker_ready=${pos_ready:-?} gc_runs=${pos_runs:-?}"
[ -n "$pos_ms" ] || { echo "✗ 没拿到 gc_ms"; exit 1; }
ok_pos=0; [ "$pos_ms" -lt 1500 ] && ok_pos=1
ok_pos_ready=0; [ "${pos_ready:-false}" = "true" ] && ok_pos_ready=1
ok_pos_runs=0; [ "${pos_runs:-0}" -ge 1 ] && ok_pos_runs=1

echo "── ② 负控：PX_GC_COOP=1 + PX_GC_NO_SP=1（拔掉安全点）"
# W24：gc_ms≈1 表示「gc 时没有线程在纯计算里」⇒ 本轮的判据对象不存在（假红），重试；
#   真回归是「有线程可停却仍然 <4000」，重试也不会变绿。
neg_ms=0; ok_neg=0; neg_ready=""; neg_runs=""; neg_skips=""
for try in 1 2 3; do
  neg_out=$(PX_GC_COOP=1 PX_GC_NO_SP=1 PX_GC_M409STAT=1 $RUN 2>"$OUT/w14_lat.neg.err")
  neg_ms=$(get_ms "$neg_out")
  neg_ready=$(get_ready "$neg_out")
  neg_runs=$(get_runs "$OUT/w14_lat.neg.err")
  neg_skips=$(get_skips "$OUT/w14_lat.neg.err")
  echo "$neg_out" | sed 's/^/     /'
  echo "     自证: worker_ready=${neg_ready:-?} gc_skips=${neg_skips:-?} gc_runs=${neg_runs:-?}（第 $try 次）"
  [ -n "$neg_ms" ] || { echo "✗ 没拿到 gc_ms"; exit 1; }
  [ "$neg_ms" -ge 4000 ] && { ok_neg=1; break; }
  [ "$neg_ms" -ge 1000 ] && break    # 有明显停顿但不够长 ⇒ 不再重试，按红处理
done
ok_neg_ready=0; [ "${neg_ready:-false}" = "true" ] && ok_neg_ready=1
ok_neg_runs=0; [ "${neg_skips:-0}" -ge 1 ] && ok_neg_runs=1   # 负控认 gc_skips≥1（真因缺安全点放弃）

echo "── ③ 前提自证：两侧 sum_ok"
ok_sum=1
echo "$pos_out" | grep -q "sum_ok true" || ok_sum=0
echo "$neg_out" | grep -q "sum_ok true" || ok_sum=0

echo "───────────────────────────────────────────────────────"
echo "gc_ms 正控=$pos_ms（<1500 期望）  负控=$neg_ms（>=4000 期望）  sum_ok=$ok_sum"
echo "自证  正控: ready=$ok_pos_ready gc_runs=$ok_pos_runs | 负控: ready=$ok_neg_ready gc_skips=$ok_neg_runs"
if [ "$ok_pos" = 1 ] && [ "$ok_neg" = 1 ] && [ "$ok_sum" = 1 ] \
   && [ "$ok_pos_ready" = 1 ] && [ "$ok_pos_runs" = 1 ] \
   && [ "$ok_neg_ready" = 1 ] && [ "$ok_neg_runs" = 1 ]; then
  echo "W14 COOP CHECK: PASS"
  exit 0
else
  echo "W14 COOP CHECK: FAIL（正控=$ok_pos/$ok_pos_ready/$ok_pos_runs 负控=$ok_neg/$ok_neg_ready/$ok_neg_runs 前提=$ok_sum）"
  exit 1
fi
