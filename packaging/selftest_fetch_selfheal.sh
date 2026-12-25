#!/usr/bin/env bash
# ============================================================
# selftest_fetch_selfheal.sh —— pxrepo_mirror.sh 的「fetch 自愈」离线回归
# ------------------------------------------------------------
# 背景（2026-12-01 晨曦）：镜像侧同步器自 11-30 18:59 后 4 小时无更新，真因是
#   本地浅克隆缺一个空 blob（.nojekyll），`git fetch --depth 1` 报
#     fatal: missing blob object 'e69de29…'
#     error: remote did not send all necessary objects
#   脚本 status=1 退出、**永不自愈**。修复按本源方案：
#     ① 判为「对象不全」⇒ 删克隆重建再试；
#     ② 不只看文案，另跑 fsck --connectivity-only 兜底；
#     ③ 上一轮被强杀留下的 *.lock ⇒ 持锁前提下清理后重试；
#     ④ 克隆与暂存分离（克隆必须持久目录）；
#     ⑤ 每 N 轮 gc 一次；连续 3 轮失败发节点总线告警。
# 本脚本从 pxrepo_mirror.sh 里按 `# >>> 标记 >>>` 抽取被测段落，在**本地 bare 仓库**上跑
# （全程离线、不碰线上镜像，也不碰 /data/www）。
# 用法：bash selftest_fetch_selfheal.sh
# 退出码：0 = 全部通过；1 = 有失败
# ============================================================
set -uo pipefail

SRC="$(cd "$(dirname "$0")" && pwd)/pxrepo_mirror.sh"
[ -f "$SRC" ] || { echo "❌ 找不到被测脚本: $SRC"; exit 1; }

extract() { sed -n "/^# >>> $1 >>>/,/^# <<< $1 <<</p" "$SRC"; }
for m in sync-selfheal fetch-selfheal; do
  _seg="$(extract "$m")"
  [ -n "$_seg" ] || { echo "❌ 被测脚本缺少标记段: $m"; exit 1; }
done

TMP="$(mktemp -d /tmp/pxrepo-selfheal.XXXXXX)"
trap 'rm -rf "$TMP"' EXIT

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "  ✅ $*"; }
bad() { FAIL=$((FAIL+1)); echo "  ❌ $*"; }

# ---------- 沙箱：本地 bare 远端（分支 gh-pages） ----------
mkdir -p "$TMP/remote" "$TMP/seed"
git init -q --bare "$TMP/remote"
git -C "$TMP/seed" init -q
printf 'v1\n' > "$TMP/seed/a.txt"
git -C "$TMP/seed" add -A
git -C "$TMP/seed" -c user.email=t@example.com -c user.name=t commit -qm c1
git -C "$TMP/seed" branch -M gh-pages
git -C "$TMP/seed" remote add origin "$TMP/remote"
git -C "$TMP/seed" push -q origin gh-pages
push_new_commit() {   # $1 = 新内容；顺带造一个**空文件**（复刻 .nojekyll 场景）
  printf '%s\n' "$1" > "$TMP/seed/a.txt"
  : > "$TMP/seed/.nojekyll"
  git -C "$TMP/seed" add -A
  git -C "$TMP/seed" -c user.email=t@example.com -c user.name=t commit -qm "$1"
  git -C "$TMP/seed" push -q origin gh-pages
}

# ---------- 被测环境（变量名与主脚本一致） ----------
CACHE="$TMP/cache"; WORK="$TMP/work"
mkdir -p "$CACHE" "$WORK"
CLONE="$CACHE/repo"; STAGING="$WORK/staging"
REMOTE_URL="$TMP/remote"
GC_EVERY=999
log() { printf '      · %s\n' "$*" >&2; }
die() { log "die: $*"; exit 1; }

eval "$(extract sync-selfheal)"
eval "$(extract fetch-selfheal)"

echo "── [1] 干净仓库：fetch 成功且不自愈重建"
if fetch_pages; then ok "fetch_pages 返回 0"; else bad "fetch_pages 失败"; fi
[ -d "$CLONE/.git" ] && ok "克隆已建立" || bad "克隆未建立"
[ "$(git -C "$CLONE" rev-parse FETCH_HEAD)" = "$(git -C "$TMP/remote" rev-parse gh-pages)" ] \
  && ok "FETCH_HEAD = 远端 gh-pages tip" || bad "FETCH_HEAD 与远端不一致"

echo "── [2] 错误文案识别（用 2026-12-01 线上原始报错）"
err_is_missing "fatal: missing blob object 'e69de29bb2d1d6434b8b29ae775ad8c2e48c5391'" \
  && ok "识别 missing blob" || bad "未识别 missing blob"
err_is_missing "error: remote did not send all necessary objects" \
  && ok "识别 necessary objects" || bad "未识别 necessary objects"
if err_is_missing "fatal: unable to access 'https://github.com/x.git': Could not resolve host"; then
  bad "把网络错误误判成对象缺失（会白扔 9.8G 克隆）"
else
  ok "网络错误不误判为对象缺失"
fi

echo "── [3] 完整性判定：健康克隆不应误报"
if clone_objects_missing; then bad "健康克隆被误判为对象缺失"; else ok "健康克隆判定正常"; fi

echo "── [4] 删掉对象后能检出缺失"
NEWBLOB="$(git -C "$TMP/remote" rev-parse gh-pages:a.txt)"
git -C "$CLONE" cat-file -e "$NEWBLOB" 2>/dev/null || bad "沙箱前置：对象不在本地"
rm -f "$CLONE/.git/objects/${NEWBLOB:0:2}/${NEWBLOB:2}"
if clone_objects_missing; then ok "删对象后检出缺失"; else bad "删对象后未检出缺失"; fi

echo "── [5] reclone 能真正重建（顺序：先删后取）"
if reclone; then ok "reclone 返回 0"; else bad "reclone 失败"; fi
[ "$(git -C "$CLONE" rev-parse FETCH_HEAD)" = "$(git -C "$TMP/remote" rev-parse gh-pages)" ] \
  && ok "重建后 FETCH_HEAD 正确" || bad "重建后 FETCH_HEAD 错误"
git -C "$CLONE" cat-file -e "$NEWBLOB" 2>/dev/null && ok "重建后对象齐全" || bad "重建后仍缺对象"

echo "── [6] 陈旧锁识别 + 清理"
err_is_stale_lock "fatal: Unable to create '/x/.git/shallow.lock': File exists.  Another git process seems to be running" \
  && ok "识别陈旧锁" || bad "未识别陈旧锁"
if err_is_stale_lock "fatal: unable to access 'https://x': Could not resolve host"; then
  bad "把网络错误误判成陈旧锁"
else
  ok "网络错误不误判为陈旧锁"
fi
: > "$CLONE/.git/shallow.lock"
clean_stale_locks 2>/dev/null
[ -f "$CLONE/.git/shallow.lock" ] && bad "残留 shallow.lock 未被清理" || ok "残留 shallow.lock 已清理"

echo "── [7] 端到端：上游有新提交 + 本地残留锁 ⇒ fetch_pages 自愈成功"
push_new_commit "v2"
: > "$CLONE/.git/shallow.lock"
if fetch_pages; then ok "带残留锁仍 fetch 成功（自愈）"; else bad "带残留锁 fetch 失败"; fi
[ "$(git -C "$CLONE" rev-parse FETCH_HEAD)" = "$(git -C "$TMP/remote" rev-parse gh-pages)" ] \
  && ok "自愈后 FETCH_HEAD 跟上新提交" || bad "自愈后 FETCH_HEAD 未更新"
[ -f "$CLONE/.git/shallow.lock" ] && bad "自愈后锁仍在" || ok "自愈后锁已消失"

echo "── [8] 失败计数：连续 3 轮才告警，成功即归零"
ALERT_LOG="$TMP/alerts.txt"
: > "$ALERT_LOG"
bus_alert() { printf '%s\n' "$1" >> "$ALERT_LOG"; }   # 覆盖：不真发总线
printf '0' > "$FAIL_FILE"
( false; on_exit )
( false; on_exit )
if [ "$(wc -l < "$ALERT_LOG")" -eq 0 ]; then ok "2 轮失败未告警（不刷屏）"; else bad "2 轮就告警了"; fi
( false; on_exit )
if [ "$(wc -l < "$ALERT_LOG")" -eq 1 ]; then ok "第 3 轮触发告警"; else bad "3 轮未触发告警"; fi
[ "$(cat "$FAIL_FILE")" = "0" ] && ok "告警后计数归零（不会每轮刷）" || bad "告警后计数未归零"
printf '2' > "$FAIL_FILE"
( true; on_exit )
[ "$(cat "$FAIL_FILE")" = "0" ] && ok "成功后计数归零" || bad "成功后计数未归零"

echo "── [9] 克隆只留最新 tip（reflog 全清 + tip 变了才 gc；历代 rpm 不累积）"
head -c 524288 /dev/urandom > "$TMP/seed/rpm-big.bin"
git -C "$TMP/seed" add -A
git -C "$TMP/seed" -c user.email=t@example.com -c user.name=t commit -qm big1
git -C "$TMP/seed" push -q origin gh-pages
fetch_pages
B1="$(git -C "$TMP/remote" rev-parse gh-pages:rpm-big.bin)"
git -C "$CLONE" cat-file -e "$B1" 2>/dev/null && ok "当前 tip 的大对象在克隆里" || bad "当前 tip 的大对象缺失"
[ "$(cat "$PAGES_TIP_FILE" 2>/dev/null)" = "$(git -C "$CLONE" rev-parse FETCH_HEAD)" ] \
  && ok "pages-tip 记账 = FETCH_HEAD" || bad "pages-tip 未记账"
head -c 524288 /dev/urandom > "$TMP/seed/rpm-big.bin"
git -C "$TMP/seed" add -A
git -C "$TMP/seed" -c user.email=t@example.com -c user.name=t commit -qm big2
git -C "$TMP/seed" push -q origin gh-pages
fetch_pages
B2="$(git -C "$TMP/remote" rev-parse gh-pages:rpm-big.bin)"
git -C "$CLONE" cat-file -e "$B2" 2>/dev/null && ok "新 tip 的大对象在克隆里" || bad "新 tip 的大对象缺失"
if git -C "$CLONE" cat-file -e "$B1" 2>/dev/null; then
  bad "旧 tip 的大对象仍在克隆里（历代 rpm 会累积）"
else
  ok "旧 tip 的大对象已被清掉（克隆只留最新 tip）"
fi
[ "$(wc -l < "$CLONE/.git/logs/refs/remotes/origin/gh-pages" 2>/dev/null || echo 0)" -eq 0 ] \
  && ok "reflog 已清零（旧 tip 不再被保活）" || bad "reflog 仍有条目"

echo
echo "══ 结果：通过 $PASS / 失败 $FAIL ══"
[ "$FAIL" -eq 0 ] || exit 1
