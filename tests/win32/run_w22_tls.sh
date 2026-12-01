#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w22_tls.sh —— W22：px_serve over TLS 的 keep-alive 事件化 A/B
# ------------------------------------------------------------
# 背景（docs/W22_SSE_NEG.md §7）：明文 px_serve 的 keep-alive 空闲连接在 W19/W21 已验证由
#   事件循环接管；TLS 连接走同一 path（PxConn + mbedtls，px_pxserve_inflight_data 处理
#   缓冲残留）。本脚本给 TLS 一组正控 + PX_EV_OFF 负控：
#     正控：N=100 TLS keep-alive 全成功，且新连接 TLS 握手 p50（t_conn）< 2000ms
#     负控：同用例 + PX_EV_OFF=1，worker 被空闲 TLS 连接占住 ⇒ t_conn p50 ≥ 2000ms 且 ≥1.5×正控
# 退出码：0 通过 / 1 不通过 / 2 环境错
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
IMG="${PXWIN_IMAGE:-localhost/wine-px:8.0}"
N="${W22_TLS_N:-100}"
CN="w22tls_$$"
OUT=tests/win32/build
mkdir -p "$OUT" tests/win32/probe/build/tls

command -v podman >/dev/null 2>&1 || { echo "缺 podman（环境错）" >&2; exit 2; }
podman image exists "$IMG" || { echo "缺镜像 $IMG（环境错）" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "缺 python3（环境错）" >&2; exit 2; }
command -v openssl >/dev/null 2>&1 || { echo "缺 openssl（环境错）" >&2; exit 2; }
if ss -ltn 2>/dev/null | grep -q ":18095 "; then
  echo "端口 18095 已被占用 —— 环境错" >&2; exit 2
fi
cur_lim="$(ulimit -n)"; [ "${cur_lim:-0}" -lt 4096 ] && ulimit -n 4096 2>/dev/null
[ -f tests/win32/probe/build/site/index.html ] || {
  echo "缺 tests/win32/probe/build/site/index.html（docroot）——环境错" >&2; exit 2; }

if [ ! -f tests/win32/probe/build/tls/cert.pem ]; then
  openssl req -x509 -newkey rsa:2048 -nodes \
    -keyout tests/win32/probe/build/tls/key.pem \
    -out tests/win32/probe/build/tls/cert.pem -days 2 -subj "/CN=localhost" >/dev/null 2>&1
fi

echo "── 编译 w22 TLS 探针服务 ────────────────────────────"
./tools/px build --target x86_64-windows tests/win32/probe/w22_tls_pxserve.px >"$OUT/w22_tls.build.log" 2>&1 \
  || { echo "编译失败（见 $OUT/w22_tls.build.log）" >&2; tail -5 "$OUT/w22_tls.build.log" >&2; exit 2; }
tail -1 "$OUT/w22_tls.build.log"

cleanup() { podman rm -f "$CN" >/dev/null 2>&1; }
trap cleanup EXIT

start_srv() {   # $1=额外 -e 参数（可空）
  podman rm -f "$CN" >/dev/null 2>&1
  podman run -d --name "$CN" --network host --entrypoint wine \
    -e WINEDEBUG=-all -e LANG=C.UTF-8 -e PX_SERVE_DIAG=1 $1 \
    -v "$PWD/tests/win32/probe/build:/work" --workdir /work \
    "$IMG" w22_tls_pxserve.exe >/dev/null || return 1
  for _ in $(seq 1 80); do
    podman logs "$CN" 2>&1 | grep -q "W22-TLS-READY" && return 0
    podman logs "$CN" 2>&1 | grep -q "W22-TLS-TLSFAIL" && { podman logs "$CN" 2>&1 | tail -3 >&2; return 1; }
    sleep 0.5
  done
  echo "服务未就绪；日志：" >&2; podman logs "$CN" 2>&1 | tail -5 >&2; return 1
}
p50() { awk "/^$1 /{for(i=1;i<=NF;i++) if(\$i ~ /^p50=/){sub(\"p50=\",\"\",\$i); print \$i}}"; }
okof() { sed -n 's/^N=.*ok=\([0-9]*\).*/\1/p'; }
. tests/win32/lat_lib.sh   # W24b：时延判据取「k 次最好」（单次采样跨 40 倍，见该文件头）

fail=0
echo "── ① TLS 正控：$N keep-alive ────────────────────────"
start_srv "" || exit 2
OUT1="$(LAT_RANK_LINE=t_conn LAT_RANK_FIELD=p50 lat_best_of 3 python3 tests/win32/probe/w22_tls_timing.py "$N" 18095 /)"
printf '%s\n' "$OUT1" | sed 's/^/   /'
ok1=$(printf '%s\n' "$OUT1" | okof)
c1=$(printf '%s\n' "$OUT1" | p50 t_conn)
[ "${ok1:-0}" = "$N" ] || { echo "   ✗ TLS 正控 ok=$ok1（应 $N）"; fail=1; }
[ "${c1:-99999}" -lt 2000 ] || { echo "   ✗ TLS 正控 t_conn p50=${c1}ms ≥ 2000ms"; fail=1; }
cleanup

echo "── ② TLS 负控：PX_EV_OFF=1 ──────────────────────────"
start_srv "-e PX_EV_OFF=1" || exit 2
OUT2="$(python3 tests/win32/probe/w22_tls_timing.py "$N" 18095 /)"
printf '%s\n' "$OUT2" | sed 's/^/   /'
ok2=$(printf '%s\n' "$OUT2" | okof)
c2=$(printf '%s\n' "$OUT2" | p50 t_conn)
[ "${ok2:-0}" = "$N" ] || { echo "   ✗ TLS 负控 ok=$ok2（应 $N）"; fail=1; }
lim=$(( ${c1:-0} * 3 / 2 ))
[ "${lim:-0}" -lt 2000 ] && lim=2000
if [ "${c2:-0}" -lt "$lim" ]; then
  echo "   ✗ TLS 负控没变红（t_conn p50=${c2}ms < ${lim}ms）"; fail=1
else
  echo "   负控变红（t_conn p50=${c2}ms ≥ ${lim}ms）⇒ TLS keep-alive 空闲连接确由事件循环释放 worker"
fi
cleanup
trap - EXIT

echo "═══════════════════════════════════════════════════════"
if [ "$fail" = 0 ]; then
  echo "W22-TLS PASSED（正控 t_conn p50=${c1}ms；负控 ${c2}ms）"; exit 0
fi
echo "W22-TLS FAILED"; exit 1
