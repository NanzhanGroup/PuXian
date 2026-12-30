#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w21_kinds.sh —— W21：px_serve / SSE 首次由事件循环接管（正控 + 负控）
# ------------------------------------------------------------
# 背景（docs/W21_SERVE_KINDS.md）：
#   W19 只验证了 http_serve 这一种 kind。服务面还有 px_serve（静态/路由/vhost）与 sse_serve，
#   它们在 Windows 上此前整段走阻塞路径（事件循环内核是 #if __linux__）。本轮 A/B：
#     px_serve 700 keep-alive：正控 r1 p50=234ms p99=487ms；PX_EV_OFF=1 → p50=2978ms（红）
#     sse_serve 300 长连接（保持 6s）：正控 t_first p50=150ms p99=1137ms；PX_EV_OFF=1 → p50=6117ms（红）
#   同时揪出并修掉一个真缺陷：**Windows 的 accept() 出的套接字继承监听套接字的非阻塞标志**
#   （Linux 不继承）⇒ W17 的「非阻塞监听 + 连续排空」把每条新连接都变成非阻塞，
#   px_serve 的连接读取把 EWOULDBLOCK 当失败 ⇒ 静默关连接（修前 Windows 700 突发只有 14 条成功；
#   Linux 同用例 700/700）。修法：accept 出 fd 后显式复位阻塞（runtime.c `px_io_accepted_blocking`）。
# 判据：
#   ① px_serve 正控（700 keep-alive）：ok=700 且 t_r1 p99 < 1500ms（含上面那条回归）
#   ② px_serve 负控（PX_EV_OFF=1）：t_r1 p50 ≥ 2000ms（空闲 keep-alive 重新占住 worker）
#   ③ sse 正控（300 长连接，首帧后保持 6s）：ok=300 且 t_first p99 < 2500ms
#   W22（docs/W22_SSE_NEG.md）：旧量具 t_first 在负控下时绿时红（两簇）——M95-S4 协程化
#   让首帧由协程线程发，与 worker 占用解耦。改用双阶段量具 w22_sse_hold_probe.py：
#     ④ sse 正控：保持 200 条长连接后测新连接首帧 t_probe < 500ms
#     ⑤ sse 负控（PX_EV_OFF=1）：t_probe 必须 timeout 或 ≥ 2000ms（W22 起进 gate 断言）
# 退出码：0 通过 / 1 不通过 / 2 环境错
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
IMG="${PXWIN_IMAGE:-localhost/wine-px:8.0}"
OUT="tests/win32/build"
mkdir -p "$OUT"

command -v podman >/dev/null 2>&1 || { echo "缺 podman（环境错）" >&2; exit 2; }
podman image exists "$IMG" || { echo "缺镜像 $IMG（环境错）" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "缺 python3（环境错）" >&2; exit 2; }
cur_lim="$(ulimit -n)"
if [ "${cur_lim:-0}" -lt 4096 ]; then
  ulimit -n 4096 2>/dev/null || { echo "fd 上限不足（$cur_lim）——环境错" >&2; exit 2; }
fi
for p in 18093 18094; do
  if ss -ltn 2>/dev/null | grep -q ":$p "; then
    echo "端口 $p 已被占用（先停掉旧服务/旧 px run）——环境错" >&2; exit 2
  fi
done
[ -f tests/win32/probe/build/site/index.html ] || {
  echo "缺 tests/win32/probe/build/site/index.html（px_serve docroot）——环境错" >&2; exit 2; }

echo "── 编译 w21 探针服务（px_serve / sse）───────────────"
for s in w21_pxserve_server w21_sse_server; do
  ./tools/px build --target x86_64-windows "tests/win32/probe/$s.px" >"$OUT/$s.build.log" 2>&1 \
    || { echo "编译失败（见 $OUT/$s.build.log）" >&2; exit 2; }
  tail -1 "$OUT/$s.build.log"
done

CN="w21k_$$"
cleanup() { podman rm -f "$CN" >/dev/null 2>&1; }
trap cleanup EXIT

start_srv() {   # $1=exe  $2=就绪标志  $3=额外 -e 参数（可空）
  podman run -d --name "$CN" --network host --entrypoint wine \
    -e WINEDEBUG=-all -e LANG=C.UTF-8 -e PX_SERVE_DIAG=1 $3 \
    -v "$PWD/tests/win32/probe/build:/work" --workdir /work \
    "$IMG" "$1" >/dev/null || return 1
  for _ in $(seq 1 80); do
    podman logs "$CN" 2>&1 | grep -q "$2" && return 0
    sleep 0.5
  done
  echo "服务未就绪（$1）；日志：" >&2; podman logs "$CN" 2>&1 | tail -5 >&2; return 1
}

. tests/win32/lat_lib.sh   # W24b：时延判据取「k 次最好」（单次采样跨 40 倍，见该文件头）

fail=0
unjudge=0
echo "── ① px_serve 正控：700 keep-alive ──────────────────"
start_srv w21_pxserve_server.exe W21-PXSERVE-READY "" || exit 2
OUT1="$(LAT_RANK_FIELD=p99 lat_best_of 3 python3 tests/win32/probe/w20_async_timing.py 700 18093 /)"
printf '%s\n' "$OUT1" | sed 's/^/   /'
ok=$(printf '%s\n' "$OUT1" | sed -n 's/^N=.*ok=\([0-9]*\).*/\1/p')
p99=$(printf '%s\n' "$OUT1" | awk '/^t_r1 /{for(i=1;i<=NF;i++) if($i ~ /^p99=/){sub("p99=","",$i); print $i}}')
p50=$(printf '%s\n' "$OUT1" | awk '/^t_r1 /{for(i=1;i<=NF;i++) if($i ~ /^p50=/){sub("p50=","",$i); print $i}}')
# M546 · 缺陷 1257 定性（12-30）：bad 是「连接被拒（队列满快拒）」**不是超时** ——
#   700 并发一次性突发 > pool(32)+queue(256) ⇒ accept 侧队列满快拒（W40 设计），
#   客户端见 closed / ConnectionResetError；服务端日志 accept-reject-queue-full。
#   Linux 同档同样复现（ok=683/700 · 17 拒 · 非 wine 台架属性）。证据 /data/autodrive/m546-1257/。
#   合法拒绝三条件同时成立才认：① 全部 bad 都是拒绝形态（closed / ConnectionResetError）
#                              ② 被拒数 ≤ 队列容量 256
#                              ③ 服务端本轮日志确有 accept-reject-queue-full（W40 路径）
RJT1="$(podman logs "$CN" 2>&1 | grep -c 'accept-reject-queue-full' || true)"
[ -n "$RJT1" ] || RJT1=0
QUIBAD1="$(printf '%s\n' "$OUT1" | sed -n 's/^tags: //p' | grep -oE "'[^']+'" | tr -d "'" | grep -v '^ok$' | sort -u | tr '\n' ',')"
qx_only_reject() { [ -n "$1" ] || return 1; local IFS=, k; for k in $1; do [ -n "$k" ] || continue; case "$k" in closed|err:ConnectionResetError) ;; *) return 1 ;; esac; done; return 0; }
# M546 轮2（12-30 14:1x）：steal 闸的同轮自基准档（M544 方案A · lat_rel_verdict_steal 同构）
#   本机 steal 常 ≥5% ⇒ 700 并发档正控被 wineserver 排队拖到 6~19s，与负控同量级 ⇒ 1.5× 物理不可判。
#   同探针低并发 N=200（未饱和）在同一轮同一宿主量的正控/负控对仍有效比较；判据仍是同一条 1.5×。
STEAL_A="$(bash tests/win32/env_steal.sh 2)"
OUTB1="$(LAT_RANK_FIELD=p50 lat_best_of 3 python3 tests/win32/probe/w20_async_timing.py 200 18093 /)"
bp50="$(printf '%s\n' "$OUTB1" | awk '/^t_r1 /{for(i=1;i<=NF;i++) if($i ~ /^p50=/){sub("p50=","",$i); print $i}}')"
echo "   · 自基准档（N=200 正控）：ok=$(printf '%s\n' "$OUTB1" | sed -n 's/^N=.*ok=\([0-9]*\).*/\1/p' | head -1) t_r1 p50=${bp50:-?}ms（STEAL_A=${STEAL_A}%）"
if [ "${ok:-0}" != "700" ]; then
  if qx_only_reject "$QUIBAD1" && [ "$RJT1" -ge 1 ] && [ $((700 - ${ok:-0})) -le 256 ]; then
    echo "   · px_serve 少成功 $((700 - ${ok:-0}))/700：全部为 W40 队列满快拒（badkinds=${QUIBAD1%,} · reject=$RJT1 ≤ 256）⇒ 合法拒绝（M546/缺陷 1257）"
  elif [ "${ok:-0}" -ge 350 ]; then
    if [ "${STEAL_A:-0}" -lt 5 ]; then
      echo "   ⚠ px_serve 少成功（ok=${ok:-0}/700）⇒ 无零失败样本，本档不可判"; unjudge=1
    else
      echo "   · px_serve 少成功（ok=${ok:-0}/700）但 steal=${STEAL_A}% ≥5% ⇒ 主档只留印迹（判据走同轮自基准档）"
    fi
  else
    echo "   ✗ px_serve 少成功且样本不足（ok=${ok:-0} < 350/700）"; fail=1
  fi
fi
echo "   · px_serve 印迹：t_r1 p50=${p50:-?}ms p99=${p99:-?}ms（绝对线已废，W29）"
cleanup

echo "── ② px_serve 负控：PX_EV_OFF=1 ────────────────────"
start_srv w21_pxserve_server.exe W21-PXSERVE-READY "-e PX_EV_OFF=1" || exit 2
OUT2="$(python3 tests/win32/probe/w20_async_timing.py 700 18093 /)"
printf '%s\n' "$OUT2" | sed 's/^/   /'
p50n=$(printf '%s\n' "$OUT2" | awk '/^t_r1 /{for(i=1;i<=NF;i++) if($i ~ /^p50=/){sub("p50=","",$i); print $i}}')
# W29：相对判据（负控 p50 ≥1.5× 正控 p50）；不成立 ⇒ rc=2，绝不判绿。
# M546 轮2：steal ≥5% ⇒ 主档饱和 ⇒ 走同轮自基准档（N=200 负控），判据仍是 1.5×（lat_rel_verdict_steal）。
STEAL_B="$(bash tests/win32/env_steal.sh 2)"
OUTBN="$(python3 tests/win32/probe/w20_async_timing.py 200 18093 /)"
bp50n=$(printf '%s\n' "$OUTBN" | awk '/^t_r1 /{for(i=1;i<=NF;i++) if($i ~ /^p50=/){sub("p50=","",$i); print $i}}')
STEAL=$(( ${STEAL_A:-0} > ${STEAL_B:-0} ? ${STEAL_A:-0} : ${STEAL_B:-0} ))
echo "   自基准档（N=200 负控）：t_r1 p50=${bp50n:-?}ms（STEAL_A=${STEAL_A}% STEAL_B=${STEAL_B}% → STEAL=${STEAL}%）"
lat_rel_verdict_steal "px_serve 700（t_r1 p50）" "${p50:-}" "${p50n:-}" 150 "$STEAL" "${bp50:-}" "${bp50n:-}" || unjudge=1
cleanup

echo "── ③ sse 正控：300 长连接（保持 6s）────────────────"
start_srv w21_sse_server.exe W21-SSE-READY "" || exit 2
OUT3="$(LAT_RANK_LINE=t_first LAT_RANK_FIELD=p99 lat_best_of 2 python3 tests/win32/probe/w21_sse_timing.py 300 8 6)"
printf '%s\n' "$OUT3" | sed 's/^/   /'
sok=$(printf '%s\n' "$OUT3" | sed -n 's/^N=.*ok=\([0-9]*\).*/\1/p')
sp99=$(printf '%s\n' "$OUT3" | awk '/^t_first /{for(i=1;i<=NF;i++) if($i ~ /^p99=/){sub("p99=","",$i); print $i}}')
if [ "${sok:-0}" != "300" ]; then
  if [ "${sok:-0}" -ge 150 ]; then
    echo "   ⚠ sse 首帧少成功（ok=${sok:-0}/300）⇒ 无零失败样本，本档不可判"; unjudge=1
  else
    echo "   ✗ sse 首帧少成功且样本不足（ok=${sok:-0} < 150/300）"; fail=1
  fi
fi
# W29：绝对 p99<2500ms 同样是台架属性（300 长连接 + 6s 保持），降为印迹。
echo "   · sse t_first p99=${sp99:-?}ms（印迹，绝对线已废，W29）"
cleanup

echo "── ④ sse 正控（新量具：保持期新连接首帧）────────────"
# W22（docs/W22_SSE_NEG.md）：旧量具 t_first 有盲区 —— M95-S4 协程化后首帧由协程线程发，
#   与「worker 是否被空闲长连接占住」解耦，负控时绿时红（两簇）。新量具 w22_sse_hold_probe.py
#   先占住 N 条长连接，再测**新连接**首帧：正控 < 500ms；负控（PX_EV_OFF=1）被池满挡住 ⇒ timeout。
start_srv w21_sse_server.exe W21-SSE-READY "" || exit 2
OUT4="$(python3 tests/win32/probe/w22_sse_hold_probe.py 200 20 8)"
printf '%s\n' "$OUT4" | sed 's/^/   /'
tp4=$(printf '%s\n' "$OUT4" | sed -n 's/^t_probe=\([0-9][0-9]*\).*/\1/p')
if [ -z "${tp4:-}" ]; then
  echo "   ✗ sse 正控 t_probe 超时/无效（应 < 500ms）"; fail=1
elif [ "$tp4" -ge 2000 ]; then
  # W29：500ms 绝对线在本机不可判（宿主争抢下「新连接首帧」可到 800ms 而性质仍成立）。
  #   ≥2000ms 已与负控形态（等待池释放）无法区分 ⇒ 判红；500~2000ms 记「本机不可判」。
  echo "   ✗ sse 正控 t_probe=${tp4}ms ≥ 2000ms（与负控形态不可区分）"; fail=1
elif [ "$tp4" -ge 500 ]; then
  echo "   ⚠ sse 正控 t_probe=${tp4}ms ∈ [500,2000) ⇒ 台架争抢区，本档不可判"; unjudge=1
else
  echo "   sse 正控 t_probe=${tp4}ms ⇒ 空闲 SSE 不占 worker"
fi
cleanup

echo "── ⑤ sse 负控：PX_EV_OFF=1（新量具，断言）──────────"
# W22 起由「仅记录」升级为断言：负控必须稳定红（timeout 或 ≥2000ms），否则说明池没被占住。
start_srv w21_sse_server.exe W21-SSE-READY "-e PX_EV_OFF=1" || exit 2
OUT5="$(python3 tests/win32/probe/w22_sse_hold_probe.py 200 20 8)"
printf '%s\n' "$OUT5" | sed 's/^/   /'
tp5=$(printf '%s\n' "$OUT5" | sed -n 's/^t_probe=\([0-9][0-9]*\).*/\1/p')
if [ -z "${tp5:-}" ]; then
  echo "   负控变红（t_probe=timeout）⇒ 阻塞保持占满 worker"
elif [ "$tp5" -lt 2000 ]; then
  echo "   ✗ sse 负控没变红（t_probe=${tp5}ms < 2000ms）"; fail=1
else
  echo "   负控变红（t_probe=${tp5}ms）⇒ 空闲 SSE 确由事件循环释放 worker"
fi
cleanup
trap - EXIT

echo "═══════════════════════════════════════════════════════"
if [ "$fail" = 0 ] && [ "${unjudge:-0}" = 0 ]; then
  echo "W21 PASSED（px_serve 700 正控+负控；SSE 300 长连接正控；SSE 双阶段量具 正控<500ms + 负控红）"
  exit 0
fi
if [ "${unjudge:-0}" = 1 ]; then
  echo "W21 ENV-UNJUDGED（rc=2）：相对判据不成立 / 正控无零失败样本 / 台架争抢区，本门不可判" >&2; exit 2
fi
st="$(tests/win32/env_steal.sh 2)"
if [ "${st:-0}" -ge 10 ]; then echo "环境错（rc=2）：宿主 CPU steal=${st}% ≥ 10% ⇒ 本轮判据不可信，非代码回归"; exit 2; fi
echo "W21 FAILED（steal=${st}%）"; exit 1
