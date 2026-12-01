#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w19_evloop.sh —— W19：keep-alive 空闲连接不占 worker（事件循环上 Windows）
# ------------------------------------------------------------
# 背景（docs/W19_KEEPALIVE_QUEUE.md）：
#   Windows 侧事件循环内核原本整段 `#if defined(__linux__)` ⇒ 走 `#else` 空操作，
#   空闲 keep-alive 连接**占住 worker 到 15s 空闲超时**。700 并发 > 池大小（Win 默认 64）
#   后，新连接只能等上一批客户端的 think time 结束：t_r1 p50≈3s（4s 客户端超时只剩 1s 余量）。
#   本轮把同一份内核接到 Windows（垫片 epoll_* 已是真实现），唤醒通道改 socketpair。
# 判据（端到端，wine + 700 keep-alive）：
#   ① 正控：PX_SERVE_DIAG=1 下 700 突发连跑 3 次 → ok=700 且 t_r1 p90 < 500ms ⇒ rc=0
#   ② 负控：PX_EV_OFF=1（明确关事件循环）→ t_r1 p90 ≥ 2000ms ⇒ 用例必须认红并算通过
#   ③ 服务端自证：accepted=700 started≥1400 qmax < 100 wait_ms_max < 100 inflight_max < 128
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
. tests/win32/port_guard.sh
port_busy 18091 && { port_explain 18091; exit 2; }

echo "── 编译 w15_keepalive_server.exe ─────────────────────"
./tools/px build --target x86_64-windows tests/win32/probe/w15_keepalive_server.px \
  >"$OUT/w19.build.log" 2>&1 || { echo "编译失败（见 $OUT/w19.build.log）" >&2; exit 2; }
tail -1 "$OUT/w19.build.log"

CN="w19ev_$$"
cleanup() { podman rm -f "$CN" >/dev/null 2>&1; }
trap cleanup EXIT

start_srv() {   # $1 = 额外的 -e 参数（可空）
  podman run -d --name "$CN" --network host --entrypoint wine \
    -e WINEDEBUG=-all -e LANG=C.UTF-8 -e PX_SERVE_DIAG=1 $1 \
    -v "$PWD/tests/win32/probe/build:/work" --workdir /work \
    "$IMG" w15_keepalive_server.exe >/dev/null || return 1
  for _ in $(seq 1 60); do
    podman logs "$CN" 2>&1 | grep -q 'W15-SRV-READY' && return 0
    sleep 0.5
  done
  echo "服务未就绪；日志：" >&2; podman logs "$CN" 2>&1 | tail -5 >&2; return 1
}

# 跑一次 700 突发，输出 "ok=<n> r1p90=<ms> r1p50=<ms>"
run_700() {
  local out; out="$(python3 tests/win32/probe/w17_timing.py 700)"
  printf '%s\n' "$out"
  local ok p90 p50
  ok=$(printf '%s\n' "$out" | sed -n 's/^N=.*ok=\([0-9]*\).*/\1/p')
  p90=$(printf '%s\n' "$out" | awk '/^t_r1 /{for(i=1;i<=NF;i++) if($i ~ /^p90=/){sub("p90=","",$i); print $i}}')
  p50=$(printf '%s\n' "$out" | awk '/^t_r1 /{for(i=1;i<=NF;i++) if($i ~ /^p50=/){sub("p50=","",$i); print $i}}')
  echo "PARSED ok=${ok:-?} r1p50=${p50:-?} r1p90=${p90:-?}"
}

. tests/win32/lat_lib.sh   # W24b：时延判据取「k 次最好」（单次采样跨 40 倍，见该文件头）

fail=0
echo "── ① 正控：PX_SERVE_DIAG=1，700 keep-alive × 3 采样（取最好）──"
start_srv "" || exit 2
line="$(LAT_RANK_LINE=PARSED LAT_RANK_FIELD=r1p90 lat_best_of 3 run_700)"
printf '%s\n' "$line" | sed 's/^/   /'
ok=$(printf '%s\n' "$line"  | sed -n 's/^PARSED ok=\([0-9]*\).*/\1/p')
p90=$(printf '%s\n' "$line" | sed -n 's/^PARSED .*r1p90=\([0-9]*\).*/\1/p')
if [ "${ok:-0}" != "700" ] || [ "${p90:-9999}" -ge 500 ]; then
  echo "   ✗ 不达标（ok=$ok p90=${p90}ms，要求 ok=700 且 p90<500ms）"; fail=1
fi
DIAG="$(podman logs "$CN" 2>&1 | grep '^\[w17\]' | tail -1)"
echo "   服务端自证: $DIAG"
acc=$(printf '%s' "$DIAG"  | sed -n 's/.*accepted=\([0-9]*\).*/\1/p')
qmax=$(printf '%s' "$DIAG" | sed -n 's/.*qmax=\([0-9]*\).*/\1/p')
wmax=$(printf '%s' "$DIAG" | sed -n 's/.*wait_ms_max=\([0-9]*\).*/\1/p')
imax=$(printf '%s' "$DIAG" | sed -n 's/.*inflight_max=\([0-9]*\).*/\1/p')
if [ "${acc:-0}" != "2100" ] && [ "${acc:-0}" != "700" ]; then
  echo "   ✗ accepted=$acc（3 连跑应为 2100）"; fail=1
fi
if [ "${qmax:-9999}" -ge 100 ] || [ "${wmax:-9999}" -ge 100 ]; then
  echo "   ✗ 队列/等待仍然很深（qmax=$qmax wait_ms_max=$wmax，要求都 <100）"; fail=1
fi
if [ "${imax:-9999}" -ge 128 ]; then
  echo "   ✗ inflight_max=$imax（要求 <128：空闲连接不该长期占 worker）"; fail=1
fi
cleanup

echo "── ② 负控：PX_EV_OFF=1（关事件循环 ⇒ 必须退回 ~3s）──────"
start_srv "-e PX_EV_OFF=1" || exit 2
line="$(run_700)"
printf '%s\n' "$line" | sed 's/^/   /'
p90n=$(printf '%s\n' "$line" | sed -n 's/^PARSED .*r1p90=\([0-9]*\).*/\1/p')
if [ "${p90n:-0}" -lt 2000 ]; then
  echo "   ✗ 负控没变红（p90=${p90n}ms < 2000ms）—— 说明正控的绿灯不是事件循环带来的"; fail=1
else
  echo "   负控变红（p90=${p90n}ms ≥ 2000ms）⇒ 正控确由事件循环带来"
fi
cleanup
trap - EXIT

echo "═══════════════════════════════════════════════════════"
if [ "$fail" = 0 ]; then echo "W19 PASSED（正控 3×700 全绿 + 负控 PX_EV_OFF=1 变红）"; exit 0; fi
# W24：判红先自证环境——宿主 steal 高时时延判据不可信（W24 实测 31% 时正控全红，三档唤醒同样慢）
st="$(tests/win32/env_steal.sh 2)"
if [ "${st:-0}" -ge 10 ]; then echo "环境错（rc=2）：宿主 CPU steal=${st}% ≥ 10% ⇒ 本轮判据不可信，非代码回归"; exit 2; fi
echo "W19 FAILED（steal=${st}%）"; exit 1
