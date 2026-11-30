#!/usr/bin/env bash
# ============================================================
# M93-S2 verify.sh —— 帧协程内核（M:N）验证门
# ------------------------------------------------------------
# 内容：
#   1) coro_print.px    64 纯计算协程全部执行（PX_CORO_DIAG done 计数 = 64）
#   2) coro_many.px     1000 纯计算协程全部完成（done = 1000）
#   3) thr_count.px     spawn 128 → 进程线程数 ≤ worker+1（远小于 spawn 数）
#   4) coro_gc.px       spawn 500 × 高频对象分配 + PX_GC_THRESHOLD=4000
#                       （多轮并发 GC STW × 协程帧槽精确根）→ 500/500 无崩溃
#   5) 逃生舱：--c build thr_count → 线程数 = spawn+1（pthread 语义零变化）
# 退出码：0=全 PASS；非 0=有失败。
# 前置：仓库 tools/px + 最新 rtcache（含 coro.o，跑过任一 px build）。
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -u
cd "$(dirname "$0")/../.."
ROOT="$(pwd)"
PX="$ROOT/tools/px"
DIR="$ROOT/examples/m93_s2"
PASS=0 FAIL=0

# ── M404（缺陷 766）：池规模由**本门**决定，不由宿主机核数决定 ──
#   实测：coro worker 默认 = 在线 CPU 数（本机 16 vCPU ⇒ 16 worker ⇒ 峰值 17），
#   而本门阈值按 min(CPU,8)=8 建模（docs/CHANGELOG 口径）⇒ 16 核机器必红、≤8 核机器绿。
#   绝对数不得作判据（CRITERIA ②：环境指纹不是判据）⇒ 显式 pin，
#   此后 4 核 / 16 核 / 64 核机器上本门结果一致。
export PX_CORO_WORKERS=8

chk() { # $1=名 $2=条件
    if [ "$2" = "0" ] || [ "$2" = "1" ]; then
        [ "$2" = "0" ] && { echo "  PASS $1"; PASS=$((PASS+1)); } || { echo "  FAIL $1"; FAIL=$((FAIL+1)); }
    else
        echo "  FAIL $1 (条件异常: $2)"; FAIL=$((FAIL+1))
    fi
}

echo "── 1) 纯计算 spawn 64（全部执行 + 回收）"
"$PX" build "$DIR/coro_print.px" >/dev/null 2>&1 || { echo "build fail"; exit 1; }
PX_CORO_DIAG=1 timeout 20 "$DIR/build/coro_print" >/tmp/m93s2_1.out 2>/tmp/m93s2_1.diag
D=$(grep -c "done (f=" /tmp/m93s2_1.diag 2>/dev/null); S=$(grep -cE "^R[0-9]+=" /tmp/m93s2_1.out)
chk "coro_print 64 全部完成 (done=$D)" $([ "$D" = "64" ] && echo 0 || echo 1)
chk "coro_print 64 结果行 (R=$S)" $([ "$S" = "64" ] && echo 0 || echo 1)

echo "── 2) 纯计算 spawn 1000（全部完成）"
"$PX" build "$DIR/coro_many.px" >/dev/null 2>&1 || { echo "build fail"; exit 1; }
PX_CORO_DIAG=1 timeout 25 "$DIR/build/coro_many" >/tmp/m93s2_2.out 2>/tmp/m93s2_2.diag
D=$(grep -c "done (f=" /tmp/m93s2_2.diag 2>/dev/null)
chk "coro_many 1000 全部完成 (done=$D)" $([ "$D" = "1000" ] && echo 0 || echo 1)

echo "── 3) 线程数收敛（spawn 128 → worker+主 远小于 128；M455 后另有 1 条具名 gc-tick）"
"$PX" build "$DIR/thr_count.px" >/dev/null 2>&1 || { echo "build fail"; exit 1; }
# M455（缺陷 1004 门面）：心跳线程常驻 ⇒ 基线 9 → 10。
#   判据不写死 10：要求「总数 ≤ worker+主+1 **且** 恰有 1 条 comm=gc-tick」
#   ⇒ 以后谁再多起一条**非心跳**线程仍会红（负控见 [3b]）。
#   采样也改了两处（缺陷 1005）：① 直接读 $BP（pgrep -x 会跨工作树误采同名进程）；
#   ② 记**峰值**（原实现被最后一次读数覆盖）。
probe_thr() { # $1=PID → "<线程总数> <comm=gc-tick 条数>"
    local n=0 g=0 c
    for c in /proc/$1/task/*/comm; do
        [ -r "$c" ] || continue
        n=$((n + 1))
        grep -qx 'gc-tick' "$c" 2>/dev/null && g=$((g + 1))
    done
    echo "$n $g"
}
peak_thr() { # $1=PID  $2=上限秒数 → 回填 PEAK_N / PEAK_G
    PEAK_N=0; PEAK_G=0
    local _n _g
    for _ in $(seq 1 $(( $2 * 50 ))); do
        [ -d "/proc/$1" ] || break
        read -r _n _g <<< "$(probe_thr "$1")"
        [ -n "${_n:-}" ] && [ "$_n" -gt "$PEAK_N" ] && PEAK_N=$_n
        [ -n "${_g:-}" ] && [ "$_g" -gt "$PEAK_G" ] && PEAK_G=$_g
        sleep 0.02
    done
}
PX_CORO_WORKERS=8 "$DIR/build/thr_count" >/tmp/m93s2_3.out 2>&1 &
BP=$!
peak_thr "$BP" 15
wait $BP
chk "thr_count 峰值线程数=$PEAK_N（2 ≤ TH ≤ 10 = worker8+主+gc-tick；spawn=128）" \
    $([ "$PEAK_N" -ge 2 ] && [ "$PEAK_N" -le 10 ] && echo 0 || echo 1)
chk "thr_count 恰 1 条 gc-tick（峰值 gc-tick=$PEAK_G）" $([ "$PEAK_G" = "1" ] && echo 0 || echo 1)
# [3b] 负控：关掉心跳 ⇒ 基线回到 9 且 0 条 gc-tick（自证「多出来的那 1 条就是心跳」）
#   为什么要有它：只把 9 改成 10 是「放宽判据」；有这条才证明 +1 的归属。
PX_GC_MAX_INTERVAL_MS=0 PX_CORO_WORKERS=8 "$DIR/build/thr_count" >/tmp/m93s2_3b.out 2>&1 &
BP=$!
peak_thr "$BP" 15
wait $BP
chk "[3b] 负控：关心跳 ⇒ 峰值线程数=$PEAK_N =9 且 gc-tick=$PEAK_G =0" \
    $([ "$PEAK_N" = "9" ] && [ "$PEAK_G" = "0" ] && echo 0 || echo 1)

echo "── 4) spawn 500 × 高频对象分配 × 并发 GC（PX_GC_THRESHOLD=4000）"
"$PX" build "$DIR/coro_gc.px" >/dev/null 2>&1 || { echo "build fail"; exit 1; }
PX_GC_THRESHOLD=4000 PX_CORO_DIAG=1 timeout 50 "$DIR/build/coro_gc" >/tmp/m93s2_4.out 2>/tmp/m93s2_4.diag
RC=$?
D=$(grep -c "done (f=" /tmp/m93s2_4.diag 2>/dev/null)
chk "coro_gc 500 完成 (done=$D rc=$RC)" $([ "$D" = "500" ] && [ "$RC" = "0" ] && echo 0 || echo 1)

echo "── 5) C 轨逃生舱（--c fn_* spawn → pthread：线程 = spawn+1，另有 1 条 gc-tick）"
"$PX" build --c "$DIR/thr_count.px" >/dev/null 2>&1 || { echo "build fail"; exit 1; }
"$DIR/build/thr_count" >/tmp/m93s2_5.out 2>&1 &
BP=$!
# M455（缺陷 1005）：原实现每 100ms 用 pgrep 取一次、TH 被**最后一次**读数覆盖 ⇒
#   满载下 pgrep 慢一步就只剩 main+1（实测 TH=2 / 期望 129），而低负载同一份代码是 130。
#   现改为：读 $BP 本身 + 记**峰值** + 20ms 粒度；夹具 heavy() 末尾 sleep(400)
#   给 128 条线程一个共存窗口（C 轨每条线程活 ~1ms，没有窗口就只能靠运气）。
#   期望值的口径也修了（M455）：--c 产物同样挂心跳线程 ⇒ 总数 130，其中**非 gc-tick = 129**。
CMAX=0; CG=0
for _ in $(seq 1 500); do
    [ -d "/proc/$BP" ] || break
    _n=0; _g=0
    for _c in /proc/$BP/task/*/comm; do
        [ -r "$_c" ] || continue
        _n=$((_n + 1))
        grep -qx 'gc-tick' "$_c" 2>/dev/null && _g=$((_g + 1))
    done
    [ "$_n" -gt "$CMAX" ] && CMAX=$_n
    [ "$_g" -gt "$CG" ] && CG=$_g
    [ "$((CMAX - CG))" -ge 129 ] && break
    sleep 0.02
done
wait $BP
chk "C轨逃生舱 峰值线程数=$CMAX，其中非 gc-tick=$((CMAX - CG)) (=129, pthread 语义保留)" \
    $([ "$((CMAX - CG))" = "129" ] && echo 0 || echo 1)

echo "════════ M93-S2 verify：PASS=$PASS FAIL=$FAIL ════════"
[ "$FAIL" = "0" ]
