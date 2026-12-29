#!/usr/bin/env bash
# ============================================================
# tests/win32/selftest_w40_steal.sh —— W40 判据（方案A steal 闸）的夹具自测
# ------------------------------------------------------------
# 判据改了，就必须证明它「该红的还红、该绿的才绿」：
#   · 负控（steal=0 低 ok）必须仍判红 —— 否则等于把绝对口径悄悄废掉
#   · steal 高但相对不达标（recheck 那轮 36435/15400）必须仍判红 —— 方案A 不是放水
#   · ③④ 结构判据在 REL 档绝不放宽
#   · 边界值 5%（REL）/ 4%（ABS）、ok_neg 为 0 时不拿 0 当自基准
# 不起服务、全是纯数字夹具（调 w40_verdict），跑完 <1s。
# 退出码：0 全过 / 1 有断言失败 / 2 环境错
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
command -v awk >/dev/null 2>&1 || { echo "缺 awk（环境错）" >&2; exit 2; }
. tests/win32/w40_verdict.sh

fail=0; n=${CASE_N:-0}; npass=0
run_case() {  # <名> <期望rc> <期望mode> <steal> <ok_neg> <ok1> <ok2> <el1> <el2> <sat> <rsat> <rneg>
  local name="$1" erc="$2" emode="$3"; shift 3
  local out rc gotmode
  out=$(w40_verdict "$@"); rc=$?
  gotmode=$(printf '%s\n' "$out" | sed -n 's/^W40 VERDICT mode=\([A-Z]*\).*/\1/p' | head -1)
  n=$(( n + 1 ))
  if [ "$rc" = "$erc" ] && [ "$gotmode" = "$emode" ]; then
    echo "  ✅ $name（rc=$rc mode=$gotmode）"; npass=$(( npass + 1 ))
  else
    echo "  ❌ $name：rc=$rc（期望 $erc）mode=$gotmode（期望 $emode）"
    printf '%s\n' "$out" | sed 's/^/      /'
    fail=1
  fi
}

echo "── 负控：steal=0 时仍按绝对 40000 判红（不放松）──────────"
run_case "F1 steal=0 低 ok（recheck 实数）" 1 ABS 0 70000 36435 15400 107.2 36.9 340 52 0

echo "── 正控：steal=0 正常档按原口径过 ────────────────────────"
run_case "F2 steal=0 高 ok" 0 ABS 0 70000 68600 68759 100 80 340 52 0

echo "── 负控：steal 高但相对不达标 ⇒ 仍红（方案A 不放水）──────"
run_case "F3 steal=10 ok1=52% ok2=22%（recheck 实数）" 1 REL 10 70000 36435 15400 107.2 36.9 340 52 0

echo "── 正控：steal 高 + 相对达标 ⇒ 绿（REL）───────────────────"
run_case "F4 steal=10 ok1=98% ok2=98%" 0 REL 10 70000 68600 68759 100 80 340 52 0

echo "── 边界：恰好 50% ⇒ 过 ────────────────────────────────────"
run_case "F5 steal=10 ok=35000（=0.5×70000）" 0 REL 10 70000 35000 35000 100 100 340 52 0

echo "── 结构判据在 REL 档不放宽 ────────────────────────────────"
run_case "F6 steal=10 reject_sat=0" 1 REL 10 70000 68600 68759 100 80 340 0 0
run_case "F7 steal=10 reject_neg=5" 1 REL 10 70000 68600 68759 100 80 340 52 5

echo "── steal 阈值边界：5 ⇒ REL · 4 ⇒ ABS ─────────────────────"
run_case "F8 steal=5（边界）" 0 REL 5 70000 35000 35000 100 100 340 52 0
run_case "F9 steal=4（边界）" 1 ABS 4 70000 35000 35000 100 100 340 52 0

echo "── 负控档没数（ok_neg=0）⇒ 不拿 0 当自基准，退回 ABS ─────"
run_case "F10 steal=10 ok_neg=0 ok=1" 1 ABS 10 0 1 1 100 100 340 52 0

echo "── ② 在 REL 档仍管用：ok2 掉到 0.58×ok1 ⇒ 红 ──────────────"
run_case "F11 steal=10 ok1=68600 ok2=40000" 1 REL 10 70000 68600 40000 100 90 340 52 0

echo
if [ "$fail" = 0 ]; then echo "selftest_w40_steal: ALL PASS ($npass/$n)"; else echo "selftest_w40_steal: FAILED ($npass/$n)"; fi
exit "$fail"
