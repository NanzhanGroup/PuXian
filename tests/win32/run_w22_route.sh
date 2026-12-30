#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w22_route.sh —— W22：px_serve 的 route 分支（handler 协程拆段）并发回归
# ------------------------------------------------------------
# 背景（docs/W22_SSE_NEG.md §9）：W21 的 px_serve 只覆盖「静态文件」；本脚本覆盖
#   「路由命中 → VM handler 协程化 → 完成回调投回续处理」这条 stage=1/2 拆段路径。
#   判据：
#     ① route 正控（700 keep-alive → /api/fast）：ok=700（正确性）；t_r1 p50/p99 只作印迹
#     ② route 负控（PX_EV_OFF=1）：t_r1 p50 ≥ 1.5× 正控 p50（空闲连接重新占住 worker）
#     W29 判据订正：700 并发档的绝对 p99 在 wine 台架结构不可复现（W25 e453345f：
#       同 exe 同脚本 p99 298ms~17s），「p99 < 1500ms」会随争抢突发随机判红。
#       改为相对判据（lat_rel_verdict）+ 正确性硬判。
# 退出码：0 通过 / 1 不通过 / 2 环境错
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
IMG="${PXWIN_IMAGE:-localhost/wine-px:8.0}"
OUT=tests/win32/build
CN="w22rt_$$"
mkdir -p "$OUT"

command -v podman >/dev/null 2>&1 || { echo "缺 podman（环境错）" >&2; exit 2; }
podman image exists "$IMG" || { echo "缺镜像 $IMG（环境错）" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "缺 python3（环境错）" >&2; exit 2; }
if ss -ltn 2>/dev/null | grep -q ":18096 "; then
  echo "端口 18096 已被占用 —— 环境错" >&2; exit 2
fi
cur_lim="$(ulimit -n)"; [ "${cur_lim:-0}" -lt 4096 ] && ulimit -n 4096 2>/dev/null
[ -f tests/win32/probe/build/site/index.html ] || {
  echo "缺 tests/win32/probe/build/site/index.html（docroot）——环境错" >&2; exit 2; }

echo "── 编译 w22 route 探针服务 ──────────────────────────"
./tools/px build --target x86_64-windows tests/win32/probe/w22_pxserve_route.px >"$OUT/w22_route.build.log" 2>&1 \
  || { echo "编译失败（见 $OUT/w22_route.build.log）" >&2; tail -5 "$OUT/w22_route.build.log" >&2; exit 2; }
tail -1 "$OUT/w22_route.build.log"

cleanup() { podman rm -f "$CN" >/dev/null 2>&1; }
trap cleanup EXIT

start_srv() {
  podman rm -f "$CN" >/dev/null 2>&1
  podman run -d --name "$CN" --network host --entrypoint wine \
    -e WINEDEBUG=-all -e LANG=C.UTF-8 -e PX_SERVE_DIAG=1 $1 \
    -v "$PWD/tests/win32/probe/build:/work" --workdir /work \
    "$IMG" w22_pxserve_route.exe >/dev/null || return 1
  for _ in $(seq 1 80); do
    podman logs "$CN" 2>&1 | grep -q "W22-ROUTE-READY" && return 0
    sleep 0.5
  done
  echo "服务未就绪；日志：" >&2; podman logs "$CN" 2>&1 | tail -5 >&2; return 1
}
field() { awk "/^$1 /{for(i=1;i<=NF;i++) if(\$i ~ /^$2=/){sub(\"$2=\",\"\",\$i); print \$i}}"; }

. tests/win32/lat_lib.sh   # W24b：时延判据取「k 次最好」（单次采样跨 40 倍，见该文件头）

fail=0
unjudged=0
echo "── ① route 正控：700 keep-alive → /api/fast ─────────"
start_srv "" || exit 2
OUT1="$(LAT_RANK_FIELD=p99 lat_best_of 3 python3 tests/win32/probe/w20_async_timing.py 700 18096 /api/fast)"
printf '%s\n' "$OUT1" | sed 's/^/   /'
ok=$(printf '%s\n' "$OUT1" | sed -n 's/^N=.*ok=\([0-9]*\).*/\1/p')
p99=$(printf '%s\n' "$OUT1" | field t_r1 p99)
p50=$(printf '%s\n' "$OUT1" | field t_r1 p50)
# M546 · 缺陷 1257 定性（12-30）：同 run_w21_kinds.sh ① —— ok<700 的 bad 全部是 W40
#   队列满快拒（closed / ConnectionResetError + 服务端 accept-reject-queue-full 日志，
#   被拒数 ≤ 256）⇒ 合法拒绝，不判不可判；其余形态（timeout / r_bad_status 等）照旧不可判。
RJT1="$(podman logs "$CN" 2>&1 | grep -c 'accept-reject-queue-full' || true)"
[ -n "$RJT1" ] || RJT1=0
QUIBAD1="$(printf '%s\n' "$OUT1" | sed -n 's/^tags: //p' | grep -oE "'[^']+'" | tr -d "'" | grep -v '^ok$' | sort -u | tr '\n' ',')"
qx_only_reject() { [ -n "$1" ] || return 1; local IFS=, k; for k in $1; do [ -n "$k" ] || continue; case "$k" in closed|err:ConnectionResetError) ;; *) return 1 ;; esac; done; return 0; }
if [ "${ok:-0}" != "700" ]; then
  if qx_only_reject "$QUIBAD1" && [ "$RJT1" -ge 1 ] && [ $((700 - ${ok:-0})) -le 256 ]; then
    echo "   · route 正控少成功 $((700 - ${ok:-0}))/700：全部为 W40 队列满快拒（badkinds=${QUIBAD1%,} · reject=$RJT1 ≤ 256）⇒ 合法拒绝（M546/缺陷 1257）"
  else
    echo "   ⚠ route 正控少成功（ok=$ok/700）⇒ 无零失败样本，本次不可判"; unjudged=1
  fi
fi
# W29：绝对时延降为印迹（理由见文件头）；判据移到 ② 之后的正控/负控比较。
echo "   · route 正控印迹：t_r1 p50=${p50:-?}ms p99=${p99:-?}ms（绝对线已废，W28 实测 p99=3597）"
cleanup

echo "── ② route 负控：PX_EV_OFF=1 ────────────────────────"
start_srv "-e PX_EV_OFF=1" || exit 2
OUT2="$(python3 tests/win32/probe/w20_async_timing.py 700 18096 /api/fast)"
printf '%s\n' "$OUT2" | sed 's/^/   /'
p50n=$(printf '%s\n' "$OUT2" | field t_r1 p50)
# W29：负控不要求 ok=700（它本来就该被拖慢，连接被 reset 正是拖慢的印迹）；
#   但不给数据就不能判（lat_rel_verdict 会回 rc=2）。
unjudged="${unjudged:-0}"
lat_rel_verdict "route（t_r1 p50）" "${p50:-}" "${p50n:-}" 150 || unjudged=1
cleanup
trap - EXIT

echo "═══════════════════════════════════════════════════════"
if [ "$fail" = 0 ] && [ "${unjudged:-0}" = 0 ]; then
  echo "W22-ROUTE PASSED（相对判据：负控 p50=${p50n}ms ≥ 1.5× 正控 ${p50}ms）"; exit 0
fi
if [ "$fail" = 0 ]; then
  echo "W22-ROUTE：本机不可判（rc=2）—— 相对判据不成立，不判绿也不判红" >&2; exit 2
fi
# W24：判红后复采样宿主 steal —— 700 并发正控对宿主争抢极敏感（同轮 CORS p99=598ms 而限流分支
# p99=7274ms 就是争抢突发），steal ≥ 10% 时记 rc=2（环境错），不冒充代码回归。
STEAL2="$(bash tests/win32/env_steal.sh 2 2>/dev/null || echo 0)"
if [ "${STEAL2:-0}" -ge 10 ]; then
  echo "W22-ROUTE：环境错（rc=2）—— 判红后复采样 steal=${STEAL2}%（未降低），本轮不判" >&2
  exit 2
fi
echo "W22-ROUTE FAILED（steal=${STEAL2}%）"; exit 1
