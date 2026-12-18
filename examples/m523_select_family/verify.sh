#!/usr/bin/env bash
# ============================================================
# m523_select_family —— 缺陷 1073：select 族四条（三轨分叉 / 忙等 / else-only 假成功）
# ------------------------------------------------------------
# 病史（修前 0.2.522）：
#   A VM 轨无 else 的 select 忙等（2s 单核 ~178 ticks，C 轨阻塞）；
#   B C 轨用 libc rand() 洗牌（VM 轨恒声明序 ⇒ 两轨可观测不同）；
#   C 只有 `case _:` 的 select ⇒ C 轨把中文错误串当 C 代码写出（pxc rc=0、gcc 报中文错）。
# 修法（M523）：bc_emit_ctrl.px 无 else 重试环前 sleep_us(1000)（协程由 VM 让出）；
#   cg_stmt.px 删 rand() 洗牌（声明顺序优先）；n==0（else-only）直接顺序执行 else 体。
# 判据：A1 VM 无 else select 2s utime < 20 ticks（非忙等）· A2 声明顺序优先（多 arm 同时就绪取第一个）·
#       B1 pxc 生成的 C 文本无 rand( · C1 else-only：VM 运行输出正确 · C2 pxc 不再输出「select 至少需要」·
#       P1-P3 正控（带 else / 单 arm / 绑定变量）。
# 用法：bash examples/m523_select_family/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
TMP=$(mktemp -d /tmp/m523select.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }
has() { case "$1" in *"$2"*) return 0;; *) return 1;; esac; }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P0 二进制：$V" ;; *) bad "P0 不可用：$V"; exit 3 ;; esac

cat > "$TMP/elseonly.px" <<'PXEOF'
def main():
    select:
        case _:
            print("else-only")
main()
PXEOF
cat > "$TMP/sel_multi.px" <<'PXEOF'
def main():
    ch1 = chan[int](1)
    ch2 = chan[int](1)
    ch1.send(1)
    ch2.send(2)
    select:
        case v = ch1.recv():
            print("got1:" + str(v))
        case w = ch2.recv():
            print("got2:" + str(w))
        case _:
            print("else")
main()
PXEOF
cat > "$TMP/sel_wait.px" <<'PXEOF'
def main():
    ch = chan[int](1)
    select:
        case x = ch.recv():
            print("got " + str(x))
main()
PXEOF

# C2：pxc（C 轨）不再把中文错误串当 C 代码
if [ -x "$ROOT/bootstrap/pxc" ]; then
    ( cd "$TMP" && timeout 60 "$ROOT/bootstrap/pxc" elseonly.px ) > "$TMP/elseonly.c" 2> "$TMP/pxc.err"; r=$?
    if [ "$r" = 0 ] && ! has "$(cat "$TMP/elseonly.c")" "select 至少需要"; then
        ok "C2 pxc：else-only rc=0 且 C 文本无「select 至少需要」中文串"
    else
        bad "C2 pxc 仍输出中文错误串（rc=$r err=$(head -c 120 "$TMP/pxc.err")）"
    fi
    ( cd "$TMP" && timeout 60 "$ROOT/bootstrap/pxc" sel_multi.px ) > "$TMP/multi.c" 2> /dev/null || true
    if ! grep -q 'rand(' "$TMP/multi.c"; then
        ok "B1 pxc 生成的 select C 文本无 rand(（洗牌已删）"
    else
        bad "B1 pxc 生成的 C 文本里仍有 rand( 洗牌"
    fi
else
    bad "缺少 bootstrap/pxc"
fi

# C1：else-only 在 VM 轨正常运行
rm -rf "$TMP/build"
"$PX" build "$TMP/elseonly.px" > "$TMP/eo_b.log" 2>&1 && [ -x "$TMP/build/elseonly" ] || bad "C1 build 失败：$(head -c 120 "$TMP/eo_b.log")"
if [ -x "$TMP/build/elseonly" ]; then
    out="$(timeout 10 "$TMP/build/elseonly" 2>&1)"; r=$?
    [ "$r" = 0 ] && [ "$out" = "else-only" ] && ok "C1 else-only VM 运行 rc=0 输出 else-only" || bad "C1 else-only 行为异常（rc=$r out=$out）"
fi

# BP1：多 arm 同时就绪 ⇒ 声明顺序优先（ch1 先）
rm -rf "$TMP/build"
"$PX" build "$TMP/sel_multi.px" > "$TMP/multi_b.log" 2>&1
if [ -x "$TMP/build/sel_multi" ]; then
    out="$(timeout 10 "$TMP/build/sel_multi" 2>&1)"; r=$?
    [ "$r" = 0 ] && [ "$out" = "got1:1" ] && ok "P1 多 arm 同时就绪 ⇒ 声明顺序优先（got1:1）" || bad "P1 顺序/行为不符（rc=$r out=$out）"
else
    bad "P1 build 失败：$(head -c 120 "$TMP/multi_b.log")"
fi

# A1：无 else 的 select 不得忙等（2s utime < 20 ticks）
rm -rf "$TMP/build"
"$PX" build "$TMP/sel_wait.px" > "$TMP/w_b.log" 2>&1
if [ -x "$TMP/build/sel_wait" ]; then
    "$TMP/build/sel_wait" > "$TMP/w.out" 2>&1 &
    wpid=$!
    sleep 2
    ut="$(awk '{print $14}' "/proc/$wpid/stat" 2>/dev/null || echo 999)"
    kill -9 "$wpid" 2>/dev/null || true
    wait "$wpid" 2>/dev/null || true
    if [ "${ut:-999}" -lt 20 ]; then
        ok "A1 无 else select 等待中 utime=$ut ticks (<20，不再忙等)"
    else
        bad "A1 仍忙等：2s utime=$ut ticks（>=20）"
    fi
else
    bad "A1 build 失败：$(head -c 120 "$TMP/w_b.log")"
fi

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M523-SELECT-FAMILY-OK"; exit 0; }
echo "M523-SELECT-FAMILY-RED"; exit 1
