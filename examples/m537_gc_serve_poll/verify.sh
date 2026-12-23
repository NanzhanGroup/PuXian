#!/usr/bin/env bash
# ============================================================
# examples/m537_gc_serve_poll/verify.sh —— M537（缺陷 1017 收尾）
#   裸 tcp 长驻进程的 GC 回收粒度（px_gc_poll 的「静止/追赶/垃圾量上限」对 serve 程序生效）
# ------------------------------------------------------------
# 病灶（晨曦 2026-12-01 缺陷单 1017 · 本机 S1 复量，见 /data/autodrive/20261224-M537-GC/S1-S2.md）：
#   ws-backup 真实接收端（裸 tcp + 每连接 spawn）在 0.2.536 上 1000×1KB PUT ⇒ RSS +57.7MB（57.7KB/请求），
#   静置 5/10/20/30s 只降 0.6MB，45s 才回落。根因：px_gc_poll 的 idle 档被 `g_active_threads <= 0`
#   闸门关死（M455 当时写「serve/spawn 程序一字不动」）⇒ 有 spawn 线程的程序只剩 30s 时间触发。
#
# 修法（runtime/runtime.c 三处，只改「何时调 px_gc_collect」，回收语义一字未动）：
#   ① px_gc_poll：去掉 g_active_threads <= 0 闸门（serve 程序同样进静止/追赶档）
#   ② px_gc_poll：新判据「垃圾量上限」ab >= max(g_gc_time_floor, live/2) ⇒ 分配活跃期也收
#   ③ bi_tcp_accept：返回前 px_gc_poll()（请求间安全点；此前只有 gc-tick 心跳的 1s 粒度）
#
# 本门判据（每条都要有牙；负控必须能红）：
#   P  前提：srv.px / drive.px / runtime.c / tools/px / devbuild.sh / python3（缺 ⇒ rc=3）
#   C1 静态锚点：px_gc_poll 内无 g_active_threads 闸门 · 有 gcap 判据 · bi_tcp_accept 里有 px_gc_poll()
#   C2 构建：devbuild pxc（当前源码 runtime）+ srv/drive 两个判据体
#   C3 正向：N 次请求（裸 tcp + 每连接 spawn）⇒ RSS 增量 ≤ 8192KB（修前实测 ~26MB）
#   C4 功能：全部 200（drive 打印 ok=N）
#   C5 静置：请求结束 5s 后 RSS ≤ 起始 + 4096KB
#   N1 负控（打桩回修前：闸门 + 撤 gcap + 撤 accept poll）⇒ 同一装置 RSS 增量 ≥ 16384KB（C3 必红）
#   N2 负控前提自证：同一负控档 5s 静置后仍未回落（≥ 起始 + 8192KB，C5 必红）
#   R  还原：负控打完必须逐字节还原 runtime.c（trap 兜底）
#
# 用法：verify.sh [--neg-skip]
# 退出码：0 全绿 / 1 有红 / 3 ENV
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -u

HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/../.." && pwd)"
RT="$ROOT/runtime/runtime.c"
W="${M537_GATE_W:-$(mktemp -d /tmp/m537_gate.XXXXXX)}"
NEG_SKIP=0
for a in "$@"; do [ "$a" = "--neg-skip" ] && NEG_SKIP=1; done

PASS=0; FAIL=0
ok()   { PASS=$((PASS+1)); echo "  ✅ $1"; }
bad()  { FAIL=$((FAIL+1)); echo "  ❌ $1"; }
chk()  { if [ "$2" = "$3" ]; then ok "$1（$2）"; else bad "$1：期望 [$3] 实际 [$2]"; fi; }
chkle(){ if [ "${2:-999999999}" -le "$3" ] 2>/dev/null; then ok "$1（$2 ≤ $3）"; else bad "$1：期望 ≤ $3，实际 ${2:-空}"; fi; }
chkge(){ if [ "${2:-0}" -ge "$3" ] 2>/dev/null; then ok "$1（$2 ≥ $3）"; else bad "$1：期望 ≥ $3，实际 ${2:-空}"; fi; }

#   ⚠️ N=3000 是量过的：6000 时修前档会撞到对象数阈值（1M 对象）而被「阈值触发」收掉，
#      负控的「5s 内不回落」就复现不了（实测 5s 后 8.4MB）；3000 时修前档只涨不落。
N=${M537_N:-3000}
PORT=${M537_PORT:-18337}
SRV_PID=""
cleanup() {
  [ -n "$SRV_PID" ] && kill -9 "$SRV_PID" 2>/dev/null
  if [ -f "$RT.m537-negctl.bak" ]; then
    python3 "$HERE/negctl.py" --restore >/dev/null 2>&1
  fi
}
trap cleanup EXIT

# ── P 前提 ────────────────────────────────────────────────
for f in "$HERE/srv.px" "$HERE/drive.px" "$HERE/negctl.py" "$RT" "$ROOT/tools/px" "$ROOT/selfhost/devbuild.sh"; do
  [ -f "$f" ] || { echo "ENV：缺 $f ⇒ rc=3"; exit 3; }
done
command -v python3 >/dev/null 2>&1 || { echo "ENV：缺 python3 ⇒ rc=3"; exit 3; }
[ -r /proc/self/status ] || { echo "ENV：无 /proc ⇒ rc=3"; exit 3; }
mkdir -p "$W" || { echo "ENV：$W 不可创建 ⇒ rc=3"; exit 3; }

# ── C1 静态锚点 ────────────────────────────────────────────
echo "── [C1] 静态锚点（runtime/runtime.c）"
n_gate=$(grep -c 'if (g_active_threads <= 0) {' "$RT" || true)
chk "C1a px_gc_poll 的 g_active_threads 闸门已去（旧写法 0 处）" "$n_gate" "0"
n_cap=$(grep -c 'long long gcap = __atomic_load_n(&g_gc_live_bytes, __ATOMIC_RELAXED) / 2;' "$RT" || true)
chk "C1b 垃圾量上限判据在位（gcap 1 处）" "$n_cap" "1"
n_acc=$(awk '/^static LXValue bi_tcp_accept/,/^}/' "$RT" | grep -c 'px_gc_poll();' || true)
chk "C1c bi_tcp_accept 里有 px_gc_poll()（请求间安全点）" "$n_acc" "1"

# ── C2 构建 ────────────────────────────────────────────────
echo "── [C2] 构建（devbuild pxc + srv/drive）"
PXC=/tmp/pxcdev
if ! "$ROOT/selfhost/devbuild.sh" pxc > "$W/devb.log" 2>&1; then
  bad "C2a devbuild pxc 失败（尾 2 行：$(tail -2 "$W/devb.log" | tr '\n' ' ')）"
  echo "M537-VERIFY-FAIL"; exit 1
fi
[ -x "$PXC" ] || { bad "C2a /tmp/pxcdev 不在"; echo "M537-VERIFY-FAIL"; exit 1; }
ok "C2a devbuild pxc 就绪"
cp "$HERE/srv.px" "$HERE/drive.px" "$W/" || exit 3
BUILD_OK=1
for f in srv drive; do
  if ! PX_PXC_BIN="$PXC" "$ROOT/tools/px" build "$W/$f.px" > "$W/build_$f.log" 2>&1; then
    bad "C2b 构建 $f.px 失败（尾 2 行：$(tail -2 "$W/build_$f.log" | tr '\n' ' ')）"
    BUILD_OK=0
  fi
done
if [ "$BUILD_OK" = 1 ] && [ -x "$W/build/srv" ] && [ -x "$W/build/drive" ]; then
  ok "C2b srv / drive 构建通过"
else
  bad "C2b 判据体产物缺失"; echo "M537-VERIFY-FAIL"; exit 1
fi

rss_kb() { awk '/VmRSS/{print $2}' /proc/"$1"/status 2>/dev/null; }

# run_once <tag> [env…] ⇒ 打印 "ok start peak idle5"（不写判据，供 C3/C4/C5 与 N 用）
run_once() {
  local tag=$1; shift
  # ⚠️ 必须 `( … exec … ) &` 拿 $! —— 不能写 `( cd X && cmd & echo $! )`：
  #   那样 $! 是后台**子 shell**（bash，RSS 恒 ~2MB），量到的不是服务进程。
  # PX_GC_THRESHOLD 拉到 1 亿：把「对象数阈值」这条**别的**触发路径隔开 ——
  #   3000 请求本就会撞到缺省 1M 对象 ⇒ 修前档也会被阈值触发收掉 ⇒ 负控的「5s 不回落」复现不了。
  ( cd "$W" && exec env M537_PORT="$PORT" PX_GC_THRESHOLD=100000000 "$@" "$W/build/srv" > "$W/$tag.srv.out" 2>&1 ) &
  local pid=$!
  local i
  for i in $(seq 1 100); do grep -q READY "$W/$tag.srv.out" 2>/dev/null && break; sleep 0.1; done
  [ -d "/proc/$pid" ] || pid=$(pgrep -x srv | head -1)
  local r0; r0=$(rss_kb "$pid")
  env M537_PORT="$PORT" M537_N="$N" "$W/build/drive" > "$W/$tag.drv.out" 2>&1
  local r1; r1=$(rss_kb "$pid")
  sleep 5
  local r5; r5=$(rss_kb "$pid")
  kill -9 "$pid" 2>/dev/null; SRV_PID=""
  local okn; okn=$(grep -oE 'ok=[0-9]+' "$W/$tag.drv.out" | tail -1 | cut -d= -f2)
  echo "${okn:-0} ${r0:-0} ${r1:-0} ${r5:-0}"
}

# ── C3/C4/C5 正向（当前源码）────────────────────────────────
echo "── [C3/C4/C5] 正向：$N 次请求（裸 tcp + 每连接 spawn）"
read -r okn r0 r1 r5 <<< "$(run_once pos)"
d1=$(( r1 - r0 )); d5=$(( r5 - r0 ))
echo "     读数：ok=$okn 起=${r0}KB 峰值=${r1}KB 5s 后=${r5}KB（增量 ${d1}KB · 5s 后 ${d5}KB）"
chk "C4 功能：全部请求 200（ok=$okn / $N）" "$okn" "$N"
chkle "C3 正向 RSS 增量 ≤ 8192 KB（实 ${d1}KB）" "$d1" 8192
chkle "C5 静置 5s 后 RSS ≤ 起始 + 4096 KB（实 ${d5}KB）" "$d5" 4096

# ── N 负控：打桩回修前（闸门 + 撤 gcap + 撤 accept poll）────
if [ "$NEG_SKIP" = 1 ]; then
  echo "── [N] 负控跳过（--neg-skip）"
else
  echo "── [N] 负控：把三处改回修前 ⇒ C3/C5 必红"
  if ! python3 "$HERE/negctl.py" > "$W/neg_apply.log" 2>&1; then
    bad "N0 打桩失败：$(tail -1 "$W/neg_apply.log")"
  else
    if ! "$ROOT/selfhost/devbuild.sh" pxc > "$W/neg_devb.log" 2>&1; then
      bad "N0 负控 devbuild 失败（尾 2 行：$(tail -2 "$W/neg_devb.log" | tr '\n' ' ')）"
    else
      for f in srv drive; do
        PX_PXC_BIN="$PXC" "$ROOT/tools/px" build "$W/$f.px" > "$W/neg_build_$f.log" 2>&1 || bad "N0 负控构建 $f 失败"
      done
      read -r okn r0 r1 r5 <<< "$(run_once neg)"
      dn=$(( r1 - r0 )); dn5=$(( r5 - r0 ))
      echo "     读数：ok=$okn 起=${r0}KB 峰值=${r1}KB 5s 后=${r5}KB（增量 ${dn}KB · 5s 后 ${dn5}KB）"
      chkge "N1 负控 RSS 增量 ≥ 16384 KB（实 ${dn}KB ⇒ 修前形态复现，C3 有牙）" "$dn" 16384
      chkge "N2 负控 5s 后仍未回落（≥ 起始 + 8192 KB，实 ${dn5}KB ⇒ C5 有牙）" "$dn5" 8192
    fi
    python3 "$HERE/negctl.py" --restore > "$W/neg_restore.log" 2>&1 || bad "R 还原失败"
  fi
fi

echo "M537-GATE：${PASS}P/${FAIL}F"
[ "$FAIL" -eq 0 ] || { echo "M537-VERIFY-FAIL"; exit 1; }
echo "M537-VERIFY-OK"
exit 0
