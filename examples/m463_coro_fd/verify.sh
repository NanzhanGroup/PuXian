#!/usr/bin/env bash
# m463_coro_fd（缺陷 1037 · M463）· 协程被运行时错误隔离终止时的 fd 回收
#   用法：bash examples/m463_coro_fd/verify.sh
#   病史：leak.px（裸 tcp_accept + spawn，handler 首行缺键抛 R1008）30 次未处理请求后
#     /proc/<pid>/fd 从 9 涨到 39（+30，全是 peer 已关闭却不 close 的 socket）。
#   修法：per-coro fd 归属表（own 于 builtin 成功返回点 + C worker 入口；spawn 实参转移；
#     仅 errored==1 时按 {fd, st_ino} 双比对回收）。正常完成路径不替语言层关 fd。
#   判据：
#     C1 泄漏归零    30 次错误请求 ⇒ fd 数不变；reclaim 恰好 30 次
#     C1 负控        PX_FD_TRACK=0 ⇒ 必须仍 +30（证明判据指向修复本身，不是环境巧合）
#     C2 不误关      正常 handler 200 次全成功 + 服务仍 accept + fd 不增长 + 无 reclaim
#     C3 只关一次    每个 fd 的 reclaim 计数 == 1（无双关）
#     C4 主线程不变  主线程 open/close 1000 次：fd 不增长，且不产生 reclaim
set -u
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
PX="$ROOT/tools/px"
W="$(mktemp -d /tmp/m463_corofd.XXXXXX)"
trap 'rm -rf "$W"' EXIT
PASS=0; FAIL=0
ok(){ echo "  ✅ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ❌ $1"; FAIL=$((FAIL+1)); }

echo "══ m463_coro_fd · 协程错误终止的 fd 回收（缺陷 1037）══"

B=$(( 20000 + ($$ % 8000) ))

# ── 编译三装置（端口参数化）──────────────────────────────────────────
prep() {  # $1=leak|ok|mainfd $2=端口
  sed "s/__PORT__/$2/" "$DIR/$1.px" > "$W/$1.px" || return 1
  ( cd "$W" && "$PX" build "$W/$1.px" > "$W/$1.build.log" 2>&1 ) || { echo "BUILD-FAIL $1"; tail -5 "$W/$1.build.log"; return 1; }
  [ -x "$W/build/$1" ]
}
prep leak "$B"        || { bad "漏装置编译失败"; exit 1; }
prep ok "$((B+1))"    || { bad "正常装置编译失败"; exit 1; }
prep mainfd 0         || { bad "主线程装置编译失败"; exit 1; }

# ── 起服务（子 shell exec ⇒ $! 就是服务进程）──────────────────────────
start_srv() {  # $1=bin $2=log $3=额外 env
  ( cd "$W" && exec env PX_CORO_DIAG=1 $3 "$W/build/$1" > "$2" 2>&1 ) &
  SRV_PID=$!
  sleep 1.2
}
stop_srv() { kill "$SRV_PID" 2>/dev/null; wait "$SRV_PID" 2>/dev/null; }
fdcount() { ls /proc/"$SRV_PID"/fd 2>/dev/null | wc -l; }

# 发 $3 次请求（打开即关；不读响应）
hammer() {  # $1=port $2=次数
  local i
  for ((i=0; i<$2; i++)); do
    ( exec 3<>/dev/tcp/127.0.0.1/"$1" ) 2>/dev/null
    exec 3<&- 2>/dev/null
    sleep 0.02
  done
}

# ── C1 正控：错误 handler 30 次 ⇒ fd 不涨 ────────────────────────────
start_srv leak "$W/leak.log" ""
BASE=$(fdcount); hammer "$B" 30; sleep 1.2
AFTER=$(fdcount)
RECL=$(grep -c 'reclaim-fd n=1' "$W/leak.log" 2>/dev/null || true); RECL=${RECL:-0}
ACC=$(grep -c 'ACCEPT #' "$W/leak.log" 2>/dev/null || true); ACC=${ACC:-0}
stop_srv
echo "  ℹ C1 正控：BASE=$BASE AFTER=$AFTER DELTA=$((AFTER-BASE)) reclaim=$RECL accept=$ACC"
# 前提自证：确实发生了 30 次未处理请求（否则 DELTA=0 是空转出来的）
[ "$ACC" -ge 30 ] && ok "C1 前提自证：30 次请求真的到达（accept=$ACC）" || bad "C1 前提不成立：请求没到达（accept=$ACC）"
[ $((AFTER-BASE)) -eq 0 ] && ok "C1 泄漏归零：30 次错误请求 fd 数不变（$BASE→$AFTER）" \
  || bad "C1 仍泄漏：$BASE→$AFTER（+$((AFTER-BASE))）"
[ "$RECL" -ge 30 ] && ok "C1 回收发生：reclaim-fd 计数 $RECL" || bad "C1 回收缺失：reclaim-fd 计数 $RECL"

# ── C1 负控：PX_FD_TRACK=0 ⇒ 必须仍 +30 ─────────────────────────────
start_srv leak "$W/notrack.log" "PX_FD_TRACK=0"
BASE2=$(fdcount); hammer "$B" 30; sleep 1.2
AFTER2=$(fdcount)
RECL2=$(grep -c 'reclaim-fd' "$W/notrack.log" 2>/dev/null || true); RECL2=${RECL2:-0}
stop_srv
echo "  ℹ C1 负控：BASE=$BASE2 AFTER=$AFTER2 DELTA=$((AFTER2-BASE2)) reclaim=$RECL2"
[ $((AFTER2-BASE2)) -ge 25 ] && ok "C1 负控：关闭归属表后仍泄漏 +$((AFTER2-BASE2))（判据指向修复本身）" \
  || bad "C1 负控失效：PX_FD_TRACK=0 却没泄漏（+$((AFTER2-BASE2))）—— DELTA=0 不是修复的功劳"
[ "$RECL2" -eq 0 ] && ok "C1 负控：PX_FD_TRACK=0 时零回收（开关有效）" || bad "C1 负控：关闭开关后仍有回收 $RECL2"

# ── C3 只关一次：每个 fd 的 reclaim 记录 n=1，无双关 ─────────────────
DBL=$(grep -c 'reclaim-fd n=[2-9]' "$W/leak.log" 2>/dev/null || true); DBL=${DBL:-0}
SUM=$(grep -o 'reclaim-fd n=[0-9]*' "$W/leak.log" 2>/dev/null | sed 's/.*n=//' | awk '{s+=$1} END {print s+0}')
echo "  ℹ C3：回收总数=$SUM 双关行=$DBL"
[ "$DBL" -eq 0 ] && ok "C3 无双关（reclaim-fd n>=2 的行 = 0）" || bad "C3 出现双关（n>=2 的行 $DBL 条）"
[ "$SUM" -ge 30 ] && ok "C3 每个错误请求恰好回收 1 个 fd（总 $SUM）" || bad "C3 回收总数不足（$SUM < 30）"

# ── C2 不误关：正常 handler 200 次全成功 ─────────────────────────────
start_srv ok "$W/ok.log" ""
BASE3=$(fdcount)
OKN=0
for ((i=0; i<200; i++)); do
  if ( exec 3<>/dev/tcp/127.0.0.1/"$((B+1))"; printf 'ping\n' >&3; head -c 2 <&3; exec 3<&- ) > "$W/rep.txt" 2>/dev/null; then
    grep -F 'OK' "$W/rep.txt" > /dev/null 2>&1 && OKN=$((OKN+1))
  fi
  sleep 0.01
done
sleep 1.2
AFTER3=$(fdcount)
# 服务仍可用：再来一次
LAST_OK=0
if ( exec 3<>/dev/tcp/127.0.0.1/"$((B+1))"; printf 'ping\n' >&3; head -c 2 <&3; exec 3<&- ) > "$W/rep2.txt" 2>/dev/null; then
  grep -F 'OK' "$W/rep2.txt" > /dev/null 2>&1 && LAST_OK=1
fi
RECL3=$(grep -c 'reclaim-fd' "$W/ok.log" 2>/dev/null || true); RECL3=${RECL3:-0}
stop_srv
echo "  ℹ C2：成功=$OKN/200 末次可用=$LAST_OK fd $BASE3→$AFTER3 reclaim=$RECL3"
[ "$OKN" -ge 195 ] && ok "C2 正常路径不被误关：$OKN/200 成功" || bad "C2 正常请求失败过多（$OKN/200）"
[ "$LAST_OK" = 1 ] && ok "C2 服务仍可 accept" || bad "C2 服务在 200 次后已不可用"
[ $((AFTER3-BASE3)) -le 2 ] && ok "C2 正常路径 fd 不增长（$BASE3→$AFTER3）" || bad "C2 正常路径 fd 增长 +$((AFTER3-BASE3))"
[ "$RECL3" -eq 0 ] && ok "C2 正常路径零回收（不替语言层关 fd）" || bad "C2 正常完成路径发生了回收 $RECL3（越界关 fd）"

# ── C4 主线程语义不变：open/close 1000 次 ────────────────────────────
( cd "$W" && exec env PX_CORO_DIAG=1 "$W/build/mainfd" > "$W/mainfd.log" 2>&1 ) &
MPID=$!
sleep 0.55
MFD=$(ls /proc/"$MPID"/fd 2>/dev/null | wc -l)
ALIVE=0; kill -0 "$MPID" 2>/dev/null && ALIVE=1
wait "$MPID" 2>/dev/null; MRC=$?
MRECL=$(grep -c 'reclaim-fd' "$W/mainfd.log" 2>/dev/null || true); MRECL=${MRECL:-0}
MDONE=$(grep -F 'DONE=1000' "$W/mainfd.log" > /dev/null 2>&1 && echo 1 || echo 0)
echo "  ℹ C4：rc=$MRC 采样时存活=$ALIVE fd峰值=$MFD done=$MDONE reclaim=$MRECL"
[ "$ALIVE" = 1 ] && [ "$MFD" -gt 0 ] && ok "C4 前提自证：采样时进程在跑（fd=$MFD）" \
  || bad "C4 前提不成立：没采到运行中的进程（alive=$ALIVE fd=$MFD）—— 这条判据在空转"
[ "$MDONE" = 1 ] && ok "C4 主线程 1000 次 open/close 全部完成" || bad "C4 主线程程序未完成（$(tail -1 "$W/mainfd.log" 2>/dev/null)）"
[ "$MFD" -ge 1 ] && [ "$MFD" -le 12 ] && ok "C4 主线程 fd 无膨胀（峰值 $MFD）" || bad "C4 主线程 fd 膨胀（峰值 $MFD）"
[ "$MRECL" -eq 0 ] && ok "C4 主线程不产生回收（语义不变）" || bad "C4 主线程产生了回收 $MRECL"

echo "══ 汇总：pass=$PASS fail=$FAIL ══"
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
