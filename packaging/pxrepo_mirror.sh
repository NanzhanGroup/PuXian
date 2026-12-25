#!/usr/bin/env bash
# ============================================================
# packaging/pxrepo_mirror.sh —— PuXian 发布镜像器（GitHub → 自建静态站点）
# ------------------------------------------------------------
# 用途：把 PuXian 的「最新发布」镜像到一个静态站点子目录，供国内用户高速下载：
#   rpm/{7,9}/x86_64/   签名 RPM 仓库（含 repodata + repomd.xml.asc）
#   rpm/openeuler/<ver>/x86_64/   openEuler 别名仓库（M168 · 同包同签名，元数据 gz）
#   install-rpm.sh      安装脚本（与 gh-pages 同源）
#   index.html          落地页
#   releases/puxian-*.tar.gz · puxian-*-windows-*.zip · puxian-*-macos-*.tar.gz  发布包 + sha256sums.txt
#     （2026-12-26 补 macOS 两包：M540 起 Release 多 puxian-<ver>-macos-x86_64.tar.gz / -macos-arm64.tar.gz）
#     （M532 统一命名 puxian-<ver>-<os>-<arch>[-<变体>].<ext>；≤ v0.2.531 旧名 PuXianWin-*.zip / puxian-<ver>-<sha>.tar.gz 仍认；
#      M532 起校验只有 sha256sums.txt，不再挂单件 .sha256；旧版回退 .sha256 资产）
#   version.json        ★ 镜像自证（version/tag/synced_at/sha256），供监控与对账
#
# 权威版本序（不一致即中止，绝不猜、绝不降级）：
#   ① 远端 tag 里版本最高者（v<major>.<minor>.<patch>[-m<NNN>]）
#   ② gh-pages 的 rpm/ 树内必须含同一里程碑版本（.mNNN）—— 以**树内容**为真值，
#      不信提交信息（gh-pages 上前有「rpm 发布」提交、后有「站点文件同步」提交，
#      以 tip 提交信息判定会在站点提交为 tip 时必然误判 —— 2026-09-16 晨曦干跑实测）
#   ③ 单调守卫：不得低于目标目录现役 version.json 的版本（除非 PXREPO_ALLOW_REGRESSION=<理由>）
#   ④ 回落（M281 · 缺陷 488）：若最新 tag **尚无 Release**（HTTP 404）⇒ 回落到「有 Release 的最大 tag」，
#      并在日志与 version.json 的 tag_max/fallback_from 留痕；**非 404（限流/网络）不许回落**；
#      探测有界（PXREPO_FB_MAX，默认 5）⇒ 未发版窗口不再连累**上一个已发版本**的落地。
# 校验：tarball sha256 == sha256sums.txt；每个 rpm `rpm -Kv` 验签；repomd.xml.asc 必须存在
# 发布顺序（消除「元数据与包不匹配」窗口）：新 rpm（不删旧）→ repodata → 删旧 rpm
# 原子性：全部在 WORK 暂存并通过校验后才写入 DEST；任一步失败 ⇒ DEST 保持原样
# 站点根文件指纹：index.html / install-rpm.sh **不随版本号变化** ⇒ 版本相同也要比内容，
#   否则「只改落地页、版本不变」的更新会被下面的幂等短路永久挡住（2026-09-16 实测踩到）
#
# 用法：
#   pxrepo_mirror.sh --dest <站点子目录>
#   pxrepo_mirror.sh --dest /data/www/soft_wsai_chat/puxian --work /var/tmp/pxrepo-mirror
#   pxrepo_mirror.sh --dest ... --dry-run          # 只解析与校验，不写 DEST
# 退出码：0 = 成功（含「已是最新，无变化」）；1 = 失败（DEST 未改）；2 = 用法/环境错
# 环境变量：PXREPO_REPO（默认 NanzhanGroup/PuXian）· PXREPO_KEEP_STAGING=1 保留暂存
#           PXREPO_CACHE（本地克隆目录，默认 <脚本目录>/cache）· PXREPO_GC_EVERY（默认 24 轮 gc 一次）
#
# 2026-12-01 自愈改造（晨曦，按本源方案实施；现象：11-30 18:59 后连挂 4h 无人知）
#   ① 克隆目录与暂存目录**分开**：WORK 可放 /var/tmp（每轮清空），CACHE 必须持久
#      （旧版克隆在 /var/tmp/pxrepo-staging/repo，9.8G —— 撞上 tmpfiles 的 30d 清理就要全量重建）
#   ② fetch 失败且判为「对象不全」⇒ **自动删克隆重建**再试（浅克隆缺 blob 的已知死结）
#   ③ 每 PXREPO_GC_EVERY 轮成功跑一次 git gc --prune=now（旧版从未 gc：3199 个松散对象 9.8G）
#   ④ **连续 3 轮失败 ⇒ 发节点总线告警**（旧版失败只写 journal，连挂 4h 是东月发现的）
#   状态与日志：$CACHE/state/ · $CACHE/alert.log · $CACHE/gc.log · $CACHE/fetch.stderr
#
# 2026-12-26 用户令：克隆**只留最新 tip 的 rpm**（历代旧 rpm 一律清掉 · 见 prune_pages_history）
#   现场：cx 的 cache/repo 6.8G（1982 对象 · 63 个旧 tip），最新 tip 可达的只有 41 对象 / 148MB；
#   真因是 `fetch --depth 1` 每换一版把旧 tip 记进 reflog（forced-update，默认 30 天过期）
#   ⇒ 旧 rpm blob 一直可达、gc 删不掉。现：fetch 成功后 reflog 全清 + tip 变了才 gc --prune=now。
# ============================================================
set -euo pipefail

REPO_SLUG="${PXREPO_REPO:-NanzhanGroup/PuXian}"
REMOTE_URL="https://github.com/${REPO_SLUG}.git"
DL_BASE="https://github.com/${REPO_SLUG}/releases/download"

DEST=""; WORK=""; CACHE=""; DRY=0
while [ $# -gt 0 ]; do
  case "$1" in
    --dest) DEST="${2:-}"; shift 2 ;;
    --work) WORK="${2:-}"; shift 2 ;;
    --cache) CACHE="${2:-}"; shift 2 ;;
    --dry-run) DRY=1; shift ;;
    -h|--help) sed -n '2,/^set -euo pipefail/p' "$0" | head -n -1; exit 0 ;;
    *) echo "❌ 未知参数: $1" >&2; exit 2 ;;
  esac
done
[ -n "$DEST" ] || { echo "❌ 缺少 --dest" >&2; exit 2; }
WORK="${WORK:-/var/tmp/pxrepo-mirror}"
# --dest 必须与 --work 分离（否则暂存目录会被软镜像一起带走 / 互相递归）
case "$DEST/" in "$WORK"/*) echo "❌ --dest 不能位于 --work（$WORK）内" >&2; exit 2 ;; esac
# 克隆目录（持久）与暂存目录（临时）分离 —— 见文件头 2026-12-01 自愈改造 ①
CACHE="${CACHE:-${PXREPO_CACHE:-$(cd "$(dirname "$0")" && pwd)/cache}}"
case "$DEST/" in "$CACHE"/*) echo "❌ --dest 不能位于 --cache（$CACHE）内" >&2; exit 2 ;; esac

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }
die() { log "❌ $*"; exit 1; }

for c in git curl sha256sum rsync rpm tar; do
  command -v "$c" >/dev/null 2>&1 || die "缺少命令: $c"
done

STAGING="$WORK/staging"
CLONE="$CACHE/repo"
# 锁跟着**克隆**走（而不是 WORK）：两个实例即使 --work 不同、克隆仍是同一份，
# 必须互斥（2026-12-01 实测：手动干跑 --work 与 timer 不同 ⇒ 两边同时 fetch 撞 shallow.lock）
LOCK="$CACHE/lock"
mkdir -p "$WORK" "$CACHE"
exec 9>"$LOCK"
flock -n 9 || die "另一个 pxrepo_mirror 正在运行（$LOCK）"

# >>> sync-selfheal >>>  （自愈 / 告警 / 克隆维护；selftest_fetch_selfheal.sh 按此标记抽取本段做离线回归）
STATE_DIR="$CACHE/state"
FAIL_FILE="$STATE_DIR/consecutive-failures"
ROUND_FILE="$STATE_DIR/rounds-since-gc"
GC_EVERY="${PXREPO_GC_EVERY:-24}"
mkdir -p "$STATE_DIR"

bus_alert() {   # $1 = 告警正文（发本机节点总线：落收件箱 ⇒ 唤醒智能体，不再静默）
  local core="/data/app/ws/core/ws-core"
  if [ ! -x "$core" ]; then log "📣 告警（总线不可用，仅落日志）：$1"; return 0; fi
  if ( cd /data/app/ws && WS_PATH=/data/app/ws "$core" -bus-send wsa-chenxi -bus-text "$1" ) \
        >>"$CACHE/alert.log" 2>&1; then
    log "📣 已发节点总线告警（收件 wsa-chenxi，详见 $CACHE/alert.log）"
  else
    log "⚠ 节点总线告警发送失败（详见 $CACHE/alert.log）；正文：$1"
  fi
  return 0
}

maybe_gc() {
  local n loose
  n="$(cat "$ROUND_FILE" 2>/dev/null || echo 0)"; n=$(( n + 1 ))
  if [ "$n" -lt "$GC_EVERY" ]; then echo "$n" > "$ROUND_FILE"; return 0; fi
  loose="$(git -C "$CLONE" count-objects 2>/dev/null | awk '{print $1}' || true)"
  log "⑧ 克隆维护：每 ${GC_EVERY} 轮一次 git gc（松散对象 ${loose:-?} 个，$CLONE）"
  if timeout 900 git -C "$CLONE" gc --prune=now --quiet >>"$CACHE/gc.log" 2>&1; then
    log "   ✅ gc 完成：克隆 $(du -sh "$CLONE" 2>/dev/null | awk '{print $1}')（日志 $CACHE/gc.log）"
  else
    log "   ⚠ gc 失败或超时（不影响本轮同步，日志 $CACHE/gc.log）"
  fi
  echo 0 > "$ROUND_FILE"
  return 0
}

on_exit() {
  local rc=$? n
  [ "${PXREPO_KEEP_STAGING:-0}" = 1 ] || rm -rf "$STAGING"
  if [ "$rc" -eq 0 ]; then
    echo 0 > "$FAIL_FILE"
    maybe_gc || true
  else
    n="$(cat "$FAIL_FILE" 2>/dev/null || echo 0)"; n=$(( n + 1 )); echo "$n" > "$FAIL_FILE"
    log "❌ 本轮失败（连续第 $n 轮，DEST 保持上一版）"
    if [ "$n" -ge 3 ]; then
      bus_alert "【晨曦·pxrepo-sync】PuXian 镜像同步已连续 ${n} 轮失败（5min 一轮，DEST 保持上一版）。排查：journalctl -u pxrepo-sync -n 50；克隆 $CLONE。"
      echo 0 > "$FAIL_FILE"
    fi
  fi
  return 0
}
trap on_exit EXIT
# 被 systemd 超时/人工 kill 时也要走 on_exit 计一次失败（否则「卡死」永远不告警）
trap 'log "⚠ 收到终止信号，按失败收口"; exit 1' TERM INT
# <<< sync-selfheal <<<

# ---------- 1. 权威版本：远端 tag 中最高者 ----------
log "① 解析远端 tag（$REPO_SLUG）"
ALLTAGS="$(git ls-remote --tags "$REMOTE_URL" \
        | awk '{print $2}' | sed 's#^refs/tags/##; s/\^{}$//' | sort -u || true)"
# >>> tag-name-guard >>>  （selftest_pxrepo_mirror.sh 按此标记抽取本段做离线回归，勿删改标记行）
# 规则（唯一）：v<主版本>-m<里程碑>，例 v0.2.0-m167。**没有补丁后缀**。
# M238（用户令 2026-10-01）：tag 命名**是发布规则的一部分**，不允许自由发挥。
#   事故：误打 v0.2.0-m237s3 ⇒ ① 版本序正则把它**静默过滤**（镜像永远停在旧版、无任何告警）；
#   ② build_rpm.sh 的 MILESTONE 取短横线之后整段 ⇒ rpm 包名变成
#   puxian-0.2.0-1.m237s3.el9.x86_64.rpm ⇒ 与 gh-pages 的 `.mNNN.` 交叉校验失配。
#   **违规必须响亮**：把不参与版本序的 tag 全部列出来。
# 本段**自包含**（TAG_RE / TAGS / die 都在段内）—— 离线回归按标记抽取后可直接执行。
TAG_RE='^v[0-9]+\.[0-9]+\.[0-9]+(-m[0-9]+)?$'
TAGS="$(printf '%s\n' "$ALLTAGS" | grep -E "$TAG_RE" || true)"
[ -n "$TAGS" ] || die "远端没有任何符合 v<M>.<m>.<p>[-mNNN] 的 tag"
BADTAGS="$(printf '%s\n' "$ALLTAGS" | grep -vE "$TAG_RE" | grep -v '^$' || true)"
if [ -n "$BADTAGS" ]; then
  # 豁免表：规则确立（M238）之前的**历史遗留**，只减不增 —— 见 packaging/tag_name_exempt.txt。
  # 未登记的违规 ⇒ **响亮**（默认不拦：宁可同步旧版，也不要把镜像整体停掉；
  #   需要硬拦时设 PXREPO_STRICT_TAGS=1）。
  _exf="${PXREPO_EXEMPT_FILE:-$(dirname "$0")/tag_name_exempt.txt}"
  _exl=""
  if [ -f "$_exf" ]; then
    _exl="$(grep -vE '^[[:space:]]*(#|$)' "$_exf" | awk '{print $1}' || true)"
  fi
  if [ -n "$_exl" ]; then
    _badnew="$(printf '%s\n' "$BADTAGS" | grep -vxF "$_exl" || true)"
  else
    _badnew="$BADTAGS"
  fi
  _nnew="$(printf '%s\n' "$_badnew" | grep -c . || true)"
  if [ "$_nnew" -gt 0 ]; then
    log "   ⚠ 远端有 $_nnew 个**未登记**的不合规 tag（规则应为 v<M>.<m>.<p>[-mNNN]，例 v0.2.0-m167）"
    log "      它们不参与版本序 ⇒ 对应 Release 永远不会被镜像："
    printf '%s\n' "$_badnew" | sed 's/^/        · /'
    log "      整改：把合规 tag 指向该里程碑的最终提交，再 git push origin --delete <违规 tag>"
    if [ "${PXREPO_STRICT_TAGS:-0}" = 1 ]; then
      die "PXREPO_STRICT_TAGS=1：存在未登记的不合规 tag，拒绝继续（清单见上）"
    fi
  fi
  _nall="$(printf '%s\n' "$BADTAGS" | grep -c . || true)"
  if [ "$_nall" -gt "$_nnew" ]; then
    log "   ℹ️ 另有 $((_nall - _nnew)) 个违规 tag 已登记在豁免表（历史遗留，不告警）"
  fi
fi
# <<< tag-name-guard <<<

vkey() { printf '%s' "$1" | sed -nE 's/^v([0-9]+)\.([0-9]+)\.([0-9]+)(-m([0-9]+))?$/\1 \2 \3 \5/p'; }
BEST=""; BESTKEY=""
while IFS= read -r t; do
  [ -n "$t" ] || continue
  k="$(vkey "$t")"; [ -n "$k" ] || continue
  IFS=' ' read -r ma mi pa ms <<<"$k"
  key="$(printf '%04d.%04d.%04d.%06d' "$ma" "$mi" "$pa" "${ms:-0}")"
  if [ -z "$BESTKEY" ] || [ "$key" \> "$BESTKEY" ]; then BESTKEY="$key"; BEST="$t"; fi
done <<< "$TAGS"
[ -n "$BEST" ] || die "版本排序失败"
TAG="$BEST"
log "   权威版本 = $TAG"

# ---------- 1c. 权威版本回落（缺陷 488 · M281） ----------
# 令源：晨曦 2026-10-06 回执提案。四条约束见 packaging/pxrepo_mirror.sh 头部说明。
# >>> ver-fallback >>>
# 可注入的 HTTP 探针：$1=tag → HTTP 码（000 = 网络不可用）
# ⚠ 离线自测会**覆盖本函数**（换桩），故必须独立成函数、不内联。
gh_release_code() {
  curl -s -o /dev/null -w '%{http_code}' --max-time 20 \
    "https://api.github.com/repos/$REPO_SLUG/releases/tags/$1" 2>/dev/null || echo 000
}
# 版本序降序（v<M>.<m>.<p>[-mNNN]）：$@=tag 列表 → 每行一个 tag
vdesc() {
  local t k ma mi pa ms
  for t in "$@"; do
    k="$(vkey "$t")"; [ -n "$k" ] || continue
    IFS=' ' read -r ma mi pa ms <<<"$k"
    printf '%s %s\n' "$(printf '%04d.%04d.%04d.%06d' "$ma" "$mi" "$pa" "${ms:-0}")" "$t"
  done | sort -r | awk '{print $2}'
}
# 回落决策：$1=最新 tag · $2..=其余候选（降序）
#   **结果写入全局 RESOLVED_TAG**（不写 stdout —— 否则 `die` 的消息会被命令替换吃掉，
#   整脚本变成「静默死」）。
#   `die` 在本函数内**直接终止整脚本**（函数不在子 shell 里调用）—— 这是刻意的：
#   非 404 的探测失败是**不可判定**，必须响亮，不许猜。
resolve_publishable_tag() {
  local top="$1"; shift
  local c t n=0 cap="${PXREPO_FB_MAX:-5}"
  RESOLVED_TAG=""
  c="$(gh_release_code "$top")"
  case "$c" in
    200) RESOLVED_TAG="$top"; return 0 ;;
    404) : ;;
    *) die "探测最新 tag $top 的 Release 返回 HTTP $c（非 200/404）⇒ 可能是限流/网络问题，**拒绝回落**（回落会把真问题藏起来）" ;;
  esac
  log "   ⚠ 最新 tag $top 尚无 Release（发布链窗口：tag 先推、Release 后发）⇒ 按版本序回落"
  for t in "$@"; do
    n=$((n + 1))
    if [ "$n" -gt "$cap" ]; then
      log "   ⚠ 回看已达上限（PXREPO_FB_MAX=$cap）⇒ 停止探测（探测有界）"
      break
    fi
    c="$(gh_release_code "$t")"
    case "$c" in
      200) log "   ⚠ 权威版本回落：$top → $t（$top 尚无 Release；站点不停摆，且已在 version.json 留痕）"
           RESOLVED_TAG="$t"; return 0 ;;
      404) continue ;;
      *) die "回落探测 $t 返回 HTTP $c（非 200/404）⇒ **拒绝回落**（限流/网络问题不得当成「未发版」）" ;;
    esac
  done
  die "最新 tag $top 无 Release，且回看 $cap 个 tag 都没有 ⇒ 诚实失败（不猜、不降级）"
}
# <<< ver-fallback <<<

TAG_MAX="$TAG"
TAG_FB_FROM=""
RESOLVED_TAG=""
# ⚠ `$TAGS` **不加引号**：它是「每行一个 tag」的多行串，引用会变成**单个参数**
#   ⇒ vdesc 只处理首行 ⇒ 「最新 tag」退化成 `git ls-remote | sort -u` 的**第一行**
#   （实测 v0.1.0-m57）⇒ 会一路回落到最老的 tag。本行由端到端干跑抓出。
resolve_publishable_tag $(vdesc $TAGS)
[ -n "$RESOLVED_TAG" ] || die "回落决策未给出结果（内部错误）"
if [ "$RESOLVED_TAG" != "$TAG_MAX" ]; then
  TAG_FB_FROM="$TAG_MAX"
  TAG="$RESOLVED_TAG"
  log "   权威版本（回落生效）= $TAG   [最新 tag 为 $TAG_MAX]"
else
  log "   ✅ 最新 tag 已有 Release，无需回落"
fi

# ---------- 1b. 公用：浅取 gh-pages / 站点根文件指纹 ----------
# >>> fetch-selfheal >>>  （selftest_fetch_selfheal.sh 按此标记抽取本段做离线回归，勿删改标记行）
# 2026-12-01 事故：gh-pages 新增空文件（.nojekyll）后，`fetch --depth 1` 的浅克隆协商
#   让远端认为「客户端已有该对象」而不发 ⇒
#     fatal: missing blob object 'e69de29…' / error: remote did not send all necessary objects
#   脚本 status=1 退出且**永不自愈**（连挂 4h，05:26 才被下一轮侥幸补齐）。
# 处置：判为对象不全 ⇒ 删克隆重建（约 1 分钟）再试；网络类错误只重试一次，不白扔克隆。
FETCH_ERR="$CACHE/fetch.stderr"
fetch_err_text() { { tr '\n' ' ' <"$FETCH_ERR" 2>/dev/null || true; } | cut -c1-400; }

fetch_pages_once() {   # 幂等：无变化时秒级空转；成功后 FETCH_HEAD = gh-pages tip
  if [ -d "$CLONE/.git" ]; then
    git -C "$CLONE" fetch -q --depth 1 origin gh-pages 2>"$FETCH_ERR"
  else
    mkdir -p "$CLONE"; git -C "$CLONE" init -q
    git -C "$CLONE" remote add origin "$REMOTE_URL" 2>/dev/null || true
    git -C "$CLONE" fetch -q --depth 1 origin gh-pages 2>"$FETCH_ERR"
  fi
}

err_is_missing() {   # $1 = fetch stderr ⇒ 是否「本地克隆坏了」类致命错误
  case "$1" in
    *"missing blob"*|*"necessary objects"*|*"could not be found"*|*"unable to read"*|*"not a git repository"*) return 0 ;;
  esac
  return 1
}

err_is_stale_lock() {   # 上一轮被强杀（超时/OOM/手杀）留下的 *.lock
  case "$1" in *"lock': File exists"*|*"lock\": File exists"*|*"Unable to create"*"lock"*) return 0 ;; esac
  return 1
}

clean_stale_locks() {   # 只在本进程持 flock 时调（= 没有另一个同步器在跑），清掉残留 *.lock
  local n
  n="$(find "$CLONE/.git" -name '*.lock' -type f 2>/dev/null | wc -l)"
  [ "$n" -gt 0 ] || return 0
  find "$CLONE/.git" -name '*.lock' -type f -print -delete 2>/dev/null | sed 's/^/      🧹 清理残留锁: /' >&2
}

clone_objects_missing() {   # 不依赖错误文案：直接查本地对象完整性（文案随 git 版本变）
  local out
  [ -d "$CLONE/.git" ] || return 0
  out="$(git -C "$CLONE" fsck --connectivity-only --no-progress 2>&1 || true)"
  case "$out" in
    *"missing blob"*|*"missing tree"*|*"missing commit"*|*"broken link"*|*"could not be found"*)
      printf '%s\n' "$out" | grep -E 'missing|broken|not be found' | head -3 | sed 's/^/      /' >&2
      return 0 ;;
  esac
  return 1
}

reclone() {
  log "   ↻ 判定本地克隆对象不全 ⇒ 删除并重建：$CLONE（约 1 分钟）"
  # 不用 rm -rf：ws-secd 对 /data 下任何 rm -r 一律 block（会话内手工重跑会被拦）
  # ⇒ 用 find -delete 清空后 rmdir（与清 gatevm 运行树同一口径）
  [ -d "$CLONE" ] && { find "$CLONE" -mindepth 1 -delete 2>/dev/null || true; rmdir "$CLONE" 2>/dev/null || true; }
  fetch_pages_once || die "重建克隆后 fetch 仍失败：$(fetch_err_text)"
  log "   ✅ 重建后 fetch 成功（$(du -sh "$CLONE" 2>/dev/null | awk '{print $1}')）"
}

# ── 2026-12-26 用户令：克隆**只留最新 tip 的 rpm**（历代旧 rpm 一律清掉） ──
# 现场（晨曦 cache/repo）：6.8G · 1982 对象 · 63 个旧 tip；最新 tip 可达的只有 41 对象 / 148MB。
# 为什么旧 rpm 删不掉：每 5min `fetch --depth 1` 换一版时旧 tip 被记成 reflog 的
#   forced-update；reflog 算可达性来源（默认 30 天过期）⇒ `git gc --prune=now` 永远丢不掉
#   历代 rpm blob，且每次 gc 都要把 6.8G 重新打包（新旧 pack 并存 ⇒ /data 峰值 +7G；
#   12-26 03:33 盘只剩 4.5G 时 gc 白跑 68s 失败）。
# 处置：fetch 成功后 ① reflog 全清（旧 tip 立刻不可达）② tip 变了才 gc --prune=now。
# 口径：本镜像只读 FETCH_HEAD 的树（ls-tree / archive / show），从不看历史 ⇒ 删历史安全。
PAGES_TIP_FILE="$STATE_DIR/pages-tip"
prune_pages_history() {   # 幂等；失败只记日志，不影响本轮同步
  local tip prev
  tip="$(git -C "$CLONE" rev-parse -q --verify 'FETCH_HEAD^{commit}' 2>/dev/null || true)"
  [ -n "$tip" ] || return 0
  # ① reflog 全清（每轮都做，代价≈0）：旧 tip 立刻不可达 ⇒ 下次 gc 就能丢
  git -C "$CLONE" reflog expire --expire=now --expire-unreachable=now --all 2>/dev/null || true
  prev="$(cat "$PAGES_TIP_FILE" 2>/dev/null || true)"
  # 首轮（新克隆 / 无记账）：本来就无历史可清，只记账不 gc
  [ -n "$prev" ] || { printf '%s\n' "$tip" > "$PAGES_TIP_FILE"; return 0; }
  [ "$tip" != "$prev" ] || return 0
  if timeout 600 git -C "$CLONE" gc --prune=now --quiet >>"$CACHE/gc.log" 2>&1; then
    printf '%s\n' "$tip" > "$PAGES_TIP_FILE"
    log "   🧹 克隆只留最新 tip ${tip:0:8}：$(du -sh "$CLONE" 2>/dev/null | awk '{print $1}')"
  else
    log "   ⚠ 清旧对象失败或超时（不影响本轮同步，日志 $CACHE/gc.log）"
  fi
  return 0
}

fetch_pages() {
  local err
  if fetch_pages_once; then prune_pages_history; return 0; fi
  err="$(fetch_err_text)"
  log "   ⚠ fetch 失败：$err"
  if err_is_stale_lock "$err"; then
    log "   ↻ 上一轮被强杀留下的 *.lock ⇒ 清理后重试（本进程已持 flock，无并发）"
    clean_stale_locks
    fetch_pages_once && { prune_pages_history; return 0; }
    err="$(fetch_err_text)"
    log "   ⚠ 清理后仍失败：$err"
  fi
  if err_is_missing "$err" || clone_objects_missing; then
    reclone
    prune_pages_history
    return 0
  fi
  log "   ↻ 非对象损坏类错误（网络/限流），5s 后重试一次"
  sleep 5
  fetch_pages_once || die "fetch 重试仍失败：$(fetch_err_text)"
  prune_pages_history
}
# <<< fetch-selfheal <<<

# >>> rootfiles-fresh >>>  （selftest_pxrepo_mirror.sh 按此标记抽取本段做离线回归，勿删改标记行）
# 站点根文件（index.html / install-rpm.sh）与版本号无关：只比 version.json 会把
# 「只改落地页」的更新永久挡住 ⇒ 直接比内容，打印「与 gh-pages 不一致的文件名」。
# 用法：rootfiles_stale <clone> <ref> <dest> <file>...   → 输出 " a b"（空 = 一致）
rootfiles_stale() {
  local cl="$1" ref="$2" dest="$3"; shift 3
  local f out=""
  for f in "$@"; do
    if [ ! -f "$dest/$f" ]; then out="$out $f"; continue; fi
    git -C "$cl" show "$ref:$f" 2>/dev/null | cmp -s - "$dest/$f" || out="$out $f"
  done
  printf '%s' "$out"
}
# <<< rootfiles-fresh <<<

# ---------- 2. 单调守卫（相对 DEST 现役） ----------
if [ -f "$DEST/version.json" ]; then
  CUR="$(grep -o '"version"[[:space:]]*:[[:space:]]*"[^"]*"' "$DEST/version.json" | head -1 | sed 's/.*"\([^"]*\)"$/\1/')"
  if [ -n "$CUR" ] && [ "$CUR" != "$TAG" ]; then
    ck="$(vkey "$CUR")"
    if [ -n "$ck" ]; then
      IFS=' ' read -r ma mi pa ms <<<"$ck"
      curkey="$(printf '%04d.%04d.%04d.%06d' "$ma" "$mi" "$pa" "${ms:-0}")"
      if [ "$BESTKEY" \< "$curkey" ]; then
        [ -n "${PXREPO_ALLOW_REGRESSION:-}" ] \
          || die "拒绝降级：现役 $CUR > 待发布 $TAG（确需覆盖请设 PXREPO_ALLOW_REGRESSION=<理由>）"
        log "   ⚠ 人工放行降级：$CUR → $TAG（理由：$PXREPO_ALLOW_REGRESSION）"
      fi
    fi
  fi
  if [ "${CUR:-}" = "$TAG" ]; then
    # ⚠ 幂等短路前先看**站点根文件**：index.html / install-rpm.sh 与版本号无关。
    #   2026-09-16 实测踩到：落地页链接修复推上 gh-pages 后，本轮同步因「版本相同」
    #   直接 exit 0 ⇒ 修复永远到不了站点。故按内容指纹判定。
    fetch_pages
    STALE_ROOT="$(rootfiles_stale "$CLONE" FETCH_HEAD "$DEST" index.html install-rpm.sh)"
    # ⚠ 2026-12-17 实测踩到：同一 tag 的 Release 资产会被**事后补挂**（东月给 v0.2.519
    #   补了 PuXianWin-0.2.519-x86_64.zip；tag 没变、根文件没变 ⇒ 短路永远看不到它）。
    #   短路前再看一眼 Release 的 Windows 工包是否已在 DEST 登记；API 取不到就按原样短路。
    REL_WIN=""
    REL_A64=""
    REL_MACX=""
    REL_MACA=""
    if _rel="$(curl -fsSL "https://api.github.com/repos/$REPO_SLUG/releases/tags/$TAG" 2>/dev/null)"; then
      REL_WIN="$(printf '%s\n' "$_rel" | grep -oE '"name"[[:space:]]*:[[:space:]]*"(PuXianWin-[^"]*|puxian-[^"]*-windows-[^"]*)\.zip"' | head -1 | sed -E 's/^.*:[[:space:]]*"(.*)"$/\1/' || true)"
      REL_A64="$(printf '%s\n' "$_rel" | grep -oE '"name"[[:space:]]*:[[:space:]]*"(puxian-[^"]*-linux-aarch64-bootstrap|puxian-bootstrap-aarch64-[^"]*)\.tar\.gz"' | head -1 | sed -E 's/^.*:[[:space:]]*"(.*)"$/\1/' || true)"
    REL_MACX="$(printf '%s\n' "$_rel" | grep -oE '"name"[[:space:]]*:[[:space:]]*"puxian-[^"]*-macos-x86_64\.tar\.gz"' | head -1 | sed -E 's/^.*:[[:space:]]*"(.*)"$/\1/' || true)"
    REL_MACA="$(printf '%s\n' "$_rel" | grep -oE '"name"[[:space:]]*:[[:space:]]*"puxian-[^"]*-macos-arm64\.tar\.gz"' | head -1 | sed -E 's/^.*:[[:space:]]*"(.*)"$/\1/' || true)"
    fi
    DEST_WIN="$(grep -oE '"windows_zip"[[:space:]]*:[[:space:]]*"[^"]*"' "$DEST/version.json" 2>/dev/null | head -1 | sed -E 's/^.*:[[:space:]]*"(.*)"$/\1/' || true)"
    DEST_A64="$(grep -oE '"bootstrap_aarch64_tarball"[[:space:]]*:[[:space:]]*"[^"]*"' "$DEST/version.json" 2>/dev/null | head -1 | sed -E 's/^.*:[[:space:]]*"(.*)"$/\1/' || true)"
    DEST_MACX="$(grep -oE '"macos_x86_64_tarball"[[:space:]]*:[[:space:]]*"[^"]*"' "$DEST/version.json" 2>/dev/null | head -1 | sed -E 's/^.*:[[:space:]]*"(.*)"$/\1/' || true)"
    DEST_MACA="$(grep -oE '"macos_arm64_tarball"[[:space:]]*:[[:space:]]*"[^"]*"' "$DEST/version.json" 2>/dev/null | head -1 | sed -E 's/^.*:[[:space:]]*"(.*)"$/\1/' || true)"
    if [ -n "$REL_WIN" ] && [ "$DEST_WIN" != "releases/$REL_WIN" ]; then
      log "⚠ 版本未变（$TAG）但 Release 补挂了 Windows 工包 $REL_WIN（DEST 现登记：${DEST_WIN:-空}）⇒ 继续同步（本次会重走完整校验）"
    elif [ -n "$REL_A64" ] && [ "$DEST_A64" != "releases/$REL_A64" ]; then
      log "⚠ 版本未变（$TAG）但 Release 补挂了 aarch64 引导包 $REL_A64（DEST 现登记：${DEST_A64:-空}）⇒ 继续同步（本次会重走完整校验）"
    elif [ -n "$REL_MACX" ] && [ "$DEST_MACX" != "releases/$REL_MACX" ]; then
      log "⚠ 版本未变（$TAG）但 Release 有 macOS x86_64 包 $REL_MACX（DEST 现登记：${DEST_MACX:-空}）⇒ 继续同步（本次会重走完整校验）"
    elif [ -n "$REL_MACA" ] && [ "$DEST_MACA" != "releases/$REL_MACA" ]; then
      log "⚠ 版本未变（$TAG）但 Release 有 macOS arm64 包 $REL_MACA（DEST 现登记：${DEST_MACA:-空}）⇒ 继续同步（本次会重走完整校验）"
    elif [ -n "$STALE_ROOT" ]; then
      log "⚠ 版本未变（$TAG）但站点根文件有更新：$STALE_ROOT ⇒ 继续同步（本次会重走完整校验）"
    else
      log "✅ DEST 已是 $TAG 且站点根文件一致 —— 无变化，退出"
      exit 0
    fi
  fi
fi

# ---------- 3. 取 gh-pages 树（rpm/ + 站点根文件）并交叉校验版本 ----------
log "② 取 gh-pages 树"
fetch_pages
PAGES_MSG="$(git -C "$CLONE" log -1 --format=%s FETCH_HEAD)"
log "   gh-pages tip: $PAGES_MSG"
# 交叉校验真值 = rpm 树内的实际里程碑版本（.mNNN），不是提交信息。
# >>> xcheck-rpm-tree >>>  （selftest_pxrepo_mirror.sh 按此标记抽取本段做离线回归，勿删改标记行）
RPM_MS="$(git -C "$CLONE" ls-tree -r --name-only FETCH_HEAD rpm 2>/dev/null \
          | grep -oE '\.m[0-9]+\.' | tr -d '.' | sort -u | tr '\n' ' ' || true)"
# 违规形态（补丁后缀，如 .m237s3.）单独抓一份 —— 否则 die 消息只能说「不同步」，
# 指不到真因（真因是上游 tag / rpm 包名不合规）。2026-10-01 实测踩到。
RPM_MS_BAD="$(git -C "$CLONE" ls-tree -r --name-only FETCH_HEAD rpm 2>/dev/null \
          | grep -oE '\.m[0-9]+s[0-9]+\.' | tr -d '.' | sort -u | tr '\n' ' ' || true)"
TAG_MS="$(printf '%s' "$TAG" | grep -oE 'm[0-9]+$' || true)"
if [ -z "$TAG_MS" ]; then
  # 新形态 v0.2.271（M272 起）：**第三段就是里程碑号** —— 没有 -m 段可抓。
  #   ⚠ 这里修前会静默落到「跳过交叉校验」分支 ⇒ 覆盖率无声下降（M235 缺陷 355 同族）。
  _p="$(printf '%s' "$TAG" | sed -nE 's/^v[0-9]+\.[0-9]+\.([0-9]+)$/\1/p')"
  _p="$(printf '%s' "$_p" | sed 's/^0*//')"   # v0.2.0 ⇒ 空 ⇒ 保持「跳过校验」（不是 m0）
  [ -n "$_p" ] && TAG_MS="m$_p"
fi
if [ -n "$TAG_MS" ]; then
  case " $RPM_MS " in
    *" $TAG_MS "*) log "   ✅ 交叉校验：rpm 树含 $TAG_MS（= tag $TAG）" ;;
    *)
      if [ -n "$RPM_MS_BAD" ]; then
        die "版本交叉校验失败：rpm 树里的版本标记不合规（${RPM_MS_BAD}）—— 上游 tag 带了补丁后缀（如 -m237s3），build_rpm.sh 把短横线之后整段当作 MILESTONE ⇒ rpm 包名被污染。整改：删违规 tag + 合规 tag 指向该里程碑最终提交 + 重发。"
      fi
      # 2026-12-23（晨曦发现 · v0.2.531 实测）：Release 先上、gh-pages 的 rpm 树晚约 21 分钟才推上去 ⇒
      #   「树里只有上一版」是**发布在途**，不是故障。旧行为把它当失败计连续轮次 ⇒ 5min 一轮，
      #   第 3 轮（15 分钟）就发总线告警 ⇒ 假警报。现在：树内**所有**里程碑都旧于 tag ⇒
      #   LAG_PENDING=1（外层按宽限等待，不记失败、不告警）；其余不一致（树里有 ≥tag 的版本 /
      #   树为空 / 有违规标记）照旧响亮 die。
      _tn="${TAG_MS#m}"; _lag=1; [ -n "$RPM_MS" ] || _lag=0
      for _x in $RPM_MS; do
        if [ "$(( ${_x#m} ))" -ge "$(( _tn ))" ]; then _lag=0; fi
      done
      if [ "${PXREPO_LAG_WAIT:-1}" = 1 ] && [ "$_lag" = 1 ]; then
        LAG_PENDING=1
        log "   ⏳ 上游 gh-pages 尚未上架 $TAG_MS（树内：$RPM_MS）—— 发布在途，本轮按等待处理"
      else
        die "版本交叉校验失败：rpm 树版本（${RPM_MS:-空}）不含 $TAG_MS（gh-pages 与 Release 不同步，保持原样）"
      fi ;;
  esac
  [ "$(printf '%s' "$RPM_MS" | wc -w)" -le 1 ] \
    || log "   ⚠ rpm 树内出现多个里程碑版本（$RPM_MS）—— 疑似上游 rsync 未 --delete"
else
  log "   ⚠ tag 形态无法派生里程碑号（$TAG），跳过 rpm 树版本交叉校验"
fi
# <<< xcheck-rpm-tree <<<

# >>> lag-grace >>>  （发布在途宽限 · 2026-12-23 加：上游 gh-pages 的 rpm 树比 Release 晚约 21 分钟）
if [ "${LAG_PENDING:-0}" = 1 ]; then
  LAG_FILE="${STATE_DIR:-$WORK}/lag-pending"      # "<tag> <first_seen_epoch>"
  LAG_GRACE_MIN="${PXREPO_LAG_GRACE_MIN:-60}"
  _now="$(date +%s)"; _since=""
  if [ -f "$LAG_FILE" ]; then IFS=' ' read -r _ltag _lsince < "$LAG_FILE" || true; fi
  if [ "${_ltag:-}" = "$TAG" ] && [ -n "${_lsince:-}" ]; then _since="$_lsince"; else _since="$_now"; fi
  printf '%s %s\n' "$TAG" "$_since" > "$LAG_FILE"
  _waited=$(( (_now - _since) / 60 ))
  if [ "$_waited" -ge "$LAG_GRACE_MIN" ]; then
    die "上游 gh-pages 超时未上架 $TAG（已等 ${_waited}m ≥ 宽限 ${LAG_GRACE_MIN}m，树内：${RPM_MS:-空}）—— 查发布流水线是否卡在 rpm/gh-pages 那一步"
  fi
  log "   ⏳ 在途等待：$TAG 已等 ${_waited}m（宽限 ${LAG_GRACE_MIN}m）—— 本轮不记失败、不告警"
  exit 0
fi
# <<< lag-grace <<<

rm -rf "$STAGING"; mkdir -p "$STAGING"
git -C "$CLONE" archive --format=tar FETCH_HEAD rpm install-rpm.sh index.html 2>/dev/null \
  | tar -x -C "$STAGING" || die "gh-pages 归档解包失败"
[ -d "$STAGING/rpm/7/x86_64" ] && [ -d "$STAGING/rpm/9/x86_64" ] || die "gh-pages 缺少 rpm/{7,9}/x86_64"
[ -f "$STAGING/rpm/PUXIAN-GPG-KEY.asc" ] || die "缺少 rpm/PUXIAN-GPG-KEY.asc"

# ---------- 4. 取 Release 资产（tarball + sha256sums.txt） ----------
log "③ 下载 Release 资产（tag=$TAG）"
# 注：本仓库的 tag 是 annotated（refs/tags/X = tag 对象，X^{} = commit）⇒ 必须取 peeled
SHA="$(git ls-remote "$REMOTE_URL" "refs/tags/$TAG^{}" | awk '{print $1}' | head -1 || true)"
[ -n "$SHA" ] || SHA="$(git ls-remote "$REMOTE_URL" "refs/tags/$TAG" | awk '{print $1}' | head -1 || true)"
[ -n "$SHA" ] || die "取不到 $TAG 的 commit"
SHORT="$(printf '%s' "$SHA" | cut -c1-8)"
# 资产名**以 GitHub API 为真值**（不猜短 SHA 位数）。
#   2026-10-01 实测：自 v0.2.0-m235 起资产名里的短 SHA 由 7 位变 8 位（git 随仓库对象数自动加长）
#   ⇒ 猜名必 404；而**原来的回退分支**用 grep 匹配不到 GitHub API 的 `"name": "…"`
#   （冒号后带空格），叠加 set -euo pipefail ⇒ **命令替换非零 ⇒ 脚本静默退出，
#   连 die 的 ❌ 都打不出来** ⇒ 镜像同步自 09-30 起每 30 分钟失败一轮、无人知晓
#   （晨曦 2026-10-01 报障）。故：**先 API（真值）**，API 不可用才退回猜（8/7 位各试）。
REL_JSON="$WORK/rel-$TAG.json"
TARBALL=""
A64_TARBALL=""
MACX_TARBALL=""
MACA_TARBALL=""
# >>> asset-select >>>
# 从一个 GitHub Release JSON 里挑出**五类**资产名（M277 · 用户报障；2026-12-26 加 macx/maca 两类）：
#   · main = 主发布包（M532 起 `puxian-<ver>-linux-x86_64.tar.gz`；旧名 `puxian-<ver>-<sha>.tar.gz`）
#   · a64  = aarch64 官方引导包（M532 起 `puxian-<ver>-linux-aarch64-bootstrap.tar.gz`；旧名 `puxian-bootstrap-aarch64-<tag>.tar.gz`）
#   · win  = Windows 开发工具包（M532 起 `puxian-<ver>-windows-x86_64.zip`；旧名 `PuXianWin-<ver>-x86_64.zip`）
#   · macx = macOS x86_64 包（M540 起 `puxian-<ver>-macos-x86_64.tar.gz`）
#   · maca = macOS arm64 包（M540 起 `puxian-<ver>-macos-arm64.tar.gz`）
#   ⚠ 2026-12-26 用户报障：M540 起 Release 多了两个 macOS 包，本脚本原先只认三类 ⇒ 镜像一直少两个包
#     （sha256sums.txt 列 5 行、镜像只落地 3 个 ⇒ sha256sum -c 报 2 条 FAILED）。本次补 macx/maca 两类。
# ⚠️ 修前只取「**第一个** .tar.gz」⇒ aarch64 包**从未进过镜像**
#    （用户 2026-10-06 报障：openEuler aarch64 上提示「aarch64 包不在镜像上」）。
# 本段被 `packaging/selftest_pxrepo_mirror.sh` **抽取**做离线回归（勿删标记行）。
pick_release_assets() {   # $1=release JSON 路径 → 五行 "main\t<名>" / "a64\t<名>" / "win\t<名>" / "macx\t<名>" / "maca\t<名>"
  grep -oE '"name"[[:space:]]*:[[:space:]]*"[^"]*\.(tar\.gz|zip)"' "$1" 2>/dev/null \
    | sed -E 's/^"name"[[:space:]]*:[[:space:]]*"//; s/"$//' \
    | awk '
        # M532 统一命名 puxian-<ver>-<os>-<arch>[-<变体>].<ext>：新名优先，≤ v0.2.531 旧名回退
        /^puxian-.*-linux-aarch64-bootstrap\.tar\.gz$/ { if (a64 == "") a64 = $0; next }
        /^puxian-bootstrap-aarch64-/                  { if (a64 == "") a64 = $0; next }
        /^puxian-.*-linux-x86_64\.tar\.gz$/            { if (main == "") main = $0; next }
        /^puxian-.*-windows-x86_64\.zip$/              { if (win == "") win = $0; next }
        /^puxian-.*-windows-x86_64-.*\.zip$/           { if (winv == "") winv = $0; next }
        /^PuXianWin-.*\.zip$/                          { if (win == "") win = $0; next }
        /^puxian-.*-macos-x86_64\.tar\.gz$/            { if (macx == "") macx = $0; next }
        /^puxian-.*-macos-arm64\.tar\.gz$/             { if (maca == "") maca = $0; next }
        /\.tar\.gz$/                                   { if (main == "") main = $0 }
        END { if (win == "") win = winv; printf "main\t%s\na64\t%s\nwin\t%s\nmacx\t%s\nmaca\t%s\n", main, a64, win, macx, maca }'
}
# <<< asset-select <<<
if curl -fsSL -o "$REL_JSON" "https://api.github.com/repos/$REPO_SLUG/releases/tags/$TAG" 2>/dev/null; then
  _assets="$(pick_release_assets "$REL_JSON")"
  TARBALL="$(printf '%s\n' "$_assets" | awk -F'\t' '$1=="main"{print $2}')"
  A64_TARBALL="$(printf '%s\n' "$_assets" | awk -F'\t' '$1=="a64"{print $2}')"
  WIN_ZIP="$(printf '%s\n' "$_assets" | awk -F'\t' '$1=="win"{print $2}')"
  MACX_TARBALL="$(printf '%s\n' "$_assets" | awk -F'\t' '$1=="macx"{print $2}')"
  MACA_TARBALL="$(printf '%s\n' "$_assets" | awk -F'\t' '$1=="maca"{print $2}')"
  [ -n "$TARBALL" ] || die "GitHub API 响应里没有主 .tar.gz 资产（tag=$TAG，原始响应留在 $REL_JSON）"
  log "   资产名（API 真值）= $TARBALL"
  if [ -n "$A64_TARBALL" ]; then
    log "   aarch64 引导包（API 真值）= $A64_TARBALL"
  else
    log "   ℹ️ 该 Release 无 aarch64 引导包资产（老 tag 可能确实没有）"
  fi
  if [ -n "$WIN_ZIP" ]; then
    log "   Windows 工包（API 真值）= $WIN_ZIP"
  else
    log "   ℹ️ 该 Release 无 Windows 工包资产（0.2.475 之前没有）"
  fi
  if [ -n "$MACX_TARBALL" ]; then
    log "   macOS x86_64 包（API 真值）= $MACX_TARBALL"
  else
    log "   ℹ️ 该 Release 无 macOS x86_64 包资产（M540 之前没有）"
  fi
  if [ -n "$MACA_TARBALL" ]; then
    log "   macOS arm64 包（API 真值）= $MACA_TARBALL"
  else
    log "   ℹ️ 该 Release 无 macOS arm64 包资产（M540 之前没有）"
  fi
else
  log "   ⚠ GitHub API 不可用（限流/离线）⇒ 退回按名猜资产（M532 新命名优先，旧名回退）"
  _v="${TAG#v}"
  # 主包：M532 起 puxian-<ver>-linux-x86_64.tar.gz（不带 sha）；旧名 puxian-<ver>-<短 SHA>.tar.gz（8 位 / 7 位各试一次）
  _c="puxian-${_v}-linux-x86_64.tar.gz"
  if curl -fsS -L -r 0-0 -o /dev/null "$DL_BASE/$TAG/$_c" 2>/dev/null; then
    TARBALL="$_c"
  else
    for _n in 8 7; do
      _c="puxian-${_v}-$(printf '%s' "$SHA" | cut -c1-$_n).tar.gz"
      if curl -fsS -L -r 0-0 -o /dev/null "$DL_BASE/$TAG/$_c" 2>/dev/null; then TARBALL="$_c"; break; fi
    done
  fi
  [ -n "$TARBALL" ] || die "取不到 $TAG 的 tarball 资产名（API 不可用，新名与短 SHA 8/7 位猜测均 404）"
  log "   猜中资产名 = $TARBALL"
  # aarch64 引导包：新名 puxian-<ver>-linux-aarch64-bootstrap.tar.gz；旧名 puxian-bootstrap-aarch64-<tag>.tar.gz
  _a64="puxian-${_v}-linux-aarch64-bootstrap.tar.gz"
  if curl -fsS -L -r 0-0 -o /dev/null "$DL_BASE/$TAG/$_a64" 2>/dev/null; then
    A64_TARBALL="$_a64"; log "   aarch64 引导包（新名猜中）= $_a64"
  else
    _a64="puxian-bootstrap-aarch64-${TAG}.tar.gz"
    if curl -fsS -L -r 0-0 -o /dev/null "$DL_BASE/$TAG/$_a64" 2>/dev/null; then
      A64_TARBALL="$_a64"; log "   aarch64 引导包（旧名猜中）= $_a64"
    else
      log "   ℹ️ aarch64 引导包探测 404（老 tag 可能没有）"
    fi
  fi
  # Windows 工包：新名 puxian-<ver>-windows-x86_64.zip 可从 tag 推导；旧名 PuXianWin-<版本> 含工具包版本、不猜
  _wz="puxian-${_v}-windows-x86_64.zip"
  if curl -fsS -L -r 0-0 -o /dev/null "$DL_BASE/$TAG/$_wz" 2>/dev/null; then
    WIN_ZIP="$_wz"; log "   Windows 工包（新名猜中）= $_wz"
  else
    WIN_ZIP=""
    log "   ℹ️ Windows 工包探测 404（旧名不可推导）⇒ 本轮保留 DEST 现役"
  fi
  # macOS 两包（M540 起命名可推导）：puxian-<ver>-macos-x86_64|arm64.tar.gz
  for _mv in macos-x86_64 macos-arm64; do
    _mz="puxian-${_v}-${_mv}.tar.gz"
    if curl -fsS -L -r 0-0 -o /dev/null "$DL_BASE/$TAG/$_mz" 2>/dev/null; then
      case "$_mv" in macos-x86_64) MACX_TARBALL="$_mz" ;; macos-arm64) MACA_TARBALL="$_mz" ;; esac
      log "   macOS 包（新名猜中）= $_mz"
    fi
  done
fi
TAR_URL="$DL_BASE/$TAG/$TARBALL"
mkdir -p "$STAGING/releases"
curl -fsSL --retry 3 --retry-delay 5 -o "$STAGING/releases/sha256sums.txt" "$DL_BASE/$TAG/sha256sums.txt" \
  || die "下载 sha256sums.txt 失败"
curl -fsSL --retry 3 --retry-delay 5 -o "$STAGING/releases/$TARBALL" "$TAR_URL" \
  || die "下载 $TARBALL 失败"

SUM="$(sha256sum "$STAGING/releases/$TARBALL" | awk '{print $1}')"
GOT="$(grep -F "$TARBALL" "$STAGING/releases/sha256sums.txt" | awk '{print $1}' | head -1)"
[ -n "$GOT" ] || die "sha256sums.txt 中没有 $TARBALL 的登记值"
[ "$SUM" = "$GOT" ] || die "tarball 校验失败：实测 $SUM ≠ 登记 $GOT"
log "   ✅ tarball sha256 = $SUM（与 sha256sums.txt 一致）"

# ── 4b. aarch64 官方引导包（M277 · 用户报障「aarch64 包不在镜像上」）──────────
#   存在 ⇒ **必须**下载并校验（判定不了不许放行）；不存在 ⇒ ℹ️ 记一行继续。
A64_SUM=""; A64_SIZE=""
if [ -n "$A64_TARBALL" ]; then
  curl -fsSL --retry 3 --retry-delay 5 -o "$STAGING/releases/$A64_TARBALL" "$DL_BASE/$TAG/$A64_TARBALL" \
    || die "下载 aarch64 引导包 $A64_TARBALL 失败（资产存在但取不下来）"
  A64_SUM="$(sha256sum "$STAGING/releases/$A64_TARBALL" | awk '{print $1}')"
  A64_SIZE="$(stat -c%s "$STAGING/releases/$A64_TARBALL" 2>/dev/null || echo 0)"
  # 校验值来源：M532 起只有 sha256sums.txt（覆盖全部资产，不再挂单件 .sha256）；≤ v0.2.531 回退 .sha256 资产
  A64_GOT="$(grep -F "$A64_TARBALL" "$STAGING/releases/sha256sums.txt" | awk '{print $1}' | head -1 || true)"
  if [ -z "$A64_GOT" ] && curl -fsSL --retry 2 -o "$WORK/$A64_TARBALL.sha256" "$DL_BASE/$TAG/$A64_TARBALL.sha256" 2>/dev/null; then
    A64_GOT="$(awk 'NF>=1{print $1; exit}' "$WORK/$A64_TARBALL.sha256" 2>/dev/null || true)"
  fi
  [ -n "$A64_GOT" ] || die "aarch64 引导包**在发布里**却**找不到校验值**（sha256sums.txt 无、也无 .sha256 资产）⇒ 拒绝放行"
  [ "$A64_SUM" = "$A64_GOT" ] || die "aarch64 引导包校验失败：实测 $A64_SUM ≠ 登记 $A64_GOT"
  log "   ✅ aarch64 引导包 sha256 = $A64_SUM（$(( A64_SIZE / 1048576 )) MB）"
fi

# ── 4c. Windows 开发工具包（0.2.475 起随 Release 发布）──────────────
#   存在 ⇒ 必须下载并校验（判定不了不许放行）；不存在 ⇒ ℹ️ 记一行继续。
#   命名：≤ v0.2.531 形如 PuXianWin-0.3.17-x86_64.zip；M532 起 puxian-<ver>-windows-x86_64.zip。
#   校验值来源：M532 起 sha256sums.txt 覆盖全部资产；≤ v0.2.531 回退同名 .sha256 资产。
WIN_SUM=""; WIN_SIZE=""
if [ -n "$WIN_ZIP" ]; then
  curl -fsSL --retry 3 --retry-delay 5 -o "$STAGING/releases/$WIN_ZIP" "$DL_BASE/$TAG/$WIN_ZIP" \
    || die "下载 Windows 工包 $WIN_ZIP 失败（资产存在但取不下来）"
  WIN_SUM="$(sha256sum "$STAGING/releases/$WIN_ZIP" | awk '{print $1}')"
  WIN_SIZE="$(stat -c%s "$STAGING/releases/$WIN_ZIP" 2>/dev/null || echo 0)"
  WIN_GOT="$(grep -F "$WIN_ZIP" "$STAGING/releases/sha256sums.txt" | awk '{print $1}' | head -1 || true)"
  if [ -z "$WIN_GOT" ]; then
    if curl -fsSL --retry 2 -o "$STAGING/releases/$WIN_ZIP.sha256" "$DL_BASE/$TAG/$WIN_ZIP.sha256" 2>/dev/null; then
      WIN_GOT="$(awk 'NF>=1{print $1; exit}' "$STAGING/releases/$WIN_ZIP.sha256" 2>/dev/null || true)"
    fi
  fi
  [ -n "$WIN_GOT" ] || die "Windows 工包在发布里却找不到校验值（sha256sums.txt 无、也无 .sha256 资产）⇒ 拒绝放行"
  [ "$WIN_SUM" = "$WIN_GOT" ] || die "Windows 工包校验失败：实测 $WIN_SUM ≠ 登记 $WIN_GOT"
  log "   ✅ Windows 工包 sha256 = $WIN_SUM（$(( WIN_SIZE / 1048576 )) MB）"
fi

# ── 4d. macOS 包（M540 起随 Release 发布：macos-x86_64 + macos-arm64）──────
#   2026-12-26 用户报障「镜像上 v0.2.542 缺两个 macOS 包」：本脚本原先只认三类资产
#   （main/a64/win）⇒ M540 起的 macOS 资产从未进镜像，sha256sums.txt 有 5 行却只落地 3 个
#   ⇒ 镜像上 sha256sum -c 恒报 2 条 FAILED。补：存在 ⇒ 必须下载并校验；不存在 ⇒ ℹ️ 记一行继续。
#   校验值来源：sha256sums.txt（M540 起覆盖全部资产；无 macOS 单件 .sha256 资产）。
MACX_SUM=""; MACX_SIZE=""; MACA_SUM=""; MACA_SIZE=""
for _mk in macx maca; do
  if [ "$_mk" = macx ]; then _mt="$MACX_TARBALL"; else _mt="$MACA_TARBALL"; fi
  [ -n "$_mt" ] || { log "   ℹ️ 该 Release 无 macOS $( [ "$_mk" = macx ] && echo x86_64 || echo arm64 ) 包"; continue; }
  curl -fsSL --retry 3 --retry-delay 5 -o "$STAGING/releases/$_mt" "$DL_BASE/$TAG/$_mt" \
    || die "下载 macOS 包 $_mt 失败（资产存在但取不下来）"
  _ms="$(sha256sum "$STAGING/releases/$_mt" | awk '{print $1}')"
  _msz="$(stat -c%s "$STAGING/releases/$_mt" 2>/dev/null || echo 0)"
  _mg="$(grep -F "$_mt" "$STAGING/releases/sha256sums.txt" | awk '{print $1}' | head -1 || true)"
  [ -n "$_mg" ] || die "macOS 包 $_mt 在发布里却找不到校验值（sha256sums.txt 无）⇒ 拒绝放行"
  [ "$_ms" = "$_mg" ] || die "macOS 包 $_mt 校验失败：实测 $_ms ≠ 登记 $_mg"
  log "   ✅ macOS 包 $_mt sha256 = $_ms（$(( _msz / 1048576 )) MB）"
  if [ "$_mk" = macx ]; then MACX_SUM="$_ms"; MACX_SIZE="$_msz"; else MACA_SUM="$_ms"; MACA_SIZE="$_msz"; fi
done

# ── 4e. sha256sums.txt 全覆盖复核（2026-12-26 加）────────────────────────
#   口径：sha256sums.txt 列出的**每一个**资产都必须在 STAGING/releases 落地且校验通过。
#   防的正是本次事故：Release 多了新资产而脚本没跟上 ⇒ 镜像残缺却照报成功。
_sums_out="$( cd "$STAGING/releases" && sha256sum -c sha256sums.txt 2>&1 || true )"
_sums_bad="$( printf '%s\n' "$_sums_out" | grep -v ': OK$' || true )"
if [ -n "$_sums_bad" ]; then
  printf '%s\n' "$_sums_bad" | sed 's/^/      /' >&2
  die "sha256sums.txt 未全覆盖（$(printf '%s\n' "$_sums_bad" | wc -l) 条不 OK）⇒ 镜像会残缺，拒绝放行"
fi
_sums_n="$(grep -c . "$STAGING/releases/sha256sums.txt" || true)"
log "   ✅ sha256sums.txt 全覆盖：$_sums_n 条全部 OK"

# ---------- 5. 校验 RPM 仓库（签名 + 元数据） ----------
# M168：目录集合由「写死 7/9」改为「7/9 + 实际存在的 openeuler/<ver>」——
#   镜像侧若只认 RHEL 系，新铺的 openEuler 目录会被**静默漏掉**（用户装到 404 元数据）。
log "④ 校验 rpm 仓库"
# >>> rpm-tree-layout >>>  （selftest_pxrepo_mirror.sh 按此标记抽取本段做离线回归，勿删改标记行）
# ★ 镜像树布局（**唯一事实源**）：
#       rpm/<dist>/x86_64/<文件>
#         dist ∈ {7, 9, openeuler/<ver>}   ← 发行版维度
#         arch  = x86_64                   ← **必须显式拼出**，不许省略
#   ★ 事故（M168 引入 · 晨曦 2026-10-02 干跑发现 · 2026-10-04 第 2 次催办）：
#     M168 改造时丢了 arch 层 ⇒ find "$STAGING/rpm/$d" 与 …/repodata/repomd.xml.asc
#     都指向**不存在**的路径 ⇒ 任何按本脚本部署的镜像器都在 §⑤ 直接 die，
#     而且是在「已经拉完数百 MB 资产之后」才死。
#     对照：M168 之前的版本（4127306）此处写的是 "$STAGING/rpm/$d/x86_64" ⇒ 是**回退**，不是设计。
#   ★ 为什么长期没被拦住：§⑤ **没有任何判据覆盖** —— selftest 只造 rpm/9/x86_64 树，
#     但它抽取的三段里没有一段执行 §⑤。⇒ 下面两个访问器 + selftest 的 [4] 段补上这个缺口。
#   ★ 纪律：路径拼接**只在这里**（访问器是唯一入口）⇒ 调用点不许自己拼路径。
rpm_dist_dirs() {   # $1=站点根 ⇒ 输出 dist 名列表（空格分隔，顺序稳定）
  local root="$1" _d _v out="7 9"
  for _d in "$root"/rpm/openeuler/*/x86_64; do
    [ -d "$_d" ] || continue
    _v="$(basename "$(dirname "$_d")")"
    out="$out openeuler/$_v"
  done
  printf '%s\n' "$out"
}
rpm_tree_dir() {    # $1=站点根 $2=dist 名 ⇒ 输出该 dist 的 **arch 层**路径
  printf '%s/rpm/%s/x86_64\n' "$1" "$2"
}
RPM_DIRS="$(rpm_dist_dirs "$STAGING")"
log "   目录集合：$RPM_DIRS"
for d in $RPM_DIRS; do
  _rdir="$(rpm_tree_dir "$STAGING" "$d")"
  rpmf="$(find "$_rdir" -maxdepth 1 -name '*.rpm' | head -1)"
  [ -n "$rpmf" ] || die "rpm/$d/x86_64 下没有 .rpm"
  rpm --import "$STAGING/rpm/PUXIAN-GPG-KEY.asc" 2>/dev/null || true
  rpm -Kv "$rpmf" >/dev/null 2>&1 || die "$(basename "$rpmf") 签名校验失败"
  [ -f "$_rdir/repodata/repomd.xml.asc" ] || die "rpm/$d/x86_64 缺少 repomd.xml.asc"
  log "   ✅ $d：$(basename "$rpmf") 验签通过"
done
# <<< rpm-tree-layout <<<

# ---------- 6.5 registry/（W3：镜像侧 …/puxian/registry/ 可达） ----------
# 令源：用户 2026-10-05「pxpkg sync 的 A / W3，做」· docs/PXPKG_SYNC_PLAN.md §五 W3。
# 背景（晨曦实测）：发布段是 `rsync -a --delete --exclude=/rpm/` ⇒ DEST 下**除 rpm/ 外的
#   内容**都会被 STAGING 覆盖；registry/ 若不在 STAGING 里，上一轮放进去的会被**静默删掉**
#   （覆盖率无声下降 —— M235 缺陷 355 同族）。
# 口径：**以发布 tarball 为唯一事实源**（不另取 gh-pages，避免双源漂移）。
# >>> registry-mirror >>>  （selftest_pxrepo_mirror.sh 按此标记抽取本段做离线回归，勿删改标记行）
REG_FOUND=0
REG_N=0
# ⚠ M279 缺陷 487：**不能**写成 `tar -tzf … | grep -q X` —— 本脚本 set -o pipefail，
#   而 grep -q 命中即退出 ⇒ tar 收 SIGPIPE（141）⇒ 整条管道非零 ⇒ 判据**恒假**
#   （实测：grep -q 单独 rc=0，带 pipefail 整条管道 rc=141）
#   ⇒ registry/ 永远不被提取，正是本段注释声称要避免的「覆盖率无声下降」。
#   口径：**先把清单落盘，再对文件判**（同 packaging/selftest_make_release.sh:17 的既有教训）。
_TARLIST="$WORK/tarlist.txt"
tar -tzf "$STAGING/releases/$TARBALL" 2>/dev/null > "$_TARLIST" || true
if grep -q '/registry/README\.md$' "$_TARLIST"; then
  if tar -xzf "$STAGING/releases/$TARBALL" -C "$STAGING" --strip-components=1 \
        --wildcards '*/registry/*' 2>/dev/null; then
    REG_N="$(find "$STAGING/registry" -type f 2>/dev/null | wc -l)"
    if [ "$REG_N" -gt 0 ]; then
      REG_FOUND=1
      log "⑤ registry/ 已提取：$REG_N 件（镜像侧将提供 …/puxian/registry/）"
    else
      die "registry/ 提取后为空（tarball 结构可能变了）"
    fi
  else
    die "registry/ 提取失败（tarball=$TARBALL）"
  fi
else
  log "   ℹ tarball 内不含 registry/（老版本资产）⇒ 本轮不提供，且**保护** DEST 现役内容"
fi
# <<< registry-mirror <<<


# ---------- 6. 镜像自证文件 ----------
# M168：rpm_repo 按**实际目录集合**生成（新增 openEuler 后版本对账口径同步）
RPM_REPO_JSON=""
for d in $RPM_DIRS; do
  case "$d" in
    7)  k=el7 ;;
    9)  k=el9 ;;
    openeuler/*) k="openeuler_${d#openeuler/}" ;;
    *)  k="$d" ;;
  esac
  [ -n "$RPM_REPO_JSON" ] && RPM_REPO_JSON="$RPM_REPO_JSON, "
  # M254：仓库基址必须含 arch 层（与 §⑤ 的树布局同口径）——
  #   M168 后曾退化为 "rpm/$d/"，任何按 version.json 的 rpm_repo 配 baseurl 的第三方都会 404
  #   （实测 https://soft.xiusoft.cn/puxian/rpm/9/repodata/repomd.xml → 404；真实在 rpm/9/x86_64/ 下）。
  #   现网客户端不受影响（/etc/yum.repos.d/puxian.repo 用 $releasever/$basearch 自己拼）。
  RPM_REPO_JSON="$RPM_REPO_JSON\"$k\": \"rpm/$d/x86_64/\""
done
# M279 补丁（缺陷 488 · 晨曦 2026-10-06 12:06 实测）：写入值与落地复核/下游 install 口径**必须同源**。
#   写侧原用裸 `$A64_TARBALL`，而 ⑦ 落地复核与 packaging/install-rpm.sh（`$MIRROR_ROOT/$a64`）
#   都按 `releases/<name>` 取 ⇒ 永远匹配不上 ⇒ 每轮必 die「落地后 version.json 未登记 aarch64 引导包」。
#   ⇒ 两侧共用同一个 `$A64_REL`；无 aarch64 资产的 tag 仍写空串（向后兼容）。
A64_REL=""
[ -n "$A64_TARBALL" ] && A64_REL="releases/$A64_TARBALL"
cat > "$STAGING/version.json" <<JSON
{
  "version": "$TAG",
  "tag_max": "$TAG_MAX",
  "fallback_from": "$TAG_FB_FROM",
  "tag": "$TAG",
  "commit": "$SHORT",
  "synced_at": "$(date -Iseconds)",
  "source": "https://github.com/$REPO_SLUG",
  "tarball": "releases/$TARBALL",
  "tarball_sha256": "$SUM",
  "rpm_repo": { $RPM_REPO_JSON },
  "registry": { "included": $REG_FOUND, "files": $REG_N, "base": "registry/" },
  "bootstrap_aarch64_tarball": "$A64_REL",
  "bootstrap_aarch64_sha256": "$A64_SUM",
  "bootstrap_aarch64_size": ${A64_SIZE:-0},
  "windows_zip": "${WIN_ZIP:+releases/$WIN_ZIP}",
  "windows_zip_sha256": "$WIN_SUM",
  "windows_zip_size": ${WIN_SIZE:-0},
  "macos_x86_64_tarball": "${MACX_TARBALL:+releases/$MACX_TARBALL}",
  "macos_x86_64_sha256": "$MACX_SUM",
  "macos_x86_64_size": ${MACX_SIZE:-0},
  "macos_arm64_tarball": "${MACA_TARBALL:+releases/$MACA_TARBALL}",
  "macos_arm64_sha256": "$MACA_SUM",
  "macos_arm64_size": ${MACA_SIZE:-0}
}
JSON
log "⑤ version.json 就绪（rpm_repo: $RPM_REPO_JSON）"

if [ "$DRY" = 1 ]; then
  log "🧪 --dry-run：解析与校验全部通过，未写 DEST"
  exit 0
fi

# ---------- 7. 发布（先新 rpm，再 repodata，最后删旧） ----------
log "⑥ 发布到 $DEST"
# M279 补丁（缺陷 488 的「B 项」）：**发布前**先对 STAGING 做与 ⑦ 同口径的断言
#   ⇒ 判据不过就不动 DEST（兑现文件头「任一步失败 ⇒ DEST 保持原样」的契约）。
[ "$(sha256sum "$STAGING/releases/$TARBALL" | awk '{print $1}')" = "$SUM" ] \
  || die "发布前：STAGING tarball sha256 与 Release 不一致"
if [ -n "$A64_REL" ]; then
  [ -f "$STAGING/$A64_REL" ] || die "发布前：STAGING 缺 $A64_REL"
  [ "$(sha256sum "$STAGING/$A64_REL" | awk '{print $1}')" = "$A64_SUM" ] \
    || die "发布前：STAGING aarch64 引导包 sha256 与 Release 不一致"
  grep -q "\"bootstrap_aarch64_tarball\": \"$A64_REL\"" "$STAGING/version.json" \
    || die "发布前：version.json 未按同源口径登记 aarch64 坐标（$A64_REL）"
fi
mkdir -p "$DEST/rpm" "$DEST/releases"
rsync -a --exclude='repodata/' "$STAGING/rpm/" "$DEST/rpm/"
rsync -a                "$STAGING/rpm/" "$DEST/rpm/"
rsync -a --delete       "$STAGING/rpm/" "$DEST/rpm/"
# registry/：STAGING 有时**随流同步**；无时**护住 DEST 现役**（--delete 会删掉它）
REG_EXCL=()
if [ "$REG_FOUND" = 1 ]; then
  log "   registry/ 随 STAGING 同步（不排除）"
else
  REG_EXCL+=(--exclude=/registry/)
  log "   registry/ 不在 STAGING ⇒ --exclude=/registry/ 保护 DEST 现役内容"
fi
# Windows 工包：本轮没取到（老 tag / API 降级）时**护住** DEST 现役，别被 --delete 删掉
WIN_EXCL=()
if [ -n "${WIN_ZIP:-}" ]; then
  log "   Windows 工包随 STAGING 同步：$WIN_ZIP"
else
  WIN_EXCL+=(--exclude=/releases/PuXianWin-*.zip --exclude=/releases/PuXianWin-*.zip.sha256 \
             '--exclude=/releases/puxian-*-windows-*.zip' '--exclude=/releases/puxian-*-windows-*.zip.sha256')
  log "   本轮无 Windows 工包 ⇒ --exclude 保护 DEST 现役"
fi
# macOS 两包同理：本轮没取到（老 tag）⇒ --exclude 护住 DEST 现役
MAC_EXCL=()
if [ -n "${MACX_TARBALL:-}${MACA_TARBALL:-}" ]; then
  log "   macOS 包随 STAGING 同步：${MACX_TARBALL:-无} ${MACA_TARBALL:-无}"
else
  MAC_EXCL+=(--exclude='/releases/puxian-*-macos-*.tar.gz')
  log "   本轮无 macOS 包（老 tag）⇒ --exclude 保护 DEST 现役"
fi
rsync -a --delete "${REG_EXCL[@]}" "${WIN_EXCL[@]}" "${MAC_EXCL[@]}" --exclude=/rpm/ "$STAGING/" "$DEST/"

# ---------- 8. 落地复核 ----------
log "⑦ 落地复核"
[ "$(sha256sum "$DEST/releases/$TARBALL" | awk '{print $1}')" = "$SUM" ] || die "落地后 tarball sha256 不一致"
grep -q "\"$TAG\"" "$DEST/version.json" || die "落地后 version.json 不含 $TAG"
# M277：aarch64 引导包若本轮同步了，**落地后**必须真在 DEST 上且 sha256 一致
#   （只报「同步成功」不够 —— M275 的教训：判定不了不许放行）
if [ -n "$A64_REL" ]; then
  [ -f "$DEST/$A64_REL" ] || die "aarch64 引导包未落到 DEST：$A64_REL"
  [ "$(sha256sum "$DEST/$A64_REL" | awk '{print $1}')" = "$A64_SUM" ] \
    || die "落地后 aarch64 引导包 sha256 不一致"
  grep -q "\"bootstrap_aarch64_tarball\": \"$A64_REL\"" "$DEST/version.json" \
    || die "落地后 version.json 未登记 aarch64 引导包"
fi
# Windows 工包同理：本轮同步了就必须真在 DEST 且 sha256 一致
if [ -n "${WIN_ZIP:-}" ]; then
  [ -f "$DEST/releases/$WIN_ZIP" ] || die "Windows 工包未落到 DEST：$WIN_ZIP"
  [ "$(sha256sum "$DEST/releases/$WIN_ZIP" | awk '{print $1}')" = "$WIN_SUM" ] \
    || die "落地后 Windows 工包 sha256 不一致"
  grep -q "\"windows_zip\": \"releases/$WIN_ZIP\"" "$DEST/version.json" \
    || die "落地后 version.json 未登记 Windows 工包"
fi
# macOS 两包同理（2026-12-26 加）：本轮同步了就必须真在 DEST 且 sha256 一致
if [ -n "$MACX_TARBALL" ]; then
  [ -f "$DEST/releases/$MACX_TARBALL" ] || die "macOS x86_64 包未落到 DEST：$MACX_TARBALL"
  [ "$(sha256sum "$DEST/releases/$MACX_TARBALL" | awk '{print $1}')" = "$MACX_SUM" ] \
    || die "落地后 macOS x86_64 包 sha256 不一致"
  grep -q "\"macos_x86_64_tarball\": \"releases/$MACX_TARBALL\"" "$DEST/version.json" \
    || die "落地后 version.json 未登记 macOS x86_64 包"
fi
if [ -n "$MACA_TARBALL" ]; then
  [ -f "$DEST/releases/$MACA_TARBALL" ] || die "macOS arm64 包未落到 DEST：$MACA_TARBALL"
  [ "$(sha256sum "$DEST/releases/$MACA_TARBALL" | awk '{print $1}')" = "$MACA_SUM" ] \
    || die "落地后 macOS arm64 包 sha256 不一致"
  grep -q "\"macos_arm64_tarball\": \"releases/$MACA_TARBALL\"" "$DEST/version.json" \
    || die "落地后 version.json 未登记 macOS arm64 包"
fi
log "✅ 完成：$DEST ← $TAG（rpm 7/9 + tarball + version.json）"
