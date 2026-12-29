#!/usr/bin/env bash
# ============================================================
# selfhost/check_gate_timeouts.sh —— 门超时口径守卫（M311 · A4 · 缺陷 532）
# ------------------------------------------------------------
# 为什么有它（M310 实测）：
#   `upstream_tests` 的真实耗时 = 963s（空闲）/ 902s（4 路分片），而运行器的**默认上限 900s**
#   ⇒ 串行权威档一跑就 rc=124（D2 段2 唯一红）。而「本门该给 1800s」这份知识此前**只在宿主侧**
#   `/data/gatevm/shard_run.sh` 的两行硬编码里 —— 仓里没有任何记录，也**没有任何判据**看得见
#   「某门已经贴到上限」。⇒ 认知：**门的上限与门的实测耗时必须有判据对拍**，否则下一次顶穿
#   只是时间问题（M274 缺陷 480 的口径：一个会偶发判红的门等于没有门）。
#
# 判据（每条都配自证，见 --self-test）：
#   P1 **声明有效性**：注册源里每条 `gate_timeout <门名> <秒>` 的门必须在门清单里（悬空 ⇒ 红）。
#      为什么：声明写错名字 = 静默无效（这条声明从此不存在，而你以为设了）。
#   P2 **贴上限**：任一门「基线实测耗时 ≥ 80% × 生效上限」⇒ 红。
#      （含未声明、走默认 900s 的门 —— 这才是本轮缺陷的正面判据。）
#   P3 **声明裕度**：声明了超时的门必须给出 ≥1.5× 基线实测的裕度（否则「声明了也不够」）。
#   P4 **声明无基线** ⇒ ℹ️（不装作有数据）；**基线里有、门清单里没有** ⇒ ℹ️（改名/删门的残留）。
#   P5 **规模锚点**：门清单 ≥150 · 基线 ≥150 行 · 声明 ≥1 条（否则判红 —— 提取器坏了不能装绿）。
#   P6 **覆盖**（M400）：门清单里每扇门都必须有基线行（否则 P2/P3 对它**根本判不到** ⇒ 静默绿）。
#      M400 实测：门清单 274 / 基线 233 ⇒ 41 门从生下来就没被 P2 看过一眼。
#   P7 **回灌新鲜度**（M400）：/data/gatevm 下有「已完成且判绿」（含 CHAIN-COMPLETE.txt **且**
#      GATE-VERDICT=GREEN）的链比基线的最新来源标签还新 ⇒ 红（有实测没回灌）。
#      ⚠️ 正在跑的链**没有** CHAIN-COMPLETE.txt ⇒ 天然不计 —— 否则会「判据读自己」。
#      ⚠️ 红链不算数据（M400 首跑 r2 教训）：回灌只在判绿后由 release_postupgrade 触发，
#         红链永不发布 ⇒ 永不回灌。若只认 CHAIN-COMPLETE，一条红链会让之后**每一轮** P7 都红，
#         判据索要一件不会发生的事 ⇒ 链自锁死（实测：链 20261113-183554 红后 r2 必红）。
#         判据与动作必须同口径：**只数「该回灌的」= 已判绿的完成链**。
#      这条是「基线靠人手跑」的机器兜底：忘了回灌，下一轮就会在这里被当场拦下。
#
# 输入：
#   --registry <file>   默认 selfhost/gates.registry.sh
#   --baseline <file>   默认 selfhost/gate_time_baseline.tsv（由 gate_time_baseline.sh 生成）
#   --list-file <file>  门清单（自证用；默认调 `run_gates.sh --list`，该入口**零副作用**）
#   --default <秒>      默认上限（默认 900，与 run_gates.sh 的 GATE_TIMEOUT_DEFAULT 同源口径）
#   --no-near / --no-headroom   仅**自证/负控**用（关掉对应判据以证明「红确实来自它」）
#   --measured-dir <dir>  已完成的链实测目录（默认 /data/gatevm；不存在则 P7 只 ℹ️，便于异机跑）
#   --no-coverage / --no-fresh   同上，仅自证/负控用
#   --self-test         跑内置自证（含**动态**：假注册源声明 2s ⇒ 真被运行器执行）
#   --no-selftest       跳过内置自证 —— **只给「已另行单独跑过 --self-test」的调用方**用
#                       （默认档不变＝自证+真判；与 --self-test 同时给 ⇒ rc=2）
# 退出码：0 绿 / 1 有违例 / 2 用法错 / 3 前提不成立（输入缺失/解析不出）
# ============================================================
set -uo pipefail
cd "$(cd "$(dirname "$0")/.." && pwd)"

REG="selfhost/gates.registry.sh"
BASE="selfhost/gate_time_baseline.tsv"
LISTF=""
DEFTMO=900
NEAR_ON=1
HEAD_ON=1
COV_ON=1
FRESH_ON=1
MDIR="${PX_MEASURED_DIR:-/data/gatevm}"
SELFTEST=0; NOSELFTEST=0

while [ $# -gt 0 ]; do
    case "$1" in
        --registry)   REG="${2:-}"; shift 2 ;;
        --baseline)   BASE="${2:-}"; shift 2 ;;
        --list-file)  LISTF="${2:-}"; shift 2 ;;
        --default)    DEFTMO="${2:-}"; shift 2 ;;
        --no-near)    NEAR_ON=0; shift ;;
        --no-headroom) HEAD_ON=0; shift ;;
        --no-coverage) COV_ON=0; shift ;;
        --no-fresh)   FRESH_ON=0; shift ;;
        --measured-dir) MDIR="${2:-}"; shift 2 ;;
        --self-test)  SELFTEST=1; shift ;;
        --no-selftest) NOSELFTEST=1; shift ;;
        -h|--help)    sed -n '2,43p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数: $1（--help 看用法）" >&2; exit 2 ;;
    esac
done
if [ "$SELFTEST" = 1 ] && [ "$NOSELFTEST" = 1 ]; then
    echo "❌ --self-test 与 --no-selftest 互斥（一个「只跑自证」、一个「跳过自证」）" >&2; exit 2
fi
case "$DEFTMO" in ''|*[!0-9]*) echo "❌ --default 必须是整数（给的是「$DEFTMO」）" >&2; exit 2 ;; esac

PASS=0; FAILN=0
ok()  { PASS=$((PASS+1)); echo "  ✅ $*"; }
bad() { FAILN=$((FAILN+1)); echo "  ❌ $*"; }
info(){ echo "  ℹ️  $*"; }

# ---------- 提取器（唯一实现：自证也复用它）----------
# 注册源声明 → "门名<TAB>秒"（只看行首 gate_timeout，注释里的说明不算）
decl_of() {
    [ -f "$1" ] || return 3
    awk '/^[[:space:]]*gate_timeout[[:space:]]+/ { print $2 "\t" $3 }' "$1"
}
# 基线 → "门名<TAB>秒<TAB>状态<TAB>来源"
base_of() {
    [ -f "$1" ] || return 3
    awk -F'\t' '/^#/ { next } NF >= 2 { print $1 "\t" $2 "\t" ($3==""?"-":$3) "\t" ($4==""?"-":$4) }' "$1"
}
# 门清单（全仓口径：一个都不许少）
list_of() {
    if [ -n "$1" ]; then cat "$1"
    else ./selfhost/run_gates.sh --list; fi
}

# ---------- 主判据 ----------
check_all() {   # $1=registry $2=baseline $3=listfile(可空)
    local reg="$1" base="$2" lf="$3"
    local decl base_rows glist
    local fail0=$FAILN     # 进入时的失败计数（判返回码用）

    decl="$(decl_of "$reg")"   || { echo "❌ 前提不成立：注册源不可读/不存在（$reg）" >&2; return 3; }
    base_rows="$(base_of "$base")" || { echo "❌ 前提不成立：基线不可读/不存在（$base）" >&2; return 3; }
    glist="$(list_of "$lf")"   || { echo "❌ 前提不成立：门清单取不到" >&2; return 3; }
    glist="$(printf '%s\n' "$glist" | grep -v '^[[:space:]]*$' | sort -u)"

    local ng nb nd
    ng=$(printf '%s\n' "$glist" | grep -c . || true)
    nb=$(printf '%s\n' "$base_rows" | grep -c . || true)
    nd=$(printf '%s\n' "$decl" | grep -c . || true)

    # ── P5 规模锚点（先判：提取器坏了，后面所有结论都不算数）──
    echo "── P5 规模锚点 ──"
    local anchor_bad=0
    [ "$ng" -ge 150 ] || { bad "门清单只有 $ng 门（下限 150）—— 提取器坏了？"; anchor_bad=1; }
    [ "$nb" -ge 150 ] || { bad "基线只有 $nb 行（下限 150）—— 基线陈旧或生成器坏了"; anchor_bad=1; }
    #   ⚠️ 「声明数为 0」**不判红**（否则 P2/P3 永远跑不到，而 P2 才是本轮缺陷的正面判据）。
    #      提取器是否失效改用**双计数器对拍**（下面 P5b）—— 那才是精确判据：
    #      「源码里有几条 gate_timeout 行」与「解析出几条」不相等 ⇒ 提取器漂了。
    local nd_raw
    nd_raw=$(awk '/^[[:space:]]*gate_timeout([[:space:]]|$)/ { n++ } END { print n+0 }' "$reg")
    if [ "$nd_raw" != "$nd" ]; then
        bad "声明提取器漂移：源码 $nd_raw 行 gate_timeout ⇄ 解析出 $nd 条"
        anchor_bad=1
    fi
    [ "$anchor_bad" = 0 ] && ok "门清单 $ng 门 · 基线 $nb 行 · 声明 $nd 条（提取 1:1 对拍）"
    [ "$anchor_bad" = 0 ] || return 1

    # ── P1 声明有效性 ──
    echo "── P1 声明有效性（声明的门必须存在）──"
    local dname dsec hit=0
    while IFS=$'\t' read -r dname dsec; do
        [ -n "$dname" ] || continue
        case "$dsec" in ''|*[!0-9]*) bad "声明 $dname 的秒数非法：「$dsec」"; hit=$((hit+1)); continue ;; esac
        if ! grep -qxF "$dname" <<< "$glist"; then
            bad "声明 $dname $dsec 秒 —— **门清单里没有这扇门**（悬空声明 = 静默无效）"
            hit=$((hit+1))
        fi
    done <<< "$decl"
    [ "$hit" = 0 ] && ok "$nd 条声明全部指向存在的门"

    # ── P2 贴上限（含走默认档的门）──
    echo "── P2 裕度（实测 ≥80% 生效上限 ⇒ 红）──"
    local g s st src cap pct maxg="" maxp=0 near=0 nonok=0 nonok_sample=""
    while IFS=$'\t' read -r g s st src; do
        [ -n "$g" ] || continue
        # ── M431 · 缺陷 889：只有 VERDICT=OK 的行才代表「这门的常态耗时」──
        #   2026-11-22 实测事故：m422 在冷缓存并行那轮 764s/FAIL 被回灌进基线，
        #   声明 900 ⇒ P2 判「84% 贴上限」红；而它绿轮远低于此。一条假高值
        #   先在远端 CI 串红 m400 的四条正控（N1b/N2b/N2d/N2c），再被对账器
        #   当成「未登记红门」叫醒 —— 三层误报同源。
        #   口径：P2 管的是「绿门离上限多近」。失败轮次的耗时是被拖长的病态值，
        #   拿它判裕度等于用病态证常态；而 FAIL 行自己就是红，不需要 P2 再说。
        #   不许静默排除：下面把跳过的门数报出来（否则「排除了谁」没人看得见）。
        if [ "$st" != "OK" ]; then
            nonok=$((nonok+1))
            [ -z "$nonok_sample" ] && nonok_sample="$g ${s}s/$st"
            continue
        fi
        cap="$DEFTMO"
        local dec
        dec="$(printf '%s\n' "$decl" | awk -F'\t' -v n="$g" '$1==n{print $2; exit}')"
        [ -n "$dec" ] && cap="$dec"
        [ "$cap" -gt 0 ] || continue
        pct=$(( s * 100 / cap ))
        [ "$pct" -gt "$maxp" ] && { maxp=$pct; maxg="$g ${s}s/${cap}s"; }
        if [ "$pct" -ge 80 ]; then
            if [ "$NEAR_ON" = 1 ]; then
                bad "**$g** 实测 ${s}s / 上限 ${cap}s = ${pct}%（≥80%）· 来源 $src"
                near=$((near+1))
            fi
        fi
    done <<< "$base_rows"
    if [ "$nonok" -gt 0 ]; then
        info "$nonok 门只有非 OK 实测（例：$nonok_sample）⇒ P2 不判其裕度（失败轮次耗时不是常态；该门自身另有红）"
    fi
    if [ "$near" = 0 ]; then
        if [ "$NEAR_ON" = 1 ]; then
            ok "无门贴上限（最高：${maxg:-无数据} = ${maxp}%，阈值 80%）"
        else
            info "P2 已被 --no-near 关闭（仅自证用）"
        fi
    fi

    # ── P3 声明档裕度 ≥1.5× ──
    echo "── P3 声明裕度（≥1.5× 基线实测）──"
    local hbad=0
    while IFS=$'\t' read -r dname dsec; do
        [ -n "$dname" ] || continue
        local bsec bden ratio100 anyrow
        # M431 · 缺陷 889 同源：P3 也只认 OK 行的耗时（理由见 P2 处注释）。
        bsec="$(printf '%s\n' "$base_rows" | awk -F'\t' -v n="$dname" '$1==n && $3=="OK"{print $2; exit}')"
        if [ -z "$bsec" ]; then
            anyrow="$(printf '%s\n' "$base_rows" | awk -F'\t' -v n="$dname" '$1==n{print $3; exit}')"
            if [ -n "$anyrow" ]; then
                info "$dname 声明 $dsec 秒，但基线里只有非 OK 实测（$anyrow）⇒ 裕度不可判（等一回绿轮）"
            else
                info "$dname 声明 $dsec 秒，但**基线里没有它的实测值** ⇒ 裕度不可判（刷新基线后再看）"
            fi
            continue
        fi
        bden="$bsec"; [ "$bden" -gt 0 ] || bden=1     # 0 秒门：用 1 防除零，裕度必然 ≥1.5×
        ratio100=$(( dsec * 100 / bden ))
        if [ "$ratio100" -lt 150 ]; then
            if [ "$HEAD_ON" = 1 ]; then
                bad "**$dname** 声明 ${dsec}s / 实测 ${bsec}s = $(( ratio100 / 100 )).$(( (ratio100 % 100) / 10 ))×（< 1.5×）—— 声明了也不够"
                hbad=$((hbad+1))
            fi
        else
            ok "$dname：${bsec}s / ${dsec}s = $(( ratio100 / 100 )).$(( (ratio100 % 100) / 10 ))×（≥1.5×）"
        fi
    done <<< "$decl"
    if [ "$HEAD_ON" = 0 ]; then info "P3 已被 --no-headroom 关闭（仅自证用）"; fi

    # ── P4 残留（只 ℹ️，不判红）──
    echo "── P4 残留登记（只提示）──"
    local stale=0
    while IFS=$'\t' read -r g s st src; do
        [ -n "$g" ] || continue
        grep -qxF "$g" <<< "$glist" || { info "基线里的 $g 不在门清单中（改名/删门的残留？）"; stale=$((stale+1)); }
    done <<< "$base_rows"
    [ "$stale" = 0 ] && ok "基线 ⇄ 门清单：无残留"

    # ── P6 覆盖（M400）：门清单的每扇门都要有基线行 ──
    #   为什么：P2 只遍历基线行 ⇒ 基线里没有的门，P2 连看一眼的机会都没有（静默绿）。
    #   M400 实测：274 门 / 233 行 ⇒ 41 门从未被 P2 判过；其中包含新增门（生下来就 900s 也无人知）。
    echo "── P6 覆盖（每扇门都要有基线行）──"
    if [ "$COV_ON" = 0 ]; then
        info "P6 已被 --no-coverage 关闭（仅自证用）"
    else
        local missing
        missing="$(comm -23 <(printf '%s\n' "$glist" | sort -u) \
                            <(printf '%s\n' "$base_rows" | cut -f1 | grep -v '^$' | sort -u) 2>/dev/null)"
        if [ -n "$missing" ]; then
            local nmiss; nmiss=$(printf '%s\n' "$missing" | grep -c . || true)
            bad "基线缺 $nmiss / $ng 门的实测行 ⇒ 这些门的 P2 判不到（静默绿）："
            printf '%s\n' "$missing" | awk 'NR<=10' | sed 's/^/       · /'
            [ "$nmiss" -gt 10 ] && echo "       · …（共 $nmiss 门）"
            echo "     修法：./selfhost/refresh_gate_baseline.sh --commit --push（自动回灌最近 3 轮实测）"
        else
            ok "$ng 门全部有基线行（P2 对每门都可判）"
        fi
    fi

    # ── P7 回灌新鲜度（M400）：有「已完成**且判绿**」的链比基线新 ⇒ 有实测没回灌 ──
    #   口径：只认含 CHAIN-COMPLETE.txt + GATE-VERDICT=GREEN 的 stamp 目录
    #     · 正在跑的链没有 CHAIN-COMPLETE.txt ⇒ 不会判据读自己
    #     · 红链没有 GREEN 标记 ⇒ 不计（红链永不发布 ⇒ 永不回灌，数它等于自锁死）
    echo "── P7 回灌新鲜度（有已完成实测未回灌 ⇒ 红）──"
    if [ "$FRESH_ON" = 0 ]; then
        info "P7 已被 --no-fresh 关闭（仅自证用）"
    elif [ ! -d "$MDIR" ]; then
        info "目录不存在：$MDIR ⇒ 新鲜度不可判（异机/CI 场景跳过，不装作有数据）"
    else
        local newest_done base_stamp skipped
        # 已判绿的完成链（名字本身是时间序 ⇒ sort 后取最后一个）
        newest_done="$(for x in "$MDIR"/shard-*; do
                           [ -f "$x/CHAIN-COMPLETE.txt" ] || continue
                           grep -q 'GATE-VERDICT=GREEN' "$x/GATE-VERDICT" 2>/dev/null || continue
                           basename "$x" | sed 's/^shard-//'
                       done | sort | awk 'END{print}')"
        # 已完成但未判绿（红链 / 旧目录缺标记）的条数：只做提示，不参与判红
        skipped="$(for x in "$MDIR"/shard-*; do
                       [ -f "$x/CHAIN-COMPLETE.txt" ] || continue
                       grep -q 'GATE-VERDICT=GREEN' "$x/GATE-VERDICT" 2>/dev/null && continue
                       echo x
                   done | grep -c . || true)"
        [ -z "$skipped" ] && skipped=0
        [ "$skipped" -gt 0 ] && info "跳过 $skipped 条已完成但未判绿（或缺 GATE-VERDICT）的链 ⇒ 它们不构成「该回灌的实测」"
        base_stamp="$(printf '%s\n' "$base_rows" | cut -f4 | grep -oE '20[0-9]{6}-[0-9]{6}' | sort | awk 'END{print}')"
        if [ -z "$newest_done" ]; then
            info "没有已判绿的完成链（缺 CHAIN-COMPLETE.txt 或 GATE-VERDICT≠GREEN）⇒ 新鲜度不可判"
        elif [ -z "$base_stamp" ]; then
            info "基线没有任何带日期的来源标签 ⇒ 新鲜度不可判（先回灌一次）"
        elif [ "$newest_done" \> "$base_stamp" ]; then
            bad "有已完成的全量门实测**未回灌**：链 $newest_done ＞ 基线最新 $base_stamp"
            echo "     修法：./selfhost/refresh_gate_baseline.sh --commit --push"
        else
            ok "基线已回灌到最新已判绿链（$base_stamp）"
        fi
    fi

    # ⚠️ 判据函数的返回码必须反映「本轮有没有新增失败」——
    #   否则自证会全绿（每个 fixture 都"通过"），而那正是 M289/M290 记过的「判据恒真」形态。
    [ "$FAILN" -gt "$fail0" ] && return 1
    return 0
}

# ---------- 自证 ----------
selftest() {
    local W; W="$(mktemp -d /tmp/m311tmo.XXXXXX)" || exit 3
    # P6/P7 是 M400 加的：本自证前半段的 fixture 故意只给「部分门」的基线（为单点测 P2/P3），
    # 所以先关掉；S9/S10/S11 各自**显式打开**来证这两条有牙（不打开就永远绿，等于没测）。
    local _cov0=$COV_ON _fresh0=$FRESH_ON
    COV_ON=0; FRESH_ON=0
    #   ⚠️ 自证会**复用** check_all ⇒ 它会改全局 PASS/FAILN。必须存/还原，
    #      否则自证的"失败 fixture"会被算进真判的汇总（首版实测：汇总 22/6 而真判其实全绿）。
    local _p0=$PASS _f0=$FAILN
    local st_pass=0 st_fail=0
    st_ok(){ st_pass=$((st_pass+1)); echo "  ✅ $*"; }
    st_no(){ st_fail=$((st_fail+1)); echo "  ❌ $*"; }

    # 造一份 160 门的清单（过 P5 下限）
    seq 1 160 | sed 's/^/g/' > "$W/list.txt"

    # S1 正常：一条声明 1800，基线里该门 963 ⇒ 1.87×，其余门远低于 80%
    {
        echo "gate_timeout g1 1800"
        for i in $(seq 1 160); do echo -e "g$i\t10\tOK\ts"; done | sed 's/^g1\t10/g1\t963/'
    } > "$W/base_ok.tsv"
    printf 'gate_timeout g1 1800\n' > "$W/reg_ok.sh"
    if out="$(check_all "$W/reg_ok.sh" "$W/base_ok.tsv" "$W/list.txt" 2>&1)"; then st_ok "S1 正常档 rc=0"; else st_no "S1 正常档应 rc=0，实际 rc=$?：$(echo "$out" | grep '❌' | head -2)"; fi

    # S2 悬空声明 ⇒ 红
    printf 'gate_timeout ghost 1800\n' > "$W/reg_ghost.sh"
    if check_all "$W/reg_ghost.sh" "$W/base_ok.tsv" "$W/list.txt" > "$W/s2.log" 2>&1; then
        st_no "S2 悬空声明应判红"
    else
        grep -q '没有这扇门' "$W/s2.log" && st_ok "S2 悬空声明判红且指名" || st_no "S2 红但没指名"
    fi

    # S3 贴上限（864/900 = 96%）⇒ 红；且 --no-near 时不再红（证明红来自 P2）
    { for i in $(seq 1 160); do if [ "$i" = 2 ]; then echo -e "g$i\t864\tOK\ts"; else echo -e "g$i\t10\tOK\ts"; fi; done; } > "$W/base_near.tsv"
    if check_all "$W/reg_ok.sh" "$W/base_near.tsv" "$W/list.txt" > "$W/s3.log" 2>&1; then
        st_no "S3 贴上限应判红"
    else
        grep -q 'g2.*864s / 上限 900s = 96%' "$W/s3.log" && st_ok "S3 贴上限判红且指名" || st_no "S3 红但没指名"
    fi
    printf 'gate_timeout g1 1800\n' > "$W/reg_ok.sh"
    # 判据自伤：**关掉 P2**（NEAR_ON=0）后同一 fixture 必须不再红 ⇒ 证明 S3 的红来自 P2 本身
    NEAR_ON=0
    if check_all "$W/reg_ok.sh" "$W/base_near.tsv" "$W/list.txt" > "$W/s3b.log" 2>&1; then
        st_ok "S3b 判据自伤：关掉 P2 ⇒ 同 fixture 不再红"
    else
        st_no "S3b 关掉 P2 仍红（说明红不只来自 P2）"
    fi
    NEAR_ON=1

    # ── S3c/S3d（M431 · 缺陷 889）：失败轮次的耗时不许当「常态」判裕度 ──
    #   事故形状：m422 在冷缓存并行那轮 764s/FAIL 被回灌，声明 900 ⇒ 84% 红，
    #   串红远端 CI 的 m400 四条正控。这里用同一份 96% 的数值，只改 VERDICT 列。
    { for i in $(seq 1 160); do if [ "$i" = 2 ]; then echo -e "g$i\t864\tFAIL\ts"; else echo -e "g$i\t10\tOK\ts"; fi; done; } > "$W/base_near_fail.tsv"
    if check_all "$W/reg_ok.sh" "$W/base_near_fail.tsv" "$W/list.txt" > "$W/s3c.log" 2>&1; then
        st_ok "S3c 负控：96% 但是 FAIL 行 ⇒ P2 不判红"
    else
        st_no "S3c FAIL 行仍被判贴上限（失败轮次耗时被当常态）"
    fi
    # 不静默：必须报出「有 1 门只有非 OK 实测」，否则「排除了谁」没人看得见
    grep -q '只有非 OK 实测' "$W/s3c.log" && st_ok "S3c2 排除必须可见（报出跳过门数）" || st_no "S3c2 静默排除（没报出被跳过的门）"
    # S3d 前提自证：同一份数值把 VERDICT 改回 OK ⇒ 必须重新判红（S3c 的绿确有来源）
    { for i in $(seq 1 160); do if [ "$i" = 2 ]; then echo -e "g$i\t864\tOK\ts"; else echo -e "g$i\t10\tOK\ts"; fi; done; } > "$W/base_near_ok.tsv"
    if check_all "$W/reg_ok.sh" "$W/base_near_ok.tsv" "$W/list.txt" > "$W/s3d.log" 2>&1; then
        st_no "S3d 前提自证失败：改回 OK 仍绿 ⇒ S3c 的绿不是由 VERDICT 列驱动"
    else
        grep -q 'g2.*864s / 上限 900s = 96%' "$W/s3d.log" && st_ok "S3d 前提自证：改回 OK ⇒ 重新判红" || st_no "S3d 重红但没指名"
    fi

    # S4 声明裕度不足（1000 / 963 = 1.03×）
    printf 'gate_timeout g1 1000\n' > "$W/reg_tight.sh"
    if check_all "$W/reg_tight.sh" "$W/base_ok.tsv" "$W/list.txt" > "$W/s4.log" 2>&1; then
        st_no "S4 裕度不足应判红"
    else
        grep -q '声明了也不够' "$W/s4.log" && st_ok "S4 裕度不足判红" || st_no "S4 红但没说明裕度"
    fi

    # S5 声明无基线 ⇒ 只 ℹ️（不红）
    #   ⚠️ fixture 必须自洽：若这里留着 base_ok 的 g1=963 而本 fixture 不给 g1 声明，
    #      P2 会（正确地）判 g1 贴默认上限 900 —— 那就变成在测 P2 而不是测 S5。
    printf 'gate_timeout g160 1800\n' > "$W/reg_nobase.sh"
    { for i in $(seq 1 160); do printf 'g%s\t10\tOK\ts\n' "$i"; done; } > "$W/base_all10.tsv"
    awk -F'\t' '$1 != "g160"' "$W/base_all10.tsv" > "$W/base_nog160.tsv"
    if check_all "$W/reg_nobase.sh" "$W/base_nog160.tsv" "$W/list.txt" > "$W/s5.log" 2>&1; then
        grep -q '没有它的实测值' "$W/s5.log" && st_ok "S5 声明无基线 ⇒ ℹ️ 且不红" || st_no "S5 绿但没提示"
    else
        st_no "S5 声明无基线不该判红"
    fi

    # S6 规模锚点（清单只有 3 门 ⇒ 提取器坏）
    head -3 "$W/list.txt" > "$W/list_small.txt"
    if check_all "$W/reg_ok.sh" "$W/base_ok.tsv" "$W/list_small.txt" > "$W/s6.log" 2>&1; then
        st_no "S6 规模锚点应判红"
    else
        grep -q '门清单只有 3 门' "$W/s6.log" && st_ok "S6 规模锚点判红" || st_no "S6 红但没指名锚点"
    fi

    # S7 前提缺失 ⇒ rc=3（不是「绿」）
    check_all "$W/nonexistent.sh" "$W/base_ok.tsv" "$W/list.txt" > "$W/s7.log" 2>&1
    [ "$?" = 3 ] && st_ok "S7 缺注册源 ⇒ rc=3（不许当绿）" || st_no "S7 缺输入时的退出码不是 3"

    # S8 ⭐ **动态**：注册源的声明真的被执行器采用（假注册源声明 2s + sleep 15）
    #   判据（M459 补 · 缺陷 1024 · 2026-12-03）：**语义三条**，不是「TSV 里逐字 2 秒」。
    #     ① 运行器日志自报「上限 2s · 来源 注册源」（声明被读到、来源正确）
    #     ② 结束码 rc=124（被 timeout 砍断，不是自己跑完）
    #     ③ 实测耗时落在 [2,10] 秒（整数秒计时 + 调度延迟的边界内；sleep 15 跑满 ≥15s）
    #   为什么改：旧判据要求 el 逐字 =2，而 el 是 bash 整数 SECONDS 差 ⇒ 慢 runner 上 t0 的
    #     小数部分 + 信号投递延迟一旦跨秒边界就写 3，门无端判红。现场：CI run 47048538040
    #     @1652cb9 的 m400 pass=16 fail=1，唯一红是 S8；本机带载复跑 40 次 el 全 =2（复现不到）。
    #     而**取证本身是断的**：$W 在 selftest 收尾被 rm -rf，失败只说「见 $W/s8.log」。
    #   ⇒ 本条同时修「量具精度」与「取证盲区」；下一条 S8b 是牙 —— 否则放开窗口就等于把门改哑。
    _s8_sleep=15; _s8_cap_max=10
    cat > "$W/reg_dyn.sh" <<EOS
step "dyn"
gate_timeout dyn_probe 2
run dyn_probe bash -c 'sleep $_s8_sleep'
EOS
    # 判据本体（S8 正控与 S8b 负控共用同一份，避免两处口径漂移）
    _s8_pred(){   # $1=TSV $2=运行器日志；rc 0 = 声明真被采用
        local tsv="$1" log="$2" el rc
        grep -q '上限 2s · 来源 注册源' "$log" 2>/dev/null || return 1
        el=$(awk -F'\t' '$1=="dyn_probe"{print $3}' "$tsv" 2>/dev/null | tail -1)
        rc=$(awk -F'\t' '$1=="dyn_probe"{print $4}' "$tsv" 2>/dev/null | tail -1)
        [ "$rc" = 124 ] || return 1
        case "$el" in ''|*[!0-9]*) return 1 ;; esac
        [ "$el" -ge 2 ] && [ "$el" -le "$_s8_cap_max" ] || return 1
        return 0
    }
    GATE_REGISTRY="$W/reg_dyn.sh" GATE_TSV="$W/dyn.tsv" \
    PX_GATE_PIDLOCK="$W/dyn.lock" PX_GATE_LOCK="$W/dyn.glock" \
        ./selfhost/run_gates.sh --allow-dirty > "$W/s8.log" 2>&1
    if _s8_pred "$W/dyn.tsv" "$W/s8.log"; then
        st_ok "S8 动态：注册源声明 2s 真被运行器执行（rc=124 · 实测 $(awk -F'\t' '$1=="dyn_probe"{print $3}' "$W/dyn.tsv")s）"
    else
        # 诊断**就地**打进 ❌ 行：$W 在 selftest 收尾被 rm -rf，事后取不到（现场就是这么丢的）
        st_no "S8 动态：声明没被执行器采用 · tsv=[$(tr '\n' ' ' < "$W/dyn.tsv" 2>/dev/null)] · 日志=[$(grep -E 'dyn_probe|上限' "$W/s8.log" 2>/dev/null | tail -2 | tr '\n' ' ')]"
    fi
    # S8b 负控：**去掉声明**（同夹具同 sleep）⇒ 默认上限 900s 生效、门自己跑完（rc=0 / el≈15）
    #   ⇒ _s8_pred 必须判红。没有这条，S8 的 [2,10] 窗口就成了「怎么跑都绿」的通道。
    cat > "$W/reg_dyn_nocap.sh" <<EOS
step "dyn"
run dyn_probe bash -c 'sleep $_s8_sleep'
EOS
    GATE_REGISTRY="$W/reg_dyn_nocap.sh" GATE_TSV="$W/dyn_nocap.tsv" \
    PX_GATE_PIDLOCK="$W/dynb.lock" PX_GATE_LOCK="$W/dynb.glock" \
        ./selfhost/run_gates.sh --allow-dirty > "$W/s8b.log" 2>&1
    if _s8_pred "$W/dyn_nocap.tsv" "$W/s8b.log"; then
        st_no "S8b 负控失败：没有声明也被判绿 ⇒ S8 的判据没有牙（tsv=[$(tr '\n' ' ' < "$W/dyn_nocap.tsv" 2>/dev/null)]）"
    else
        st_ok "S8b 负控：去掉 gate_timeout 声明 ⇒ 判据判红（S8 的绿来自声明被采用，不是恒真）"
    fi

    # ── S9 P6 覆盖：缺一门 ⇒ 红；补齐 ⇒ 绿（正控+负控成对，不吃「文件变了」那套自证）──
    COV_ON=1
    awk -F'\t' '$1 != "g7"' "$W/base_ok.tsv" > "$W/base_gap.tsv"
    if check_all "$W/reg_ok.sh" "$W/base_gap.tsv" "$W/list.txt" > "$W/s9.log" 2>&1; then
        st_no "S9 覆盖缺口应判红（160 门清单 / 159 行基线）"
    else
        grep -q '基线缺 1 / 160 门' "$W/s9.log" && st_ok "S9 覆盖缺口判红且报数" || st_no "S9 红但没报缺口数"
        grep -q '· g7' "$W/s9.log" && st_ok "S9 缺口指名 g7" || st_no "S9 没指名缺哪门"
    fi
    if check_all "$W/reg_ok.sh" "$W/base_ok.tsv" "$W/list.txt" > "$W/s9b.log" 2>&1; then
        st_ok "S9b 正控：补回 g7 ⇒ 覆盖绿"
    else
        st_no "S9b 正控失败：补齐后仍红（说明 S9 的红不只来自覆盖）"
    fi
    COV_ON=0

    # ── S10 P7 新鲜度：有「已完成且判绿」的链比基线标签新 ⇒ 红；标签追平 ⇒ 绿 ──
    FRESH_ON=1
    local MD="$W/md"; rm -rf "$MD"; mkdir -p "$MD/shard-20260101-000000" "$MD/shard-20260102-000000"
    touch "$MD/shard-20260101-000000/CHAIN-COMPLETE.txt"
    printf 'GATE-VERDICT=GREEN\n' > "$MD/shard-20260101-000000/GATE-VERDICT"
    # 第二个目录**故意不放** CHAIN-COMPLETE.txt（模拟正在跑的链）⇒ 不算数据
    { for i in $(seq 1 160); do printf 'g%s\t10\tOK\tchain-20260101-000000\n' "$i"; done; } > "$W/base_fresh.tsv"
    local _m0=$MDIR; MDIR="$MD"
    if check_all "$W/reg_ok.sh" "$W/base_fresh.tsv" "$W/list.txt" > "$W/s10.log" 2>&1; then
        st_ok "S10 已回灌（基线=最新已判绿链）⇒ 绿；且未完成的 s20160102 未计入"
    else
        st_no "S10 已回灌却判红：$(grep '❌' "$W/s10.log" | head -1)"
    fi
    mkdir -p "$MD/shard-20260103-000000"
    touch "$MD/shard-20260103-000000/CHAIN-COMPLETE.txt"
    printf 'GATE-VERDICT=GREEN\n' > "$MD/shard-20260103-000000/GATE-VERDICT"
    if check_all "$W/reg_ok.sh" "$W/base_fresh.tsv" "$W/list.txt" > "$W/s10b.log" 2>&1; then
        st_no "S10b 有更新已完成且判绿的链未回灌却判绿（P7 没牙）"
    else
        grep -q '有已完成的全量门实测\*\*未回灌\*\*：链 20260103-000000' "$W/s10b.log" \
            && st_ok "S10b 未回灌判红且指名链号" || st_no "S10b 红但没指名"
    fi
    # 正控：把基线标签改成最新链 ⇒ 必须转绿（证明红来自「标签落后」而非恒红）
    sed 's/chain-20260101-000000/chain-20260103-000000/' "$W/base_fresh.tsv" > "$W/base_fresh2.tsv"
    if check_all "$W/reg_ok.sh" "$W/base_fresh2.tsv" "$W/list.txt" > "$W/s10c.log" 2>&1; then
        st_ok "S10c 正控：标签追平最新链 ⇒ 绿（红确实来自落后）"
    else
        st_no "S10c 正控失败：标签追平仍红"
    fi
    # ── S10d 红链不算「该回灌的实测」（M400 首跑 r2 的锁死形态）──
    #   红链永不发布 ⇒ 永不回灌；若 P7 仍数它，之后每一轮都必红。夹具：最新链已完成但 GATE-VERDICT=RED
    printf 'GATE-VERDICT=RED reason=no-go\n' > "$MD/shard-20260103-000000/GATE-VERDICT"
    if check_all "$W/reg_ok.sh" "$W/base_fresh.tsv" "$W/list.txt" > "$W/s10d.log" 2>&1; then
        grep -q '跳过 1 条已完成但未判绿' "$W/s10d.log" \
            && st_ok "S10d 负控：红链（已完成未判绿）不要求回灌 ⇒ 不再锁死" \
            || st_no "S10d 绿但没提示跳过红链（口径不可见）"
    else
        st_no "S10d 红链被当成该回灌的实测仍判红 ⇒ 链自锁死未修好"
    fi
    # S10e 前提自证：把该目录改回 GREEN ⇒ 同一夹具下必须重新判红（证明 S10d 的绿来自 RED 标记）
    printf 'GATE-VERDICT=GREEN\n' > "$MD/shard-20260103-000000/GATE-VERDICT"
    if check_all "$W/reg_ok.sh" "$W/base_fresh.tsv" "$W/list.txt" > "$W/s10e.log" 2>&1; then
        st_no "S10e 前提自证失败：改回 GREEN 仍绿 ⇒ S10d 不是由 RED 标记驱动的"
    else
        st_ok "S10e 前提自证：同夹具改回 GREEN ⇒ 重新判红（S10d 的绿确有来源）"
    fi
    MDIR="$_m0"; FRESH_ON=0

    echo "══ 自证：$st_pass 通过 / $st_fail 失败 ══"
    COV_ON=$_cov0; FRESH_ON=$_fresh0
    PASS=$_p0; FAILN=$_f0      # 还原：自证不参与真判的计数
    rm -rf "$W"
    trap - EXIT
    [ "$st_fail" = 0 ] || return 1
    return 0
}

# ── 自证：**默认档也跑**（与 check_gate_paths / check_shell_contract 同口径：门自带自证）──
#   为什么：本判据的输入全部来自「提取器」（注册源 / 基线 / 门清单）。提取器一旦坏了，
#   判据会**恒绿**（空集 ⊇ 空集）—— 那比判红危险得多（M212 缺陷 288 / M213 的教训）。
#   `--self-test` 只跑自证；默认档 = 自证 + 真判。
if [ "$NOSELFTEST" = 1 ]; then
    #  调用方已另行跑过 --self-test（M544 补：负控夹具每次调用都顺带跑一遍自证 = 同一份断言判 9 遍）
    echo "⚠️  --no-selftest：本调用跳过内置自证（调用方须已单独跑过 --self-test）"
else
    selftest; selftest_rc=$?
    if [ "$SELFTEST" = 1 ]; then exit "$selftest_rc"; fi
    if [ "$selftest_rc" != 0 ]; then
        echo "❌ 自证未全通过 ⇒ 本门的判据可信度不成立（下面照跑真判，但结论一律按红处理）"
        FAILN=$((FAILN+1))
    fi
fi

echo ""
echo "══ M311 门超时守卫（注册源声明 ⇄ 实测基线）══"
check_all "$REG" "$BASE" "$LISTF"; rc=$?
echo ""
if [ "$rc" = 0 ] && [ "$FAILN" = 0 ]; then
    echo "══ 汇总：$PASS 通过 / 0 失败 ══"
    echo "M311-TIMEOUTS-OK"
    exit 0
fi
echo "══ 汇总：$PASS 通过 / $FAILN 失败 ══"
echo "   口径：docs/GATE_TIMEOUTS.md · 基线刷新：selfhost/gate_time_baseline.sh"
exit 1
