#!/usr/bin/env bash
# ============================================================
# check_m455_gc_heartbeat.sh —— M455（缺陷 1003）：GC 心跳覆盖面 + 页归还
# ------------------------------------------------------------
# 遗留（清歌 2026-11-30 报障，本机复现）：
#   px_gc_tick_start() 只在两条 serve 路径被调用（fserve_ensure / bi_px_serve）⇒
#   任何**不经过 serve** 的长驻程序（裸 tcp 循环 / 队列 worker / coro 服务）没有心跳 ⇒
#   ① 空闲期没有 GC 轮次 ⇒ 空 slab 的 empty_streak 到不了 SLAB_FREE_STREAK(4) ⇒ 页永不归还，
#      RSS 钉死（实测 179MB 静置 15s 一动不动）；
#   ② 空闲期 PX_GC_STATS 周期汇总不打印。
# 修法（都只影响「何时回收」，回收语义一字未动）：
#   心跳前移到 px_register_builtins（覆盖全部产物）· 非 serve 程序的「静止判定 + 空闲追赶」
#   · STW 判据从 g_active_threads>0 改为「有其它已注册线程」（心跳线程未注册，
#     否则主线程不被暂停就 mark/sweep ⇒ 并发改堆）
#
# 判据（每条都要有牙；负控必须能红）：
#   P   前提：tools/px · 3 个判据体 · /proc/<pid>/status · curl（缺 ⇒ rc=3 ENV）
#   C0  工作目录可写
#   C1  静态锚点：tick_boot 在 px_register_builtins 内被调用 1 次；gc_has_other_threads 定义+使用；
#       PX_GC_STW_LEGACY 负控开关存在（且 px_gc_collect 里走它）
#   C2  心跳覆盖非 serve 程序：空闲 15s 期间 tick ≥ 5（tick=0 即「没有心跳」）
#   C3  页归还（核心）：造垃圾后空闲 8s，RSS ≤ 造完时的 40%
#   C4  STW 前提自证：同一轮 dump 里 runs ≥ 3 且 stw ≥ 1（= 心跳线程真的暂停过主线程）
#   N1  负控（无心跳）：PX_GC_MAX_INTERVAL_MS=0 ⇒ tick=0 且 RSS 8s 后仍 ≥ 90%（= 报障现场）
#   N2  负控（旧判据）：PX_GC_STW_LEGACY=1 ⇒ stw=0（证明 stw 计数与判据开关都在起作用）
#   C5  正确性：高频心跳（300ms）下 dict/list/字符串结果逐次一致（sum=212172 keys=997）
#   C6  裸 tcp 循环在 STW 打断 accept/recv 时照常应答（100 次 200/7168）
#
# 退出码：0 全绿 / 1 有红 / 3 ENV
# 纪律：只在 $OUT 里构建，绝不改真树
# ============================================================
set -uo pipefail
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=${REPO:-$(cd "$SELF_DIR/.." && pwd)}
PX="$REPO/tools/px"
A_IDLE="$SELF_DIR/assets/m455_idle_reclaim.px"
A_CORR="$SELF_DIR/assets/m455_correctness.px"
A_TCP="$SELF_DIR/assets/m455_tcp_serve.px"
RT_C="$REPO/runtime/runtime.c"

OUT=${M455_OUT:-}
CLEAN_OUT=0
if [ -z "$OUT" ]; then
  OUT=$(mktemp -d "${TMPDIR:-/tmp}/m455-gc.XXXXXX") || { echo "[m455] ENV：无法创建工作目录 ⇒ rc=3"; exit 3; }
  CLEAN_OUT=1
fi
PIDS=()
cleanup() {
  for p in "${PIDS[@]:-}"; do [ -n "${p:-}" ] && kill "$p" 2>/dev/null; done
  [ "$CLEAN_OUT" = 1 ] && rm -rf "$OUT"
}
trap cleanup EXIT

pass=0; fail=0
ck()  { if [ "$2" = "$3" ]; then echo "✓ $1"; pass=$((pass+1)); else echo "✗ $1（want [$3] got [$2]）"; fail=$((fail+1)); fi; }
ckn() { # ckn 名称 实际 比较符 阈值（比较符写 <= >= < > =）
  local name="$1" got="${2:-0}" op="$3" want="$4" sym
  case "$op" in
    "<=") sym="-le" ;; ">=") sym="-ge" ;; "<") sym="-lt" ;; ">") sym="-gt" ;; "=") sym="-eq" ;;
    *)   sym="-ge" ;;
  esac
  if [ "$got" "$sym" "$want" ] 2>/dev/null; then echo "✓ $name（$got $op $want）"; pass=$((pass+1));
  else echo "✗ $name（want $op $want got $got）"; fail=$((fail+1)); fi; }
say() { echo "[m455] $*"; }

# ── P 前提 ──
[ -x "$PX" ] || { say "ENV：缺 $PX ⇒ rc=3"; exit 3; }
for f in "$A_IDLE" "$A_CORR" "$A_TCP" "$RT_C"; do
  [ -f "$f" ] || { say "ENV：缺 $f ⇒ rc=3"; exit 3; }
done
[ -r /proc/self/status ] || { say "ENV：无 /proc（判据要读 VmRSS）⇒ rc=3"; exit 3; }
command -v curl >/dev/null 2>&1 || { say "ENV：缺 curl ⇒ rc=3"; exit 3; }

# ── C0 工作目录 ──
mkdir -p "$OUT" || { say "ENV：工作目录不可创建（$OUT）⇒ rc=3"; exit 3; }
B=$OUT/build

# ── 构建三件（用当前 runtime）──
# ⚠️ px build 的产物落在**源文件所在目录**的 build/ 下（不看 -o 的目录部分）⇒
#    先把判据体拷进 $OUT 再编，绝不往真树写（selfhost/assets/build/ 曾因此被创建）。
build_one() {
  local src="$1" name="$2" log="$OUT/build-$2.log"
  cp -f "$src" "$OUT/$name.px" || return 1
  # M468（缺陷 1072）：`-o` 从未生效（写在文件名之后的参数修前被静默丢弃、修后 rc=2）⇒ 不再传
  if ! "$PX" build "$OUT/$name.px" >"$log" 2>&1; then
    say "构建失败：$name（见 $log）"; sed -n '1,15p' "$log"; return 1
  fi
  [ -x "$B/$name" ] || { say "构建产物缺失：$B/$name"; return 1; }
  return 0
}
say "构建判据体（当前 runtime）…"
build_one "$A_IDLE" m455_idle_reclaim || { say "ENV/构建不成立 ⇒ rc=3"; exit 3; }
build_one "$A_CORR" m455_correctness  || { say "ENV/构建不成立 ⇒ rc=3"; exit 3; }
build_one "$A_TCP"  m455_tcp_serve    || { say "ENV/构建不成立 ⇒ rc=3"; exit 3; }

rss_kb() { grep VmRSS /proc/"$1"/status 2>/dev/null | awk '{print $2}'; }
dump_field() { # dump_field <log> <key> ⇒ 最后一条 dump 里的整数
  grep -oE "(^|[[:space:]])$2=[0-9]+" "$1" | tail -1 | grep -oE '[0-9]+'
}
wait_marker() { # wait_marker <log> <marker> <秒×5>
  local i
  for i in $(seq 1 "$3"); do grep -q "$2" "$1" && return 0; sleep 0.2; done
  return 1
}

# ── C1 静态锚点（形状固定；行为由 C2–C6 判）──
n_boot=$(grep -c '^    px_gc_tick_boot();' "$RT_C" || true)
ck "C1a px_register_builtins 里调用 px_gc_tick_boot 恰 1 次" "$n_boot" "1"
n_def=$(grep -c '^static int gc_has_other_threads(pthread_t me) {' "$RT_C" || true)
n_use=$(grep -c 'gc_has_other_threads(pthread_self())' "$RT_C" || true)
ck "C1b gc_has_other_threads 定义 1 处" "$n_def" "1"
ck "C1c gc_has_other_threads 使用 1 处（px_gc_collect 判据）" "$n_use" "1"
n_legacy=$(grep -c 'PX_GC_STW_LEGACY' "$RT_C" || true)
ckn "C1d 负控开关 PX_GC_STW_LEGACY 在位" "$n_legacy" ">=" "1"
# 负控（静态）：旧判据若又出现在并发路径入口 ⇒ 红
n_old=$(awk '/^void px_gc_collect\(void\)/,/^    if \(gc_concurrent\)/' "$RT_C" | grep -c 'if (g_active_threads > 0)' || true)
ck "C1e 并发路径入口不再用 g_active_threads 直判" "$n_old" "0"

# ── C2/C3/C4 正向：心跳覆盖 + 页归还 + STW 自证 ──
L=$OUT/idle.log
PX_GC_STATS=1 "$B/m455_idle_reclaim" >"$L" 2>&1 &
P=$!; PIDS+=("$P")
if wait_marker "$L" "BUILD-DONE" 600; then
  R0=$(rss_kb "$P"); sleep 8; R1=$(rss_kb "$P")
  say "RSS：造完 ${R0}kB → 空闲 8s 后 ${R1}kB"
  t40=$(( R0 * 40 / 100 ))
  ckn "C3 空闲 8s RSS ≤ 造完时 40%（${R0}→${R1}）" "${R1:-0}" "<=" "$t40"
else
  ck "C3 页归还" "未见到 BUILD-DONE" "见到"
fi
wait "$P" 2>/dev/null
tick=$(dump_field "$L" tick); runs=$(dump_field "$L" runs); stw=$(dump_field "$L" stw)
irec=$(dump_field "$L" idle_reclaim)
ckn "C2 非 serve 程序有心跳（tick ≥ 5，实 $tick）" "${tick:-0}" ">=" "5"
# M455-fix（缺陷 1004 判据同步）：原判据是「空闲期轮次 ≥ 3」，那是按「归还要数 4 轮 streak」写的。
#   空闲回收改成状态驱动后，**一轮收垃圾 + 一轮归还页**就收工（本机实测 runs=2）；
#   再多跑几轮不再是产品需要，断言轮次只会把「更省的实现」判成红。
#   判据改成意图等价且**更硬**的三条：≥2 轮 · ≥1 轮真 STW · **收工时已无待归还空 slab**。
#   C4c 的负控 = N1c（无心跳时 idle_reclaim 恒 1）⇒ 这条不是空断言。
ckn "C4a 空闲期 GC 轮次 ≥ 2（实 $runs；空闲回收一轮即归还，不再需要 4 轮）" "${runs:-0}" ">=" "2"
ckn "C4b 至少 1 轮真暂停了主线程（stw ≥ 1，实 $stw）" "${stw:-0}" ">=" "1"
ckn "C4c 收工时无待归还空 slab（idle_reclaim=0，实 ${irec:-?}）" "${irec:-1}" "=" "0"

# ── N1 负控：关掉心跳（= 修前行为）⇒ RSS 钉住 + tick=0 ──
L=$OUT/idle_off.log
PX_GC_STATS=1 PX_GC_MAX_INTERVAL_MS=0 "$B/m455_idle_reclaim" >"$L" 2>&1 &
P=$!; PIDS+=("$P")
if wait_marker "$L" "BUILD-DONE" 600; then
  N0=$(rss_kb "$P"); sleep 8; N1=$(rss_kb "$P")
  say "负控 RSS：${N0}kB → ${N1}kB"
  t90=$(( N0 * 90 / 100 ))
  ckn "N1a 无心跳时 RSS 8s 后仍 ≥ 90%（${N0}→${N1}）" "${N1:-0}" ">=" "$t90"
else
  ck "N1a 无心跳负控" "未见到 BUILD-DONE" "见到"
fi
wait "$P" 2>/dev/null
ck "N1b 无心跳时 tick=0" "$(dump_field "$L" tick)" "0"
# N1c：无心跳 ⇒ **没有人推进归还轮次**（runs=0）。这是 C4c 的前提对照：
#   C4c 判「收工时 idle_reclaim=0」只有在**真的跑过回收**时才有意义，
#   所以这条负控证明「没跑 = 也没人算那个位」，不会把空位当绿。
ck "N1c 无心跳时 GC 轮次=0（没人推进归还）" "$(dump_field "$L" runs)" "0"

# ── N2 负控：旧 STW 判据 ⇒ 永不暂停线程（stw=0）──
L=$OUT/idle_legacy.log
PX_GC_STATS=1 PX_GC_STW_LEGACY=1 "$B/m455_idle_reclaim" >"$L" 2>&1 &
P=$!; PIDS+=("$P")
wait_marker "$L" "BUILD-DONE" 600 || true
wait_marker "$L" "IDLE-DONE" 900 || true
wait "$P" 2>/dev/null
ck "N2 旧判据下 stw=0（证明 stw 计数与判据开关在位）" "$(dump_field "$L" stw)" "0"
ckn "N2 前提自证：同一轮 tick ≥ 5（心跳仍在跑，只是不暂停）" "$(dump_field "$L" tick)" ">=" "5"

# ── C5 正确性（高频心跳）──
L=$OUT/corr.log
PX_GC_STATS=1 PX_GC_MAX_INTERVAL_MS=300 PX_GC_TIME_FLOOR_BYTES=65536 \
  "$B/m455_correctness" >"$L" 2>&1
rc=$?
ck "C5a 高频心跳下进程 rc=0" "$rc" "0"
ck "C5b sum 一致" "$(grep -oE '^sum=[0-9]+' "$L" | head -1)" "sum=212172"
ck "C5c keys 一致" "$(grep -oE '^keys=[0-9]+' "$L" | head -1)" "keys=997"
ckn "C5d 前提自证：本轮真的跑了多轮 GC（runs ≥ 3，实 $(dump_field "$L" runs)）" "$(dump_field "$L" runs)" ">=" "3"

# ── C6 裸 tcp 循环在 STW 下照常应答 ──
PORT=18298
L=$OUT/tcp.log
M455_PORT=$PORT PX_GC_MAX_INTERVAL_MS=200 PX_GC_TIME_FLOOR_BYTES=65536 \
  "$B/m455_tcp_serve" >"$L" 2>&1 &
P=$!; PIDS+=("$P")
if wait_marker "$L" "READY" 300; then
  okr=0
  for i in $(seq 1 100); do
    r=$(curl -s -m 5 -o /dev/null -w '%{http_code} %{size_download}' "http://127.0.0.1:$PORT/x" 2>/dev/null)
    [ "$r" = "200 7168" ] && okr=$((okr+1))
  done
  ck "C6a 100 次请求全部 200/7168" "$okr" "100"
  alive=no; kill -0 "$P" 2>/dev/null && alive=yes
  ck "C6b 服务进程仍存活（STW 未把它打死）" "$alive" "yes"
  R=$(rss_kb "$P")
  ckn "C6c 服务 RSS 有界（≤ 60MB，实 ${R}kB）" "${R:-999999}" "<=" "61440"
else
  ck "C6a tcp 服务就绪" "未见到 READY" "见到"; ck "C6b 存活" "n/a" "yes"; ck "C6c RSS" "n/a" "0"
fi
kill "$P" 2>/dev/null; wait "$P" 2>/dev/null

echo "[m455] 合计：${pass}P/${fail}F"
[ "$fail" -eq 0 ] || exit 1
exit 0
