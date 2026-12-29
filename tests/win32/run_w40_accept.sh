#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w40_accept.sh —— W40：队列满时 accept 不得被「钉住」
# ------------------------------------------------------------
# 背景（docs/W40_ACCEPT_STALL.md）：
#   旧实现在 accept 循环里 `px_pool_push_tmo(3000)`：队列满时**逐条等满 3 s** 才拒绝。
#   700 条待拒 ≈ 35 分钟不 accept ⇒ listen backlog(128) 打满 ⇒ 新连接连不上，
#   现场表现为「风暴之后服务粘住」。改为 accept 侧小预算（默认 20 ms）。
#
# 判据（相对，同一二进制只切 PX_ACCEPT_PUSH_TMO_MS；不比绝对时延 —— W29/W33 纪律）：
#   ① 两轮 `c=700 r=100` 的 ok 都 ≥ THR。THR：steal < 5% ⇒ 40000（池=32 的容量基线，
#      旧台架实测 ≈55000）；steal ≥ 5% ⇒ 同轮负控档 ok 的 1/2（同机自基准）。
#      M544 轮5 方案A · 2026-12-29 用户拍板（三类例外③）。判决本体在
#      tests/win32/w40_verdict.sh（纯数字，可夹具自测）；夹具 selftest_w40_steal.sh
#   ② 第二轮 ok ≥ 0.8×第一轮，且 elapsed ≤ 1.5×第一轮（「粘住」会让第二轮掉到 0）
#   ③ 确定性饱和段：另起一台默认档服务，连开 32(worker)+256(队列)+余量 条
#      「连上不发请求」的连接（px_serve timeout_ms=10000 ⇒ 每条钉住一个 worker 读请求；
#       余下的填满 256 入队槽）⇒ accept 侧入队必须超时 ⇒ 服务端日志
#      `accept-reject-queue-full` ≥ 1。
#      M519：原判据③ 读的是下面 700 并发风暴那轮的日志 —— CI 4 vCPU 上一轮 ok=70000 全服务完、
#      队列一次没顶满 ⇒ reject=0 假红（同代码另一轮 reject=2）。饱和段不靠时机：先占满再断言。
#   ④ 负控 `PX_ACCEPT_PUSH_TMO_MS=3000`：同档拒绝次数 ≤ 1（旋钮真的在起作用）
#
# 为什么跑 Linux 直跑而不是 wine：本项是**平台无关**的池/accept 逻辑，
#   Linux 直跑 3 分钟可重复；wine 的绝对数只作印迹（见 docs/W40 表）。
#   真机判据见 docs/W40_ACCEPT_STALL.md §6。
#
# 退出码：0 通过 / 1 不通过 / 2 环境错
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
. tests/win32/w40_verdict.sh   # 判据本体（纯数字，夹具可测）
OUT=tests/win32/build
mkdir -p "$OUT" tests/win32/probe/w40_site
printf 'hello w40\n' > tests/win32/probe/w40_site/index.html

command -v python3 >/dev/null 2>&1 || { echo "缺 python3（环境错）" >&2; exit 2; }
[ -x ./tools/px ] || { echo "缺 ./tools/px（环境错）" >&2; exit 2; }
command -v gcc >/dev/null 2>&1 || { echo "缺 gcc（环境错）" >&2; exit 2; }

echo "── ⓪ 量具自证：w40 判据夹具（selftest_w40_steal.sh）──────"
bash tests/win32/selftest_w40_steal.sh >"$OUT/w40_selftest.log" 2>&1 \
  || { echo "判据夹具自测失败（见 $OUT/w40_selftest.log）" >&2; tail -5 "$OUT/w40_selftest.log" >&2; exit 2; }
tail -1 "$OUT/w40_selftest.log"

echo "── 编译 w40_ka_server（本机原生）──────────────────────"
./tools/px build --no-quic tests/win32/probe/w40_ka_server.px >"$OUT/w40.build.log" 2>&1 \
  || { echo "编译失败（见 $OUT/w40.build.log）" >&2; tail -3 "$OUT/w40.build.log" >&2; exit 2; }
SRV=tests/win32/probe/build/w40_ka_server
[ -x "$SRV" ] || { echo "产物缺失：$SRV（环境错）" >&2; exit 2; }

port_busy() { (exec 3<>/dev/tcp/127.0.0.1/18107) 2>/dev/null && { exec 3>&-; return 0; }; return 1; }
port_busy && { echo "端口 18107 被占（环境错）" >&2; exit 2; }

start_srv() {  # $1=额外 env（可空） $2=日志
  env $1 "$SRV" >"$2" 2>&1 &
  SRV_PID=$!
  for _ in $(seq 1 40); do
    grep -q 'W40-KA-READY' "$2" 2>/dev/null && return 0
    sleep 0.2
  done
  echo "服务未就绪；日志：" >&2; tail -3 "$2" >&2; return 1
}
stop_srv() { [ -n "${SRV_PID:-}" ] && kill "$SRV_PID" 2>/dev/null; wait "$SRV_PID" 2>/dev/null; SRV_PID=""; }
trap 'stop_srv' EXIT

run_round() {   # $1=输出文件
  python3 tests/win32/probe/w40_ka_load.py 18107 700 100 >"$1" 2>&1
  cat "$1"
}
field() { sed -n "s/^.* $2=\([0-9.]*\).*$/\1/p" "$1" | head -1; }
steal_now() { echo "${W40_STEAL_FAKE:-$(bash tests/win32/env_steal.sh 2)}"; }

echo "── ① 默认档（accept 预算 20ms）两轮 ───────────────────"
start_srv "" "$OUT/w40_20ms.log" || exit 2
run_round "$OUT/w40_r1.txt"
run_round "$OUT/w40_r2.txt"
STEAL_A=$(steal_now)   # ① 两轮各跑完采一次 steal（3 条子门同 W19/W20/W21 先例）
REJ=$(grep -c 'accept-reject-queue-full' "$OUT/w40_20ms.log" || true)
stop_srv

echo "── ③ 饱和段（确定性：32 worker + 256 队列 + 余量 ⇒ 必拒）──"
start_srv "" "$OUT/w40_sat.log" || exit 2
python3 tests/win32/probe/w40_sat_conn.py 18107 340 3 >"$OUT/w40_sat.txt" 2>&1
cat "$OUT/w40_sat.txt"
SAT_OPENED=$(sed -n 's/^sat .* opened=\([0-9]*\).*$/\1/p' "$OUT/w40_sat.txt" | head -1)
REJ_SAT=$(grep -c 'accept-reject-queue-full' "$OUT/w40_sat.log" || true)
stop_srv

echo "── ④ 负控（PX_ACCEPT_PUSH_TMO_MS=3000 = 旧行为）一轮 ──"
start_srv "PX_ACCEPT_PUSH_TMO_MS=3000" "$OUT/w40_3000ms.log" || exit 2
run_round "$OUT/w40_neg.txt"
STEAL_B=$(steal_now)   # ④ 负控档跑完再采一次，取两次最大（2s 采样可能瞬时低估）
REJ_NEG=$(grep -c 'accept-reject-queue-full' "$OUT/w40_3000ms.log" || true)
stop_srv

OK1=$(field "$OUT/w40_r1.txt" ok); OK2=$(field "$OUT/w40_r2.txt" ok)
EL1=$(field "$OUT/w40_r1.txt" elapsed); EL2=$(field "$OUT/w40_r2.txt" elapsed)
OK_NEG=$(field "$OUT/w40_neg.txt" ok)
STEAL=$(( ${STEAL_A:-0} > ${STEAL_B:-0} ? ${STEAL_A:-0} : ${STEAL_B:-0} ))

echo
echo "PARSED ok1=$OK1 ok2=$OK2 elapsed1=$EL1 elapsed2=$EL2 reject_storm=$REJ reject_sat=$REJ_SAT sat_opened=$SAT_OPENED reject_neg=$REJ_NEG ok_neg=$OK_NEG"
echo "STEAL_A=$STEAL_A STEAL_B=$STEAL_B → STEAL=$STEAL"

fail=0
w40_verdict "${STEAL:-0}" "${OK_NEG:-0}" "${OK1:-0}" "${OK2:-0}" "${EL1:-0}" "${EL2:-999}" \
            "${SAT_OPENED:-0}" "${REJ_SAT:-0}" "${REJ_NEG:-9}" || fail=1

if [ "$fail" = 0 ]; then echo "W40 ACCEPT-STALL: PASS mode=$W40_MODE steal=$STEAL ok_neg=$OK_NEG thr=$W40_THR"; exit 0
else echo "W40 ACCEPT-STALL: FAIL mode=$W40_MODE steal=$STEAL ok_neg=$OK_NEG thr=$W40_THR"; exit 1; fi
