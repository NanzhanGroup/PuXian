#!/usr/bin/env bash
# ============================================================
# selfhost/check_negctl_residue.sh —— 负控残留判据（M524 · 缺陷 1085）
# ------------------------------------------------------------
# 病史（2026-12-07 · 20261207-D1085-NEGCTL/PROPOSAL.md）：
#   负控门就地改源码（m447 的 N1 把 runtime.c 一行换成占位），还原靠 BAK 快照，
#   SIGKILL/超时/并发提交都绕得过去 ⇒ 5071ec3e 把占位一起提交进 runtime.c，
#   R2 整轮 358 门是在打桩的树上跑的（P0 级）。
#
# 判据：
#   R1 HEAD 树内出现 NEGCTL- 起止标记（正则见 RE_MARK）⇒ 红（打印 文件:行）
#   R2 工作树（已跟踪文件）内出现 ⇒ 红
#   R3 哨兵 <gitdir>/negctl-inflight/<gate>.<pid> 的属主进程已不在（残留）⇒ 红
#      属主仍活着 ⇒ ⏭ 跳过（分片并发时另一个负控门正在注入，属正常）
#   A1 锚：local_full_gate.sh / release_preflight.sh 起跑前查哨兵（存在即 rc=3）
#           m447 N1 走 negctl_lib（negctl_begin）
#   S1 夹具自证（临时 git 仓）：标记进 HEAD ⇒ R1 红 · 只进工作树 ⇒ R2 红 ·
#          死哨兵 ⇒ R3 红 · 活哨兵 ⇒ 不红 · negctl_begin/end 回合 sha 对拍还原
#   G2 零污染：真仓 git status 行数前后一致
# 退出码：0 全过 / 1 有违例 / 3 环境不成立
# ============================================================
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT" || exit 3

RE_MARK='NEGCTL-(BEGIN|END)'
PASS=0; FAIL=0; SKIPN=0
ok()   { echo "  ✅ $1"; PASS=$((PASS+1)); }
bad()  { echo "  ❌ $1"; FAIL=$((FAIL+1)); }
skip() { echo "  ⏭  $1"; SKIPN=$((SKIPN+1)); }

command -v git >/dev/null 2>&1 || { echo "ENV-GUARD 缺 git ⇒ rc=3" >&2; exit 3; }
git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1 || { echo "ENV-GUARD 不是 git 仓 ⇒ rc=3" >&2; exit 3; }
STATUS_BEFORE="$(git -C "$ROOT" status --porcelain=v1 2>/dev/null | wc -l)"

# ── 判据函数（夹具也用同一套）──────────────────────────────────────────────
head_hits() { git -C "$1" grep -nIE "$RE_MARK" HEAD -- . 2>/dev/null; }
wt_hits()   { git -C "$1" grep -nIE "$RE_MARK" -- . 2>/dev/null; }

stale_entries() {   # $1=repo → 打印残留哨兵名（属主 pid 已不在）
    local gd sd e pid
    gd="$(git -C "$1" rev-parse --absolute-git-dir 2>/dev/null)" || return 0
    sd="$gd/negctl-inflight"
    [ -d "$sd" ] || return 0
    for e in "$sd"/*; do
        [ -f "$e" ] || continue
        case "$(basename "$e")" in snap.*) continue ;; esac
        pid="$(awk -F'\t' 'NR==1{print $2}' "$e" 2>/dev/null)"
        [ -n "$pid" ] || pid="$(basename "$e" | awk -F. '{print $NF}')"
        if [ -z "$pid" ] || ! kill -0 "$pid" 2>/dev/null; then
            printf '%s\n' "$(basename "$e")"
        fi
    done
}

# ── R1 / R2 ：真仓 ─────────────────────────────────────────────────────────
H1="$(head_hits "$ROOT")"
if [ -n "$H1" ]; then
    bad "R1 HEAD 树内出现负控标记（桩进了提交历史）："
    printf '%s\n' "$H1" | head -10 | sed 's/^/      /'
else
    ok "R1 HEAD 树内无负控标记"
fi
H2="$(wt_hits "$ROOT")"
if [ -n "$H2" ]; then
    bad "R2 工作树内出现负控标记（注入未还原）："
    printf '%s\n' "$H2" | head -10 | sed 's/^/      /'
else
    ok "R2 工作树（已跟踪）无负控标记"
fi

# ── R3 ：哨兵残留 ──────────────────────────────────────────────────────────
ST="$(stale_entries "$ROOT")"
if [ -n "$ST" ]; then
    bad "R3 残留哨兵（属主进程已不在 ⇒ 上次负控被 SIGKILL/超时打断）：$ST"
else
    ok "R3 无残留哨兵"
fi
GD="$(git -C "$ROOT" rev-parse --absolute-git-dir)"
if [ -d "$GD/negctl-inflight" ] && [ -n "$(ls -A "$GD/negctl-inflight" 2>/dev/null)" ]; then
    skip "R3b 哨兵目录非空（$(ls -1 "$GD/negctl-inflight" | tr '\n' ' '))—— 并发负控门在跑属正常"
fi

# ── A1 ：编排锚（起始拒起）─────────────────────────────────────────────────
anchor_lfg()  { grep -q 'negctl-inflight' "$1" && grep -q '负控哨兵' "$1"; }
anchor_pref() { grep -q 'negctl-inflight' "$1" && grep -q '负控哨兵' "$1"; }
anchor_m447() { grep -q 'negctl_begin' "$1"; }

for pair in "LFG:packaging/chain/local_full_gate.sh:anchor_lfg" \
            "PRE:packaging/release_preflight.sh:anchor_pref" \
            "M447:selfhost/check_m447_chan.sh:anchor_m447"; do
    tag="${pair%%:*}"; rest="${pair#*:}"; f="${rest%%:*}"; fn="${rest##*:}"
    if [ ! -f "$f" ]; then
        bad "A1 $tag 缺文件 $f"
        continue
    fi
    if $fn "$f"; then
        ok "A1 $tag 锚在：$f"
    else
        bad "A1 $tag 缺哨兵锚：$f"
    fi
    # 负控：删掉含 negctl 的行 ⇒ 锚点必须立刻判红
    NEGF="$(mktemp "${TMPDIR:-/tmp}/ncr-neg.XXXXXX")"
    grep -v 'negctl' "$f" > "$NEGF" 2>/dev/null
    if $fn "$NEGF"; then
        bad "A1 $tag 负控不成立：删掉哨兵行后锚点仍绿"
    else
        ok "A1 $tag 负控成立：删掉哨兵行 ⇒ 锚点立刻红"
    fi
    rm -f "$NEGF"
done

# ── S1 ：夹具自证（临时 git 仓，同一套判据函数）────────────────────────────
T="$(mktemp -d "${TMPDIR:-/tmp}/ncr-fx.XXXXXX")"
trap 'rm -rf "$T"' EXIT
git -C "$T" init -q 2>/dev/null
git -C "$T" config user.email t@t; git -C "$T" config user.name t
printf 'int main(){return 0;}\n' > "$T/a.c"
git -C "$T" add a.c && git -C "$T" commit -qm init

# 负控①：标记进 HEAD ⇒ R1 必红（用拼接构造，避免本文件被自己的正则命中）
if [ -z "$(head_hits "$T")" ]; then ok "S1-0 前提：干净夹具仓 R1 不命中"; else bad "S1-0 干净夹具仓 R1 竟命中"; fi
printf '/* NEG%s m447 */\n' 'CTL-BEGIN' >> "$T/a.c"
git -C "$T" commit -qam inject
[ -n "$(head_hits "$T")" ] && ok "S1-1 负控：标记进 HEAD ⇒ R1 命中（红）" || bad "S1-1 标记进 HEAD 后 R1 未命中（无牙）"
# 负控②：还原后再提交 ⇒ R1 回绿
git -C "$T" checkout -q HEAD~1 -- a.c && git -C "$T" commit -qam revert
[ -z "$(head_hits "$T")" ] && ok "S1-2 撤回后 R1 回绿（判据跟 HEAD 走）" || bad "S1-2 撤回后 R1 仍命中"

# 负控③：标记只在工作树 ⇒ R2 命中、R1 不命中
printf '/* NEG%s.x */\n' 'CTL-END' >> "$T/a.c"
if [ -n "$(wt_hits "$T")" ] && [ -z "$(head_hits "$T")" ]; then
    ok "S1-3 负控：标记只在工作树 ⇒ R2 命中而 R1 不命中（两路分开）"
else
    bad "S1-3 工作树标记判据不成立 (wt=$(wt_hits "$T" | wc -l) head=$(head_hits "$T" | wc -l))"
fi
git -C "$T" checkout -q -- a.c

# 负控④：死哨兵 ⇒ R3 红；活哨兵 ⇒ 不红
FGD="$(git -C "$T" rev-parse --absolute-git-dir)"
mkdir -p "$FGD/negctl-inflight"
printf 'g\t999999\t0\ta.c\tdead\n' > "$FGD/negctl-inflight/g.999999"
[ -n "$(stale_entries "$T")" ] && ok "S1-4 负控：死哨兵 ⇒ R3 命中（红）" || bad "S1-4 死哨兵未判红"
rm -f "$FGD/negctl-inflight/g.999999"
printf 'g\t%s\t0\ta.c\tlive\n' "$$" > "$FGD/negctl-inflight/g.$$"
[ -z "$(stale_entries "$T")" ] && ok "S1-5 活哨兵 ⇒ 不判残留（并发负控正常）" || bad "S1-5 活哨兵被误判残留"
rm -rf "$FGD/negctl-inflight"

# S1-6 原语回合：begin → 注入 → end ⇒ 内容逐字节还原、哨兵清净
( cd "$T" && . "$ROOT/selfhost/negctl_lib.sh" && negctl_begin fxgate a.c >/dev/null 2>&1 \
  && [ -f "$FGD/negctl-inflight/fxgate.$$" ] && echo X >> a.c && negctl_end >/dev/null 2>&1 )
if [ -z "$(git -C "$T" status --porcelain)" ] && [ ! -f "$FGD/negctl-inflight/fxgate.$$" ]; then
    ok "S1-6 negctl_begin/end 回合：注入后还原逐字节一致（git status 净）+ 哨兵已清"
else
    bad "S1-6 negctl 回合未还原净（status=$(git -C "$T" status --porcelain | wc -l)）"
fi
rm -rf "$T"; trap - EXIT

# ── G2 ：零污染 ────────────────────────────────────────────────────────────
STATUS_AFTER="$(git -C "$ROOT" status --porcelain=v1 2>/dev/null | wc -l)"
[ "$STATUS_BEFORE" = "$STATUS_AFTER" ] \
  && ok "G2 零污染：真仓 git status 行数前后一致（$STATUS_BEFORE）" \
  || bad "G2 真仓被改：status 行数 $STATUS_BEFORE → $STATUS_AFTER"
echo "──────────────────────────────"
echo "M524-NEGCTL-RESIDUE pass=$PASS fail=$FAIL skip=$SKIPN"
[ "$FAIL" -eq 0 ] && { echo "M524-NEGCTL-RESIDUE-OK"; exit 0; }
echo "M524-NEGCTL-RESIDUE-FAIL"; exit 1
