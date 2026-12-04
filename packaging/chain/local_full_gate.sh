#!/usr/bin/env bash
# ============================================================
# packaging/chain/local_full_gate.sh —— 本机全量门的**唯一入口**（M461 · 缺陷 1038）
# ------------------------------------------------------------
# 病史（2026-12-03 实测）：手工 `setsid nohup shard_run.sh > log` 起全量门，
#   21:16 判红后**无人知晓**，直到 00:27 用户来问 —— 静默 3h11m。
#   根因：判红只写进日志；没有 PIPELINE-EXIT 标记、没有 park、没有 p1
#   ⇒ dy-ops-watch 的三条探针（pipeline-fail / idle-unpushed / stuck-unit）全部抓不到。
# 判据：任何全量门跑完都必须留下**机械可见**的收口：
#   rc=0 ⇒ $OPS/M<N>-PIPELINE-EXIT=OK + p0
#   rc≠0 ⇒ $OPS/M<N>-PIPELINE-EXIT=fullgate-FAIL rc=<n> red=<门名…> + p1（带日志与红门清单）
# 用法：
#   bash packaging/chain/local_full_gate.sh --ms 461 [--log DIR] [--no-notify] [-- shard_run 额外参数]
# 退出码：0 全绿 · 非 0 = shard_run 的 rc（原样透传）
# ============================================================
set -uo pipefail

MS=""; LOGDIR="/data/gatevm"; NOTIFY=1; EXTRA=()
while [ $# -gt 0 ]; do
  case "$1" in
    --ms)        MS="${2:-}"; shift 2 ;;
    --log)       LOGDIR="${2:-}"; shift 2 ;;
    --no-notify) NOTIFY=0; shift ;;
    --)          shift; EXTRA=("$@"); break ;;
    *)           echo "用法: $0 --ms <NNN> [--log DIR] [--no-notify] [-- shard_run 参数]" >&2; exit 2 ;;
  esac
done
[ -n "$MS" ] || { echo "❌ 缺 --ms <NNN>（里程碑号，用于 PIPELINE-EXIT 与通知）" >&2; exit 2; }

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OPS="${DY_OPS_DIR:-/data/autodrive}"
NOTIFY_BIN="${DY_NOTIFY_BIN:-/usr/local/sbin/dy-notify.sh}"
cd "$ROOT" || exit 9
mkdir -p "$LOGDIR" "$OPS"

TS="$(date +%Y%m%d-%H%M%S)"
LOG="$LOGDIR/m${MS}-fullgate-$TS.log"
HEAD="$(git rev-parse --short HEAD)"
EXIT_MARK="$OPS/M${MS}-PIPELINE-EXIT"

echo "M${MS}-FULLGATE-START ts=$TS head=$HEAD engine=shard_run" | tee "$LOG"
# 树脏 ⇒ 判据读到的不是提交内容（门内负控还会 snapshot/restore 覆盖未提交改动）
if [ -n "$(git status --porcelain)" ]; then
  echo "❌ 工作树不干净，拒绝起全量门（先提交）" | tee -a "$LOG"
  printf 'M%s-PIPELINE-EXIT=fullgate-FAIL rc=3 red=DIRTY-TREE ts=%s\n' "$MS" "$(date '+%F %T')" > "$EXIT_MARK"
  [ "$NOTIFY" = 1 ] && "$NOTIFY_BIN" p1 "M${MS} 全量门未起：工作树脏（判据会读到未提交改动）" >/dev/null 2>&1
  exit 3
fi

packaging/chain/shard_run.sh ${EXTRA[@]+"${EXTRA[@]}"} >> "$LOG" 2>&1
RC=$?
RED=$(grep -oP '^  ❌ \K[^（]+' "$LOG" 2>/dev/null | tr '\n' ' ')
GREEN=$(grep -oP '^  合计：绿 \K[0-9]+' "$LOG" 2>/dev/null | tail -1)
# 扫描面（M410 R1 要求）：本脚本的判据输入就是「日志里抽到的红门名」——
#   打印 nscan=<红门个数>，并带零值守卫：rc≠0 却抽不到任何红门名 ⇒ 扫描面为空，
#   不许当「无红」放行（判据读不到 = 判据失效，不是绿）。
NRED=$(printf '%s' "$RED" | wc -w); NRED=${NRED:-0}
nscan=$NRED
echo "nscan=$nscan" | tee -a "$LOG"
if [ "$RC" -ne 0 ] && [ "$nscan" -le 0 ]; then
  echo "SCAN-FACE-EMPTY（rc=$RC 但日志里抽不到红门名 ⇒ 判据失效，按红处理）" | tee -a "$LOG"
  RED="SCAN-FACE-EMPTY"
fi
echo "M${MS}-FULLGATE-END rc=$RC ts=$(date '+%F %T') green=${GREEN:-?} red=${RED:-none}" | tee -a "$LOG"

if [ "$RC" -eq 0 ]; then
  printf 'M%s-PIPELINE-EXIT=OK ts=%s green=%s head=%s log=%s\n' \
    "$MS" "$(date '+%F %T')" "${GREEN:-?}" "$HEAD" "$LOG" > "$EXIT_MARK"
  [ "$NOTIFY" = 1 ] && "$NOTIFY_BIN" p0 "M${MS} 全量门全绿 · 绿 ${GREEN:-?} · head=$HEAD · $LOG" >/dev/null 2>&1
else
  printf 'M%s-PIPELINE-EXIT=fullgate-FAIL rc=%s red=%s ts=%s log=%s\n' \
    "$MS" "$RC" "${RED:-未解析}" "$(date '+%F %T')" "$LOG" > "$EXIT_MARK"
  [ "$NOTIFY" = 1 ] && DY_NOTIFY_MUTATE=local "$NOTIFY_BIN" p1 \
    "M${MS} 全量门判红 rc=$RC · 红门: ${RED:-未解析} · 日志 $LOG" >/dev/null 2>&1
fi
exit "$RC"
