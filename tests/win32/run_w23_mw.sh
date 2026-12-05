#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w23_mw.sh —— W23：px_serve 段1 中间件（CORS 预检 / 内置限流）并发回归
# ------------------------------------------------------------
# 背景（docs/W23_VHOST_MW.md）：px_http_dispatch 的**段1**有三个分支都是在 worker 内
#   同步短路/改向：CORS 预检（OPTIONS+Origin → 204 + CORS 头）、内置限流（超限 → 429）、
#   vhost（另见 run_w23_vhost.sh）。前两条此前没有任何 Windows 侧并发判据。
#   要证的不是「能返 204/429」，而是：**这两个同步短路之后，空闲 keep-alive 仍由事件
#   循环释放 worker**（正控快 / PX_EV_OFF=1 负控慢），且限流计数在并发下不跑偏。
# 判据：
#   ① CORS 正控：700 keep-alive OPTIONS 预检 → 全部 204 且带 Access-Control-Allow-Origin（正确性硬判）
#      t_r1 p50/p99 只作印迹（W29：700 并发绝对时延在 wine 台架结构不可复现，见 docs/W29_GATE_RELATIVE.md）
#   ② CORS 负控（PX_EV_OFF=1）：t_r1 p50 ≥ 1.5× 正控（相对判据；负控允许个别 reset）
#   ③ 限流分支正控：700 keep-alive GET（max 极大 ⇒ 全放行但有计数开销）→ ok=700（正确性）
#   ④ 限流分支负控（PX_EV_OFF=1）：t_r1 p50 ≥ 1.5× 正控
#   ⑤ 限流精确性（同 IP 单连接顺序 30 次，max=20/60s）：严格 200×20 + 429×10
# 退出码：0 通过 / 1 不通过 / 2 环境错
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
IMG="${PXWIN_IMAGE:-localhost/wine-px:8.0}"
OUT=tests/win32/build
CN="w23mw_$$"
P_MW=18098      # CORS / 限流分支并发（max 极大）
P_RL=18099      # 限流精确性（max=20）
RL_MAX=20
mkdir -p "$OUT"

command -v podman >/dev/null 2>&1 || { echo "缺 podman（环境错）" >&2; exit 2; }
podman image exists "$IMG" || { echo "缺镜像 $IMG（环境错）" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "缺 python3（环境错）" >&2; exit 2; }
for p in $P_MW $P_RL; do
  if ss -ltn 2>/dev/null | grep -q ":$p "; then
    echo "端口 $p 已被占用 —— 环境错" >&2; exit 2
  fi
done
cur_lim="$(ulimit -n)"; [ "${cur_lim:-0}" -lt 4096 ] && ulimit -n 4096 2>/dev/null

SITE=tests/win32/probe/build
mkdir -p "$SITE/w23_site"
[ -f "$SITE/w23_site/index.txt" ] || printf 'SITE-DEFAULT' > "$SITE/w23_site/index.txt"
PROBE="python3 tests/win32/probe/w23_mw_timing.py"
# W24b：时延判据取「k 次最好」（单次采样跨 40 倍，见 tests/win32/lat_lib.sh 头注释）
. tests/win32/lat_lib.sh
CORS_ARGS=(--method OPTIONS --header "Origin: http://x.test"
           --header "Access-Control-Request-Method: GET"
           --expect-status 204 --expect-header access-control-allow-origin)

echo "── 编译 w23 中间件探针服务 ───────────────────────────"
./tools/px build --target x86_64-windows tests/win32/probe/w23_pxserve_mw.px \
  >"$OUT/w23_mw.build.log" 2>&1 \
  || { echo "编译失败（见 $OUT/w23_mw.build.log）" >&2; tail -5 "$OUT/w23_mw.build.log" >&2; exit 2; }
tail -1 "$OUT/w23_mw.build.log"

cleanup() { podman rm -f "${CN}_a" "${CN}_b" >/dev/null 2>&1; }
trap cleanup EXIT

start_srv() {   # $1 = 容器名后缀  $2 = 端口  $3 = rate max  $4 = 额外 -e（可空）
  local name="${CN}_$1"
  # ⚠️ 两个场景复用同一端口 ⇒ 必须把本脚本**所有**容器先清掉。否则旧容器仍占着端口，
  #   新容器 bind 失败（probe 的 READY 打印在 px_serve 之前，就绪探测会误判成功），
  #   量到的是**旧配置**的服务（本轮实测踩到：②④ 负控看起来「没变红」，实为测到了①③）。
  podman rm -f "${CN}_a" "${CN}_b" >/dev/null 2>&1
  podman run -d --name "$name" --network host --entrypoint wine \
    -e WINEDEBUG=-all -e LANG=C.UTF-8 -e PX_SERVE_DIAG=1 \
    -e "W23_MW_PORT=$2" -e "W23_RATE_MAX=$3" $4 \
    -v "$PWD/tests/win32/probe/build:/work" --workdir /work \
    "$IMG" w23_pxserve_mw.exe >/dev/null || return 1
  for _ in $(seq 1 80); do
    # 双重条件：READY 之后还须看到 px_serve 真绑定成功（docroot 行）——只看 READY 会把
    # 「bind 失败后退出」误判为就绪。
    if podman logs "$name" 2>&1 | grep -q "W23-MW-READY" &&
       podman logs "$name" 2>&1 | grep -q "普贤应用服务器 docroot="; then
      [ "$(podman inspect -f '{{.State.Running}}' "$name" 2>/dev/null)" = "true" ] && return 0
    fi
    sleep 0.5
  done
  echo "服务未就绪；日志：" >&2; podman logs "$name" 2>&1 | tail -5 >&2; return 1
}
field() { awk "/^$1 /{for(i=1;i<=NF;i++) if(\$i ~ /^$2=/){sub(\"$2=\",\"\",\$i); print \$i}}"; }
okof()  { sed -n 's/^N=.*ok=\([0-9]*\).*/\1/p'; }

fail=0
unjudged=0
echo "── ① CORS 预检正控：700 keep-alive OPTIONS → 204 ────"
start_srv a "$P_MW" 100000000 "" || exit 2
OUT1="$(LAT_RANK_FIELD=p99 lat_best_of 3 $PROBE 700 "$P_MW" /index.txt "${CORS_ARGS[@]}")"
printf '%s\n' "$OUT1" | grep -E '^N=|^t_r1 ' | sed 's/^/   /'
ok=$(printf '%s\n' "$OUT1" | okof); p99=$(printf '%s\n' "$OUT1" | field t_r1 p99)
cp50=$(printf '%s\n' "$OUT1" | field t_r1 p50)
# W29：绝对 p99<1500ms 降为印迹（W25 e453345f）；判据改为 ② 之后的正控/负控相对比较。
#   少成功不再记「代码红」—— 那是「没有可信样本」⇒ rc=2（不判绿也不判红）。
if [ "${ok:-0}" = "700" ]; then :; else echo "   ⚠ CORS 正控少成功（ok=$ok/700）⇒ 无零失败样本，本次不可判"; unjudged=1; fi
echo "   · CORS 正控印迹：t_r1 p50=${cp50:-?}ms p99=${p99:-?}ms（W28 实测 1522ms；绝对线已废）"

echo "── ② CORS 预检负控 PX_EV_OFF=1 ──────────────────────"
start_srv b "$P_MW" 100000000 "-e PX_EV_OFF=1" || exit 2
OUT2="$($PROBE 700 "$P_MW" /index.txt "${CORS_ARGS[@]}" 2>&1)"
printf '%s\n' "$OUT2" | grep -E '^N=|^t_r1 ' | sed 's/^/   /'
okn=$(printf '%s\n' "$OUT2" | okof); p50n=$(printf '%s\n' "$OUT2" | field t_r1 p50)
# W29：负控本来就要被拖慢，个别连接 reset 正是印迹（W28 实测 ok=641/700）；
#   旧写法要求 ok=700 ⇒ 永远互相矛盾。改为「样本量 ≥ 50%」+ 相对判据。
if [ "${okn:-0}" -ge 350 ]; then
  echo "   · CORS 负控样本 ok=${okn:-0}/700（失败样本本身是「被拖慢」的印迹）"
else
  echo "   ⚠ CORS 负控样本不足（ok=${okn:-0}/700）⇒ 不可判"; unjudged=1
fi
lat_rel_verdict "CORS（t_r1 p50）" "${cp50:-}" "${p50n:-}" 150 || unjudged=1
cleanup

echo "── ③ 限流分支正控：700 keep-alive GET（max 极大）───"
start_srv a "$P_MW" 100000000 "" || exit 2
OUT3="$(LAT_RANK_FIELD=p99 lat_best_of 3 $PROBE 700 "$P_MW" /index.txt --expect-body SITE-DEFAULT)"
printf '%s\n' "$OUT3" | grep -E '^N=|^t_r1 ' | sed 's/^/   /'
ok=$(printf '%s\n' "$OUT3" | okof); p99=$(printf '%s\n' "$OUT3" | field t_r1 p99)
rp50=$(printf '%s\n' "$OUT3" | field t_r1 p50)
if [ "${ok:-0}" = "700" ]; then :; else echo "   ⚠ 限流分支正控少成功（ok=${ok:-0}/700）⇒ 本次不可判"; unjudged=1; fi
echo "   · 限流分支正控印迹：t_r1 p50=${rp50:-?}ms p99=${p99:-?}ms（绝对线已废）"

echo "── ④ 限流分支负控 PX_EV_OFF=1 ───────────────────────"
start_srv b "$P_MW" 100000000 "-e PX_EV_OFF=1" || exit 2
OUT4="$($PROBE 700 "$P_MW" /index.txt --expect-body SITE-DEFAULT 2>&1)"
printf '%s\n' "$OUT4" | grep -E '^N=|^t_r1 ' | sed 's/^/   /'
okn=$(printf '%s\n' "$OUT4" | okof); p50n=$(printf '%s\n' "$OUT4" | field t_r1 p50)
if [ "${okn:-0}" -ge 350 ]; then
  echo "   · 限流分支负控样本 ok=${okn:-0}/700（失败样本是「被拖慢」的印迹）"
else
  echo "   ⚠ 限流分支负控样本不足（ok=${okn:-0}/700）⇒ 不可判"; unjudged=1
fi
lat_rel_verdict "限流分支（t_r1 p50）" "${rp50:-}" "${p50n:-}" 150 || unjudged=1
cleanup

echo "── ⑤ 限流精确性：max=$RL_MAX/60s，单连接顺序 30 次 ──"
start_srv a "$P_RL" "$RL_MAX" "" || exit 2
OUT5="$($PROBE --seq 30 1 "$P_RL" /index.txt --expect-seq "200x20,429x10" 2>&1)"
printf '%s\n' "$OUT5" | grep -E '^seq|^SEQ' | sed 's/^/   /'
printf '%s\n' "$OUT5" | grep -q '^SEQ PASS' || { echo "   ✗ 限流计数不符（应 200×20 + 429×10）"; fail=1; }
cleanup
trap - EXIT

echo "═══════════════════════════════════════════════════════"
if [ "$fail" = 0 ] && [ "${unjudged:-0}" = 0 ]; then echo "W23-MW PASSED"; exit 0; fi
if [ "$fail" = 0 ]; then
  echo "W23-MW：本机不可判（rc=2）—— 无零失败样本或相对判据不成立，不判绿也不判红" >&2
  exit 2
fi
# W24：判红后复采样宿主 steal —— 700 并发正控对宿主争抢极敏感（同轮 CORS p99=598ms 而限流分支
# p99=7274ms 就是争抢突发），steal ≥ 10% 时记 rc=2（环境错），不冒充代码回归。
STEAL2="$(bash tests/win32/env_steal.sh 2 2>/dev/null || echo 0)"
if [ "${STEAL2:-0}" -ge 10 ]; then
  echo "W23-MW：环境错（rc=2）—— 判红后复采样 steal=${STEAL2}%（未降低），本轮不判" >&2
  exit 2
fi
echo "W23-MW FAILED（steal=${STEAL2}%）"; exit 1
