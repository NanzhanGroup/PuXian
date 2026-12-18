#!/usr/bin/env bash
# ============================================================
# tag_scope_check.sh —— 打 tag 前的「tag 面断言」（M524 · 缺陷 1101）
# ------------------------------------------------------------
# 病史（2026-12-07 12:2x 实测 · v0.2.469）：
#   11:27:42  M469-PIPELINE-EXIT=OK green=359 head=6166a26   ← 判绿头
#   11:28:10  回灌门耗时基线 → 提交 cb8ad96d（只动 gate_time_baseline.tsv）
#             中间还夹了 96bd4f49「fix(M469 配套)：m403 声明档 1320→1800」
#             —— 改的是 selfhost/gates.registry.sh（**代码**），判绿之后才落的盘
#   11:29:13  make_tag v0.2.469 → tag 打在 cb8ad96d（HEAD）上
#   ⇒ 发布件里带着一条**从未过门**的代码；release_postupgrade 的 E2 口径
#     （祖先 head 且中间只动基线 tsv）撞见 gates.registry.sh ⇒ 不认绿 ⇒ 本机永不升级。
#   错在上游：postgate 打 tag 前没有「判绿头..HEAD 之间改了什么」这道断言。
#
# 判据（唯一实现；publish_on_green.sh 打完基线、打 tag 之前调它）：
#   gated = STAMP 里的 head=<sha>（判绿头）
#   gated 必须是 HEAD 的祖先（被测的树得是 tag 树的一部分）
#   git diff --name-only <gated>..HEAD 只许出现 selfhost/gate_time_baseline.tsv
#     （与 packaging/chain/release_postupgrade.sh 的 M466 口径**同源**，一处放宽两处同意）
#   越界 ⇒ TAG-SCOPE-REJECT（不打 tag、零副作用、p1 叫人重跑全量门）
# 退出码：0 TAG-SCOPE-OK · 2 TAG-SCOPE-REJECT · 3 环境/用法错（判据失效时不放行）
#
# 用法：
#   tag_scope_check.sh --repo DIR --stamp FILE
#   tag_scope_check.sh --self-test        # 离线夹具（临时 git 仓库，不碰真仓）
# ============================================================
set -uo pipefail

REPO=""; STAMP=""; SELFTEST=0
while [ $# -gt 0 ]; do
    case "$1" in
        --repo)      REPO="${2:-}"; shift 2 ;;
        --stamp)     STAMP="${2:-}"; shift 2 ;;
        --self-test) SELFTEST=1; shift ;;
        -h|--help)   sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 3 ;;
    esac
done

SELF="$0"
# 判绿头之后**唯一**允许前进的文件面（与 release_postupgrade.sh 的 M466 case 表同源）
ALLOW_FILE="selfhost/gate_time_baseline.tsv"

tag_scope_check() {
    local repo="$1" stamp="$2"
    [ -n "$repo" ] && [ -e "$repo/.git" ] || { echo "TAG-SCOPE-REJECT reason=env-no-repo repo=${repo:-}"; return 3; }
    [ -n "$stamp" ] && [ -f "$stamp" ] || { echo "TAG-SCOPE-REJECT reason=env-no-stamp stamp=${stamp:-}"; return 3; }

    local gated head f bad="" n=0
    gated="$(grep -oE 'head=[0-9a-f]{7,40}' "$stamp" 2>/dev/null | tail -1 | cut -d= -f2)"
    if [ -z "$gated" ]; then
        # 判据失效时不放行（同 make_tag 版本链闸「读不到版本就拒绝」口径）
        echo "TAG-SCOPE-REJECT reason=no-gated-head stamp=$stamp（STAMP 里没有 head=<sha>，判不了判绿头..HEAD 的改动面）"
        return 3
    fi
    head="$(git -C "$repo" rev-parse --short=7 HEAD 2>/dev/null)"
    [ -n "$head" ] || { echo "TAG-SCOPE-REJECT reason=env-no-head repo=$repo"; return 3; }

    if ! git -C "$repo" merge-base --is-ancestor "$gated" HEAD 2>/dev/null; then
        echo "TAG-SCOPE-REJECT reason=gated-not-ancestor gated=$gated head=$head（判绿头不在 HEAD 的祖先链上：tag 树里没有被测的那棵树）"
        return 2
    fi

    while IFS= read -r f; do
        [ -n "$f" ] || continue
        n=$((n+1))
        case "$f" in
            "$ALLOW_FILE") ;;
            *) bad="$bad $f" ;;
        esac
    done < <(git -C "$repo" diff --name-only "$gated"..HEAD 2>/dev/null)

    if [ -n "$bad" ]; then
        echo "TAG-SCOPE-REJECT reason=ungated-code gated=$gated head=$head files=${bad# }（判绿之后动了$([ "$n" -gt 1 ] && echo '非基线面的文件' || echo '代码'): 发布件会含从未过门的改动）"
        return 2
    fi
    echo "TAG-SCOPE-OK gated=$gated head=$head changed=${n}（仅${ALLOW_FILE}或无改动）"
    return 0
}

# ── 自测（离线夹具，不碰真仓）────────────────────────────────────────────
if [ "$SELFTEST" = "1" ]; then
    T="$(mktemp -d)"; P=0; F=0
    ok()  { echo "  PASS $1"; P=$((P+1)); }
    bad() { echo "  FAIL $1"; F=$((F+1)); }
    mkfix() {
        local d="$1"; mkdir -p "$d" || return 1
        ( cd "$d" && git init -q . && git config user.email t@t.invalid && git config user.name t \
          && mkdir -p selfhost runtime \
          && printf '# 基线\n' > selfhost/gate_time_baseline.tsv \
          && printf 'run x\n' > selfhost/gates.registry.sh \
          && printf 'int x;\n' > runtime/x.c \
          && git add -A && git commit -qm init ) >/dev/null 2>&1
    }
    stab() { printf 'CHAIN-VERDICT=GREEN rc=0 green=404 listed=404 head=%s log=/dev/null\n' "$2" > "$1"; }
    run()  { bash "$SELF" --repo "$1" --stamp "$2"; }

    R="$T/r1"
    if mkfix "$R"; then
        A="$(git -C "$R" rev-parse --short=7 HEAD)"
        # T1 正控：gated == HEAD（判绿后没落任何提交）⇒ OK
        stab "$T/s1" "$A"
        out="$(run "$R" "$T/s1")"; rc=$?
        [ "$rc" -eq 0 ] && grep -q 'TAG-SCOPE-OK' <<< "$out" && ok "T1 正控：判绿头==HEAD ⇒ OK" || bad "T1 rc=$rc：$out"

        # T2 正控：判绿后只多了基线 tsv（回灌）⇒ 过
        ( cd "$R" && printf '# 基线2\n' >> selfhost/gate_time_baseline.tsv && git commit -qam 'chore(基线)' ) >/dev/null 2>&1
        B="$(git -C "$R" rev-parse --short=7 HEAD)"
        stab "$T/s2" "$A"
        out="$(run "$R" "$T/s2")"; rc=$?
        [ "$rc" -eq 0 ] && grep -q 'TAG-SCOPE-OK.*changed=1' <<< "$out" && ok "T2 正控：gated..HEAD 只动基线 tsv ⇒ OK" || bad "T2 rc=$rc：$out"

        # T3 负控（v0.2.469 原样复现）：判绿之后又动 gates.registry.sh ⇒ 必须拒
        ( cd "$R" && printf 'run y\n' >> selfhost/gates.registry.sh && git commit -qam 'fix(配套)：改注册表' ) >/dev/null 2>&1
        C="$(git -C "$R" rev-parse --short=7 HEAD)"
        stab "$T/s3" "$B"
        out="$(run "$R" "$T/s3")"; rc=$?
        [ "$rc" -eq 2 ] && grep -q 'reason=ungated-code' <<< "$out" && grep -q 'gates.registry.sh' <<< "$out" \
            && ok "T3 负控（v0.2.469 原样）：判绿后动 gates.registry.sh ⇒ REJECT" || bad "T3 rc=$rc：$out"

        # T4 负控：同一批里 tsv 与代码混着 ⇒ 也不能放行（部分允许不许带代码过）
        git -C "$R" checkout -q "$B"
        ( cd "$R" && printf '# 基线3\n' >> selfhost/gate_time_baseline.tsv \
          && printf 'int y;\n' >> runtime/x.c && git commit -qam 'chore+code' ) >/dev/null 2>&1
        stab "$T/s4" "$B"
        out="$(run "$R" "$T/s4")"; rc=$?
        [ "$rc" -eq 2 ] && grep -q 'runtime/x.c' <<< "$out" \
            && ok "T4 负控：tsv+代码混提交 ⇒ REJECT（只点名非基线面文件）" || bad "T4 rc=$rc：$out"

        # T5 负控：gated 不在 HEAD 祖先链上（被测的树没进 tag）⇒ REJECT
        stab "$T/s5" "deadbeef"
        out="$(run "$R" "$T/s5")"; rc=$?
        [ "$rc" -eq 2 ] && grep -q 'reason=gated-not-ancestor' <<< "$out" && ok "T5 负控：判绿头不是 HEAD 祖先 ⇒ REJECT" || bad "T5 rc=$rc：$out"

        # T6 判据失效：STAMP 里没 head= ⇒ rc=3（不放行）
        printf 'CHAIN-VERDICT=GREEN rc=0 green=404\n' > "$T/s6"
        out="$(run "$R" "$T/s6")"; rc=$?
        [ "$rc" -eq 3 ] && grep -q 'reason=no-gated-head' <<< "$out" && ok "T6 判据失效：STAMP 无 head= ⇒ rc=3 不放行" || bad "T6 rc=$rc：$out"

        # T7 环境不成立 ⇒ rc=3（绝不降级成 OK）
        out="$(run "$T/nope" "$T/s1")"; rc=$?
        [ "$rc" -eq 3 ] && grep -q 'reason=env-no-repo' <<< "$out" && ok "T7 环境守卫：仓不存在 ⇒ rc=3" || bad "T7 rc=$rc：$out"
    else
        bad "夹具仓库建不起来（环境问题）"
    fi

    rm -rf "$T"
    echo "──────────────────────────────"
    echo "TAG-SCOPE-SELFTEST pass=$P fail=$F"
    [ "$F" -eq 0 ] && { echo "SELFTEST=OK"; exit 0; }
    echo "SELFTEST=FAIL"; exit 1
fi

tag_scope_check "$REPO" "$STAMP"
exit $?
