#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w24_stall.sh —— W24：两个跨平台真缺陷的**判据门**
# ------------------------------------------------------------
# 缺陷 5.1：keep-alive 顺序请求偶发 1×PX_EV_TICK_MS(1000ms) 停顿
#   根因（docs/W24_KEEPALIVE_STALL.md §4）：px_ev_wake() 走裸 write()，Windows CRT _write 不认
#   套接字句柄 ⇒ 唤醒字节没进 socketpair ⇒ epoll_wait 的 fd 快照停在本轮进入等待前，新 ADD 的
#   fd 要等整轮 tick(1000ms) 才被纳入。修法：PX_IO_WRITE/PX_IO_READ。
# 缺陷 5.2：HTTP/1.1 流水线（一次 send 两个请求）第二个请求被静默丢弃
#   修法：余留字节 px_conn_pushback 交还连接 + inflight 判据计入 conn->pb。
#
# 判据（都是「测缺陷本身」，不是测吞吐）：
#   ① 前提自证：h.test → body=VHOST-HANDLER（请求确实打到 vhost handler 分支，不是默认站点）
#   ② 正控（默认 PX_EV_WAKE=1）：3×20 顺序请求 —— 窗口 [900,1150]ms 内样本 = 0 且 max < 800ms
#   ③ 负控（PX_EV_WAKE=0，等价修前 · 8×20 采样面）：同一量具必须抓到 ≥1 个 [900,1150]ms 样本（**Windows 专属**：
#      概率性捕获，3×20 时 ~1/6 轮 0 尖峰 ⇒ M525 r2 加大到 8×20；判据未改）
#      Linux 的 epoll ADD 由内核唤醒等待者，WAKE=0 不至于 1s 停顿，见 docs §12）
#      ⇒ 证明「②测的是这个缺陷」；抓不到说明量具/场景失效，判不通过（不判绿）
#   ④ 流水线：5 轮，每轮一次 send 两个请求，两次应答都 200+body 且 r2 < 500ms
# 环境门：宿主 CPU steal ≥ 25% ⇒ rc=2（环境错）；10~25% 照跑（本门判据是窄窗，不是吞吐）
# 退出码：0 通过 / 1 不通过 / 2 环境错
# ============================================================
set -u
set -o pipefail   # 关键：判据走管道时不能把 rc 丢成 sed 的 rc
cd "$(dirname "$0")/../.." || exit 1
IMG="${PXWIN_IMAGE:-localhost/wine-px:8.0}"
OUT=tests/win32/build
CN="w24st_$$"
PORT=18096
mkdir -p "$OUT"

command -v podman >/dev/null 2>&1 || { echo "缺 podman（环境错）" >&2; exit 2; }
podman image exists "$IMG" || { echo "缺镜像 $IMG（环境错）" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "缺 python3（环境错）" >&2; exit 2; }
STEAL="$(bash tests/win32/env_steal.sh 2 2>/dev/null || echo 0)"
echo "环境自证：宿主 CPU steal=${STEAL}%（本门判据是「停顿是否正好 1×tick」，对宿主争抢不敏感）"
# 与 W19/W20/W21 的吞吐判据不同：这里判的是**停留位置**——只有「等满一轮 epoll_wait tick」才会
# 落在 [900,1150]ms 这个窄窗口；宿主争抢造成的延迟是随机散布（几十~几千 ms），不会恰好整窗聚集。
# 故只把**极高**争抢（≥25%）当环境错，10~25% 照跑（W24 实测宿主长期 10~22%）。
if [ "${STEAL:-0}" -ge 25 ]; then
  echo "环境错（rc=2）：宿主争抢 ${STEAL}% ≥ 25%，本轮不判" >&2; exit 2
fi
if ss -ltn 2>/dev/null | grep -q ":$PORT "; then
  echo "端口 $PORT 已被占用 —— 环境错" >&2; exit 2
fi

echo "── 编译 w24 探针服务（vhost 分支）───────────────────"
./tools/px build --target x86_64-windows tests/win32/probe/w24_pxserve_stall.px \
  >"$OUT/w24_stall.build.log" 2>&1 \
  || { echo "编译失败（见 $OUT/w24_stall.build.log）" >&2; tail -5 "$OUT/w24_stall.build.log" >&2; exit 2; }
tail -1 "$OUT/w24_stall.build.log"

cleanup() { podman rm -f "$CN" >/dev/null 2>&1; }
trap cleanup EXIT

start_srv() {   # $1 = 额外 -e 参数（可空）
  podman rm -f "$CN" >/dev/null 2>&1
  # shellcheck disable=SC2086
  podman run -d --name "$CN" --network host --entrypoint wine \
    -e WINEDEBUG=-all -e LANG=C.UTF-8 -e PX_SERVE_DIAG=1 $1 \
    -v "$PWD/tests/win32/probe/build:/work" --workdir /work \
    "$IMG" w24_pxserve_stall.exe >/dev/null || return 1
  for _ in $(seq 1 80); do
    # 就绪三条件（W23 教训）：READY 行 + px_serve 真绑定（docroot 行）+ 容器 Running
    if podman logs "$CN" 2>&1 | grep -q "W24-STALL-READY" &&
       podman logs "$CN" 2>&1 | grep -q "普贤应用服务器 docroot="; then
      [ "$(podman inspect -f '{{.State.Running}}' "$CN" 2>/dev/null)" = "true" ] && return 0
    fi
    sleep 0.5
  done
  echo "服务未就绪；日志：" >&2; podman logs "$CN" 2>&1 | tail -5 >&2; return 1
}

SEQ="python3 tests/win32/probe/w23_seq_probe.py"
PIPE="python3 tests/win32/probe/w23_pipeline_probe.py"
fail=0

echo "── ① 前提自证 + ② 正控：顺序 3×20 请求无 tick 停顿 ──"
start_srv "" || exit 2
if $SEQ "$PORT" 20 --check --trials 3 --expect-body VHOST-HANDLER --window 900,1150 --max-ms 800 2>&1 | sed 's/^/   /'; then
  echo "   ✓ 正控：无 900~1100ms 尖峰"
else
  echo "   ✗ 正控：仍有 tick 停顿（见上）"; fail=1
fi

echo "── ④ 流水线：一次 send 两请求 ×5 轮 ────────────────"
if $PIPE "$PORT" --check --expect-body VHOST-HANDLER --repeat 5 2>&1 | sed 's/^/   /'; then
  echo "   ✓ 流水线：第二个请求均有应答"
else
  echo "   ✗ 流水线：丢请求（见上）"; fail=1
fi
cleanup

echo "── ③ 负控 PX_EV_WAKE=0（等价修前）：量具必须抓到停顿 ──"
start_srv "-e PX_EV_WAKE=0" || exit 2
# 采样面 3×20 → 8×20（M525 r2 · 2026-12-19）：负控是**概率性**捕获（要撞上「事件循环已阻塞在
# epoll_wait 里、worker 才交 idle_put」这一步）。实测 3×20=60 请求有 ~1/6 概率整轮 0 尖峰
# （20261219-170131 链红即此 ⇒ 连续两轮 LOAD-SENSITIVE 被 ESCALATED）；8×20=160 请求 6/6 轮
# 全部抓到（spikes 4~24）。只加大采样面，判据（窗口内必须 ≥1 尖峰）一字未改。
if $SEQ "$PORT" 20 --check --trials 8 --expect-spikes 1 --window 900,1150 2>&1 | sed 's/^/   /'; then
  echo "   ✓ 负控：修前行为下停顿被复现 ⇒ ② 测的是这个缺陷本身"
else
  echo "   ✗ 负控：复现不出停顿 ⇒ 量具没测到缺陷，② 的绿不作数"; fail=1
fi
cleanup
trap - EXIT

echo "═══════════════════════════════════════════════════════"
if [ "$fail" = 0 ]; then echo "W24-STALL PASSED"; exit 0; fi
echo "W24-STALL FAILED"; exit 1
