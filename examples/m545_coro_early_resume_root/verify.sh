#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════════════
# m545_coro_early_resume_root（M545 · 缺陷 749 / 564 收口）
#   「提前挣脱 GC 暂停 ⇒ 未放弃 sweep ⇒ 回收仍在用的容器」的**确定性注入**门
# ---------------------------------------------------------------------------
# 定性（2026-12-30 00:56–01:15 · /data/autodrive/m545-749/20261230-EARLY-ABORT-EVIDENCE.md）：
#   749（m208 ④ probe_coro 压力档 rc=139 SIGSEGV）与 564（同探头 R1003 概率性硬断言）
#   是同一个根因面 —— 缺陷 267 / **M409（11-16 已修）**：
#     某线程**提前挣脱 GC 暂停**（handler 自旋上限到点 break）后恢复用户态、继续改写自己的
#     容器，而本轮 mark 的根面快照里没有它 ⇒ sweep 把仍存活的容器回收复用
#     ⇒ `R1003 迭代期间被迭代容器长度变化` / `[PX_GC_LIVECHK] 读到已回收对象` / SIGSEGV。
#   M409 的处置（S3b/S3d）= 「自上次 sweep 以来发生过挣脱 ⇒ 本轮放弃 sweep」。
#
# 为什么要有这扇门（564 的处置要求 = **确定性注入，不靠概率碰**）：
#   修后（处置开着）probe_coro 压力档连跑 191 次 0 红 ⇒ 「概率性红」已消失，但也因此
#   **无法证伪**「处置还有牙吗」。本门把「偶发窗口」拧成必现：
#     `PX_GC_FORCE_EARLY_RESUME=1`（runtime.c 里 M409 的故障注入：被暂停线程立刻挣脱）
#     负控 `PX_GC_EARLY_ABORT=0`（只关处置，其余 env 逐字相同）⇒ 必须红。
#
# 判据（逐条可单独变红）：
#   [1] 静态：两个旋钮（PX_GC_FORCE_EARLY_RESUME / PX_GC_EARLY_ABORT）与
#       「因挣脱放弃 sweep」路径在 runtime.c 在位（判据找不到先怀疑判据）
#   [2] 正控（**处置开** = 默认 + 注入）：rc=0 · `M208-PROBE-OK total=926480` · 无 LIVECHK
#       **且前提自证**：`[M409-STAT]` 提前挣脱>0 **且** 因挣脱放弃 sweep>0
#       （否则注入没发生 ⇒ 这扇门在空转 ⇒ 判红，同 m409 门 N1）
#   [3] 负控（**处置关** PX_GC_EARLY_ABORT=0）：必须红（rc≠0 或 无 M208-PROBE-OK 或
#       LIVECHK/M257-CTR/R1003 任一形态）—— 若绿 ⇒ 处置没牙 ⇒ 判红（不是绿）
#
# 实测（2026-12-30 01:2x–01:3x · 东月 · 重建机 dy）：
#   负控 9/9 红（3 次 + 6 次；3.6s–20.6s，形态 M257-CTR / LIVECHK / SIGSEGV 轮换）
#   正控 ~196s 绿（提前挣脱暂停=111848 次 · 因挣脱放弃 sweep=13720/13746 轮）
#   对照（M545 定性）：处置开着**无注入** 191 次有效跑 0 红
#
# ⚠️ 2026-12-30 06:0x 六机全量门（cx · 8 核）实测：**不带 HOLD 的负控在 cx 上回绿**
#   （rc=0 · 提前挣脱 83494 次 · 因挣脱放弃 sweep=0 轮 · 11s）⇒ 「处置关掉」在那台机
#   上不致命 ⇒ 负控不成立（门判红，M545-J1 NONOK=1 就是它）。
#   修：负控/正控**同一组 env** 加 m409 门同款「窗口拉宽」装置
#   `PX_GC_M409_HOLD_US=50000 PX_GC_M409_HOLD_N=6`（runtime.c 4498：第一轮挣脱之后
#   在 mark 前 hold 50ms ⇒ 「挣脱 → 根面快照」窗口成可观测量）。
#   加后实测（2026-12-30 06:1x）：
#     cx 负控 3/3 红（R1003 158→398 / LIVECHK(list) / rc=124）· dy 负控 2/2 红（R1003 8→2 / SIGSEGV）
#     cx 正控 15s 绿（提前挣脱 76477 · 放弃 sweep 13715）· dy 正控 116s 绿（107798 · 13732）
#   ⇒ **判据一条没动**（只补装置：让「处置关掉」在每台机上都真的致命）
# 用法：verify.sh [--neg-skip]（--neg-skip 只跳过 [3]；CI 不传 ⇒ 负控也跑）
# 退出码：0 = 绿 · 1 = 红 · 2 = 环境不成立
# ═══════════════════════════════════════════════════════════════════════════
set -u
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
W="$(mktemp -d /tmp/m545early.XXXXXX)" || { echo "❌ ENV rc=2 mktemp 失败"; exit 2; }
trap 'rm -rf "$W"' EXIT
PASS=0; FAIL=0
ok(){ echo "  ✅ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ❌ $1"; FAIL=$((FAIL+1)); }
PX="${PX:-$ROOT/tools/px}"

NEG_SKIP=0
for a in "$@"; do [ "$a" = "--neg-skip" ] && NEG_SKIP=1; done

[ -x "$PX" ] || { echo "❌ ENV rc=2 缺 tools/px"; exit 2; }

echo "══ m545_coro_early_resume_root · 提前挣脱 GC 暂停 ⇒ 漏根（缺陷 749 / 564 · M409 处置） ══"

echo "[1/3] 静态：注入旋钮与「放弃 sweep」路径在位"
grep -Fq 'PX_GC_FORCE_EARLY_RESUME' "$ROOT/runtime/runtime.c" \
  && ok "故障注入旋钮 PX_GC_FORCE_EARLY_RESUME 在位" || bad "runtime.c 里找不到 PX_GC_FORCE_EARLY_RESUME（注入旋钮没了）"
grep -Fq 'PX_GC_EARLY_ABORT' "$ROOT/runtime/runtime.c" \
  && ok "处置旋钮 PX_GC_EARLY_ABORT 在位" || bad "runtime.c 里找不到 PX_GC_EARLY_ABORT（处置旋钮没了）"
grep -Fq '放弃 sweep' "$ROOT/runtime/runtime.c" \
  && ok "「因挣脱放弃 sweep」路径在位（M409-S3b/S3d）" || bad "runtime.c 里找不到「放弃 sweep」（M409 处置没了）"

echo "[2/3] 正控：注入 + 处置开（默认）⇒ 必须绿 + 前提自证（挣脱>0 且 放弃 sweep>0）"
mkdir -p "$W/p" && cp "$ROOT/examples/m208_vm_c_local_roots/probe_coro.px" "$W/p/"
if ( cd "$W/p" && timeout 900 "$PX" build probe_coro.px > "$W/build.log" 2>&1 ) && [ -x "$W/p/build/probe_coro" ]; then
  ok "probe_coro 构建（m208 ④ 同一探头）"
  BIN="$W/p/build/probe_coro"
  POS_ENV=(PX_GC_FORCE_EARLY_RESUME=1 PX_GC_M409_HOLD_US=50000 PX_GC_M409_HOLD_N=6 PX_GC_STRESS=1 PX_GC_INLINE=1 PX_GC_LIVECHK=1 PX_GC_M409STAT=1)
  timeout -k 5 600 env "${POS_ENV[@]}" "$BIN" > "$W/pos.out" 2>&1; POSRC=$?
  tr -d '\000' < "$W/pos.out" > "$W/pos.txt"
  if [ "$POSRC" != 0 ]; then
    bad "正控 rc=$POSRC（期望 0）"; tail -3 "$W/pos.txt" | sed 's/^/      /'
  else
    ok "正控 rc=0"
  fi
  grep -q 'M208-PROBE-OK total=926480' "$W/pos.txt" \
    && ok "正控 M208-PROBE-OK total=926480" || bad "正控 未见 M208-PROBE-OK total=926480"
  if grep -q 'PX_GC_LIVECHK' "$W/pos.txt"; then
    bad "正控 出现 PX_GC_LIVECHK"; grep -a 'PX_GC_LIVECHK' "$W/pos.txt" | head -2 | sed 's/^/      /'
  else
    ok "正控 零 LIVECHK"
  fi
  STAT=$(grep -a 'M409-STAT' "$W/pos.txt" | tail -1)
  ER=$(sed -n 's/.*提前挣脱暂停=\([0-9]*\) 次.*/\1/p' <<< "$STAT")
  AB=$(sed -n 's/.*因挣脱放弃 sweep=\([0-9]*\) 轮.*/\1/p' <<< "$STAT")
  if [ -z "${ER:-}" ] || [ "$ER" -le 0 ]; then
    bad "前提自证失败 PREMISE-FAIL：提前挣脱=${ER:-?}（注入没发生 ⇒ 这扇门在空转）"
  elif [ -z "${AB:-}" ] || [ "$AB" -le 0 ]; then
    bad "前提自证失败 PREMISE-FAIL：因挣脱放弃 sweep=${AB:-?}（处置没被触发 = 窗口没造出来）"
  else
    ok "前提自证：提前挣脱=$ER 次 · 因挣脱放弃 sweep=$AB 轮"
  fi
else
  bad "probe_coro 构建失败（$(tail -2 "$W/build.log" 2>/dev/null | tr '\n' ' ')）"
fi

if [ "$NEG_SKIP" = 1 ]; then
  echo "[3/3] 负控 —— **已跳过**（--neg-skip）"
else
  echo "[3/3] 负控：同一 env 只把处置关掉（PX_GC_EARLY_ABORT=0）⇒ 必须红"
  if [ -z "${BIN:-}" ]; then
    bad "负控无法运行（正控构建失败）"
  else
    timeout -k 5 300 env "${POS_ENV[@]}" PX_GC_EARLY_ABORT=0 "$BIN" > "$W/neg.out" 2>&1; NEGRC=$?
    tr -d '\000' < "$W/neg.out" > "$W/neg.txt"
    NEGRED=0; WHY=""
    if [ "$NEGRC" != 0 ]; then NEGRED=1; WHY="rc=$NEGRC"; fi
    if grep -q 'PX_GC_LIVECHK' "$W/neg.txt"; then NEGRED=1; WHY="${WHY:-} LIVECHK"; fi
    if grep -q 'M257-CTR' "$W/neg.txt"; then NEGRED=1; WHY="${WHY:-} M257-CTR"; fi
    if grep -q 'R1003' "$W/neg.txt"; then NEGRED=1; WHY="${WHY:-} R1003"; fi
    if ! grep -q 'M208-PROBE-OK' "$W/neg.txt"; then NEGRED=1; WHY="${WHY:-} 未打出 M208-PROBE-OK"; fi
    if [ "$NEGRED" = 1 ]; then
      SYM=$(grep -aoE 'R1003[^\n]{0,40}|\[PX_GC_LIVECHK\][^\n]{0,40}|M257-CTR[^,]{0,40}|LIVECHK\] 读到[^）]*' "$W/neg.txt" | head -1)
      ok "负控按预期判红（$WHY${SYM:+ · ${SYM}}）⇒ 处置有牙"
    else
      bad "负控**绿**（rc=0 · M208-PROBE-OK · 零 LIVECHK）⇒ 处置没牙，这扇门的绿不算数"
    fi
  fi
fi

echo
if [ "$FAIL" -eq 0 ]; then
  echo "M545-VERIFY-OK（PASS=$PASS FAIL=0）"
  exit 0
else
  echo "M545-VERIFY-FAIL（PASS=$PASS FAIL=$FAIL）"
  exit 1
fi
