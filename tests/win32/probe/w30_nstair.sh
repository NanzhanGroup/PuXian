#!/usr/bin/env bash
# ============================================================
# tests/win32/probe/w30_nstair.sh —— 并发档「台架饱和点」取证
# ------------------------------------------------------------
# 为什么需要它：W20 的 2000 并发档在 wine 台架上出现两种「不可判」形态
#   ① 正控 ok<2000（listen backlog / accept 吞吐 ⇒ 连接被 RST，无零失败样本）
#   ② 负控（PX_EV_OFF=1）的 p50 **比正控还快**（5771ms vs 8364ms）
#      ⇒ 正控与负控同处饱和区：服务端队列一直是满的，事件循环释放 worker 的
#        效果被 accept 吞吐淹没 ⇒ 相对判据在物理上无法成立。
# 本脚本量「饱和从哪个并发开始」：同一 exe、同一探针，N 阶梯跑
#   正控（默认池 64）与负控（PX_EV_OFF=1），输出 ok / p50 / p99 / qmax / accept。
# 判据（本脚本只取证，不判红）：
#   台架可判区 = ok=N 且 负控 p50 ≥ 1.5× 正控 p50
#   饱和区     = ok<N 或 负控 p50 < 1.5× 正控 p50
# 用法：bash tests/win32/probe/w30_nstair.sh [N...]   默认 "200 400 800 1200 1600 2000"
# ============================================================
set -u
cd "$(dirname "$0")/../../.." || exit 1
IMG="${PXWIN_IMAGE:-localhost/wine-px:8.0}"
OUT="tests/win32/build"; mkdir -p "$OUT"
NS="${*:-200 400 800 1200 1600 2000}"
PORT=18091   # w15_keepalive_server.px 里 http_serve(18091)
ulimit -n 65535 2>/dev/null
CN="w30stair_$$"
cleanup() { podman rm -f "$CN" >/dev/null 2>&1; }
trap cleanup EXIT

command -v podman >/dev/null || { echo "缺 podman"; exit 2; }
podman image exists "$IMG" || { echo "缺镜像 $IMG"; exit 2; }
echo "── 编译 w15_keepalive_server.exe ──"
./tools/px build --target x86_64-windows tests/win32/probe/w15_keepalive_server.px \
  >"$OUT/w30.build.log" 2>&1 || { echo "编译失败（见 $OUT/w30.build.log）"; exit 2; }
tail -1 "$OUT/w30.build.log"

start_srv() {  # $1 = 额外 -e（可空）
  podman run -d --name "$CN" --network host --entrypoint wine \
    -e WINEDEBUG=-all -e LANG=C.UTF-8 -e PX_SERVE_DIAG=1 ${1:-} \
    -v "$PWD/tests/win32/probe/build:/work" --workdir /work \
    "$IMG" w15_keepalive_server.exe >/dev/null || return 1
  for _ in $(seq 1 80); do
    podman logs "$CN" 2>&1 | grep -q 'W15-SRV-READY' && return 0
    sleep 0.5
  done
  echo "服务未就绪"; podman logs "$CN" 2>&1 | tail -5; return 1
}

runN() {   # $1=N → 打印一行 PARSED
  local n="$1" out ok p50 p99
  out="$(python3 tests/win32/probe/w20_async_timing.py "$n" "$PORT" 2>&1)"
  ok=$(printf '%s\n' "$out" | sed -n 's/^N=.*ok=\([0-9]*\).*/\1/p')
  p50=$(printf '%s\n' "$out" | awk '/^t_r1 /{for(i=1;i<=NF;i++) if($i ~ /^p50=/){sub("p50=","",$i); print $i}}')
  p99=$(printf '%s\n' "$out" | awk '/^t_r1 /{for(i=1;i<=NF;i++) if($i ~ /^p99=/){sub("p99=","",$i); print $i}}')
  local diag qmax acc
  diag="$(podman logs "$CN" 2>&1 | grep '^\[w17\]' | tail -1)"
  qmax=$(printf '%s' "$diag" | sed -n 's/.*qmax=\([0-9]*\).*/\1/p')
  acc=$(printf '%s'  "$diag" | sed -n 's/.*acc_ms=\([0-9]*\).*/\1/p')
  echo "N=$n ok=${ok:-?} p50=${p50:-?} p99=${p99:-?} qmax=${qmax:-?} acc_ms=${acc:-?}"
}

echo "==== 正控（默认池 64）===="
start_srv "" || exit 2
for n in $NS; do runN "$n" | sed 's/^/POS /'; done
cleanup

echo "==== 负控（PX_EV_OFF=1，关事件循环）===="
start_srv "-e PX_EV_OFF=1" || exit 2
for n in $NS; do runN "$n" | sed 's/^/NEG /'; done
cleanup
trap - EXIT
echo "==== 说明：台架可判区 = ok=N 且 负控 p50 ≥ 1.5× 正控 p50 ===="
