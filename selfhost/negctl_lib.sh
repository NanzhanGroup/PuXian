#!/usr/bin/env bash
# ============================================================
# selfhost/negctl_lib.sh —— 负控哨兵原语（M524 · 缺陷 1085）
# ------------------------------------------------------------
# 病史（2026-12-07 · 20261207-D1085-NEGCTL/PROPOSAL.md）：
#   负控门「就地改源码 → 跑 → 还原」靠 BAK 快照，SIGKILL/超时/并发提交都绕得过去。
#   5071ec3e 就把 m447 的负控占位（_sink）一起提交进 runtime.c ⇒ R2 整轮 358 门
#   是在打桩的树上跑的（P0 级；靠门自己的锚点判据当场判红才没把桩发出去）。
#
# 三件套（调用方 source 后用）：
#   negctl_begin <gate> <relpath>...   记 sha256 → 写哨兵 → 挂 trap
#   negctl_end                         还原（git checkout → sha256 对拍，不等则回快照）→ 删哨兵
#   negctl_inflight [repo]             哨兵有东西？给 run_gates / preflight 起始检查用
#
# 哨兵位置：<gitdir>/negctl-inflight/<gate>.<pid>   快照：<gitdir>/negctl-inflight/snap.<pid>.<gate>/
#   · 在 .git 里 ⇒ 不进工作树、不弄脏 git status
#   · 每个负控一个文件 ⇒ 并发/分片不互踢
#   · SIGKILL 残留 ⇒ 下次全量门 / preflight 起始即 rc=3 拒绝（不再靠运气）
# ============================================================

negctl_gitdir() { git -C "${1:-$PWD}" rev-parse --absolute-git-dir 2>/dev/null; }

# 哨兵有东西 → rc=0；没有 → rc=1
negctl_inflight() {
    local gd; gd="$(negctl_gitdir "${1:-$PWD}")" || return 1
    [ -d "$gd/negctl-inflight" ] || return 1
    # 只数负控条目（<gate>.<pid>），不数 snap.* 快照目录
    ls -1 "$gd/negctl-inflight" 2>/dev/null | grep -qE '\.' || return 1
}

negctl_inflight_list() {
    local gd; gd="$(negctl_gitdir "${1:-$PWD}")" || return 1
    ls -1 "$gd/negctl-inflight" 2>/dev/null
}

# negctl_begin <gate> <relpath>...   失败 → rc=3（调用方应判红/停）
negctl_begin() {
    local gate="$1"; shift
    NEGCTL_GATE="$gate"
    local top="${NEGCTL_ROOT:-$PWD}"
    NEGCTL_GD="$(negctl_gitdir "$top")" || { NEGCTL_GATE=""; return 3; }
    NEGCTL_TOP="$(git -C "$top" rev-parse --show-toplevel 2>/dev/null)" || { NEGCTL_GATE=""; return 3; }
    NEGCTL_END_RC=0
    NEGCTL_FILES=(); NEGCTL_SHAS=()
    local d="$NEGCTL_GD/negctl-inflight"
    local snaps="$d/snap.$$.$gate"
    mkdir -p "$snaps" || { NEGCTL_GATE=""; return 3; }
    local f h tf
    for f in "$@"; do
        [ -f "$NEGCTL_TOP/$f" ] || { echo "negctl_begin: 缺文件 $f" >&2; NEGCTL_GATE=""; return 3; }
        h="$(sha256sum "$NEGCTL_TOP/$f" | awk '{print $1}')"
        tf="$(printf '%s' "$f" | tr '/' '_')"
        cp -f "$NEGCTL_TOP/$f" "$snaps/$tf" || { NEGCTL_GATE=""; return 3; }
        printf '%s\t%s\t%s\t%s\t%s\n' "$gate" "$$" "$(date +%s)" "$f" "$h" >> "$d/$gate.$$"
        NEGCTL_FILES+=("$f"); NEGCTL_SHAS+=("$h")
    done
    trap 'negctl_end' EXIT INT TERM
    return 0
}

# 还原 + 对拍 + 删哨兵（幂等：重入直接返回）
negctl_end() {
    [ -n "${NEGCTL_GATE:-}" ] || return 0
    local gate="$NEGCTL_GATE" gd="$NEGCTL_GD" top="$NEGCTL_TOP"
    local d="$gd/negctl-inflight" snaps="$gd/negctl-inflight/snap.$$.$gate"
    local rc=0 i f want tf got
    for i in "${!NEGCTL_FILES[@]}"; do
        f="${NEGCTL_FILES[$i]}"; want="${NEGCTL_SHAS[$i]}"
        tf="$(printf '%s' "$f" | tr '/' '_')"
        git -C "$top" checkout -- "$f" 2>/dev/null || true
        got="$(sha256sum "$top/$f" 2>/dev/null | awk '{print $1}')"
        if [ "$got" != "$want" ] && [ -f "$snaps/$tf" ]; then
            cp -f "$snaps/$tf" "$top/$f" 2>/dev/null || true
            got="$(sha256sum "$top/$f" 2>/dev/null | awk '{print $1}')"
        fi
        if [ "$got" != "$want" ]; then
            rc=3
            echo "❌ NEGCTL-RESTORE-FAIL gate=$gate file=$f（还原后 sha 不等：got=$got want=$want）" >&2
        fi
    done
    if [ "$rc" -eq 0 ]; then
        rm -f "$d/$gate.$$"
        rm -rf "$snaps"
        rmdir "$d" 2>/dev/null || true
    else
        echo "❌ NEGCTL-SENTINEL-KEPT gate=$gate（哨兵保留，全量门/preflight 会被拒起）" >&2
    fi
    NEGCTL_END_RC="$rc"
    NEGCTL_GATE=""
    return "$rc"
}
