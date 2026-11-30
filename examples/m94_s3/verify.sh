#!/usr/bin/env bash
# ============================================================
# M94-S3 verify.sh —— 定时器并入调度循环验证门
# ------------------------------------------------------------
#   1) coro_timer_thr：20 协程各 sleep 2s，0.8s 窗口抓线程数 —— WORKERS=4
#      预期 5（4 worker + main），无独立 timer 线程（旧版 6）
#   2) coro_sleep_par 复跑：40 并发 sleep 总墙钟 ≈ max(120ms)（并入后精度保持）
#   3) m94_s2 抢占套件复绿（定时合并不破坏抢占轮转）
# 退出码：0=全 PASS；非 0=有失败。
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -u
cd "$(dirname "$0")/../.."
ROOT="$(pwd)"
PX="$ROOT/tools/px"
DIR="$ROOT/examples/m94_s3"
PASS=0 FAIL=0

chk() { # $1=名 $2=条件
    if [ "$2" = "0" ]; then echo "  PASS $1"; PASS=$((PASS+1)); else echo "  FAIL $1"; FAIL=$((FAIL+1)); fi
}

echo "── 1) 定时并入调度循环：线程 = 4worker+main+心跳（不许有独立 timer 线程）"
"$PX" build "$DIR/coro_timer_thr.px" >/dev/null 2>&1 || { echo "build fail"; exit 1; }
# M455（缺陷 1004 门面）：心跳线程常驻 ⇒ 基线 5 → 6。
#   判据不写死 6：要求「总数 ≤ 6 **且** 恰有 1 条 comm=gc-tick」——
#   若多出来的是**非心跳**线程（例如 timer 线程回归），仍会红；负控 [1b] 自证归属。
probe_thr() { # $1=PID → "<线程总数> <comm=gc-tick 条数>"
    local n=0 g=0 c
    for c in /proc/$1/task/*/comm; do
        [ -r "$c" ] || continue
        n=$((n + 1))
        grep -qx 'gc-tick' "$c" 2>/dev/null && g=$((g + 1))
    done
    echo "$n $g"
}
PX_CORO_WORKERS=4 "$DIR/build/coro_timer_thr" >/tmp/m94s3_1.out 2>&1 &
PID=$!
sleep 0.8
read -r THR GT <<< "$(probe_thr "$PID")"
wait $PID
RC=$?
grep -q "TIMER-THR DONE" /tmp/m94s3_1.out
chk "coro_timer_thr 完成（rc=$RC）" $?
echo "    （线程=$THR，其中 gc-tick=$GT；预期 4worker+main+1 = 6）"
[ -n "${THR:-}" ] && [ "$THR" -le 6 ] && [ "${GT:-0}" -eq 1 ]
chk "线程数收敛 THR=$THR ≤6 且恰 1 条 gc-tick（GT=$GT；无 timer 线程）" $?

# [1b] 负控：关掉 GC 心跳（PX_GC_MAX_INTERVAL_MS=0）⇒ 5 条、0 条 gc-tick
#   这一跑证明「+1 的那条线程确实是心跳」，而不是「把判据从 5 抬到 6」。
PX_GC_MAX_INTERVAL_MS=0 PX_CORO_WORKERS=4 "$DIR/build/coro_timer_thr" >/tmp/m94s3_1n.out 2>&1 &
PID=$!
sleep 0.8
read -r THR0 GT0 <<< "$(probe_thr "$PID")"
wait $PID
grep -q "TIMER-THR DONE" /tmp/m94s3_1n.out
chk "[1b] 负控：关心跳后仍完成" $?
[ "${THR0:-0}" -eq 5 ] && [ "${GT0:-1}" -eq 0 ]
chk "[1b] 负控：关心跳 ⇒ 线程=5 且 gc-tick=0（实测 THR=$THR0 GT=$GT0）" $?

echo "── 2) 并发 sleep 40 协程复跑（并入后精度 ≈ max 120ms）"
"$PX" build "$ROOT/examples/m93_s3/coro_sleep_par.px" >/dev/null 2>&1 || { echo "build fail"; exit 1; }
PX_CORO_WORKERS=8 timeout 40 "$ROOT/examples/m93_s3/build/coro_sleep_par" >/tmp/m94s3_2.out 2>&1
grep -q "CORO-SLEEP-PAR OK" /tmp/m94s3_2.out
chk "coro_sleep_par 并发 sleep（wall≈max）" $?

echo "── 3) 抢占套件复绿（m94_s2）"
timeout 200 "$ROOT/examples/m94_s2/verify.sh" >/tmp/m94s3_3.out 2>&1
grep -q "PASS=4 FAIL=0" /tmp/m94s3_3.out
chk "m94_s2 抢占套件复绿（rc=$?）" $?

echo "════════ M94-S3 verify：PASS=$PASS FAIL=$FAIL ════════"
[ "$FAIL" = "0" ]
