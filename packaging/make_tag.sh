#!/usr/bin/env bash
# ============================================================
# packaging/make_tag.sh —— 发布 tag 的**唯一创建入口**（M248 · 用户令 2026-10-03）
# ------------------------------------------------------------
# 为什么需要它（事故 → 本脚本的由来）：
#   规则「v<主版本>-m<里程碑>，**没有补丁后缀**」此前只有**事后检查**
#   （tag_guard.sh ③ · pxrepo_mirror.sh 的 tag-name-guard + xcheck-rpm-tree）。
#   ⇒ 我可以在本地随手 `git tag v0.2.0-m245s1`，直到 CI / 镜像侧才发现。
#   2026-10-03 实测代价（本脚本存在的直接原因）：
#     该 tag ⇒ release.yml 触发 ⇒ build_rpm.sh 的 MILESTONE 取短横线之后**整段**
#     ⇒ gh-pages 出现 `puxian-0.2.0-1.m245s1.el9.x86_64.rpm`
#     ⇒ pxrepo_mirror.sh 的 xcheck-rpm-tree 判「rpm 树里的版本标记不合规（m245s1）」
#     ⇒ **镜像同步停摆**（用户报障「影响镜像同步」）。
#   ⇒ 把规则挪到**创建那一刻**：不合规的名字**根本打不出来**。
#
# 三道防线（本脚本 = 第 ① 道 · 预防）：
#   ① 事前（本脚本）      —— 名字不合规 ⇒ 拒绝创建（exit 3）
#   ② 事中（build_rpm.sh / make_release.sh）—— MILESTONE 不合规 ⇒ 响亮 die（不产出污染包名）
#   ③ 事后（tag_guard.sh ③ · pxrepo_mirror.sh）—— 未登记的违规 tag ⇒ 判红
#
# 用法:
#   packaging/make_tag.sh                          # HEAD + 里程碑自动取 CHANGELOG 最高
#   packaging/make_tag.sh --milestone 248          # 显式指定里程碑号
#   packaging/make_tag.sh --at <commit>            # 指定 tag 指向的提交
#   packaging/make_tag.sh --msg "M248：摘要"       # 追加 tag 消息
#   packaging/make_tag.sh --move                   # tag 已存在且指向别处 ⇒ 重定向（合规做法）
#   packaging/make_tag.sh --push                   # 创建后推 main + tag（**同一次 push**）
#   packaging/make_tag.sh --dry-run                # 只打印将要做什么（**无副作用**）
#
# 退出码: 0 = 成功 · 2 = 参数/环境错误 · 3 = 命名不合规/版本链闸/收据闸 · 4 = tag 已存在（需 --move）
#         · 5 = 推送失败 · 6 = 发布链出口闸拒绝（M538 · 缺陷 1033：本轮门链没有判绿证据）
#         · 5 = 推送失败
# ============================================================
set -uo pipefail

# ------------------------------------------------------------
# 规则（唯一真相 · 与 packaging/tag_guard.sh 的 TAG_NAME_RE 逐字符一致）
#   ⚠ 两处必须一致 —— selftest_make_tag.sh 有一段判据专门断言这一点。
# ------------------------------------------------------------
TAG_NAME_RE='^v[0-9]+\.[0-9]+\.[0-9]+$'
# 旧形态（M238–M271 用过的 v<major>.<minor>.<patch>-m<里程碑>）：**历史冻结**、
#   守卫仍接受（否则 160+ 个历史 tag 要逐个进豁免表），但**不允许新建**。
TAG_LEGACY_RE='^v[0-9]+\.[0-9]+\.[0-9]+-m[0-9]+$'

# 仓库根解析顺序（自测要在 mktemp 夹具里跑 ⇒ 不能只认脚本所在位置）：
#   ① PX_TAG_REPO（显式指定，自测用） ② 当前目录所在的 git 顶层 ③ 脚本的上一级
REPO="${PX_TAG_REPO:-}"
if [ -z "$REPO" ]; then
    REPO="$(git rev-parse --show-toplevel 2>/dev/null || true)"
fi
[ -n "$REPO" ] || REPO="$(cd "$(dirname "$0")/.." 2>/dev/null && pwd || true)"
[ -n "$REPO" ] || { echo "❌ 定位不到仓库根（用 PX_TAG_REPO=<路径> 显式指定）" >&2; exit 2; }
CHANGELOG_PATH="CHANGELOG.md"
AT=""; MILESTONE=""; MSG=""; NAME=""; NAME_GIVEN=0; DO_MOVE=0; DO_PUSH=0; DRY=0; MINOR_OVERRIDE=""

die() { echo "❌ $*" >&2; exit "${EXIT_CODE:-1}"; }
say() { echo "$*"; }

# M366（缺陷 636）：按**字节**截断会把多字节字符切一半 ⇒ 非法 UTF-8。
#   实测（修前）：v0.2.364 / v0.2.365 的 tag 消息尾部都是 "�"，
#   而现在 dry-run 打出的消息同样是 "…书写��"。git 不拒绝这种消息，但它是坏数据：
#   任何按 UTF-8 严格解码的工具（镜像同步、发布页渲染）都会报错或显示乱码。
#   修法：先按字节截断，再用 iconv 丢掉**尾部不完整序列**（-c 丢弃非法字节）。
#   为什么不用 bash 的 ${s:0:N}：那是**按 locale 字符**截，CI 常跑在 LC_ALL=C 下 ⇒ 又变回按字节。
trunc_utf8() {  # $1=文本 $2=字节上限
    local s="$1" n="${2:-80}" cut
    cut="$(printf '%s' "$s" | head -c "$n")"
    printf '%s' "$cut" | iconv -f UTF-8 -t UTF-8 -c 2>/dev/null
}

u() {  # u <说明>
    cat >&2 <<EOF
用法: packaging/make_tag.sh [选项]
  --name <tag>        直接给出完整 tag 名（**会按规则强校验**；给错名 ⇒ exit 3）
  --milestone <N>     里程碑号（默认取 CHANGELOG 标题行里最高的 M<NNN>）· 它同时是 patch 段
  --minor <N>         次段（默认自最近 tag 继承）—— **只在「大改进」时手工升**
  --at <commit>       tag 指向的提交（默认 HEAD）
  --msg <文本>        tag 消息（默认自动生成）
  --move              tag 已存在且指向别处 ⇒ 重定向到新提交（合规的补丁轮做法）
  --push              创建后推 main + tag（同一次 push，消 M245 补实测的 push 竞态）
  --dry-run           只打印计划，不创建、不推送
  --help              本帮助
规则: tag 名必须是 $TAG_NAME_RE（例 v0.2.271 = 次段.里程碑号）——**没有 -m 后缀**。
      旧形态 $TAG_LEGACY_RE 仅作历史兼容（不再新建）。
      $*
EOF
}

while [ $# -gt 0 ]; do
    case "$1" in
        --name)      [ $# -ge 2 ] || u "--name 缺参数";      NAME="$2"; NAME_GIVEN=1; shift 2 ;;
        --milestone) [ $# -ge 2 ] || u "--milestone 缺参数"; MILESTONE="$2"; shift 2 ;;
        --minor)     [ $# -ge 2 ] || u "--minor 缺参数";     MINOR_OVERRIDE="$2"; shift 2 ;;
        --at)        [ $# -ge 2 ] || u "--at 缺参数";        AT="$2";        shift 2 ;;
        --msg)       [ $# -ge 2 ] || u "--msg 缺参数";       MSG="$2";       shift 2 ;;
        --move)      DO_MOVE=1; shift ;;
        --push)      DO_PUSH=1; shift ;;
        --dry-run)   DRY=1; shift ;;
        --help|-h)   u "（--help）"; exit 0 ;;
        *)           u "未知选项: $1"; exit 2 ;;
    esac
done

cd "$REPO" || die "进不去仓库 $REPO"
git rev-parse --git-dir >/dev/null 2>&1 || die "$REPO 不是 git 仓库"

# ---------- 1. 解析 tag 指向的提交 ----------
AT="${AT:-HEAD}"
git rev-parse -q --verify "${AT}^{commit}" >/dev/null 2>&1 \
    || { EXIT_CODE=2 die "--at '$AT' 不是有效提交"; }
SHA_FULL="$(git rev-parse "${AT}^{commit}")"
SHA="$(git rev-parse --short "$SHA_FULL")"

# ---------- 2. 主版本段：自最高 tag **递增 patch**（M249 · 用户令 2026-10-03）----------
# 规则：每个新 tag 把 patch 段 +1；patch 累计到 100 ⇒ 进位 minor（patch 归 0）。
#   例：v0.2.0-m246 → v0.2.1-m247 → … → v0.2.99-m345 → v0.3.0-m346
# 为什么（用户原话）：「以后每次 tag 之前都改变一下 0.2.*，直到 * 变为 100 就升为 0.3.0」
#   —— `0.2.0` 自 M73 起挂了 175 个里程碑，用户在版本号上**看不出任何进展**。
# ⚠ `--move`（把已有 tag 重定向到最终提交）**不递增**：那不是新版本，只是同一版换个提交。
#   若递增，自测 E 段（--move v0.2.0-m248）会算出 v0.2.1-m248 ⇒ 名字对不上。
# ⚠ `--name` 路径不参与本段（手输完整名，直接过命名校验）。
MAJOR="0"; MINOR="2"
VER_BASE="${MAJOR}.${MINOR}"
# 主/次段自最近 tag 继承（新旧形态都认：v0.2.271 / v0.2.12-m260 ⇒ 0.2）。
#   **patch 段不再在这里算** —— 它是「里程碑号」，在第 3 段之后才知道（见下方 TAG 构造）。
LAST_TAG="$(git tag -l --sort=-v:refname 2>/dev/null | grep -E "$TAG_NAME_RE|$TAG_LEGACY_RE" | head -1 || true)"
if [ -n "$LAST_TAG" ]; then
    _tv="${LAST_TAG#v}"; _tv="${_tv%%-*}"
    case "$_tv" in
        [0-9]*.[0-9]*.[0-9]*)
            MAJOR="${_tv%%.*}"; _rest="${_tv#*.}"; MINOR="${_rest%%.*}"
            VER_BASE="${MAJOR}.${MINOR}"
            say "ℹ️ 主/次段自 $LAST_TAG 继承: $VER_BASE（patch 段 = 里程碑号，见下）"
            ;;
    esac
fi
# 大改进（兼容性 / 重大能力面）时**手工**升次段：--minor 3 ⇒ v0.3.<里程碑>
if [ -n "${MINOR_OVERRIDE:-}" ]; then
    case "$MINOR_OVERRIDE" in
        ''|*[!0-9]*) EXIT_CODE=2 die "--minor '$MINOR_OVERRIDE' 不是纯数字";;
    esac
    MINOR="$MINOR_OVERRIDE"; VER_BASE="${MAJOR}.${MINOR}"
    say "ℹ️ 次段由 --minor 指定: $VER_BASE（大改进才升 · 见 docs/RELEASE_PROCESS.md）"
fi

# ---------- 3. 里程碑号：显式 > max(CHANGELOG 标题行, 提交主题前缀) ----------
# M366（缺陷 637）：本仓流程是「**先发布、后补 CHANGELOG**」⇒ 发布那一刻 CHANGELOG 顶部
#   仍是**上一轮**的条目，只按 CHANGELOG 推断就会张冠李戴（实测：v0.2.365 的 tag 消息
#   写成「M364：M365 第 2 轮…」，v0.2.364 写成「M363：M364 第 3 轮…」，连续三版都错）。
#   而提交主题按约定以 `M<NNN>：` 开头 —— 那是**当轮**的号，比 CHANGELOG 更可信。
#   定稿：两个来源都取，**取较大者**（里程碑号单调），并在两者不一致时把事实打出来。
if [ -z "$MILESTONE" ]; then
    CHG_M=""
    if git cat-file -e "${SHA_FULL}:${CHANGELOG_PATH}" 2>/dev/null; then
        CHG_M="$(git show "${SHA_FULL}:${CHANGELOG_PATH}" \
                     | grep -E '^#{2,4}[[:space:]]' \
                     | grep -oE '\bM[0-9]{1,4}\b' | sed 's/^M//' | sort -nu | tail -1 || true)"
    fi
    SUBJ_M="$(git log -1 --format=%s "$SHA_FULL" \
                 | sed -nE 's/^M([0-9]{1,4})([:：].*)?$/\1/p' | head -1)"
    if [ -n "$CHG_M" ] && [ -n "$SUBJ_M" ] && [ "$CHG_M" != "$SUBJ_M" ]; then
        say "ℹ️ 里程碑两源不一致：CHANGELOG 顶部 M$CHG_M · 提交主题 M$SUBJ_M ⇒ 取较大者（本仓「先发布后补 CHANGELOG」）"
    fi
    MILESTONE="$(printf '%s\n%s\n' "$CHG_M" "$SUBJ_M" | grep -E '^[0-9]+$' | sort -n | tail -1 || true)"
    [ -n "$MILESTONE" ] \
        || { EXIT_CODE=2 die "推断不出里程碑：$CHANGELOG_PATH 标题行与提交主题都没有 M<NNN>；用 --milestone 显式指定"; }
    say "ℹ️ 里程碑推断: M$MILESTONE"
fi

# 里程碑必须是纯数字（容忍 --milestone m248 这种写法）
MILESTONE="${MILESTONE#m}"; MILESTONE="${MILESTONE#M}"
# 「给了 --name 但值是空」= 用错了（忘了填）⇒ 响亮，不静默退回构造名（否则会悄悄建出别的 tag）
if [ "$NAME_GIVEN" = 1 ] && [ -z "$NAME" ]; then
    EXIT_CODE=2 die "--name 收到空字符串（要么不给这个选项，要么给完整 tag 名，例 v0.2.0-m248）"
fi
if [ "$NAME_GIVEN" = 1 ]; then
    # --name 是「手输完整名」的入口 —— 也**正是事故的入口形态**（手打 v0.2.0-m245s1）。
    #   ⇒ 此处不做构造，直接用给定的名字过第 ① 道防线；里程碑号仅供消息/重定向提示用。
    TAG="$NAME"
    [ -n "$MILESTONE" ] || MILESTONE="$(printf '%s' "$TAG" | grep -oE 'm[0-9]+$' | sed 's/^m//' || true)"
else
    case "$MILESTONE" in
        ''|*[!0-9]*) EXIT_CODE=2 die "--milestone '$MILESTONE' 不是纯数字（规则: v<主版本>-m<里程碑>，无补丁后缀）";;
    esac
    TAG="v${VER_BASE}.${MILESTONE}"
fi

# ---------- 3.5 版本链闸（M368 · 缺陷 638）----------
# 为什么把这道闸放在**创建那一刻**：
#   tag 名的 patch 段就是里程碑号 ⇒ 源码里的用户可见版本必须与它一致。
#   修前 `packaging/bump_version.sh` 存在但**没有任何一步调它** ⇒ `tools/px` 的
#   `SELFHOST_VER` 从 0.2.281 一路冻到 v0.2.367（84 个里程碑没涨）：源码直跑
#   `./tools/px --version` 与发布包说**两个数**，而没有任何门看守它。
#   回补历史 tag（`--at <旧提交>` / `--move` 旧名）时版本必然对不上 ⇒ 需显式
#   `SKIP_VER_GATE=1`（**故意要人写出来**，不设默认绕过）。
if grep -qE '^v[0-9]+\.[0-9]+\.[0-9]+$' <<< "$TAG"; then
    _WANTVER="${TAG#v}"
    _VERFILE="$REPO/tools/px"
    _CURVER="$(grep -oE '^SELFHOST_VER="[0-9]+\.[0-9]+\.[0-9]+"' "$_VERFILE" 2>/dev/null \
        | head -1 | sed -E 's/^SELFHOST_VER="(.*)"$/\1/')"
    if [ ! -f "$_VERFILE" ]; then
        # 夹具仓（selftest_make_tag.sh 造的假仓库）没有源码树 ⇒ 判不了，**明示跳过**
        say "⏭  版本链闸 SKIP：$REPO 里没有 tools/px（夹具仓/裸仓），这条没有验到"
    elif [ "${SKIP_VER_GATE:-0}" = "1" ]; then
        say "⚠️ SKIP_VER_GATE=1 ⇒ **跳过**版本链闸（源码 $_CURVER ⇄ tag $TAG），仅限回补历史 tag"
    elif [ -z "$_CURVER" ]; then
        EXIT_CODE=3 die "读不到 tools/px 的 SELFHOST_VER ⇒ 拒绝打 $TAG（判据失效时不放行）"
    elif [ "$_CURVER" != "$_WANTVER" ]; then
        echo "❌ 拒绝打 tag $TAG：源码版本串是 $_CURVER，tag 要求 $_WANTVER（缺陷 638 的闸）" >&2
        echo "   tag 的 patch 段就是里程碑号 ⇒ 两者必须一致，否则发布包与源码对外的版本号分叉。" >&2
        echo "   修法：packaging/bump_version.sh $_WANTVER  → ./selfhost/rebake_bin.sh → 提交后再打 tag" >&2
        echo "   （确需回补历史 tag：SKIP_VER_GATE=1 显式绕过）" >&2
        EXIT_CODE=3 die "版本链闸拒绝"
    else
        say "✓ 版本链闸：源码 $_CURVER == tag $TAG"
    fi
fi


# ---------- 3.6 发布链出口闸（M538 · 缺陷 1033）----------
# 病（M459，2026-12-03 04:1x 实录）：preflight 判红（rc=4）→ 03:51 仍被手工打了 v0.2.459
#   ⇒ 全量 347 门与链尾收尾（release-watch / postupgrade）全跳 —— 「这是宿主面假红」靠人判断，
#     机器侧没有任何闸。1021 守入口（盖章后 20min 无链 ⇒ p1），本条守**出口**（链没起/红了不许打 tag）。
# 判据（默认开；证据目录 = DY_TAG_CHAIN_DIR，默认 /data/autodrive）：
#   A 本轮门链证据存在、判绿、且判绿头就是被 tag 的提交（口径同 packaging/chain/tag_scope_check.sh）：
#       · M<MS>-GATE-DONE（现行五机/六机链收口戳：CHAIN-VERDICT=GREEN rc=0 green=G listed=G expect=G … head=<sha>）
#       · 或 M<MS>-CHAIN-EXIT（旧形态 M432–M450：STAMP=CHAIN-VERDICT=GREEN … head=<sha>）
#     ⇒ 放行
#   B 否则要 M<MS>-TAG-OVERRIDE.md，三要素 REASON= / EVIDENCE= / ACCEPT= 全部非空
#     ⇒ 放行，并把一条台账追加到 <dir>/tag-override-ledger.tsv（谁批的 / 凭什么 / 打了哪个 tag）
#   C 都没有 ⇒ exit 6（零副作用：不创建 tag；打印缺什么、怎么补）
# 豁免：证据目录不存在（夹具仓 / CI）⇒ 响亮 SKIP（与版本链闸「夹具仓无 tools/px」同口径）；
#       SKIP_TAG_CHAIN_GATE=1 显式绕过（**仅限回补历史 tag**，故意要人写出来）。
_TAG_GATE_DIR="${DY_TAG_CHAIN_DIR:-/data/autodrive}"
if [ ! -d "$_TAG_GATE_DIR" ]; then
    say "⏭  发布链出口闸（1033）SKIP：$_TAG_GATE_DIR 不存在（夹具仓/CI），这条没有验到"
elif [ "${SKIP_TAG_CHAIN_GATE:-0}" = "1" ]; then
    say "⚠️ SKIP_TAG_CHAIN_GATE=1 ⇒ **跳过**发布链出口闸（仅限回补历史 tag）"
else
    _GMS="$(printf '%s' "$TAG" | sed -nE 's/^v[0-9]+\.[0-9]+\.([0-9]+)$/\1/p')"
    [ -n "$_GMS" ] || _GMS="$MILESTONE"
    _ev_ok=0; _ev_file=""; _ev_why="未找到证据文件（M${_GMS}-GATE-DONE 或 M${_GMS}-CHAIN-EXIT）"
    for _f in "$_TAG_GATE_DIR/M${_GMS}-GATE-DONE" "$_TAG_GATE_DIR/M${_GMS}-CHAIN-EXIT"; do
        [ -f "$_f" ] || continue
        _ev_file="$_f"
        _v="$(grep -oE 'CHAIN-VERDICT=[A-Za-z-]+' "$_f" 2>/dev/null | head -1 | cut -d= -f2)"
        _rcv="$(grep -oE '(^|[[:space:]])rc=[0-9]+' "$_f" 2>/dev/null | head -1 | grep -oE '[0-9]+')"
        _redv="$(grep -oE '(^|[[:space:]])(red|fail)=[0-9]+' "$_f" 2>/dev/null | head -1 | grep -oE '[0-9]+')"
        _tov="$(grep -oE '(^|[[:space:]])timeout=[0-9]+' "$_f" 2>/dev/null | head -1 | grep -oE '[0-9]+')"
        _g="$(grep -oE '(^|[[:space:]])green=[0-9]+' "$_f" 2>/dev/null | head -1 | grep -oE '[0-9]+')"
        _l="$(grep -oE '(^|[[:space:]])listed=[0-9]+' "$_f" 2>/dev/null | head -1 | grep -oE '[0-9]+')"
        _e="$(grep -oE '(^|[[:space:]])expect=[0-9]+' "$_f" 2>/dev/null | head -1 | grep -oE '[0-9]+')"
        if [ "$_v" != "GREEN" ]; then
            _ev_why="$_f 的判词是 CHAIN-VERDICT=${_v:-读不到}（要 GREEN）"
        elif [ -n "$_rcv" ] && [ "$_rcv" != "0" ]; then
            _ev_why="$_f 的链 rc=$_rcv（要 0）"
        elif [ -n "$_redv" ] && [ "$_redv" != "0" ]; then
            _ev_why="$_f 有红门（red/fail=$_redv）"
        elif [ -n "$_tov" ] && [ "$_tov" != "0" ]; then
            _ev_why="$_f 有超时门（timeout=$_tov）"
        elif [ -z "$_g" ]; then
            _ev_why="$_f 里没有 green=<N> 计数（判据失效不放行）"
        elif [ -n "$_e" ] && [ "$_g" != "$_e" ]; then
            _ev_why="$_f 计数不齐：green=$_g ≠ expect=$_e"
        elif [ -n "$_l" ] && [ "$_g" != "$_l" ]; then
            _ev_why="$_f 计数不齐：green=$_g ≠ listed=$_l"
        else
            # 判绿头 ⇄ 被 tag 提交：口径 = tag_scope_check.sh（判绿头须是祖先；中间只许动基线 tsv）
            _tsc="$(cd "$(dirname "$0")" && pwd)/chain/tag_scope_check.sh"
            _hsha="$(grep -oE 'head=[0-9a-f]{7,40}' "$_f" 2>/dev/null | tail -1 | cut -d= -f2)"
            if [ -z "$_hsha" ]; then
                _ev_why="$_f 里没有 head=<sha>（判绿头不可判）"
            elif [ -f "$_tsc" ]; then
                _sout="$(bash "$_tsc" --repo "$REPO" --stamp "$_f" 2>&1)"; _src=$?
                if [ "$_src" = 0 ]; then _ev_ok=1
                else _ev_why="$_f 判绿头与被 tag 提交不符：$(printf '%s' "$_sout" | head -1)"; fi
            else
                if git merge-base --is-ancestor "$_hsha" "$SHA_FULL" 2>/dev/null; then
                    _badf="$(git diff --name-only "$_hsha" "$SHA_FULL" 2>/dev/null | grep -v '^selfhost/gate_time_baseline\.tsv$' | head -3 | tr '\n' ' ')"
                    if [ -z "$_badf" ]; then _ev_ok=1
                    else _ev_why="$_f 判绿之后动了非基线面文件: $_badf"; fi
                else
                    _ev_why="$_f 判绿头 $_hsha 不是被 tag 提交 $SHA 的祖先"
                fi
            fi
        fi
        [ "$_ev_ok" = 1 ] && break
        _ev_file="$_f"
    done

    if [ "$_ev_ok" = 1 ]; then
        say "✓ 发布链出口闸（1033）：$(basename "$_ev_file") 判绿且判绿头对得上 ⇒ 放行"
    else
        _ovf="$_TAG_GATE_DIR/M${_GMS}-TAG-OVERRIDE.md"
        _ov_ok=0
        if [ -f "$_ovf" ]; then
            for _k in REASON EVIDENCE ACCEPT; do
                grep -qE "^[[:space:]]*${_k}=.*[^[:space:]]" "$_ovf" || { _ov_why="$_ovf 缺 ${_k}="; break; }
                [ "$_k" = ACCEPT ] && _ov_ok=1
            done
        else
            _ov_why="$_ovf 不存在"
        fi
        if [ "$_ov_ok" = 1 ]; then
            _acc="$(grep -m1 -E '^[[:space:]]*ACCEPT=' "$_ovf" | sed -E 's/^[[:space:]]*ACCEPT=//')"
            printf '%s\tM%s\t%s\t%s\t%s\n' "$(date -Is)" "$_GMS" "$TAG" "$SHA" "$_acc" \
                >> "$_TAG_GATE_DIR/tag-override-ledger.tsv" 2>/dev/null || true
            say "⚠️ 发布链出口闸（1033）：无判绿证据，但 $(basename "$_ovf") 三要素齐 ⇒ 放行并记账 ACCEPT=$_acc"
        else
            echo "❌ 拒绝打 tag $TAG：没有本轮门链判绿证据（缺陷 1033 的出口闸 · 退出码 6）" >&2
            echo "   证据目录 $_TAG_GATE_DIR · 期望 M${_GMS}-GATE-DONE（或 M${_GMS}-CHAIN-EXIT）" >&2
            echo "   实际：${_ev_why}" >&2
            echo "   按 2026-12-23 用户令的顺序：六机 preflight 44 门绿 → 六机联合全量门判绿 → publish_on_green --ms ${_GMS}" >&2
            echo "      （判绿收口会落 M${_GMS}-GATE-DONE，再打 tag 即放行）" >&2
            echo "   确属必须绕过（如回补历史 tag）时二选一，勿默认绕过：" >&2
            echo "     ① 写 $_ovf，三要素齐：REASON=… / EVIDENCE=… / ACCEPT=<dy-mutate-grant 签署>" >&2
            echo "     ② SKIP_TAG_CHAIN_GATE=1（仅限回补历史 tag）" >&2
            echo "   台账：$_TAG_GATE_DIR/tag-override-ledger.tsv" >&2
            exit 6
        fi
    fi
fi


# 先给**已知的错误形态**一句人话，再给通用兜底 —— 用户/后人不该靠猜。
if ! grep -qE "$TAG_NAME_RE" <<< "$TAG"; then
    echo "❌ 拒绝创建不合规 tag: $TAG" >&2
    echo "   规则只有一条: $TAG_NAME_RE（例 v0.2.271）—— 第三段就是**里程碑号**，没有 -m 后缀。" >&2
    # 「补丁后缀」是最常见的错法（我 2026-10-03 就是这么错的）：直接给出合规名。
    if grep -qE -- '-m[0-9]+s[0-9]+$' <<< "$TAG"; then
        # M272：建议名必须是**新形态**（v<次段>.<里程碑>）—— 旧形态自 M272 起不可新建，
        #   否则「按提示照做」还会再被拒一次（把报错引向错误的方向）。
        SUGGEST="$(printf '%s' "$TAG" | sed -nE 's/^v([0-9]+)\.([0-9]+)\.[0-9]+-m([0-9]+)s[0-9]+$/v\1.\2.\3/p')"
        [ -n "$SUGGEST" ] || SUGGEST="v0.2.<里程碑号>"
        echo "   你写的是「补丁后缀」形态（-mNsN）。合规做法有两条:" >&2
        echo "     ① 该里程碑**已有** tag ⇒ 把同一个 tag 重定向到最终提交（**不要造新名字**）:" >&2
        echo "          packaging/make_tag.sh --move --name $SUGGEST" >&2
        echo "     ② 该里程碑**还没有** tag ⇒ 用合规名:" >&2
        echo "          packaging/make_tag.sh --name $SUGGEST" >&2
    fi
    echo "   为什么这不是风格问题（2026-10-03 实测，用户报障「影响镜像同步」）:" >&2
    echo "     · pxrepo_mirror.sh 的版本序会**静默过滤**违规 tag ⇒ 镜像永远停在旧版；" >&2
    echo "     · build_rpm.sh 把短横线之后整段当 MILESTONE ⇒ rpm 包名被污染" >&2
    echo "       (puxian-0.2.0-1.m248s1.el9.x86_64.rpm) ⇒ xcheck-rpm-tree 判红 ⇒ **镜像停摆**。" >&2
    exit 3
fi

# 默认消息：提交主题若已带 `M<N>` 前缀就不再叠一层（否则会出现「M248：M248：xxx」）。
_SUBJ="$(trunc_utf8 "$(git log -1 --format=%s "$SHA_FULL")" 80)"
if [ -n "$MSG" ]; then
    TARGET_TAG_MSG="$MSG"
elif grep -qE "^M${MILESTONE}([:：]| |\$)" <<< "$_SUBJ"; then
    TARGET_TAG_MSG="$_SUBJ"
else
    TARGET_TAG_MSG="M${MILESTONE}：${_SUBJ}"
fi

# ---------- 4.5 发布收据引用 + 「全绿」闸（M514 批 1 · 2026-12-15）----------
# 硬要求（M514-PLAN §2 · 用户 2026-12-12 06:15 批准）：
#   · tag 消息**引用收据**（/data/autodrive/release-receipt-<tag>.md），不再写「N/N 绿」
#   · 收据由 /data/autodrive/mk_release_receipt.sh 机器生成（不许手写）
#   · assumed 栏为空（且 violated=0）时才允许写通过性全称（「全绿」）
# 收据目录可注入（DY_RECEIPT_DIR）：夹具仓/CI 无此目录 ⇒ 不引用、不误伤。
RECEIPT_DIR="${DY_RECEIPT_DIR:-/data/autodrive}"
RECEIPT=""; R_PROVEN=""; R_ASSUMED=""; R_VIOLATED=""
RECEIPT_NAME="release-receipt-${TAG}.md"
if [ -r "$RECEIPT_DIR/$RECEIPT_NAME" ]; then
    RECEIPT="$RECEIPT_DIR/$RECEIPT_NAME"
    _rc="$(grep -m1 -oE 'registry=[0-9]+ = proven=[0-9]+ \+ assumed=[0-9]+ \+ violated=[0-9]+' "$RECEIPT" 2>/dev/null || true)"
    R_PROVEN="$(printf '%s' "$_rc" | sed -n 's/.*proven=\([0-9]*\).*/\1/p')"
    R_ASSUMED="$(printf '%s' "$_rc" | sed -n 's/.*assumed=\([0-9]*\).*/\1/p')"
    R_VIOLATED="$(printf '%s' "$_rc" | sed -n 's/.*violated=\([0-9]*\).*/\1/p')"
fi
if [ -n "$RECEIPT" ] && [ -n "$R_PROVEN" ]; then
    TARGET_TAG_MSG="${TARGET_TAG_MSG} ｜ 收据 ${RECEIPT_NAME}：proven=${R_PROVEN} assumed=${R_ASSUMED:-?} violated=${R_VIOLATED:-?}"
elif [ -n "$RECEIPT" ]; then
    # 收据存在但解析不出计数行 ⇒ 当「无收据可证」（fail-closed，不猜）
    RECEIPT=""
fi
if grep -qE '全绿|[0-9]+/[0-9]+[[:space:]]*绿' <<< "$TARGET_TAG_MSG"; then
    if [ -z "$RECEIPT" ] || [ "${R_ASSUMED:-x}" != "0" ] || [ "${R_VIOLATED:-x}" != "0" ]; then
        echo "❌ 拒绝打 tag $TAG：tag 消息含「全绿 / N/N 绿」通过性全称，但收据不支持这个说法（M514 硬要求）" >&2
        echo "   收据：${RECEIPT:-$RECEIPT_DIR/$RECEIPT_NAME（不存在）}" >&2
        echo "   计数：proven=${R_PROVEN:-?} assumed=${R_ASSUMED:-?} violated=${R_VIOLATED:-?}" >&2
        echo "   修法：① 先跑 /data/autodrive/mk_release_receipt.sh --ms $MILESTONE 生成收据；" >&2
        echo "         ② 消息改引用收据（例：--msg 'M${MILESTONE}：…（详见 release-receipt-${TAG}.md）'）；" >&2
        echo "         ③ assumed 非空时不得写通过性全称（硬要求：assumed 为空才允许）" >&2
        EXIT_CODE=3 die "收据闸拒绝（M514）"
    fi
fi

# ---------- 5. 已存在？ ----------
EXISTS=0; OLD_SHA=""
if git rev-parse -q --verify "refs/tags/$TAG" >/dev/null 2>&1; then
    EXISTS=1
    OLD_SHA="$(git rev-parse "refs/tags/$TAG^{commit}" 2>/dev/null || git rev-parse "refs/tags/$TAG")"
fi

if [ "$EXISTS" = 1 ] && [ "$OLD_SHA" = "$SHA_FULL" ]; then
    say "✅ $TAG 已存在且已指向 $SHA —— 无需动作"
    say "   推送（若尚未推）: git push origin main $TAG"
    exit 0
fi

if [ "$EXISTS" = 1 ] && [ "$DO_MOVE" != 1 ]; then
    echo "❌ $TAG 已存在，指向 ${OLD_SHA:0:7}（≠ $SHA）" >&2
    echo "   若这是**该里程碑的补丁轮**（把同一 tag 移到最终提交），加 --move:" >&2
    echo "     packaging/make_tag.sh --move --milestone $MILESTONE${AT:+ --at $AT}" >&2
    echo "   若这是**新的里程碑**，说明 CHANGELOG 还没写新条目（或该用 --milestone 指定）。" >&2
    exit 4
fi

# ---------- 6. 干跑（只读入口：**不得有副作用** · M244 缺陷 412 的纪律）----------
if [ "$DRY" = 1 ]; then
    say "── dry-run（不创建、不推送）──"
    say "  tag 名   : $TAG"
    say "  指向提交 : $SHA ($(trunc_utf8 "$(git log -1 --format=%s "$SHA_FULL")" 60))"
    say "  消息     : $TARGET_TAG_MSG"
    say "  动作     : $([ "$EXISTS" = 1 ] && echo '重定向（原指向 '"${OLD_SHA:0:7}"'）' || echo '新建')"
    say "  推送命令 : git push${DO_PUSH:+} origin main $TAG"
    exit 0
fi

# ---------- 7. 创建（重定向时先删后建 —— 保留 annotated 形态）----------
if [ "$EXISTS" = 1 ]; then
    git tag -d "$TAG" >/dev/null || die "删除旧 tag 失败（$TAG）"
    say "♻️ 已删除旧 $TAG（原 ${OLD_SHA:0:7}）⇒ 将重定向到 $SHA"
fi
git tag -a "$TAG" "$SHA_FULL" -m "$TARGET_TAG_MSG" || { EXIT_CODE=3 die "创建 tag 失败"; }
say "✅ 已创建 annotated tag $TAG → $SHA"

# ---------- 8. 自证：名字必须能被「事后守卫」的正则接受 ----------
if ! grep -qE "$TAG_NAME_RE" <<< "$TAG"; then
    EXIT_CODE=3 die "自证失败：刚创建的 $TAG 不匹配规则（不该发生）"
fi
say "   ✔ 自证：匹配 $TAG_NAME_RE"

# ---------- 9. 推送（main + tag **同一次** push）----------
if [ "$DO_PUSH" = 1 ]; then
    REMOTE="${PX_TAG_REMOTE:-origin}"
    CUR_BRANCH="$(git rev-parse --abbrev-ref HEAD 2>/dev/null || echo '')"
    REFS=("$TAG")
    # M245 补 实测事故：先推 main、后推 tag ⇒ tag-guard 的 checkout 快照可能早于 tag 到达。
    #   本仓正常节奏是「commit → 跑全量门 ~90min → push」⇒ 提交年龄 > grace ⇒ 触发。
    #   ⇒ 只要本地领先，就把 main 与 tag **一次推**。
    if [ -n "$CUR_BRANCH" ] && git rev-parse -q --verify "refs/remotes/$REMOTE/$CUR_BRANCH" >/dev/null 2>&1; then
        AHEAD="$(git rev-list --count "refs/remotes/$REMOTE/$CUR_BRANCH..$CUR_BRANCH" 2>/dev/null || echo 0)"
        [ "${AHEAD:-0}" -gt 0 ] && REFS=("$CUR_BRANCH" "$TAG")
    fi
    say "📤 git push $REMOTE ${REFS[*]}"
    git push "$REMOTE" "${REFS[@]}" || { EXIT_CODE=5 die "推送失败"; }
    say "✅ 已推送: ${REFS[*]}"

    # ---------- 9b. 发版通知（用户令 2026-11-02 20:53：「打 tag 后通知到我的 ws-android」）----------
    #   通道唯一：/data/app/ws/data/autodrive/notify_release.sh → dy-notify.sh p0 → ws-android。
    #   纪律（三条都是踩出来的）：
    #     ① **通知是旁路**：任何失败都不改本脚本退出码 —— 发布是主事，通知是附属，反过来就是灾难；
    #     ② 幂等：同 tag 同状态只发一次（release_guard 也会兜底调用，不能刷屏）；
    #     ③ 投递失败不留标记 ⇒ 下次调用重试；dy-notify 另有 pending-user 重投兜底（缺陷 646）。
    NOTIFY_HOOK="${PX_RELEASE_NOTIFY_HOOK:-/data/app/ws/data/autodrive/notify_release.sh}"
    if [ -x "$NOTIFY_HOOK" ]; then
        timeout 15 "$NOTIFY_HOOK" "$TAG" "$SHA_FULL" PUSHED make_tag || true
    else
        say "   （发版通知 hook 不存在，跳过：$NOTIFY_HOOK）"
    fi
else
    say "   下一步（**main 与 tag 同一次 push** · 消 push 竞态）:"
    say "     git push origin main $TAG"
fi
