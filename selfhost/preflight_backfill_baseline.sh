#!/usr/bin/env bash
# ============================================================
# selfhost/preflight_backfill_baseline.sh —— 「入册即回灌」（M524 · 缺陷 1071）
# ------------------------------------------------------------
# 病灶（2026-12-17 复测）：新门入册 ↔ 基线回灌 死锁 ——
#   新门写进 gates.registry.sh，但 selfhost/gate_time_baseline.tsv 里没有它那一行 ⇒
#   check_gate_timeouts 的 P6「每扇门都要有基线行」判红 ⇒ preflight --gates 不绿
#   ⇒ 全量链不绿 ⇒ refresh_gate_baseline 只在判绿之后跑（P7 也只认判绿链）
#   ⇒ 那一行永远不会自己出现 ⇒ 只能人工 refresh / 手填（M523 的 10 行就是这么来的）。
#
# 修法：preflight 跑完后若因缺行而红 ⇒ 调本脚本：
#   ① 找出 registry 有、基线没有的门（run_gates.sh --list ⇄ 基线第 1 列）
#   ② 实测来源：preflight 这趟 tsv 里该门的 OK 行；没有 ⇒ 当场跑一次
#      （run_gates.sh --only <缺的门>，脏树时加 --allow-dirty），计时写临时 tsv
#   ③ 补一行 <门>\t<秒>\tOK\t<label>（label 默认 preflight-<时间>），按生成器同一排序写回
#   ④ preflight 复跑 gate_timeouts ⇒ 绿
#
# 用法：
#   preflight_backfill_baseline.sh --repo DIR --tsv FILE [--label L] [--dry-run]
#   preflight_backfill_baseline.sh --self-test
# 输出：BACKFILL added=<g1,g2> label=<L> · BACKFILL none
# 退出码：0 已补（或无缺门）/ 1 补不全 / 2 用法错 / 3 环境不成立
# ============================================================
set -uo pipefail

REPO=""; TSV=""; LABEL=""; DRY=0; SELF=0
while [ $# -gt 0 ]; do
    case "$1" in
        --repo)   REPO="${2:-}"; shift 2 ;;
        --tsv)    TSV="${2:-}"; shift 2 ;;
        --label)  LABEL="${2:-}"; shift 2 ;;
        --dry-run) DRY=1; shift ;;
        --self-test) SELF=1; shift ;;
        -h|--help) sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done
[ -n "$LABEL" ] || LABEL="preflight-$(date +%Y%m%d-%H%M%S)"
BASE_REL="selfhost/gate_time_baseline.tsv"

# 读一份计时 tsv 的 OK 行 → 全局 SEC[门]=秒
declare -gA SEC=()
read_tsv_ok() {
    local f="$1" g st el
    [ -n "$f" ] && [ -f "$f" ] || return 0
    while IFS=$'\t' read -r g st el; do
        [ -n "$g" ] || continue
        SEC["$g"]="$el"
    done < <(awk -F'\t' '$2=="OK" && $3 ~ /^[0-9]+$/ {print $1"\t"$2"\t"$3}' "$f" 2>/dev/null)
}

backfill() {
    local repo="$1" tsv="$2" label="$3" dry="$4"
    [ -n "$repo" ] && [ -d "$repo" ] || { echo "BACKFILL-ENV no-repo ${repo:-}"; return 3; }
    local bpath="$repo/$BASE_REL"
    [ -f "$bpath" ] || { echo "BACKFILL-ENV no-baseline $bpath"; return 3; }
    [ -f "$repo/selfhost/run_gates.sh" ] || { echo "BACKFILL-ENV no-runner"; return 3; }

    local glist
    glist="$( ( cd "$repo" && bash ./selfhost/run_gates.sh --list 2>/dev/null ) \
              | grep -v '^[[:space:]]*$' | sort -u )"
    [ -n "$glist" ] || { echo "BACKFILL-ENV list-empty"; return 3; }

    local have missing
    have="$(awk -F'\t' '!/^#/ && NF>0 {print $1}' "$bpath" | sort -u)"
    missing="$(comm -23 <(printf '%s\n' "$glist") <(printf '%s\n' "$have"))"
    if [ -z "$missing" ]; then echo "BACKFILL none"; return 0; fi

    SEC=()
    read_tsv_ok "$tsv"

    local g need=""
    for g in $missing; do [ -n "${SEC[$g]:-}" ] || need="$need $g"; done
    if [ -n "$need" ]; then
        local only extra=()
        only="$(printf '%s\n' $need | paste -sd, -)"
        if [ -n "$(git -C "$repo" status --porcelain -- selfhost runtime tools 2>/dev/null)" ]; then
            extra+=(--allow-dirty)
        fi
        local T; T="$(mktemp -d "${TMPDIR:-/tmp}/pfbf.XXXXXX")"
        GATE_TSV="$T/first.tsv" bash "$repo/selfhost/run_gates.sh" --only "$only" "${extra[@]}" \
            > "$T/first.log" 2>&1
        read_tsv_ok "$T/first.tsv"
        rm -rf "$T"
    fi

    local added="" still=""
    for g in $missing; do
        if [ -n "${SEC[$g]:-}" ]; then added="$added $g"; else still="$still $g"; fi
    done

    local added_csv
    added_csv="$(printf '%s\n' $added | paste -sd, -)"
    if [ -z "$added" ]; then
        echo "BACKFILL none still-missing=$(printf '%s' "${still# }" | tr ' ' ',')"
        return 1
    fi

    if [ "$dry" = "1" ]; then
        echo "BACKFILL dry-run added=$added_csv label=$label"
        [ -z "$still" ] || return 1
        return 0
    fi

    # 写回：注释头原样 + 数据行按生成器同一排序（sort -t$'\t' -k1,1）
    local tmp="$bpath.bf$$"
    {
        grep '^#' "$bpath"
    } > "$tmp"
    {
        grep -v '^#' "$bpath" | grep .
        for g in $added; do printf '%s\t%s\tOK\t%s\n' "$g" "${SEC[$g]}" "$label"; done
    } | sort -t$'\t' -k1,1 >> "$tmp"
    mv "$tmp" "$bpath"

    echo "BACKFILL added=$added_csv label=$label"
    if [ -n "$still" ]; then
        echo "BACKFILL still-missing=$(printf '%s' "${still# }" | tr ' ' ',')（这些门没拿到 OK 实测 ⇒ 补不全）"
        return 1
    fi
    return 0
}

# ── 自测（离线夹具）──────────────────────────────────────────────────────
if [ "$SELF" = "1" ]; then
    T="$(mktemp -d "${TMPDIR:-/tmp}/pfbfst.XXXXXX")"; P=0; F=0
    ok()  { echo "  PASS $1"; P=$((P+1)); }
    bad() { echo "  FAIL $1"; F=$((F+1)); }
    mkfix() {   # mkfix <dir> "<基线里的门>" "<registry 里的门>"
        local d="$1" bl="$2" gl="$3"
        mkdir -p "$d/selfhost"
        : > "$d/selfhost/gate_time_baseline.tsv"
        for g in $bl; do printf '%s\t5\tOK\tbase\n' "$g" >> "$d/selfhost/gate_time_baseline.tsv"; done
        printf '%s\n' $gl > "$d/gates.list"
        cat > "$d/selfhost/run_gates.sh" <<'STUB'
#!/usr/bin/env bash
d="$(cd "$(dirname "$0")/.." && pwd)"
if [ "${1:-}" = "--list" ]; then cat "$d/gates.list"; exit 0; fi
only=""
while [ $# -gt 0 ]; do case "$1" in --only) only="${2:-}"; shift 2 ;; *) shift ;; esac; done
for g in $(printf '%s' "$only" | tr ',' ' '); do
    if [ -f "$d/fail.list" ] && grep -qx "$g" "$d/fail.list"; then
        printf '%s\tFAIL\t2\t1\n' "$g" >> "${GATE_TSV:-/tmp/x.tsv}"
    else
        printf '%s\tOK\t7\t-\n' "$g" >> "${GATE_TSV:-/tmp/x.tsv}"
    fi
done
exit 0
STUB
        chmod +x "$d/selfhost/run_gates.sh"
    }

    # S1 本趟 preflight tsv 里已有新门实测（g3 OK 9s）⇒ 直接补，不重跑
    R1="$T/r1"; mkfix "$R1" "g1 g2" "g1 g2 g3"
    printf 'g1\tOK\t5\t-\ng2\tOK\t5\t-\ng3\tOK\t9\t-\n' > "$T/pf1.tsv"
    out="$(bash "$0" --repo "$R1" --tsv "$T/pf1.tsv" --label preflight-20261219-000001 2>&1)"; rc=$?
    [ "$rc" = 0 ] && grep -q '^BACKFILL added=g3 ' <<< "$out" && ok "S1 缺门有本趟实测 ⇒ 直接补（rc=0）" || bad "S1 rc=$rc：$out"
    grep -qP '^g3\t9\tOK\tpreflight-20261219-000001$' "$R1/selfhost/gate_time_baseline.tsv" \
        && ok "S1b 基线行 = g3·9·OK·preflight-…（秒取自 tsv）" || bad "S1b 基线行不对：$(grep '^g3' "$R1/selfhost/gate_time_baseline.tsv")"
    [ "$(grep -vc '^#' "$R1/selfhost/gate_time_baseline.tsv")" = 3 ] && ok "S1c 无重复行（3 行）" || bad "S1c 行数不对"
    [ "$(grep -v '^#' "$R1/selfhost/gate_time_baseline.tsv" | cut -f1 | tr '\n' ' ')" = "g1 g2 g3 " ] \
        && ok "S1d 排序与生成器同口径（g1 g2 g3）" || bad "S1d 排序不对"

    # S2 本趟 tsv 没有该门 ⇒ 当场跑一次（stub 回 OK 7s）
    R2="$T/r2"; mkfix "$R2" "g1 g2" "g1 g2 g3"
    printf 'g1\tOK\t5\t-\n' > "$T/pf2.tsv"
    out="$(bash "$0" --repo "$R2" --tsv "$T/pf2.tsv" --label L2 2>&1)"; rc=$?
    [ "$rc" = 0 ] && grep -qP '^g3\t7\tOK\tL2$' "$R2/selfhost/gate_time_baseline.tsv" \
        && ok "S2 tsv 没实测 ⇒ 当场跑一次并补行（7s）" || bad "S2 rc=$rc：$out"

    # S3 缺门只有 FAIL 实测 ⇒ 补不全 rc=1，且不许把 FAIL 写成 OK
    R3="$T/r3"; mkfix "$R3" "g1 g2" "g1 g2 g3 g4"
    printf 'g3\tOK\t9\t-\ng4\tFAIL\t3\t1\n' > "$T/pf3.tsv"
    # 让 stub 对 g4 也回 FAIL（fail.list）
    printf 'g4\n' > "$R3/fail.list"
    out="$(bash "$0" --repo "$R3" --tsv "$T/pf3.tsv" --label L3 2>&1)"; rc=$?
    [ "$rc" = 1 ] && grep -q 'still-missing=g4' <<< "$out" && ok "S3 补不全 ⇒ rc=1 并点名 g4" || bad "S3 rc=$rc：$out"
    grep -qP '^g3\t9\tOK\tL3$' "$R3/selfhost/gate_time_baseline.tsv" && ok "S3b 能补的那门照补（g3）" || bad "S3b g3 没补上"
    grep -q '^g4' "$R3/selfhost/gate_time_baseline.tsv" && bad "S3c FAIL 被写成基线行了" || ok "S3c 没把 FAIL 当 OK 写进基线"

    # S4 无缺门 ⇒ BACKFILL none，基线逐字节不动
    R4="$T/r4"; mkfix "$R4" "g1 g2" "g1 g2"
    S4B="$(sha256sum "$R4/selfhost/gate_time_baseline.tsv" | cut -d' ' -f1)"
    out="$(bash "$0" --repo "$R4" --tsv "$T/pf1.tsv" 2>&1)"; rc=$?
    S4A="$(sha256sum "$R4/selfhost/gate_time_baseline.tsv" | cut -d' ' -f1)"
    [ "$rc" = 0 ] && grep -q '^BACKFILL none' <<< "$out" && [ "$S4B" = "$S4A" ] \
        && ok "S4 无缺门 ⇒ none · rc=0 · 基线未动" || bad "S4 rc=$rc：$out"

    # S5 dry-run 不写盘
    R5="$T/r5"; mkfix "$R5" "g1 g2" "g1 g2 g3"
    S5B="$(sha256sum "$R5/selfhost/gate_time_baseline.tsv" | cut -d' ' -f1)"
    out="$(bash "$0" --repo "$R5" --tsv "$T/pf1.tsv" --dry-run 2>&1)"; rc=$?
    S5A="$(sha256sum "$R5/selfhost/gate_time_baseline.tsv" | cut -d' ' -f1)"
    [ "$rc" = 0 ] && grep -q '^BACKFILL dry-run added=g3' <<< "$out" && [ "$S5B" = "$S5A" ] \
        && ok "S5 dry-run：报要补的门但不写盘" || bad "S5 rc=$rc：$out"

    # S6 环境不成立 ⇒ rc=3（绝不降级成成功）
    out="$(bash "$0" --repo "$T/nope" --tsv "$T/pf1.tsv" 2>&1)"; rc=$?
    [ "$rc" = 3 ] && grep -q 'BACKFILL-ENV no-repo' <<< "$out" && ok "S6 环境守卫：仓不存在 ⇒ rc=3" || bad "S6 rc=$rc：$out"

    rm -rf "$T"
    echo "──────────────────────────────"
    echo "PREFILL-BACKFILL-SELFTEST pass=$P fail=$F"
    [ "$F" -eq 0 ] && { echo "SELFTEST=OK"; exit 0; }
    echo "SELFTEST=FAIL"; exit 1
fi

backfill "$REPO" "$TSV" "$LABEL" "$DRY"
exit $?
