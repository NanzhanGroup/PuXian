#!/usr/bin/env bash
# ============================================================
# selfhost/check_devnull_window.sh —— /dev/null 事件窗口判据（M524 · 缺陷 1086）
# ------------------------------------------------------------
# 病史（2026-12-07 · 20261207-D1086-DEVNULL/PROPOSAL.md）：
#   /dev/null 被反复改成普通文件（12-07 时 46 次 → 12-18 已 244 次 ALERT），
#   而 run_gates.sh 的判据是「收尾时 /dev/null 是不是字符设备」——
#   守卫 devnull-guard.sh 每 2s 轮询、≤5s 就 mknod 还原 ⇒ **收尾快照永远绿** ⇒ 判据被掩盖。
#   修法（4 件）：① 守卫事件化 jsonl ② 判据换「本轮窗口内事件数=0」
#                 ③ 事件 ≥1 ⇒ 聚合 p1（每小时最多一条）④ audit 规则持久化（已有 98-devnull.rules）
#
# 本门判据：
#   P1  静态锚：run_gates.sh 有 RUN_START_EPOCH 且收尾按 devnull-events 的 epoch 窗口判红
#       负控：把窗口判据那几行删掉 ⇒ 锚点判据立刻红
#   L1  计数逻辑（真 awk 片段）：旧事件（< 窗口起点）不计数；窗口内事件 ⇒ 计数 1
#   H1  宿主守卫锚（/data/autodrive/devnull-guard.sh 存在时）：写 devnull-events.jsonl + p1 聚合
#       负控：删掉事件写入行 ⇒ 锚点红；宿主面缺席（CI）⇒ ⏭ 跳过
#   G2  零污染：真仓 git status 行数前后一致
# 退出码：0 全过 / 1 有违例 / 3 环境不成立
# ============================================================
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RG="$ROOT/selfhost/run_gates.sh"
GUARD="${DEVNULL_GUARD:-/data/autodrive/devnull-guard.sh}"
PASS=0; FAIL=0; SKIPN=0
ok()   { echo "  ✅ $1"; PASS=$((PASS+1)); }
bad()  { echo "  ❌ $1"; FAIL=$((FAIL+1)); }
skip() { echo "  ⏭  $1"; SKIPN=$((SKIPN+1)); }

[ -s "$RG" ] || { echo "ENV-GUARD 缺 $RG ⇒ rc=3" >&2; exit 3; }
STATUS_BEFORE="$(git -C "$ROOT" status --porcelain=v1 2>/dev/null | wc -l)"

# ── P1 静态锚 + 负控 ───────────────────────────────────────────────────────
judge_rg() {  # $1 = run_gates.sh 文本路径
    local f="$1"
    grep -qF 'RUN_START_EPOCH="$(date +%s)"' "$f" || return 1
    grep -qF 'devnull-events.jsonl' "$f" || return 1
    grep -qF 'NDEVWIN' "$f" || return 1
    grep -qF '窗口内 /dev/null 被改成非字符设备' "$f" || return 1
    return 0
}
if judge_rg "$RG"; then
    ok "P1 run_gates.sh 有窗口事件判据（RUN_START_EPOCH → devnull-events 窗口计数 ⇒ 判红）"
else
    bad "P1 run_gates.sh 缺窗口事件判据（D1086 未修）"
fi
NEG="$(mktemp "${TMPDIR:-/tmp}/rgneg.XXXXXX")"
grep -vF 'devnull-events.jsonl' "$RG" > "$NEG" 2>/dev/null
if judge_rg "$NEG"; then
    bad "P1 负控不成立：删掉 devnull-events 引用后锚点仍绿"
else
    ok "P1 负控成立：删掉窗口事件判据的行 ⇒ 锚点立刻红"
fi
rm -f "$NEG"

# ── L1 计数逻辑：与 run_gates.sh 同一条 awk ────────────────────────────────
T="$(mktemp -d "${TMPDIR:-/tmp}/dnwin.XXXXXX")"
S=1797620000
printf '{"epoch":%d,"ts":"old","form":"x","snapshot":"/dev/null"}\n' $((S-100)) > "$T/e1.jsonl"
cnt1="$(awk -v s="$S" 'match($0,/"epoch":[0-9]+/){e=substr($0,RSTART+8,RLENGTH-8); if (e+0>=s) n++} END{print n+0}' "$T/e1.jsonl")"
[ "$cnt1" = 0 ] && ok "L1 旧事件（< 窗口起点）不计数（cnt=0）" || bad "L1 旧事件被误计 cnt=$cnt1"
printf '{"epoch":%d,"ts":"new","form":"x","snapshot":"/dev/null"}\n' $((S+5)) >> "$T/e1.jsonl"
cnt2="$(awk -v s="$S" 'match($0,/"epoch":[0-9]+/){e=substr($0,RSTART+8,RLENGTH-8); if (e+0>=s) n++} END{print n+0}' "$T/e1.jsonl")"
[ "$cnt2" = 1 ] && ok "L1 窗口内事件 ⇒ 计数 1（判据有牙）" || bad "L1 窗口内事件没计到 cnt=$cnt2"
# 前提自证：同一文件、同一行，只改窗口起点 ⇒ 计数不同（证明判据确实读 epoch 而非恒数行数）
cnt3="$(awk -v s=$((S-1000)) 'match($0,/"epoch":[0-9]+/){e=substr($0,RSTART+8,RLENGTH-8); if (e+0>=s) n++} END{print n+0}' "$T/e1.jsonl")"
[ "$cnt3" = 2 ] && ok "L1 前提自证：窗口前移到两条之前 ⇒ 计数 2" || bad "L1 前提自证失败 cnt=$cnt3"
rm -rf "$T"

# ── H1 宿主守卫锚（宿主面缺席 ⇒ 跳过，CI 口径）──────────────────────────────
judge_guard() {  # $1 = devnull-guard.sh 文本路径
    local f="$1"
    grep -qF 'devnull-events.jsonl' "$f" || return 1
    grep -qF 'DEVNULL_EVENTS' "$f" || return 1
    grep -qF 'devnull-integrity' "$f" || return 1
    return 0
}
if [ -f "$GUARD" ]; then
    if judge_guard "$GUARD"; then
        ok "H1 守卫事件化：devnull-guard.sh 写 devnull-events.jsonl + 聚合 p1（devnull-integrity）"
    else
        bad "H1 守卫缺事件化/聚合 p1（$GUARD）"
    fi
    NG="$(mktemp "${TMPDIR:-/tmp}/gdneg.XXXXXX")"
    grep -vF 'devnull-events.jsonl' "$GUARD" > "$NG" 2>/dev/null
    if judge_guard "$NG"; then
        bad "H1 负控不成立：删掉事件写入行后锚点仍绿"
    else
        ok "H1 负控成立：删掉事件写入行 ⇒ 锚点立刻红"
    fi
    rm -f "$NG"
else
    skip "H1 宿主守卫不在（$GUARD）—— CI 口径"
fi

# ── G2 零污染 ─────────────────────────────────────────────────────────────
STATUS_AFTER="$(git -C "$ROOT" status --porcelain=v1 2>/dev/null | wc -l)"
if [ "$STATUS_BEFORE" = "$STATUS_AFTER" ]; then
    ok "G2 零污染：真仓 git status 行数前后一致（$STATUS_BEFORE）"
else
    bad "G2 真仓被改：status 行数 $STATUS_BEFORE → $STATUS_AFTER"
fi

echo "──────────────────────────────"
echo "M524-DEVNULL-WINDOW pass=$PASS fail=$FAIL skip=$SKIPN"
[ "$FAIL" -eq 0 ] && { echo "M524-DEVNULL-WINDOW-OK"; exit 0; }
echo "M524-DEVNULL-WINDOW-FAIL"; exit 1
