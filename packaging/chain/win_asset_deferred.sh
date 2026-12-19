#!/usr/bin/env bash
# ============================================================
# packaging/chain/win_asset_deferred.sh —— 发布链 7c 的后台段：等 Release 就绪 → 挂 Windows 发行包
#   （缺陷 1248 · 2026-12-19 M525：release.yml 异步建 Release（历史 ~30min），
#     7c 在 make_tag 后立刻取 /releases/tags/<tag> ⇒ 404 ⇒ mNNn-win-asset p1）
# 用法：win_asset_deferred.sh --ms N [--repo DIR] [--log FILE] [--notify-sh PATH] [--wait-sec N]
#   默认等 4200s（70min）；失败时（若有 --notify-sh）dy-notify p1 同 key m<MS>-win-asset
# 退出码：同 publish_windows_asset.sh（0 成功 / 非 0 失败）
# ============================================================
set -uo pipefail
MS=""; REPO=""; LOG=""; NOTIFY_SH=""; WAIT_SEC="${PX_WIN_ASSET_WAIT_SEC:-4200}"
while [ $# -gt 0 ]; do
    case "$1" in
        --ms)        MS="${2:-}"; shift 2 ;;
        --repo)      REPO="${2:-}"; shift 2 ;;
        --log)       LOG="${2:-}"; shift 2 ;;
        --notify-sh) NOTIFY_SH="${2:-}"; shift 2 ;;
        --wait-sec)  WAIT_SEC="${2:-4200}"; shift 2 ;;
        -h|--help)   sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done
[ -n "$MS" ] || { echo "--ms 必填" >&2; exit 2; }
case "$MS" in *[!0-9]*) echo "--ms 必须纯数字：$MS" >&2; exit 2 ;; esac

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
[ -n "$REPO" ] || REPO="$(cd "$SELF_DIR/../.." && pwd)"
[ -n "$LOG" ] || LOG="$(mktemp "${TMPDIR:-/tmp}/winasset-defer.XXXXXX.log")"

say() {
    local line
    line="[$(date '+%F %T')] $*"
    printf '%s\n' "$line"
    printf '%s\n' "$line" >> "$LOG" 2>/dev/null || true
}

say "DEFER start ms=$MS wait_sec=$WAIT_SEC repo=$REPO log=$LOG"
rc=0
bash "$REPO/packaging/chain/publish_windows_asset.sh" --ms "$MS" --repo "$REPO" --wait-sec "$WAIT_SEC" >> "$LOG" 2>&1 || rc=$?
say "DEFER publish_windows_asset rc=$rc"
if [ "$rc" != 0 ] && [ -n "$NOTIFY_SH" ] && [ -x "$NOTIFY_SH" ]; then
    DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" p1 \
        "m${MS}-win-asset" "M${MS} 已发布但 Windows 发行包没挂上（rc=$rc）" \
        "$(tail -3 "$LOG" 2>/dev/null | tr '\n' ' ' | cut -c1-400)" \
        "补齐：bash packaging/chain/publish_windows_asset.sh --ms ${MS} --wait-sec 4200（缺陷 1235/1248）" || true
fi
exit "$rc"
