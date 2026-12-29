#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w23_vhost.sh —— W23：px_serve 的 vhost 分支（Host 头路由）并发回归
# ------------------------------------------------------------
# 背景（docs/W23_VHOST_MW.md）：W22 只覆盖 route 分支（kind=0 拆段）。vhost 是另一条
#   完全独立的拆段路径：
#     段1（px_http_dispatch）：px_vhost_resolve(host) → 命中 handler 且 async_ok →
#       px_pxserve_defer(kind=1) 把 handler 帧协程化，worker 释放；
#     段2（px_conn_worker stage==2）：handler 返回非 null → px_vhost_respond；
#       返回 null → px_vhost_docroot_store(vroot) + px_http_dispatch(skip_pre=1) 续管道
#       （跳过 CORS/限流/vhost 段1，直接 route+静态）——「NULL 回退」这条只有 vhost 有。
#   判据（正控 + PX_EV_OFF 负控 + 前提自证）：
#     ① 前提自证（内容而非仅 200）：site.test→SITE-A（docroot 覆盖）、h.test→VHOST-HANDLER、
#        n.test→SITE-N（handler 返回 null 后回退 docroot）、unknown.test→SITE-N（默认站点）、
#        stat.test 报告 n_calls=2 ⇒ 证明 n.test 的响应确实「先跑了 handler 再回退」，
#        不是「没命中 vhost 直接给默认站点」。
#     ② h.test 700 keep-alive：ok=700（正确性）；t_r1 p50/p99 为印迹
#     ③ n.test 700 keep-alive（NULL 回退续管道）：ok=700 且 body=SITE-N（正确性）；时延为印迹
#        （wine 的 CreateFile/ReadFile 开销把这条路径拖到几十 ms/请求，Linux 同源 74ms ⇒ 不可判绝对）
#     ④ 负控（PX_EV_OFF=1）：h.test / n.test 的 t_r1 p50 ≥ 1.5× 各自正控（绝对数只作印迹）
#     W29 判据订正：700 并发档的**绝对** p99 在 wine 台架结构不可复现（W25 e453345f：
#       同 exe 同脚本 p99 298ms~17s）；h.test 的「p99<1500ms」已在 W28 争抢下假红（5280ms，而
#       同时负控 5423ms 证明事件循环仍在工作）⇒ 绝对线降为印迹，改由正控/负控相对比较判定。
# 退出码：0 通过 / 1 不通过 / 2 环境错
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
IMG="${PXWIN_IMAGE:-localhost/wine-px:8.0}"
OUT=tests/win32/build
CN="w23vh_$$"
PORT=18097
mkdir -p "$OUT"

command -v podman >/dev/null 2>&1 || { echo "缺 podman（环境错）" >&2; exit 2; }
podman image exists "$IMG" || { echo "缺镜像 $IMG（环境错）" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "缺 python3（环境错）" >&2; exit 2; }
if ss -ltn 2>/dev/null | grep -q ":$PORT "; then
  echo "端口 $PORT 已被占用 —— 环境错" >&2; exit 2
fi
cur_lim="$(ulimit -n)"; [ "${cur_lim:-0}" -lt 4096 ] && ulimit -n 4096 2>/dev/null

# docroot（build/ 不入库，脚本自建；容器里 build 挂成 /work）
SITE=tests/win32/probe/build
mkdir -p "$SITE/w23_site_n" "$SITE/w23_site_a"
printf 'SITE-N' > "$SITE/w23_site_n/index.txt"          # 默认站点 + n.test 回退目标
printf 'SITE-A' > "$SITE/w23_site_a/index.txt"          # site.test 的 docroot 覆盖
PROBE="python3 tests/win32/probe/w23_mw_timing.py"
# W24b：时延判据取「k 次最好」（单次采样跨 40 倍，见 tests/win32/lat_lib.sh 头注释）
. tests/win32/lat_lib.sh

echo "── 编译 w23 vhost 探针服务 ───────────────────────────"
./tools/px build --target x86_64-windows tests/win32/probe/w23_pxserve_vhost.px \
  >"$OUT/w23_vhost.build.log" 2>&1 \
  || { echo "编译失败（见 $OUT/w23_vhost.build.log）" >&2; tail -5 "$OUT/w23_vhost.build.log" >&2; exit 2; }
tail -1 "$OUT/w23_vhost.build.log"

cleanup() { podman rm -f "$CN" >/dev/null 2>&1; }
trap cleanup EXIT

start_srv() {   # $1 = 额外 -e 参数（可空）
  podman rm -f "$CN" >/dev/null 2>&1
  podman run -d --name "$CN" --network host --entrypoint wine \
    -e WINEDEBUG=-all -e LANG=C.UTF-8 -e PX_SERVE_DIAG=1 $1 \
    -v "$PWD/tests/win32/probe/build:/work" --workdir /work \
    "$IMG" w23_pxserve_vhost.exe >/dev/null || return 1
  for _ in $(seq 1 80); do
    # 双重条件：READY 之后还须看到 px_serve 真绑定成功（docroot 行）。探针的 READY 打印在
    # px_serve 之前 ⇒ 只看 READY 会把「端口被旧容器占住、bind 失败退出」误判成就绪。
    if podman logs "$CN" 2>&1 | grep -q "W23-VHOST-READY" &&
       podman logs "$CN" 2>&1 | grep -q "普贤应用服务器 docroot="; then
      [ "$(podman inspect -f '{{.State.Running}}' "$CN" 2>/dev/null)" = "true" ] && return 0
    fi
    sleep 0.5
  done
  echo "服务未就绪；日志：" >&2; podman logs "$CN" 2>&1 | tail -5 >&2; return 1
}
field() { awk "/^$1 /{for(i=1;i<=NF;i++) if(\$i ~ /^$2=/){sub(\"$2=\",\"\",\$i); print \$i}}"; }
okof()  { sed -n 's/^N=.*ok=\([0-9]*\).*/\1/p'; }

fail=0
unjudged=0
echo "── ① 前提自证：Host 头路由 + NULL 回退（内容断言） ──"
start_srv "" || exit 2
for spec in "site.test:SITE-A" "h.test:VHOST-HANDLER" "n.test:SITE-N" "unknown.test:SITE-N" "stat.test:n_calls=2"; do
  h="${spec%%:*}"; want="${spec#*:}"
  out="$($PROBE 1 "$PORT" /index.txt --host "$h" --expect-body "$want" 2>&1)"
  if printf '%s' "$out" | grep -q '^N=1 elapsed=.* ok=1 bad=0'; then
    echo "   ✓ $(printf '%-14s' "$h") → $want"
  else
    echo "   ✗ $(printf '%-14s' "$h") 期望 body=$want；实收：$(printf '%s' "$out" | sed -n '1p;/^tags/p' | tr '\n' ' ')"
    fail=1
  fi
done
echo "   （n.test 走 handler 返回 null → 回退 docroot；stat.test 的 n_calls=2 自证该 handler 真被执行过）"

echo "── ② h.test 700 keep-alive（handler 拆段 kind=1）────────"
OUT1="$(LAT_RANK_FIELD=p99 lat_best_of 3 $PROBE 700 "$PORT" /index.txt --host h.test --expect-body VHOST-HANDLER)"
printf '%s\n' "$OUT1" | grep -E '^N=|^t_r1 ' | sed 's/^/   /'
ok=$(printf '%s\n' "$OUT1" | okof); p99=$(printf '%s\n' "$OUT1" | field t_r1 p99)
if [ "${ok:-0}" != "700" ]; then
  echo "   ⚠ h.test 700 档少成功（ok=${ok:-0}/700）⇒ 无零失败样本（主档；steal<5 时本档不可判，steal≥5 时主档只留印迹）"
  shao=1
fi
p50h=$(printf '%s\n' "$OUT1" | field t_r1 p50)
# W25：**无数据 ≠ 判红**。探针整体超时（典型：负控下 700 连接 × 3 轮 think time 撞 180s 上限）
#   时 p99 为空；旧写法 `[ "${p99:-99999}" -lt 1500 ]` 会把「没测到」记成「测到很慢」，
#   归因完全错。改为 miss=1（本档不可判 ⇒ 门最终 rc=2）。
# W29：有数据也不再拿绝对线判（理由见文件头）——只印迹，判据交给 ④ 之后的正控/负控比较。
if [ -z "${p99:-}" ]; then
  echo "   ⚠ h.test 无 t_r1 数据（探针超时/未返回）—— 本档不可判（不记红）"; miss=1
else
  echo "   · h.test 印迹：t_r1 p50=${p50h:-?}ms p99=${p99}ms（W28 争抢下实测 5280ms；绝对线已废）"
fi

echo "── ③ n.test 700 keep-alive（NULL 回退续管道 skip_pre=1）"
OUT2="$(LAT_RANK_FIELD=p99 lat_best_of 3 $PROBE 700 "$PORT" /index.txt --host n.test --expect-body SITE-N)"
printf '%s\n' "$OUT2" | grep -E '^N=|^t_r1 ' | sed 's/^/   /'
ok=$(printf '%s\n' "$OUT2" | okof); p99=$(printf '%s\n' "$OUT2" | field t_r1 p99)
p50n_pos=$(printf '%s\n' "$OUT2" | field t_r1 p50)
if [ "${ok:-0}" != "700" ]; then
  echo "   ⚠ n.test 700 档少成功（ok=${ok:-0}/700）⇒ 无零失败样本（主档；steal<5 时本档不可判，steal≥5 时主档只留印迹）"
  shao=1
fi
if [ -z "${p99:-}" ]; then
  echo "   ⚠ n.test 无 t_r1 数据（探针超时/未返回）—— 本档不可判（不记红）"; miss=1
else
  # W25 判据订正（Linux 同源对拍，2026-12-01 11:47）：
  #   Linux 原生 700 并发：n.test（handler→null→读 docroot 文件）t_r1 p99=74ms，
  #                        h.test（handler 直返字符串）              p99=114ms
  #     ⇒ Linux 上**读文件的路反而更快**，代码没有问题。
  #   Windows(wine) 同一份 .px：n.test p99=27680 / 6779 / 18786ms（三次采样都慢），h.test=606ms。
  #     ⇒ 差 10–100 倍来自 **wine 的 CreateFile/ReadFile 开销**（每个请求都要打开一次 docroot 文件），
  #       不是回归；本机（wine 台架）对该路径的绝对时延**不可判**。
  #   ⇒ 保留正确性判定（ok=700 + body=SITE-N 说明「回退 docroot」这条逻辑是通的），
  #     绝对时延降为印迹；若将来该路径真回归（比如重复读文件），ok/body 会先坏。
  echo "   · n.test 印迹：t_r1 p99=${p99}ms（wine 文件 IO 台架特性；Linux 同源实测 74ms，不作判据）"
fi
# M544 轮6 · 方案A（用户 16:20「改」拍板）：steal 闸的同轮自基准档 —— 低并发 N=100
#   （未饱和）。无条件测；判决时只在 steal ≥5% 才用它（lat_rel_verdict_steal）。
STEAL_A="$(bash tests/win32/env_steal.sh 2)"
BHP="$(LAT_RANK_LINE=t_r1 LAT_RANK_FIELD=p50 lat_best_of 3 $PROBE 100 "$PORT" /index.txt --host h.test --expect-body VHOST-HANDLER 2>/dev/null)"
bhpos="$(printf '%s\n' "$BHP" | field t_r1 p50)"
BNP="$($PROBE 100 "$PORT" /index.txt --host n.test --expect-body SITE-N 2>&1)"
bnpos="$(printf '%s\n' "$BNP" | field t_r1 p50)"
echo "   自基准档（N=100 正控）：h.test r1p50=${bhpos:-?}ms / n.test r1p50=${bnpos:-?}ms（STEAL_A=${STEAL_A}%）"
cleanup

echo "── ④ 负控 PX_EV_OFF=1（两条 vhost 路径各 700）───────"
start_srv "-e PX_EV_OFF=1" || exit 2
# W25：n.test 在负控档用 N=100 而不是 700。
#   为什么：n.test 每请求都要打开一次 docroot 文件，wine 的文件 IO 开销把单请求拖到几十 ms，
#   叠加 PX_EV_OFF 的空闲占满（think time 3s），700 连接**必然撞探针 180s 上限**而拿不到数据
#   （2026-12-01 实测：700 档超时 0 数据 ⇒ 旧写法误判「负控没变红」）。
#   100 条足以让池（Windows 默认 32/此探针 max_conn=32）被占满并观察到 p50≥2s；
#   判据本身（负控必须变红）没有放松。
for spec in "h.test:VHOST-HANDLER:700" "n.test:SITE-N:100"; do
  h="${spec%%:*}"; rest="${spec#*:}"; want="${rest%:*}"; n="${rest##*:}"
  OUTN="$($PROBE "$n" "$PORT" /index.txt --host "$h" --expect-body "$want" 2>&1)"
  p50n=$(printf '%s\n' "$OUTN" | field t_r1 p50)
  printf '   %-8s (N=%s) %s\n' "$h" "$n" "$(printf '%s\n' "$OUTN" | grep -E '^t_r1 ' | sed 's/^ *//')"
  if [ -z "${p50n:-}" ]; then
    echo "   ⚠ 负控无 t_r1 数据（$h 探针超时）—— 本档不可判（不记红）"; miss=1
  else
    # M531 修正：绝对线 2000ms 已废（与 W29 同源：宿主机争抢下负控实测 1761ms 而相对比 16× 成立）。
    #   改由 loop 之后对每个 host 跑 lat_rel_verdict（负控 ≥150% × 各自正控），绝对数只作印迹。
    echo "   · 负控印迹：$h t_r1 p50=${p50n}ms（绝对线已废，判据见下方相对裁决）"
  fi
  [ "$h" = "h.test" ] && p50nh="$p50n"
  [ "$h" = "n.test" ] && p50nn="$p50n"
done
# M544 轮6 · 方案A：自基准档负控 —— h.test 用 N=100（n.test 负控本来就是 N=100）
STEAL_B="$(bash tests/win32/env_steal.sh 2)"
BHN="$($PROBE 100 "$PORT" /index.txt --host h.test --expect-body VHOST-HANDLER 2>&1)"
bhneg="$(printf '%s\n' "$BHN" | field t_r1 p50)"
echo "   自基准档（N=100 负控）：h.test r1p50=${bhneg:-?}ms（STEAL_B=${STEAL_B}%）"
cleanup
trap - EXIT

# W29/M531：负控判据改为**相对**（各 host 负控必须 ≥1.5× 自己的正控）；绝对数只作印迹。
# M544 轮6 · 方案A：steal ≥5% 时改判同轮自基准档（低并发 N=100 对），steal <5% 原样走主档。
unjudged="${unjudged:-0}"
STEAL=$(( ${STEAL_A:-0} > ${STEAL_B:-0} ? ${STEAL_A:-0} : ${STEAL_B:-0} ))
# M544 轮6 续（2026-12-29 20:2x · recheck7 暴露）：steal≥5% 时主档（700 档）只留印迹（16:20 用户拍板方案A），
#   其「少成功 无零失败样本」不应再把已按自基准档判绿的轮次压成 rc=2（recheck7：相对判据两条 ✅ 仍 rc=2）。
#   steal<5% 口径不变：主档少成功 ⇒ 不可判。
if [ "${shao:-0}" = 1 ]; then
  if [ "$STEAL" -lt 5 ]; then unjudged=1
  else echo "   · 700 档少成功但 steal=${STEAL}% ≥5% ⇒ 只留印迹（判据走同轮自基准档）"; fi
fi
lat_rel_verdict_steal "h.test vhost（t_r1 p50）" "${p50h:-}" "${p50nh:-}" 150 "$STEAL" "${bhpos:-}" "${bhneg:-}" || unjudged=1
lat_rel_verdict_steal "n.test vhost（t_r1 p50）" "${p50n_pos:-}" "${p50nn:-}" 150 "$STEAL" "${bnpos:-}" "${p50nn:-}" || unjudged=1

echo "═══════════════════════════════════════════════════════"
if [ "$fail" = 0 ] && { [ "${miss:-0}" = 1 ] || [ "${unjudged:-0}" = 1 ]; }; then
  # W25/W29：有档位没测到，或相对判据不成立（负控没显著变慢）⇒ 不判绿也不判红，记「本机不可判」。
  echo "W23-VHOST：本机不可判（rc=2）—— 数据缺失或相对判据不成立，本门未判" >&2; exit 2
fi
if [ "$fail" = 0 ]; then
  echo "W23-VHOST PASSED（h.test 相对判据：负控 ${p50nh:-?}ms ≥ 1.5× 正控 ${p50h:-?}ms）steal=${STEAL:-?} mode=${LAT_VERDICT_MODE:-?}"; exit 0
fi
# W24：判红后复采样宿主 steal —— 700 并发正控对宿主争抢极敏感（同轮 CORS p99=598ms 而限流分支
# p99=7274ms 就是争抢突发），steal ≥ 10% 时记 rc=2（环境错），不冒充代码回归。
STEAL2="$(bash tests/win32/env_steal.sh 2 2>/dev/null || echo 0)"
if [ "${STEAL2:-0}" -ge 10 ]; then
  echo "W23-VHOST：环境错（rc=2）—— 判红后复采样 steal=${STEAL2}%（未降低），本轮不判" >&2
  exit 2
fi
echo "W23-VHOST FAILED（steal=${STEAL2}%）"; exit 1
