#!/usr/bin/env bash
# ============================================================================
# run_release_chain.sh —— 主链本体（参数化）：前置检查 → 全量分片门 → 判据 → 发布
#
# 为什么要有它：M379–M392 每轮都**手写一个 m<N>_chain.sh**（m390_chain.sh / m391_chain.sh /
# m392_chain.sh…），93 行里 80 行是一模一样的骨架，只有里程碑号/锁名/STAMP 名不同。
# 代价不是抄写，是**每轮都可能漏一步**：M390 起链时忘了伴生单元、M392 忘了 --mirror-url。
# ⇒ 把骨架参数化进仓库，里程碑只传 --ms。
#
# 分工：
#   launch_release_chain.sh  起 3 个 systemd 单元（主链 + red-guard + postupgrade）并自检
#   本脚本                    主链单元做的事：前置自证 → 门 → STAMP → publish_on_green
#
# 用法：run_release_chain.sh --ms 393 [--repo DIR] [--mirror-url URL] [--no-publish] [--dry-run]
# 退出码：0 绿并已交发布 / 1 判红（已 p1）/ 2 前置不满足 / 3 已在跑（锁）
# ============================================================================
set -uo pipefail

MS=""; REPO=""; MIRROR_URL="${PX_MIRROR_URL:-https://soft.xiusoft.cn/puxian}"; PUB=1; DRY=0
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
AD="${PXC_AD:-/data/autodrive}"
STAMP_SH="${PXC_STAMP_SH:-$AD/chain_stamp.sh}"
PUB_SH="${PXC_PUB_SH:-$AD/publish_on_green.sh}"
NOTIFY_SH="${DY_NOTIFY_BIN:-/usr/local/sbin/dy-notify.sh}"

while [ $# -gt 0 ]; do
    case "$1" in
        --ms)         MS="${2:-}"; shift 2 ;;
        --repo)       REPO="${2:-}"; shift 2 ;;
        --mirror-url) MIRROR_URL="${2:-}"; shift 2 ;;
        --no-publish) PUB=0; shift ;;
        --dry-run)    DRY=1; shift ;;
        -h|--help)    sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done
[ -n "$MS" ] || { echo "--ms 必填" >&2; exit 2; }
REPO="${REPO:-$(cd "$SELF_DIR/../.." && pwd)}"

# 缺陷 730：两个链实例并发 ⇒ 共用 /tmp 夹具 ⇒ 假红。锁按里程碑分（同里程碑独占）。
LOCK="${PXC_LOCK_DIR:-/var/lock}/m${MS}-chain.lock"
DONE="${PXC_STAMP:-$AD}/M${MS}-GATE-DONE"
TS="$(date +%Y%m%d-%H%M%S)"
LOG="${PXC_LOG_DIR:-/data/gatevm}/m${MS}-chain-$TS.log"
mkdir -p "$(dirname "$LOG")" 2>/dev/null || true

# ── 冻树（M421 补2 · 缺陷 848）──────────────────────────────────────────────
#   门跑的是**起链那一刻的树**。2026-11-19 实测：M421 链 16:41 起于 6cde0c7，
#   17:53 又落了提交 1b30497，18:26 判绿时 publish_on_green 的「head 变了不发」
#   自锁把绿戳作废 ⇒ 295 门全绿白跑 105 分钟，tag 没打。
#   ⇒ 起链即落 <git-dir>/chain-freeze（.githooks/pre-commit 见标即拦提交），
#     本脚本退出（任何路径：绿/红/被杀）即摘，别让它粘住后续工作。
FREEZE="$(git -C "$REPO" rev-parse --absolute-git-dir 2>/dev/null)/chain-freeze"
if [ -n "${FREEZE%/chain-freeze}" ] && [ -d "$(dirname "$FREEZE")" ]; then
    printf 'milestone=M%s\nhead=%s\nstarted=%s\n守护=run_release_chain.sh（EXIT trap 摘除）\n' \
        "$MS" "$(git -C "$REPO" rev-parse --short=7 HEAD 2>/dev/null)" "$(date -Is)" \
        > "$FREEZE" 2>/dev/null || true
    trap 'rm -f "$FREEZE"' EXIT INT TERM
    echo "== freeze $FREEZE head=$(git -C "$REPO" rev-parse --short=7 HEAD 2>/dev/null)" >> "$LOG"
fi

# 自驱会话的 mutate-shim 会让门里的 git 被写闸拦成假红（m392_chain.sh 已踩）
case "$PATH" in *mutate-shim*) echo "❌ PATH 含 mutate-shim ⇒ 拒绝起链" >&2; exit 9 ;; esac
export PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin LC_ALL=C
export QUIET_LANES="${QUIET_LANES:-3}"
# M531（2026-12-21 · 用户令）：quiet 并行车道每路核数（C 类 5 门已移出独占档进车道 ⇒ 4 核/路）
export QUIET_LANE_CORES="${QUIET_LANE_CORES:-4}"

exec 8>"$LOCK" || { echo "无法打开锁 $LOCK" >&2; exit 2; }
flock -n 8 || { echo "ABORT 已有 m${MS}-chain 在跑（$LOCK）" >> "$AD/m${MS}-chain-skip.log"; exit 3; }

cd "$REPO" || exit 2
EXPECT="$(grep -cE '^run ' selfhost/gates.registry.sh)"
say() { echo "== $*" >> "$LOG"; }
{
    echo "== M${MS} chain start $TS head=$(git rev-parse --short HEAD) ver=$(./tools/px --version 2>&1 | head -1)"
    echo "== quiet_lanes=$QUIET_LANES quiet_lane_cores=$QUIET_LANE_CORES expect_gates=$EXPECT dirty=$(git status --porcelain | wc -l)"
} > "$LOG"

# 缺陷 884（M430 补3）：判红写戳改成独立可测实现 —— 老实现会**整行覆盖** chain_stamp.sh
#   刚写的详细戳（green=/red=/listed=/head= 全丢），害得 m430_pipeline.sh 报 criteria-empty。
STAMP_FROM_THIS_RUN=0
# shellcheck source=chain_red_lib.sh
. "$SELF_DIR/chain_red_lib.sh"
red() {  # red <reason> <键> <标题>
    chain_red "$1" "$2" "$3"
}

# ① 前置自证（都是 O(秒)：版本位 / 14 件重烘一致）
# ★2026-12-15 用户令撤销树净闸：树脏只警告不拦（门在 worktree@HEAD 里跑，主树 WIP 进不了测试面；
#   tools/px 的 WIP 由 publish_scope_check.sh 的 wip-version-source 拦，不靠这道闸）。
if [ -n "$(git status --porcelain 2>/dev/null)" ]; then
    say "WARN 工作树有未提交改动（$(git status --porcelain | wc -l) 项）—— 不拦起链（测试面=worktree@HEAD）"
fi
rm -f "$DONE"
if [ "$DRY" = "1" ]; then
    say "DRY-RUN 前置检查后停止（不起门、不发布）"
    [ -f "$AD/release_preflight.sh" ] && bash "$AD/release_preflight.sh" --root "$REPO" >> "$LOG" 2>&1
    exit 0
fi
if [ -f "$AD/release_preflight.sh" ]; then
    bash "$AD/release_preflight.sh" --root "$REPO" >> "$LOG" 2>&1; vp=$?
    say "version-position rc=$vp"
    [ "$vp" = 0 ] || { red "version-position-$vp" "m${MS}-verpos" "M${MS} 版本位不对（rc=$vp）"; exit 1; }
fi
# 重烘一致性：**不用 `... | grep -q`** —— 生产者被 grep -q 提前关闭会撞 SIGPIPE，
# 配上 set -o pipefail 就是「明明一致却返回非 0」（本仓 pkg_pipe_grep 门盯的就是这个形态，
# M393 首跑红之二）。改成先落文件再 grep。
RB="$AD/.m${MS}-rebake-check.txt"
bash selfhost/rebake_bin.sh --check-all > "$RB" 2>&1 || true
if ! grep -q '14/14 件与当前源码一致' "$RB"; then
    red rebake-stale "m${MS}-rebake" "M${MS} 内嵌件未全部重烘（先 --rebake-all）"
    exit 3
fi

# ② 全量分片门
say "起 shard_run.sh $(date +%H:%M:%S)"
bash packaging/chain/shard_run.sh >> "$LOG" 2>&1
rc=$?
say "shard_run rc=$rc $(date +%H:%M:%S)"

# ③ 判据唯一实现（缺陷 696）：本脚本不自己算绿
if [ -f "$STAMP_SH" ]; then
    bash "$STAMP_SH" "$LOG" "$EXPECT" "$DONE" >> "$LOG" 2>&1
else
    echo "CHAIN-VERDICT=RED reason=no-chain-stamp-sh" > "$DONE"
fi
STAMP_FROM_THIS_RUN=1   # 缺陷 884：此后 red() 只追加 CHAIN-RED-REASON，不许覆盖详细戳
say "stamp: $(cat "$DONE" 2>/dev/null)"

# ── 判绿标记回落到实测目录（M400 首跑 r2 教训：P7 与回灌动作不同口径 ⇒ 链自锁死）──
#   P7 判「有已完成实测未回灌」，而回灌只在**判绿后**由 release_postupgrade 触发 ——
#   红链不发布 ⇒ 永不回灌。若 P7 只认 CHAIN-COMPLETE.txt，一条红链就让之后每一轮都红
#   （实测：r1 链 20261113-183554 红 ⇒ r2 必红在 gate_timeouts，274 绿 1 红）。
#   ⇒ 把判据结论落到 stamp 目录，P7 只数「已完成 **且** 判绿」的链（判据与动作同口径）。
SDIR="$(grep -oE '日志目录：[^ ]+' "$LOG" 2>/dev/null | tail -1 | sed 's/.*：//')"
if [ -n "$SDIR" ] && [ -d "$SDIR" ]; then
    if grep -q 'CHAIN-VERDICT=GREEN' "$DONE" 2>/dev/null; then
        printf 'GATE-VERDICT=GREEN\n' > "$SDIR/GATE-VERDICT"
    else
        printf 'GATE-VERDICT=RED reason=%s\n' \
            "$(sed -n 's/^CHAIN-VERDICT=RED reason=\([^ ]*\).*/\1/p' "$DONE" 2>/dev/null)" \
            > "$SDIR/GATE-VERDICT"
    fi
    say "GATE-VERDICT → $SDIR/GATE-VERDICT（$(cat "$SDIR/GATE-VERDICT" 2>/dev/null)）"
else
    say "WARN 未从链日志解析到实测目录 ⇒ 跳过 GATE-VERDICT（P7 将不把本轮算作「该回灌的实测」）"
fi

if ! grep -q 'CHAIN-VERDICT=GREEN' "$DONE" 2>/dev/null; then
    red no-go "m${MS}-gate-no-go" "M${MS} 全量门 NO-GO：$(cat "$DONE" 2>/dev/null)"
    exit 1
fi

# ④ 交给唯一的发布实现
[ "$PUB" = "1" ] || { say "NO-PUBLISH：门绿，未发布"; exit 0; }
say "交 publish_on_green $(date +%H:%M:%S)"
bash "$PUB_SH" --ms "$MS" --stamp "$DONE" --repo "$REPO" --mirror-url "$MIRROR_URL" >> "$LOG" 2>&1
prc=$?
say "publish_on_green rc=$prc"
[ "$prc" = 0 ] || exit 1
exit 0
