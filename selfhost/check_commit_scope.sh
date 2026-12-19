#!/usr/bin/env bash
# ============================================================
# selfhost/check_commit_scope.sh —— 提交的变更面 ⊆ 声明面（M524 · 缺陷 1104 · **warn 档**）
# ------------------------------------------------------------
# 病史（2026-12-07 实测 · 20261207-D1104-COMMIT-SCOPE/PROPOSAL.md）：
#   de2608af（M470）里夹了一处与主题无关的 runtime/runtime.c 改动（删掉 R1006 报错），
#   没有任何门看「这个提交动了哪些文件 / 是不是它声称做的事」。
#   判据草案 v2 在 HEAD~20..HEAD 上 3/20 越界：1 真阳（de2608af）+ ≥1 误报（措辞不是文件名）
#   ⇒ 误报率 ≥5% ⇒ **只做 warn 档**（台账 + 汇总，不判红）；攒 3 个里程碑复算再定红。
#
# 本门判据：
#   P1  commit_scope.py --self-test 6/6（真阳 1 · 正控 R0/R1/R2/R3 各 1 · SCOPE: 段识别）
#   D1  真仓只读回放可用历史（满历史 = HEAD~20..HEAD；浅克隆自动退到全部可得提交）：
#       判据跑得起来（SCOPE-SCAN 行有 commits=N ≥ 1）—— **不判红**（warn 档）
#       病史（缺陷 1245 · CI @66dddb4）：CI checkout@v4 默认 fetch-depth=1（浅克隆），
#       `git log HEAD~20..HEAD` 直接 fatal ⇒ commit_scope.py rc=3 ⇒ D1 判红。
#       本地满历史恒绿、CI 恒红 = 门把「环境形态」当成了「判据失败」。
#       修法：HEAD~20 不可达（浅克隆/历史不足）⇒ 用 `git log HEAD` 的可得提交集，
#       并在输出里明示 SHALLOW（不冒充 20 条）。
#   T1  提交模板 docs/COMMIT_TEMPLATE.md 有 SCOPE: 段写法；负控：删掉 SCOPE: 行 ⇒ 判据必红
#   L1  台账：/data/autodrive/commit-scope-ledger.tsv 追加一行（目录不在 ⇒ ℹ️ 跳过，CI 口径）
#   G2  零污染：真仓 git status 行数前后一致
# 退出码：0 全过 / 1 有违例 / 3 环境不成立
# ============================================================
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PY="$ROOT/selfhost/commit_scope.py"
DOC="$ROOT/docs/COMMIT_TEMPLATE.md"
LEDGER_DIR="/data/autodrive"
LEDGER="$LEDGER_DIR/commit-scope-ledger.tsv"
PASS=0; FAIL=0
ok()  { echo "  ✅ $1"; PASS=$((PASS+1)); }
bad() { echo "  ❌ $1"; FAIL=$((FAIL+1)); }

command -v python3 >/dev/null 2>&1 || { echo "ENV-GUARD 无 python3 ⇒ rc=3" >&2; exit 3; }
command -v git >/dev/null 2>&1 || { echo "ENV-GUARD 无 git ⇒ rc=3" >&2; exit 3; }
[ -s "$PY" ] || { echo "ENV-GUARD 缺 $PY ⇒ rc=3" >&2; exit 3; }
[ -s "$DOC" ] || { echo "ENV-GUARD 缺 $DOC ⇒ rc=3" >&2; exit 3; }

STATUS_BEFORE="$(git -C "$ROOT" status --porcelain=v1 2>/dev/null | wc -l)"

# ── P1 判据自测（夹具仓，离线）───────────────────────────────────────────
if python3 "$PY" --self-test 2>&1 | grep -q 'COMMIT-SCOPE-SELFTEST pass=6 fail=0'; then
    ok "P1 commit_scope.py 自测 6/6（真阳 · R0/R1/R2/R3 正控 · SCOPE: 段识别）"
else
    bad "P1 commit_scope.py 自测未通过"
fi

# ── D1 真仓只读回放（warn 档：不判红）────────────────────────────────────
# 浅克隆（缺陷 1245）：HEAD~20 不可达 ⇒ 退到可得历史（git log HEAD），不判红也不冒充 20 条。
if git -C "$ROOT" rev-parse --verify -q 'HEAD~20^{commit}' >/dev/null 2>&1; then
    D1_RANGE='HEAD~20..HEAD'; D1_NOTE=''
else
    D1_RANGE='HEAD'; D1_NOTE=' SHALLOW/短历史（HEAD~20 不可达 ⇒ 扫可得提交）'
fi
D1_OUT="$(python3 "$PY" --repo "$ROOT" --range "$D1_RANGE" 2>&1)"; D1_RC=$?
D1_LINE="$(printf '%s\n' "$D1_OUT" | grep -E '^SCOPE-SCAN ' | tail -1)"
if [ "$D1_RC" = 0 ] && [ -n "$D1_LINE" ]; then
    ok "D1 真仓回放 $D1_RANGE：$D1_LINE$D1_NOTE"
else
    bad "D1 真仓回放失败 rc=$D1_RC：$(printf '%s' "$D1_OUT" | tail -2 | tr '\n' ' ')"
fi
NVIOL="$(printf '%s\n' "$D1_LINE" | grep -oE 'violated=[0-9]+' | cut -d= -f2)"
[ "${NVIOL:-0}" -gt 0 ] 2>/dev/null && echo "  ℹ️ warn 档：violated=$NVIOL（只提示，不判红 —— 攒 3 个里程碑复算误报率再定红）"

# ── T1 提交模板有 SCOPE: 段写法 + 负控 ────────────────────────────────────
judge_template() { grep -qE '^SCOPE: ' "$1" 2>/dev/null; }
if judge_template "$DOC"; then
    ok "T1 docs/COMMIT_TEMPLATE.md 有机器可读的 SCOPE: 段示例"
else
    bad "T1 docs/COMMIT_TEMPLATE.md 缺 SCOPE: 段"
fi
NEGT="$(mktemp "${TMPDIR:-/tmp}/csdoc.XXXXXX")"
grep -v '^SCOPE: ' "$DOC" > "$NEGT" 2>/dev/null
if judge_template "$NEGT"; then
    bad "T1 负控不成立：删掉 SCOPE: 行后判据仍绿"
else
    ok "T1 负控成立：删掉 SCOPE: 行 ⇒ 判据立刻红"
fi
rm -f "$NEGT"

# ── L1 台账（只写宿主面；目录不在 ⇒ 跳过）─────────────────────────────────
if [ -d "$LEDGER_DIR" ] && [ -w "$LEDGER_DIR" ]; then
    if [ ! -f "$LEDGER" ]; then
        printf 'date\tcommits\tviolated\tnote\n' > "$LEDGER"
    fi
    printf '%s\t%s\t%s\twarn-only\n' \
        "$(date '+%F %T')" \
        "$(printf '%s\n' "$D1_LINE" | grep -oE 'commits=[0-9]+' | cut -d= -f2)" \
        "${NVIOL:-0}" >> "$LEDGER"
    ok "L1 台账已追加：$LEDGER"
else
    echo "  ⏭  L1 台账目录不在/不可写（$LEDGER_DIR）—— CI 口径，跳过"
fi

# ── G2 零污染 ─────────────────────────────────────────────────────────────
STATUS_AFTER="$(git -C "$ROOT" status --porcelain=v1 2>/dev/null | wc -l)"
if [ "$STATUS_BEFORE" = "$STATUS_AFTER" ]; then
    ok "G2 零污染：真仓 git status 行数前后一致（$STATUS_BEFORE）"
else
    bad "G2 真仓被改：status 行数 $STATUS_BEFORE → $STATUS_AFTER"
fi

echo "──────────────────────────────"
echo "M524-COMMIT-SCOPE pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ] && { echo "M524-COMMIT-SCOPE-OK"; exit 0; }
echo "M524-COMMIT-SCOPE-FAIL"; exit 1
