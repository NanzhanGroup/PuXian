#!/usr/bin/env bash
# ============================================================================
# publish_on_green.sh —— 发布机械段【唯一实现】（M388 起）
#
# 为什么要单一实现：
#   m380 / m381b / m382 / m383 / m384 / m386 / m387 七份几乎一样的
#   publish_on_green.sh，每轮复制一份再改 ⇒ 缺陷跟着复制：699（超时窗口）
#   / 703（抢锁静默） / 704（令牌 401） 每一轮都在同一个位置重犯一次。
#   本轮把这些踩过的坑一次性写进这一份，里程碑只传参数。
#
# 用法：
#   publish_on_green.sh --ms 388 [--stamp FILE] [--notify FILE] [--repo DIR]
#                       [--mirror-url URL] [--no-push] [--dry-run]
#
#   --ms        里程碑号（决定 tag v0.2.<ms>、默认 STAMP、锁、日志）
#   --stamp     门链 STAMP 文件（默认 /data/autodrive/M<ms>-GATE-DONE）
#   --notify    用户通知正文文件（纯文本；**不含** tag sha，由本脚本尾部追加）
#   --repo      仓库（默认按脚本位置推导；部署副本无 --repo/PX_REPO ⇒ rc=2）
#
# 输出：/data/autodrive/m<ms>-publish.log（纯文本时间线）
#
# 自锁五道：不绿不发 · 发布面≠被测面不发 · 落后不发 · 抢不到锁不发 · 判据缺失不发
#   ⚠ M433（缺陷 896）改口径：老的第 2 道是「主工作树脏就不发」——错杀。
#     306 道门跑的是 `git worktree add --detach ... <被测 commit>`（分片 + quiet 档都是），
#     门清单也取自 `git show HEAD:gates.registry.sh` ⇒ 主树 WIP 进不了测试面。
#     现在的口径收敛到唯一实现 packaging/chain/publish_scope_check.sh：
#       · head 不一致 ⇒ 拒（门测的不是这棵树）
#       · WIP 碰 tools/px ⇒ 拒（make_tag 的版本链闸读工作树）
#       · 其余 WIP ⇒ 只留证（$AD/m<ms>-wip-at-publish.txt），不阻断
# ★ 2026-12-15 合并：仓库副本与生产副本（/data/autodrive/publish_on_green.sh）曾分叉
#   （M433 publish_scope 只在仓库那份；M448/M514/缺陷 964/972/M394 只在生产那份）
#   ⇒ 现在两份逐字节同一件（m388 G7 断言部署副本 sha == 仓库副本 sha）。
#   部署：cp packaging/publish_on_green.sh /data/autodrive/publish_on_green.sh
#
# 退出码：0 已发布 / 1 判红不可发 / 2 前置条件不满足 / 3 孤儿锁（已 p1）
# ============================================================================
set -uo pipefail

MS=""; STAMP=""; NOTIFY=""
# 仓库根：按脚本位置推导（缺陷 300：本机绿 / CI 红 / 分片档污染被测树）
#   仓库内 packaging/ ⇒ 上一级即仓库根；部署副本（如 /data/autodrive）推导不出来 ⇒ 必须 --repo 或 PX_REPO
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
REPO=""
if [ -f "$SELF_DIR/../selfhost/gates.registry.sh" ]; then REPO="$(cd "$SELF_DIR/.." && pwd)"; fi
REPO="${PX_REPO:-$REPO}"
MIRROR_URL=""; DO_PUSH=1; DRY=0

while [ $# -gt 0 ]; do
    case "$1" in
        --ms)         MS="${2:-}"; shift 2 ;;
        --stamp)      STAMP="${2:-}"; shift 2 ;;
        --notify)     NOTIFY="${2:-}"; shift 2 ;;
        --repo)       REPO="${2:-}"; shift 2 ;;
        --mirror-url) MIRROR_URL="${2:-}"; shift 2 ;;
        --no-push)    DO_PUSH=0; shift ;;
        --dry-run)    DRY=1; shift ;;
        -h|--help)    sed -n '2,30p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done
[ -n "$MS" ] || { echo "--ms 必填" >&2; exit 2; }
case "$MS" in ''|*[!0-9]*) echo "--ms 必须是纯数字：$MS" >&2; exit 2 ;; esac
[ -n "$REPO" ] || { echo "--repo 必填（脚本不在仓库内，无法推导），或用 PX_REPO 指定" >&2; exit 2; }

AD="${DY_PUBLISH_AD:-/data/autodrive}"
STAMP="${STAMP:-$AD/M${MS}-GATE-DONE}"
LOG="$AD/m${MS}-publish.log"
# 测试缝：门在 CI/临时目录里跑，不能碰系统 /var/lock
LOCK="${DY_PUBLISH_LOCK_DIR:-/var/lock}/m${MS}-publish.lock"
TAG="v0.2.$MS"
NOTIFY_SH="${DY_NOTIFY_BIN:-/usr/local/sbin/dy-notify.sh}"   # 可覆盖：便于自测注入假件
BODY_SH="$AD/publish_notify_body.sh"
mkdir -p "$AD" 2>/dev/null || true

say() { echo "[$(date +%F' '%T)] $*" >> "$LOG"; }
die() { say "ABORT $*"; exit 2; }

# ── 缺陷 703（2026-11-10 19:04 实测）：抢锁失败 exit 0 = 静默失效 ──────────
#   老写法 `flock -n 9 || exit 0` 把两种情况混成一件事：
#     (a) 真有一个 publish 在跑 —— 跳过是对的，exit 0 也对；
#     (b) 锁被孤儿持有（父进程被 kill，sleep 子进程继承了 fd 9）—— 此时
#         新 publish 永远抢不到锁 ⇒ 永远不发布，而日志只有一行 SKIP、rc=0
#         ⇒ 不挂 p1、不算失败、没人知道（19:04 我差点当成"在等戳"放过去）。
#   修法：抢不到锁时查持锁进程，能判定是"非 publish 进程"⇒ 判孤儿锁，
#         出声（p1 叫人）并 exit 3；只有确认是同脚本在跑才安静 exit 0。
exec 9>"$LOCK" 2>/dev/null || die "无法打开锁文件 $LOCK"
if ! flock -n 9; then
    # 注意（M388 自测抓出）：持锁的可能不止一个进程 —— 主脚本 + 它 fork 的
    # 子进程都继承了 fd 9，fuser 会把这些 pid 全列出来。只要**有一个**的
    # cmdline 是本脚本，就说明锁是正经发布进程持有的（不是孤儿）。
    # ★必须排除自己（$$）：本脚本 flock 失败前已经 exec 9> 打开了锁文件，
    #   fuser 会把自己也列进来，cmdline 天然含 publish_on_green ⇒ 不排除就是
    #   「永远判定「有人正常持锁」⇒ 孤儿锁永远发现不了」= 判据自己把自己骗过。
    ORPHAN=1; HOLDER=""; CMD=""
    for _p in $(fuser "$LOCK" 2>/dev/null); do
        [ "$_p" = "$$" ] && continue
        [ -n "$HOLDER" ] || HOLDER="$_p"
        [ -r "/proc/$_p/cmdline" ] || continue
        _c="$(tr '\0' ' ' < "/proc/$_p/cmdline" 2>/dev/null)"
        case "$_c" in *publish_on_green*) ORPHAN=0; CMD="$_c" ;; esac
    done
    if [ "$ORPHAN" = "1" ]; then
        say "WARN-LOCK-ORPHAN holder=${HOLDER:-unknown} cmd=${CMD:-读不到} —— 孤儿锁，新发布永远抢不到"
        if [ "$DRY" = "0" ] && [ -x "$NOTIFY_SH" ]; then
            DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" p1 "m${MS}-publish-orphan-lock" \
                "M${MS} 发布锁被非发布进程持有：pid=${HOLDER:-unknown}" \
                "cmd=${CMD:-读不到} lock=$LOCK" \
                "后果：新发布静默退出、tag 永不落地。处置：kill $HOLDER 后重起" || true
        fi
        exit 3
    fi
    say "SKIP-LOCKED holder=${HOLDER:-?}（同一脚本在跑，正常退出）"
    exit 0
fi

say "=== publish_on_green start ms=$MS pid=$$ repo=$REPO ==="

# ── 1 等 STAMP（240 × 60s = 4h） ───────────────────────────────────────────
SEEN=0
for _i in $(seq 1 240); do
    [ -f "$STAMP" ] && { SEEN=1; break; }
    sleep 60 9>&-          # 9>&- ：子进程不继承锁 fd（缺陷 703 的根因就是这个继承）
done
[ "$SEEN" = "1" ] || {
    say "TIMEOUT 4h 未见 STAMP=$STAMP"
    [ "$DRY" = "0" ] && [ -x "$NOTIFY_SH" ] && DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" p1 \
        "m${MS}-gate-stamp-missing" "M${MS} 全量门 4h 未落 STAMP，门进程可能被杀" \
        "STAMP=$STAMP 不存在" || true
    exit 2
}

RES="$(tr '\n' ' ' < "$STAMP" 2>/dev/null)"
say "STAMP=$RES"

# ── 2 判绿（缺陷 696：判据只认 chain_verdict.sh，不许自己 grep） ────────────
#   M448 · m410 R1/R2：判绿必须证明自己**扫到了东西**并打印扫描面。
#   本段扫的是 STAMP 证据行，nverdict = 'CHAIN-VERDICT=GREEN' 命中行数；
#   0 ⇒ 判红（与「不绿不发」同向，但把「读到了却没有绿」变成显式证据 + 零值守卫）。
nverdict="$(grep -c 'CHAIN-VERDICT=GREEN' "$STAMP" 2>/dev/null || true)"
[ -n "${nverdict:-}" ] || nverdict=0
say "STAMP-SCAN nverdict=$nverdict stamp=$STAMP"
if [ "$nverdict" -le 0 ]; then
    say "VERDICT-NOT-GREEN —— 不发布（判门段已 p1，这里不重复推用户）"
    exit 1
fi

cd "$REPO" || die "no-repo $REPO"
HEAD="$(git rev-parse --short=7 HEAD)"

# ── 3' 里程碑号必须 == CHANGELOG 顶部（缺陷 964 · 2026-11-27 19:43 实测）───
#   现场：M448 的代码先于 CHANGELOG 条目进树 ⇒ 链按 CHANGELOG 顶部以 --ms 447 起，
#   收口就拿 447 去发布；v0.2.447 已存在且指向 08dce5c ≠ HEAD 31eb8ee ⇒ make_tag rc=4
#   ⇒ 脚本发出「M447 门绿但 tag 未落到位」p0 —— 门其实 329/329 全绿，用户收到假事故。
#   号错位是**流程时序**问题（先把内容提交了、CHANGELOG 还没写新节），不是发布事故：
#   不推用户、不调 dy-notify，只落标记文件（dy-px-progress 会带出来）并 exit 3。
#   负控：--ms 448 而 CHANGELOG 顶部仍是 M447 ⇒ 本段必 ABORT 且不落任何 tag。
CL_MS="$(grep -oE '^## M[0-9]+' CHANGELOG.md 2>/dev/null | head -1 | grep -oE '[0-9]+')"
if [ -n "${CL_MS:-}" ] && [ "$CL_MS" != "$MS" ]; then
    say "ABORT milestone-mismatch ms=$MS changelog=M$CL_MS head=$HEAD（非发布失败：CHANGELOG 顶部还不是 M$MS）"
    printf 'ms=%s changelog=M%s head=%s at=%s\n' "$MS" "$CL_MS" "$HEAD" "$(date '+%F %T')" \
        > "$AD/M${MS}-MILESTONE-MISMATCH" 2>/dev/null || true
    exit 3
fi

# ── 3 发布面 ⇄ 被测面（M433 · 缺陷 896）：唯一口径在 publish_scope_check.sh ──
#   老的第 3/4 道是「head 一致」+「树必须干净」两段各自为政的实现：
#   前者把「stamp 里没 head=」当放行（空值跳过），后者把主树 WIP 当不发布理由。
#   2026-11-22 16:40 实测：306 门全绿，只因我在建补丁（ci.yml/ci_diagnose.py…）
#   就 ABORT dirty-tree，靠人工补 tag —— 而那 5 个文件从没进过测试面。
SCOPE_SH="$SELF_DIR/chain/publish_scope_check.sh"
# 部署副本（/data/autodrive）旁边没有 chain/ ⇒ 用 $REPO 里那份唯一实现（同一份）
[ -r "$SCOPE_SH" ] || SCOPE_SH="$REPO/packaging/chain/publish_scope_check.sh"
WIP_OUT="$AD/m${MS}-wip-at-publish.txt"
SCOPE=""; SCOPE_RC=0
if [ -r "$SCOPE_SH" ]; then
    SCOPE="$(bash "$SCOPE_SH" --repo "$REPO" --stamp "$STAMP" --wip-out "$WIP_OUT" 2>&1)"; SCOPE_RC=$?
else
    # 判据失效时不放行（与 make_tag 版本链闸「读不到版本就拒绝」同口径）
    SCOPE="SCOPE-REJECT reason=no-scope-check path=$SCOPE_SH"; SCOPE_RC=3
fi
say "SCOPE $SCOPE"
if [ "$SCOPE_RC" != "0" ]; then
    say "ABORT publish-scope（$SCOPE）"
    [ "$DRY" = "0" ] && [ -x "$NOTIFY_SH" ] && DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" p1 \
        "m${MS}-publish-scope" "M${MS} 门绿但发布面≠被测面，拒绝发布" \
        "$SCOPE" \
        "口径唯一实现：packaging/chain/publish_scope_check.sh（缺陷 896）" || true
    exit 2
fi
WIPN="$(printf '%s' "$SCOPE" | grep -oE 'wip=[0-9]+' | cut -d= -f2)"
if [ "${WIPN:-0}" -gt 0 ] 2>/dev/null; then
    # 留证不阻断：分片与 quiet 档都在 worktree@被测 commit 里跑，主树 WIP 进不了测试面
    say "WIP-AT-PUBLISH n=$WIPN 明细=$WIP_OUT（不阻断：测试面是 worktree@被测 head）"
fi

# ── 5 不落后（缺陷 682/690：用 ls-remote 不 fetch；方向是 remote 为 HEAD 祖先） ─
REMOTE_SHA="$(timeout 60 git ls-remote origin refs/heads/main 2>/dev/null | cut -f1)"
[ -n "$REMOTE_SHA" ] || die "fetch-failed（ls-remote 空）"
if ! git merge-base --is-ancestor "$REMOTE_SHA" HEAD 2>/dev/null; then
    say "ABORT behind（远端 $REMOTE_SHA 不是 HEAD $HEAD 的祖先）"
    [ "$DRY" = "0" ] && [ -x "$NOTIFY_SH" ] && DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" p1 \
        "m${MS}-behind" "M${MS} 落后 origin/main，不发布" "head=$HEAD remote=$REMOTE_SHA" || true
    exit 2
fi

OUTD="${DY_PUBLISH_OUT:-/data/gatevm}/m${MS}-publish-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUTD" 2>/dev/null || true
# ── 5b 发布收据（M514 批 1 · 缺陷 1231 · 2026-12-15 接进链）──────────────────
#   病史（M514 判绿 17:49 实测）：本脚本先 make_tag 后找收据 ⇒ 收据文件还不存在，
#   8a 段打出「RECEIPT 无」，tag 消息也就没引用收据 ⇒ M514 自己的产出空跑一次。
#   修法：make_tag 之前**先生成收据**（唯一实现 $AD/mk_release_receipt.sh），
#   make_tag 的收据闸才能引用它。生成器退出码口径：
#     0  全绿（proven=全门）                      → 继续
#     4  assumed 非空（非无保留通过）              → 继续（收据自己禁了「全绿」字样）
#     1  violated 非空（不可发布）                → 不打 tag + p1
#     2  前提失败（STAMP/registry/分片目录取不到） → 不打 tag + p1（宁可不出无收据的 tag）
#   收据路径 = $AD/release-receipt-$TAG.md（与 8a 段同一文件）；dry-run 不写。
RECEIPT_SH="${DY_RECEIPT_BIN:-$AD/mk_release_receipt.sh}"
RECEIPT_FILE="$AD/release-receipt-${TAG}.md"
if [ "$DRY" = "1" ]; then
    say "RECEIPT 跳过（dry-run 不写文件）"
elif [ ! -x "$RECEIPT_SH" ]; then
    say "ABORT receipt-generator-missing：$RECEIPT_SH（拒绝无收据打 tag）"
    [ -x "$NOTIFY_SH" ] && DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" p1 \
        "m${MS}-receipt-gen-missing" "M${MS} 门绿但收据生成器不在，未打 tag" "$RECEIPT_SH 不可执行" || true
    exit 2
else
    DY_RECEIPT_AD="$AD" bash "$RECEIPT_SH" --ms "$MS" --repo "$REPO" --stamp "$STAMP" \
        --out "$RECEIPT_FILE" > "$OUTD/receipt.log" 2>&1
    RRC=$?
    RCNT="$(grep -m1 -oE 'registry=[0-9]+ = proven=[0-9]+ \+ assumed=[0-9]+ \+ violated=[0-9]+' "$RECEIPT_FILE" 2>/dev/null || true)"
    say "RECEIPT rc=$RRC ${RCNT:-无计数行} file=$RECEIPT_FILE"
    case "$RRC" in
        0|4) : ;;
        *)
            say "NO-GO receipt rc=$RRC（收据不支持发布）→ 不打 tag"
            say "  receipt.log 尾：$(tail -3 "$OUTD/receipt.log" 2>/dev/null | tr '\n' ' ')"
            [ -x "$NOTIFY_SH" ] && DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" p1 \
                "m${MS}-receipt-no-go" "M${MS} 门绿但发布收据不支持发布（rc=$RRC），未打 tag" \
                "${RCNT:-无计数行}；日志 $OUTD/receipt.log" || true
            exit 1 ;;
    esac
fi

# ── 5c tag 面断言（M524 · 缺陷 1101 · 2026-12-07 实测 v0.2.469）────────────
#   病史：判绿头 6166a26 之后又落了 96bd4f49（改 selfhost/gates.registry.sh = 代码），
#   postgate 照常把 tag 打在含**从未过门代码**的 HEAD 上 ⇒ 发布件含未测代码；
#   release_postupgrade 的 E2 口径（祖先 head 且中间只动基线 tsv）不采信 ⇒ 本机永不升级。
#   修法：打 tag 之前做 tag 面断言 —— gated..HEAD 只许 selfhost/gate_time_baseline.tsv
#   （与 release_postupgrade 的 M466 口径同源；唯一实现在 packaging/chain/tag_scope_check.sh）。
#   越界 ⇒ 不打 tag（零副作用）+ p1 叫人重跑全量门。
TAG_SCOPE_SH="$SELF_DIR/chain/tag_scope_check.sh"
[ -r "$TAG_SCOPE_SH" ] || TAG_SCOPE_SH="$REPO/packaging/chain/tag_scope_check.sh"
if [ -r "$TAG_SCOPE_SH" ]; then
    TS_OUT="$(bash "$TAG_SCOPE_SH" --repo "$REPO" --stamp "$STAMP" 2>&1)"; TS_RC=$?
else
    TS_OUT="TAG-SCOPE-REJECT reason=no-tag-scope-check path=$TAG_SCOPE_SH"; TS_RC=3
fi
say "TAG-SCOPE $TS_OUT"
if [ "$TS_RC" != "0" ]; then
    say "NO-GO tag-scope（$TS_OUT）→ 不打 tag"
    [ "$DRY" = "0" ] && [ -x "$NOTIFY_SH" ] && DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" p1 \
        "m${MS}-tag-scope" "M${MS} 门绿但判绿之后动了代码，拒绝打 tag" \
        "$TS_OUT" \
        "口径：packaging/chain/tag_scope_check.sh（缺陷 1101）：gated..HEAD 只许 selfhost/gate_time_baseline.tsv；请修后重跑全量门" || true
    exit 2
fi

say "head=$HEAD 起 make_tag（main+tag 同一次 push）"

# ── 6 打 tag（通知由本脚本统一发，禁用 make_tag 自己的 hook） ───────────────
#   缺陷 698-③（2026-11-10 20:37 实测）：make_tag 的 notify_release.sh 发一条
#   （20:37:07「已发布」），本脚本又发一条（20:37:10「已打 tag」）⇒ 用户手机
#   一次发布收到 2 条。两者 title 不同，hook 内的「同 tag 同状态幂等」挡不住。
#   修法：本条链只留一个出口 —— 把 make_tag 的 hook 指向 /bin/true（可执行、
#   零副作用），由本脚本在 tag 核实之后发唯一一条（信息更全）。
export PX_RELEASE_NOTIFY_HOOK=/bin/true

if [ "$DRY" = "1" ]; then
    say "DRY-RUN 到此为止（不打 tag、不推送）"
    exit 0
fi
if [ "$DO_PUSH" = "0" ]; then
    say "NO-PUSH 模式：只打 tag 不推"
    bash packaging/make_tag.sh --milestone "$MS" >> "$OUTD/tag.log" 2>&1
else
    bash packaging/make_tag.sh --milestone "$MS" --push >> "$OUTD/tag.log" 2>&1
fi
TRC=$?

# ── 7 验远端 tag 指向（缺陷 697：单次 ls-remote 有传播延迟，重试 12×5s） ───
TAGSHA=""
if [ "$DO_PUSH" = "1" ]; then
    for _k in $(seq 1 12); do
        TAGSHA="$(git ls-remote --tags origin "refs/tags/$TAG^{}" 2>/dev/null | awk '{print substr($1,1,7)}')"
        [ "${TAGSHA:-}" = "$HEAD" ] && break
        say "tag 未见（try=$_k got=${TAGSHA:-无} want=$HEAD）5s 后重试"
        sleep 5 9>&-
    done
else
    TAGSHA="$(git rev-parse --short=7 "refs/tags/$TAG^{}" 2>/dev/null || echo 无)"
fi
say "tag-rc=$TRC $TAG=${TAGSHA:-无} want=$HEAD"

if [ "${TAGSHA:-}" != "$HEAD" ]; then
    say "NO-GO tag-mismatch"
    [ -x "$NOTIFY_SH" ] && DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" p0 \
        "M${MS} 门绿但 tag 未落到位" "tag=${TAGSHA:-无} want=$HEAD rc=$TRC" \
        "证据 $OUTD/tag.log" || true
    exit 1
fi

# ── 7b 落 RELEASE.done（缺陷 972 配套：链尾看门狗 dy-ops-chain-tail 的锚点）────────
#   病史（2026-11-29 10:3x 实测）：M417（11-18）之后发布一律由本脚本收口，但没人写
#   *-RELEASE.done ⇒ chain_tail 的 done 锚点一直停在 M417-RELEASE.done（10.5 天前），
#   taken 统计「done 之后的新提交数」恒 ≥1 ⇒ 链尾判据静音 10 天（M448/M449/M450 都没被抓到）。
#   本文件是「最近一次发布」的物理锚点，只增不改；写失败不影响发布（发布已完成）。
{
    printf 'M%s-RELEASE-DONE tag=%s commit=%s verdict=PUBLISH-ON-GREEN rc=0 head=%s log=%s\n' \
        "$MS" "$TAG" "$TAGSHA" "$HEAD" "$LOG" > "$AD/M${MS}-RELEASE.done" 2>/dev/null \
        && say "RELEASE-DONE 落盘：$AD/M${MS}-RELEASE.done" \
        || say "WARN RELEASE-DONE 落盘失败（发布已完成，仅锚点缺失）"
} || true

# ── 7c Windows 发行包（M524 · 缺陷 1235）──────────────────────────────────
#   病史：v0.2.476 起 43 个版本 Release 都没挂 PuXianWin zip —— 发布链从来没这一步；
#   0.2.519 / 0.2.523 是人工补挂的。现在：发布后自动「打包 → 传 zip/sha256/sha256sums → 回验」，
#   唯一实现 packaging/chain/publish_windows_asset.sh。
#   失败不撤回已推的 tag（撤不回），只 p1 叫人 —— 与观察器同档。
#   缺陷 1248（M525）：Release 由 release.yml 异步建（历史 ~30min），7c 立刻取 tag 必 404。
#   ⇒ 改为 systemd 后台单元（win_asset_deferred.sh）等 Release 就绪（含 sha256sums.txt）再挂；
#     失败由该单元自己 dy-notify p1（同 key m${MS}-win-asset）。
WIN_SH="$REPO/packaging/chain/publish_windows_asset.sh"
WIN_DEF="$REPO/packaging/chain/win_asset_deferred.sh"
if [ -f "$WIN_SH" ] && [ -f "$WIN_DEF" ]; then
    WUNIT="m${MS}-win-asset-defer"
    systemctl reset-failed "$WUNIT" >/dev/null 2>&1 || true
    if command -v systemd-run >/dev/null 2>&1 && \
       systemd-run --unit="$WUNIT" --collect --quiet --setenv=DY_NOTIFY_MUTATE=publish \
           bash "$WIN_DEF" --ms "$MS" --repo "$REPO" --log "$OUTD/win-asset.log" \
                --notify-sh "$NOTIFY_SH" --wait-sec 4200 >/dev/null 2>&1; then
        say "WIN-ASSET deferred: 单元 $WUNIT 等 Release 就绪后补挂（缺陷 1248）"
    else
        say "WARN systemd-run 起 $WUNIT 失败 ⇒ 前台直跑（Release 未建时会 rc=3）"
        WRC=0
        bash "$WIN_SH" --ms "$MS" --repo "$REPO" > "$OUTD/win-asset.log" 2>&1 || WRC=$?
        say "WIN-ASSET rc=$WRC（尾：$(tail -1 "$OUTD/win-asset.log" 2>/dev/null | cut -c1-160)）"
        if [ "$WRC" != 0 ]; then
            [ -x "$NOTIFY_SH" ] && DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" p1 \
                "m${MS}-win-asset" "M${MS} 已发布但 Windows 发行包没挂上（rc=$WRC）" \
                "$(tail -3 "$OUTD/win-asset.log" 2>/dev/null | tr '\n' ' ' | cut -c1-400)" \
                "补齐：bash packaging/chain/publish_windows_asset.sh --ms ${MS} --wait-sec 4200（缺陷 1235/1248）" || true
        fi
    fi
elif [ -f "$WIN_SH" ]; then
    WRC=0
    bash "$WIN_SH" --ms "$MS" --repo "$REPO" > "$OUTD/win-asset.log" 2>&1 || WRC=$?
    say "WIN-ASSET rc=$WRC（尾：$(tail -1 "$OUTD/win-asset.log" 2>/dev/null | cut -c1-160)）"
    if [ "$WRC" != 0 ]; then
        [ -x "$NOTIFY_SH" ] && DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" p1 \
            "m${MS}-win-asset" "M${MS} 已发布但 Windows 发行包没挂上（rc=$WRC）" \
            "$(tail -3 "$OUTD/win-asset.log" 2>/dev/null | tr '\n' ' ' | cut -c1-400)" \
            "补齐：bash packaging/chain/publish_windows_asset.sh --ms ${MS}（缺陷 1235）" || true
    fi
else
    say "WARN 缺 $WIN_SH ⇒ Windows 发行包未挂（缺陷 1235 未修）"
fi

# ── 8 用户通知（唯一出口；缺陷 698-②：sha 必须展开，不能写成字面 $TAGSHA） ──
BODY=""
if [ -n "$NOTIFY" ] && [ -r "$NOTIFY" ]; then
    BODY="$(cat "$NOTIFY")"
else
    BODY="$(git log -1 --pretty=%s)"
fi
NOTIFY_OK=0
if [ -x "$NOTIFY_SH" ]; then
    # ── 8a 发布收据引用（M514 批1 · 硬要求：通知文案引用收据，不写「全绿 / N/N 绿」）──
    RECEIPT_LINE=""
    RECEIPT_FILE="$AD/release-receipt-${TAG}.md"
    if [ -r "$RECEIPT_FILE" ]; then
        RECEIPT_LINE="$(grep -m1 '^- 计数：' "$RECEIPT_FILE" 2>/dev/null | sed 's/^- 计数：//')"
    fi
    say "RECEIPT ${RECEIPT_LINE:-无（$RECEIPT_FILE 不存在）}"
    # 正文拼装交给唯一实现（缺陷 698-②：sha 只能从参数来，不可能写成字面量）
    if [ -x "$BODY_SH" ]; then
        bash "$BODY_SH" "$TAG" "$TAGSHA" "$BODY" "$MIRROR_URL" "$RECEIPT_LINE" > "$OUTD/notify.txt" 2>/dev/null
    else
        printf '%s\n\ntag %s → %s\n' "$BODY" "$TAG" "$TAGSHA" > "$OUTD/notify.txt"
    fi
    DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" user "PuXian $TAG 已发布（镜像同步中）" \
        "$(cat "$OUTD/notify.txt")" && NOTIFY_OK=1
    say "USER-NOTIFY-$([ "$NOTIFY_OK" = "1" ] && echo OK || echo FAIL)"
else
    say "WARN dy-notify 不存在，跳过用户通知"
fi

# ── 9 起观察器（M394 · 缺陷 745：入仓唯一实现 start_release_watcher.sh）────────
#   病史（2026-11-12 01:31 实测）：M392 判绿时这里只 say "WARN 观察器不存在" 就过去（rc 仍 0）
#   ⇒ 11-11 刚修好的「镜像已齐，可 dnf upgrade」通报**从未生成**，而用户那条「已发布」
#     通知恰好 3 次投递失败被放弃 ⇒ 他整晚不知道发布成功。
#   现在：起观察器有判据了 —— 起来了才 rc=0；缺失/没起来由 starter 报 p1 并 rc=3。
#   本条失败**不影响发布本身**（tag 已推、Release 已出），故 publish 仍返回 0 但日志留 WARN。
if [ -n "$MIRROR_URL" ]; then
    STARTER="$REPO/packaging/chain/start_release_watcher.sh"
    if [ -x "$STARTER" ]; then
        WRC=0
        bash "$STARTER" --ms "$MS" --repo "$REPO" --ad "$AD" \
             --mirror-url "$MIRROR_URL" --notify-bin "$NOTIFY_SH" >> "$LOG" 2>&1 || WRC=$?
        if [ "$WRC" = 0 ]; then
            say "watcher=$(systemctl is-active "m${MS}-release-watch" 2>/dev/null || echo unknown)（starter rc=0）"
        else
            say "WARN 观察器未就绪 rc=$WRC（starter 已 p1；发布本身不受影响）"
        fi
    else
        say "WARN starter 不存在：$STARTER ⇒ 通报链断"
        if [ -x "$NOTIFY_SH" ]; then
            DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" p1 "m${MS}-watcher-starter-missing" \
                "M${MS} 起观察器的 starter 不在仓库里" \
                "$STARTER 缺失 ⇒ 镜像齐时不会有「可 dnf upgrade」通报（缺陷 745 的形状）" \
                >/dev/null 2>&1 || true
        fi
    fi
fi

say "END PUBLISHED tag=$TAG@$TAGSHA evidence=$OUTD notify=$NOTIFY_OK"
exit 0
