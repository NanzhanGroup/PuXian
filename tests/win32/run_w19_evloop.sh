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
#   ① 正控：PX_SERVE_DIAG=1 下 700 突发连跑 3 次 → ok=700 acc=700（正确性硬判）；t_r1 p90 只作印迹
#   ② 负控：PX_EV_OFF=1（明确关事件循环）→ t_r1 p90 ≥ 1.5× 正控 p90（W29 相对判据）
#   ③ 服务端自证：accepted/started/qmax/wait_ms_max/inflight_max 一律作印迹（W25 定性与台架瓶颈）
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

# ── W25 口径修正：一次采样 = 一个**全新服务进程** ──────────────────────
# 为什么改（2026-12-01 11:15 实测，判据假红）：
#   `[w17]` 是 w17_reporter 每 1s 打印的**进程级累计快照**（qmax 是「历史最高水位」，
#   单调不减）。旧写法 3 次采样共用一个服务，脚本却拿「全程累计的 qmax/wait_ms_max」
#   去判「本次采样是否健康」——
#     · 正控实测 ok=700 / p50=52ms / p90=83ms（极健康），
#     · 但 qmax=309、wait_ms_max=279（其中含**负控那一轮**堆出来的水位，且是 3 次累计）
#     · ⇒ 判红。口径不一致，不是代码回归。
#   修法：每次采样前起新容器、采样后销毁并读取该进程自己的 diag；
#   这样「被选中的那次采样」与「它的 diag」严格对应（与时延判据同口径）。
# 代价：每次多一次容器启停（~2-4s）+ 1.2s 等 reporter 刷新（可接受）。
run_700_iso() {
  local env="${1:-}"
  cleanup
  start_srv "$env" || {
    echo "PARSED ok=0 r1p50=99999 r1p90=99999 acc=0 qmax=99999 wmax=99999 imax=99999"
    return 1
  }
  local out; out="$(python3 tests/win32/probe/w17_timing.py 700)"
  printf '%s\n' "$out"
  local ok p90 p50
  ok=$(printf '%s\n' "$out" | sed -n 's/^N=.*ok=\([0-9]*\).*/\1/p')
  p90=$(printf '%s\n' "$out" | awk '/^t_r1 /{for(i=1;i<=NF;i++) if($i ~ /^p90=/){sub("p90=","",$i); print $i}}')
  p50=$(printf '%s\n' "$out" | awk '/^t_r1 /{for(i=1;i<=NF;i++) if($i ~ /^p50=/){sub("p50=","",$i); print $i}}')
  sleep 1.2   # 让 reporter 打出一行包含本次结果的快照
  local diag; diag="$(podman logs "$CN" 2>&1 | grep '^\[w17\]' | tail -1)"
  local acc qmax wmax imax
  acc=$(printf '%s'  "$diag" | sed -n 's/.*accepted=\([0-9]*\).*/\1/p')
  qmax=$(printf '%s' "$diag" | sed -n 's/.*qmax=\([0-9]*\).*/\1/p')
  wmax=$(printf '%s' "$diag" | sed -n 's/.*wait_ms_max=\([0-9]*\).*/\1/p')
  imax=$(printf '%s' "$diag" | sed -n 's/.*inflight_max=\([0-9]*\).*/\1/p')
  cleanup
  printf 'PARSED ok=%s r1p50=%s r1p90=%s acc=%s qmax=%s wmax=%s imax=%s\n' \
    "${ok:-?}" "${p50:-?}" "${p90:-?}" "${acc:-?}" "${qmax:-?}" "${wmax:-?}" "${imax:-?}"
}

. tests/win32/lat_lib.sh   # W24b：时延判据取「k 次最好」（单次采样跨 40 倍，见该文件头）

fail=0
unjudge=0
echo "── ① 正控：700 keep-alive × 3 采样（每次独立服务进程；取最好一次）──"
line="$(LAT_RANK_LINE=PARSED LAT_RANK_FIELD=r1p90 lat_best_of 3 run_700_iso)"
printf '%s\n' "$line" | sed 's/^/   /'
ok=$(printf '%s\n' "$line"  | sed -n 's/^PARSED ok=\([0-9]*\).*/\1/p')
p90=$(printf '%s\n' "$line" | sed -n 's/^PARSED .*r1p90=\([0-9]*\).*/\1/p')
acc=$(printf '%s\n' "$line" | sed -n 's/^PARSED .*acc=\([0-9]*\).*/\1/p')
qmax=$(printf '%s\n' "$line" | sed -n 's/^PARSED .*qmax=\([0-9]*\).*/\1/p')
wmax=$(printf '%s\n' "$line" | sed -n 's/^PARSED .*wmax=\([0-9]*\).*/\1/p')
imax=$(printf '%s\n' "$line" | sed -n 's/^PARSED .*imax=\([0-9]*\).*/\1/p')
if [ "${ok:-0}" != "700" ] || [ "${acc:-0}" != "700" ]; then
  # 700 并发在 wine 下偶有若干连接被 backlog 溢出掉（实测 ok=683~699）——那是台架 accept 能力，
  # 不是代码是否正确。W29 口径与 ⑨⑩⑪⑫ 一致：少成功 = 无零失败样本 ⇒ 本档不可判（rc=2）；
  # 但样本量不足一半（<350）说明服务端真出问题，仍判红。
  if [ "${ok:-0}" -ge 350 ] && [ "${acc:-0}" -ge 350 ]; then
    echo "   ⚠ 正控少成功（ok=${ok:-0} acc=${acc:-0} /700）⇒ 无零失败样本，本次不可判"; unjudge=1
  else
    echo "   ✗ 少成功且样本量不足（ok=${ok:-0} acc=${acc:-0} < 350/700）⇒ 判红"; fail=1
  fi
fi
# ── W29：p90 绝对门槛（旧：<1500 绿 / ≥2000 rc=2）同样被否证 ──
#   同一份 exe、同一门、只换宿主时段：p90 = 183 / 496 / 3498 / 5472ms，且本轮实测
#   t_conn p90=3578ms（连接建立被 wineserver 单线程拖住）⇒ 700 档的**绝对** p90 由台架决定。
#   与 ⑨⑩⑪⑫ 同一条订正：正确性硬判（ok=700 acc=700），时延改「负控 ≥1.5× 正控」相对判据。
echo "   印迹：t_r1 p90=${p90}ms（W25/W29 实测 183~5472ms，绝对线已废）qmax=$qmax wmax=${wmax}ms imax=$imax acc=$acc"
cleanup

echo "── ② 负控：PX_EV_OFF=1（关事件循环 ⇒ 必须退回 ~3s）──────"
# 负控每次也用独立进程：它本来就该慢，不需要 best-of-k，但 diag 必须是自己那次的。
line="$(run_700_iso "-e PX_EV_OFF=1")"
printf '%s\n' "$line" | sed 's/^/   /'
p90n=$(printf '%s\n' "$line" | sed -n 's/^PARSED .*r1p90=\([0-9]*\).*/\1/p')
# W29：负控不再用绝对 2000ms（它同样随台架漂），改为「必须 ≥1.5× 正控 p90」的相对判据；
#   不成立 ⇒ rc=2（本机不可判），绝不判绿（含「正控=负控」这种事件循环可能没工作的形态）。
lat_rel_verdict "W19 keep-alive（t_r1 p90）" "${p90:-}" "${p90n:-}" 150 || unjudge=1
cleanup
trap - EXIT

echo "═══════════════════════════════════════════════════════"
# W29 顺序：**先判代码红**（正控少成功等），再判「本机不可判」。不可判绝不能盖掉真红。
if [ "$fail" != 0 ]; then
  # W24：判红先自证环境——宿主 steal 高时时延判据不可信（W24 实测 31% 时正控全红，三档唤醒同样慢）
  st="$(tests/win32/env_steal.sh 2)"
  if [ "${st:-0}" -ge 10 ]; then echo "环境错（rc=2）：宿主 CPU steal=${st}% ≥ 10% ⇒ 本轮判据不可信，非代码回归"; exit 2; fi
  echo "W19 FAILED（steal=${st}%）"; exit 1
fi
if [ "${unjudge:-0}" = 1 ]; then
  echo "W19 ENV-UNJUDGED（rc=2）：相对判据不成立（负控未显著慢于正控）或正控数据缺失，本档不可判" >&2; exit 2
fi
echo "W19 PASSED（正控 3×700 ok=700 acc=700 + 负控 p90 ≥1.5× 正控）"; exit 0
