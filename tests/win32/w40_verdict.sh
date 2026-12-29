#!/usr/bin/env bash
# ============================================================
# tests/win32/w40_verdict.sh —— W40 判据（纯数字，共用一处）
# ------------------------------------------------------------
# 为什么单独抽出：W40 的判决要看「宿主 steal」，而 steal 采样没法在夹具里真起风暴；
#   把判决段做成**纯函数**（只吃 9 个数字，不起服务），才能被 selftest_w40_steal.sh
#   用已知答案的夹具逐条验证（含负控）。判据写两处 = 迟早对不上。
# 口径（M544 轮5 · 方案A · 2026-12-29 用户拍板 · 三类例外③）：
#   ① 两轮 ok ≥ THR
#        steal < 5%  → THR = 40000（旧台架绝对指纹，原样不动）
#        steal ≥ 5%  → THR = ok_neg / 2（**同轮负控档 ok** 为自基准，相对口径）
#        负控档 ok < 1000 时不算自基准（拿 0 当基准会让 ① 恒真）→ 退回 ABS
#   ② 第二轮不粘住：ok2 ≥ 0.8×ok1 且 elapsed2 ≤ 1.5×elapsed1（不变）
#   ③ 结构判据（饱和段连满 ≥289 / reject_sat ≥1）不变
#   ④ 负控旋钮（reject_neg ≤1）不变
# 用法：. tests/win32/w40_verdict.sh
#       w40_verdict <steal%> <ok_neg> <ok1> <ok2> <el1> <el2> <sat_opened> <rej_sat> <rej_neg>
#   返回 0 全过 / 1 有红；同时设置全局 W40_MODE(ABS|REL) 与 W40_THR
# ============================================================

w40_verdict() {
  local steal="${1:-0}" ok_neg="${2:-0}" ok1="${3:-0}" ok2="${4:-0}"
  local el1="${5:-0}" el2="${6:-999}" sat="${7:-0}" rsat="${8:-0}" rneg="${9:-9}"
  local mode thr fail=0 tag el_ok

  if [ "$steal" -ge 5 ] && [ "$ok_neg" -ge 1000 ]; then
    mode=REL; thr=$(( ok_neg / 2 ))
  else
    mode=ABS; thr=40000
  fi
  W40_MODE="$mode"; W40_THR="$thr"
  tag="mode=$mode steal=${steal}% ok_neg=${ok_neg} thr=${thr}"

  if [ "$ok1" -ge "$thr" ] && [ "$ok2" -ge "$thr" ]; then
    echo "  PASS ① 两轮 ok ≥ $thr（$tag）"
  else
    echo "  FAIL ① 两轮 ok ≥ $thr（$tag） ok1=$ok1 ok2=$ok2"; fail=1
  fi

  el_ok=$(awk "BEGIN{print (${el2} <= ${el1} * 1.5) ? 1 : 0}")
  if [ "$ok2" -ge $(( ok1 * 8 / 10 )) ] && [ "$el_ok" = 1 ]; then
    echo "  PASS ② 第二轮不粘住（ok2=$ok2 ok1=$ok1 el1=$el1 el2=$el2）"
  else
    echo "  FAIL ② 第二轮不粘住（ok2=$ok2 ok1=$ok1 el1=$el1 el2=$el2）"; fail=1
  fi

  if [ "$sat" -ge 289 ]; then
    echo "  PASS ③前提 饱和段连满 289 条（sat_opened=$sat）"
  else
    echo "  FAIL ③前提 饱和段连满 289 条（sat_opened=$sat）"; fail=1
  fi

  if [ "$rsat" -ge 1 ]; then
    echo "  PASS ③ 走到队列满拒绝路径（饱和段 reject_sat=$rsat）"
  else
    echo "  FAIL ③ 走到队列满拒绝路径（reject_sat=$rsat）"; fail=1
  fi

  if [ "$rneg" -le 1 ]; then
    echo "  PASS ④ 负控旋钮生效（reject_neg=$rneg）"
  else
    echo "  FAIL ④ 负控旋钮生效（reject_neg=$rneg）"; fail=1
  fi

  echo "W40 VERDICT mode=$mode steal=$steal ok_neg=$ok_neg thr=$thr fail=$fail"
  return "$fail"
}
