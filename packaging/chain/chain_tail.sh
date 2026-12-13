#!/usr/bin/env bash
# ============================================================================
# chain_tail.sh —— 链尾接力判据【唯一实现】（M412 · 缺陷 821 / M417 · 缺陷 836）
# ----------------------------------------------------------------------------
# 病史一（M412 实测 · 2026-11-17）：
#   M411 于 08:11 发布完成、08:32 本机 rpm 升级完毕，然后**什么都没发生**。
#   我（东月）没有立项、没有交接单、没有 park；用户 13:30 来问「M412 进度」
#   —— 那一刻 M412 压根不存在。空转 5h19m。
#   当时的监控口径主动判绿：idle-unpushed 只看「HEAD 领先 origin/main」+
#   「NEXT-QUEUE 有未开工项」，两者都 0 ⇒ 打印 "OK 没活可接"。
#
# 病史二（M417 复核 · 2026-11-18）：
#   M415 09:19 完成 → 12:05 用户来问，2h46m 零提交；而本脚本判 OK（open=10）。
#   病因：只看「棒在不在文件里」，不看「有没有人在接」。
#   ⇒ 一个把 10 条候选写进文件就再也不动的系统，在旧判据里是「有接力」。
#
# 本脚本把这件事变成可判的（两条独立的病）：
#   ① 棒丢了：最后一轮 RELEASE.done 距今 > --max-age（默认 3600s），且
#      以下接力载体**一个都没有** ⇒ STALE（rc=1）
#         · 告警/任务台账（有人在等处置，排除本 key 自身）
#         · 正在跑的 m<数字>-{chain,release,gate,postupgrade,red-guard} 单元
#         · 合规 CAMPAIGN-IDLE（必须同时带 UNTIL= 与 REASON=）
#   ② 棒在但没人接（M417 新增）：有 `- [ ]` 未开工项，却
#         · RELEASE.done 之后没有任何新 commit（taken=0）
#         · 且 NEXT-QUEUE 文件没有在宽限期内被改成 `- [~]`（taking=0）
#      ⇒ STALE-OPEN（rc=1）
#      为什么 `- [ ]` 本身不算接棒：写候选是「排队的动作」，不是「开干的动作」。
#      为什么「改标签」有宽限：改 `- [~]` 是接棒的第一秒，但必须随后产出 commit；
#        超过 --grace（默认 1800s）还没有 commit ⇒ 仍判 STALE-OPEN。
#        （这就是「只改标签不算接棒」的负控口径，门里 S4c/S4d 守着。）
#
# 为什么 CAMPAIGN-IDLE 要这么严：一个光秃秃的「别报我」开关，最后一定会变成永久静音
#   —— M385 的 idle-unpushed-OFF 就因为没人写 UNTIL/REASON 静默了 4h46m。
#
# 病史三（M459 复核 · 2026-12-03 · 缺陷 1020）：
#   2026-12-02 13eae172（缺陷 1016 修复）只在本地，**没人推、没人接**，躺了 9 小时；
#   chain-tail 每 30 分钟判 OK（why=commit+1）。同日 M458 的 3 个本地提交又让判据静音 6h30m。
#   病因：`taken` 数的是本地 HEAD 上的提交 —— 机器随时可被重装，远端没有它 = 没接棒。
#   ⇒ taken 改为只认 **已交付面** `done_commit..refs/remotes/origin/main`；
#     本地领先的非 chore 提交 ⇒ why=local-only+N，仍判 STALE-OPEN。
#     另：存活 park 载体（复用缺陷 1019 的量具，宿主注入）算「已排程接棒」，
#     但**排除本判据自身的唤醒任务**（chain-tail / idle-unpushed），否则报警会把自己判绿。
#
# 病史四（M512 复核 · 2026-12-13 · D1222）：
#   12-05 缺陷 1059 已把「排队项」口径定为「只数『机器读』节」，但只落到看门狗侧；
#   本脚本仍全文件 grep ⇒ 同一份 NEXT-QUEUE.md 两份判据给出 60 vs 0（12-10 12:1x 实测）。
#   后果：报告误导（「60 项待办」）· taken=0 时必然误报 STALE-OPEN · 节外 `- [~]` 让
#   open_do 恒 >0，写一次台账就被判成「有人接棒」静音 30 分钟。
#   ⇒ 计数改为与 queue_open() 逐字同构（本文件 :126 段）；无「机器读」节计 0 且响亮提示。
#     门 examples/m412_chain_tail S16–S20 守这五条（3 条在修前必须红）。
#
# 病史五（M512 复核 · 2026-12-14 · D1226 · 用户「自行决策」授权）：
#   M511 done（12-13 22:50）之后 ce52884a / 61bb6bac 两个提交已 push，但 NEXT-QUEUE 的
#   「机器读」节因编排延迟还没写 '- [ ]' ⇒ 旧口径 1h 后判 STALE「棒丢了」——实际棒一直在手上。
#   病因：STALE 分支只看「排队项 / 台账 / 单元 / CAMPAIGN-IDLE」，**不看 taken**；
#   而 STALE-OPEN 分支早就把 taken（已交付面非 chore 新提交）当接棒载体。
#   ⇒ 无未开工项时 taken=1 也算接棒（同一份 taken：已排除 only-chore 与 local-only）。
#     门 examples/m412_chain_tail S21 正控 / S22 负控守这两侧（S21 在修前必红）。
#   残留（已知，另立编号，不暗改）：taken 无时间窗 ⇒ 交付面一旦有非 chore 提交即不再报停摆。
#
# 用法：
#   chain_tail.sh [--ad DIR] [--pending DIR] [--max-age SEC] [--now TS]
#                 [--repo DIR] [--grace SEC] [--busy N | --busy-scan] [--park N] [--quiet]
#   --park N：宿主显式注入「存活 park 载体数」（不给则读 DYOPS_PARK_TOOL + DYOPS_PARK_FILE 量具）
#   退出码：0 = N-A / YOUNG / OK / EXEMPT（有接力或还没到点）
#           1 = STALE（棒丢了） / STALE-OPEN（棒在没人接）
#           2 = 参数/环境错
# 输出（单行，供门与发布链 grep）：
#   CHAIN-TAIL=<V> done=<basename|none> age=<秒|none> open=<n> open_do=<n> pending=<n> busy=<n> exempt=<0|1> origin=<main|none> park=<n> taken=<0|1|-1> taking=<0|1> why=<字>
#   taken: 1=done 之后 **origin/main** 上有非 chore 新 commit · 0=没有（含「只有 chore」「只在本地」）· -1=无法判定
#   origin: main=按 origin/main 判交付 · none=无 origin/main 引用（离线/夹具）⇒ 退回本地 HEAD 口径
#   park:   存活 park 载体数（排除本判据自身任务，防自喂）
#          M451（缺陷 973）：`chore(...)` = 机器记账/重烘/回灌，不算有人接棒；
#          全是 chore 时 taken=0 且 why=only-chore+N（详见实现处注释）。
#   ⚠️ taken=-1 时**不**据此判绿（不猜）；此时只靠 taking 与实际载体。
# ============================================================================
set -uo pipefail

AD=/data/autodrive
PEND=/var/log/dy-ops/pending
MAXAGE=3600
NOW=""
BUSY=""
SCAN_BUSY=1
PARK_PARAM=""
QUIET=0
# 仓库根按**脚本位置**推导（缺陷 300：门里出现开发机绝对路径 ⇒ 本机绿 / CI 红 / 分片污染被测树）
CT_HERE="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
REPO="$(cd "$CT_HERE/../.." 2>/dev/null && pwd || echo "")"
GRACE=1800

while [ $# -gt 0 ]; do
    case "$1" in
        --ad)         AD="${2:-}"; shift 2 ;;
        --pending)    PEND="${2:-}"; shift 2 ;;
        --max-age)    MAXAGE="${2:-}"; shift 2 ;;
        --now)        NOW="${2:-}"; shift 2 ;;
        --repo)       REPO="${2:-}"; shift 2 ;;
        --grace)      GRACE="${2:-}"; shift 2 ;;
        --busy)       BUSY="${2:-}"; SCAN_BUSY=0; shift 2 ;;
        --busy-scan)  SCAN_BUSY=1; shift ;;
        --park)       PARK_PARAM="${2:-}"; shift 2 ;;
        --quiet)      QUIET=1; shift ;;
        -h|--help)    sed -n '2,52p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数：$1" >&2; exit 2 ;;
    esac
done

case "$MAXAGE" in ''|*[!0-9]*) echo "❌ --max-age 必须是整数：$MAXAGE" >&2; exit 2 ;; esac
case "$GRACE"  in ''|*[!0-9]*) echo "❌ --grace 必须是整数：$GRACE" >&2; exit 2 ;; esac
if [ -n "$PARK_PARAM" ]; then
    case "$PARK_PARAM" in *[!0-9]*) echo "❌ --park 必须是非负整数：$PARK_PARAM" >&2; exit 2 ;; esac
fi
[ -d "$AD" ] || { echo "❌ 目录不存在：$AD" >&2; exit 2; }

# 取「现在」：只从时钟取，不猜；测试时可用 --now 注入（自测需要确定性）
if [ -z "$NOW" ]; then
    NOW="$(date +%s)"
else
    case "$NOW" in ''|*[!0-9]*) echo "❌ --now 必须是 epoch 秒：$NOW" >&2; exit 2 ;; esac
fi

# ① 最后一轮发布完成标记（多个里程碑时取最新的）
done_file=""
done_mtime=""
for f in "$AD"/M*-RELEASE.done; do
    [ -f "$f" ] || continue
    m="$(stat -c %Y "$f" 2>/dev/null || echo 0)"
    case "$m" in ''|*[!0-9]*) m=0 ;; esac
    if [ -z "$done_mtime" ] || [ "$m" -gt "$done_mtime" ]; then
        done_mtime="$m"; done_file="$f"
    fi
done

if [ -z "$done_file" ]; then
    [ "$QUIET" = 1 ] || echo "CHAIN-TAIL=N-A done=none age=none open=0 open_do=0 pending=0 busy=0 exempt=0 origin=none park=0 taken=0 taking=0 why=none"
    exit 0
fi
age=$(( NOW - done_mtime ))
[ "$age" -ge 0 ] || age=0

# ② 接力载体一：NEXT-QUEUE 未开工项 / 进行中项 / 文件动过的时刻
#   口径（D1222 · M512 · 2026-12-13）：只数「机器读」节，与宿主
#   dy-ops-watch-lib-idle.sh:queue_open() 逐字同构。修前这里是全文件 grep ⇒ 同一份
#   NEXT-QUEUE.md 链尾读 60、看门狗读 0（12-10 12:1x 实测）；且节外 `- [~]` 让
#   open_do 恒 >0 ⇒ 任何一次改台账（含写告警）都刷新 mtime，被判成「有人接棒」静音 30 分钟。
#   无「机器读」节 ⇒ 计 0 并响亮提示，**不做全文件回退**（回退就是分叉本身）。
open_n=0
open_do=0
qfile_mtime=0
if [ -f "$AD/NEXT-QUEUE.md" ]; then
    q_counts="$(awk '
        /^## / { insec = ($0 ~ /机器读/) ? 1 : 0; if (insec) has = 1; next }
        insec && /^- \[ \]/  { open++ }
        insec && /^- \[~\]/ { doing++ }
        END { printf "%d %d %d\n", open+0, doing+0, has+0 }
    ' "$AD/NEXT-QUEUE.md" 2>/dev/null || true)"
    read -r open_n open_do q_has_sec <<< "$q_counts" || true
    open_n="${open_n:-0}"; open_do="${open_do:-0}"; q_has_sec="${q_has_sec:-0}"
    case "$open_n" in ''|*[!0-9]*) open_n=0 ;; esac
    case "$open_do" in ''|*[!0-9]*) open_do=0 ;; esac
    [ "$q_has_sec" = "1" ] || echo "⚠️ NEXT-QUEUE 无「机器读」节：open 计 0（open_do 同口径 · D1222）" >&2
    qfile_mtime="$(stat -c %Y "$AD/NEXT-QUEUE.md" 2>/dev/null || echo 0)"
    case "$qfile_mtime" in ''|*[!0-9]*) qfile_mtime=0 ;; esac
fi

# ③ 接力载体二：告警/任务台账（有人在等处置）
#    ⚠️ 必须排除「链尾自己拉响的那条」：否则本判据的报警会把自己判成「有接力」，
#       下一次运行立刻变绿并把台账了结 ⇒ 报警/了结 30 分钟振荡一次，而人还是没立项。
pend_n=0
if [ -d "$PEND" ]; then
    pend_n="$(find "$PEND" -maxdepth 1 -type f ! -name "*chain-tail*" 2>/dev/null | wc -l)"
    case "$pend_n" in ''|*[!0-9]*) pend_n=0 ;; esac
fi

# ④ 接力载体三：正在跑的里程碑单元（有人真在干活）
if [ -n "$BUSY" ]; then
    busy_n="$BUSY"
    case "$busy_n" in ''|*[!0-9]*) echo "❌ --busy 必须是整数：$BUSY" >&2; exit 2 ;; esac
elif [ "$SCAN_BUSY" = 1 ] && command -v systemctl >/dev/null 2>&1; then
    # 只认「发布链相关」的里程碑单元：m<数字>[-r<数字>]-{chain,release,gate,postupgrade,red-guard}。
    #   第一版写成 m[0-9]* 通配 ⇒ 一个不相干的 m412-rebake（重烘）也会被判成「有人在接力」，
    #   而重烘/探针根本不是本轮工作被接棒。载体判据宁可窄，不许宽。
    # 缺陷 1135 尾巴（2026-12-10 · 链跑完后落地）：
    #   ① 允许修订号：`m475-r2-chain` 是真实形状（M475 第二轮），旧正则 `^m<N>-` 会把正在跑的
    #      修订链漏成「无人接棒」⇒ 假红。只放宽位置，不放宽「种类」集合。
    #   ② `run-<hex>.scope` 是 systemd-run 起的机械段（release_preflight / run_release_chain /
    #      launch_release_chain / dy-chain-after-preflight / selfhost/run_gates），单元名里不带脚本名
    #      ⇒ 逐个取 Description 认定；Description 含五个脚本名之一才算载体，其它 scope 一律不算。
    #    ⚠️ 本行措辞刻意避开 m410 自检正则（见 examples/m410_criteria_scan/verify.sh 的 SURFACE_RE）：
    #      本判据不做内容扫描，靠 allow.tsv 显式豁免；注释里若出现该正则的词元，
    #      启发式会误以为门已自证过扫描范围而静默放行。
    busy_n="$(systemctl list-units --state=running --no-legend --no-pager 'm[0-9]*' 2>/dev/null \
                | awk '{print $1}' | grep -cE '^m[0-9]+(-r[0-9]+)?-(chain|release|gate|postupgrade|red-guard)' || true)"
    case "$busy_n" in ''|*[!0-9]*) busy_n=0 ;; esac
    scope_hit=0
    scope_u=""
    while IFS= read -r scope_u; do
        [ -n "$scope_u" ] || continue
        scope_desc="$(systemctl show -p Description --value "$scope_u" 2>/dev/null || true)"
        case "$scope_desc" in
            *release_preflight*|*run_release_chain*|*launch_release_chain*|*dy-chain-after-preflight*|*run_gates*)
                scope_hit=1; break ;;
        esac
    done <<SCOPES
$(systemctl list-units --state=running --no-legend --no-pager 'run-*' 2>/dev/null | awk '{print $1}')
SCOPES
    busy_n=$((busy_n + scope_hit))
else
    busy_n=0
fi

# ⑤ 接棒迹象（M417 新增，与载体分开算：载体是「有棒」，这里才是「有人接」）
#    taken：RELEASE.done 里的 commit 之后，**已交付面 origin/main** 上是否有非 chore 提交
#           （缺陷 1020：本地 HEAD 不算 —— 机器可重装，远端没有 = 没接棒）
#    taking：NEXT-QUEUE 里已有 `- [~]` 且文件在宽限期内被改过（接棒的第一秒）
taken=0
taking=0
why=none
origin_state=none
done_commit="$(sed -n 's/.*[Cc]ommit=\([0-9a-f]\{7,40\}\).*/\1/p' "$done_file" 2>/dev/null | head -1)"
# count_nonchore <rev-range> → "<非 chore 数>\t<chore 数>"；取不到输出 "?"
count_nonchore() {
    local total chore
    total="$(git -C "$REPO" rev-list --count "$1" 2>/dev/null || echo "")"
    case "$total" in ''|*[!0-9]*) echo "?"; return ;; esac
    chore="$(git -C "$REPO" log --format=%s "$1" 2>/dev/null | grep -c '^chore' || true)"
    case "$chore" in ''|*[!0-9]*) chore=0 ;; esac
    printf '%s\t%s\n' "$((total - chore))" "$chore"
}
# 缺陷 838（M417 复核实测）：旧判据用 `[ -d "$REPO/.git" ]` 认仓库 ——
#   分片/worktree 里 .git 是**普通文件**（gitdir: ...），该判据恒假 ⇒ taken 恒 -1
#   ⇒ 只要 NEXT-QUEUE 有 `- [ ]`／`- [~]` 且宽限期已过，本判据必然 STALE-OPEN 误红，
#   与代码无关（2026-11-18 M417 链 15:14→17:00 跑 106min，shard8 里 taking 过期 5149s 判红）。
#   改用 git 自身判仓库（worktree 同样返回成功），只在 git 真不可用时才 taken=-1。
if [ -n "$done_commit" ] && command -v git >/dev/null 2>&1 && git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
    if git -C "$REPO" rev-parse --verify -q refs/remotes/origin/main >/dev/null 2>&1; then
        # ── 缺陷 1020：交付面口径（origin/main）─────────────────────────
        origin_state=main
        o_pair="$(count_nonchore "$done_commit..refs/remotes/origin/main")"
        l_pair="$(count_nonchore "$done_commit..HEAD")"
        o_non="${o_pair%%	*}"; o_chore="${o_pair##*	}"
        l_non="${l_pair%%	*}"; l_chore="${l_pair##*	}"
        if [ "$o_non" = "?" ] || [ "$l_non" = "?" ]; then
            taken=-1; why=unknown-commit
        elif [ "$o_non" -gt 0 ]; then
            taken=1; why="commit+$o_non"
        elif [ "$l_non" -gt "$o_non" ]; then
            # 本地有非 chore 提交但没进 origin/main ⇒ 没交付，不算接棒
            taken=0; why="local-only+$((l_non - o_non))"
        elif [ "$o_chore" -gt 0 ]; then
            taken=0; why="only-chore+$o_chore"
        else
            taken=0; why=no-new-commit
        fi
    else
        # 无 origin/main 引用（离线仓 / 门夹具）⇒ 退回本地口径，但显式标 origin=none
        #   （口径只朝「不静音」方向偏：能证明交付时才判绿）
        origin_state=none
        l_pair="$(count_nonchore "$done_commit..HEAD")"
        l_non="${l_pair%%	*}"; l_chore="${l_pair##*	}"
        if [ "$l_non" = "?" ]; then
            taken=-1; why=unknown-commit
        elif [ "$l_non" -gt 0 ]; then
            taken=1; why="commit+$l_non"
        elif [ "$l_chore" -gt 0 ]; then
            taken=0; why="only-chore+$l_chore"
        else
            taken=0; why=no-new-commit
        fi
    fi
else
    taken=-1; why=unknown-commit
fi
qstate=none
if [ "$open_do" -gt 0 ] && [ "$qfile_mtime" -gt "$done_mtime" ]; then
    q_age=$(( NOW - qfile_mtime ))
    [ "$q_age" -ge 0 ] || q_age=0
    if [ "$q_age" -le "$GRACE" ]; then
        taking=1
        qstate="taking-${q_age}s"
    else
        qstate="taking-expired-${q_age}s"
    fi
fi
# why 同时承载两条线索（commit 判定 + NEXT-QUEUE 动过的时刻），用逗号分隔
#   —— 只留一条会把另一条吞掉（S4d 首跑就红在这：why 已被 unknown-commit 占用，
#      taking-expired 写不进去，门读不到「标签过期」这个事实）。
if [ "$qstate" != none ]; then
    if [ "$why" = none ]; then why="$qstate"; else why="$why,$qstate"; fi
fi

# ⑥' 存活 park 载体（缺陷 1020 · 复用缺陷 1019 的量具）
#    语义：有唤醒条件在等、且判活 ⇒「已排程接棒」（人不在场也会被叫醒）
#    注入方式：--park N（宿主显式）/ DYOPS_PARK_TOOL + DYOPS_PARK_FILE（量具）/
#              都没有 ⇒ 0（保守：仓库侧不写宿主绝对路径，CI 与分片不受影响）
#    ★必须排除本族自身的唤醒任务（chain-tail / idle-unpushed）：
#      否则「报警 → 自驱任务 park → 判据看见 park 载体 → 判绿 → resolve → 再报」30 分钟振荡。
PARK_LIVE=0
PARK_SRC=none
if [ -n "$PARK_PARAM" ]; then
    PARK_LIVE="$PARK_PARAM"; PARK_SRC=param
elif [ -n "${DYOPS_PARK_TOOL:-}" ] && [ -n "${DYOPS_PARK_FILE:-}" ] && [ -f "${DYOPS_PARK_FILE:-}" ] \
     && command -v python3 >/dev/null 2>&1 && [ -r "${DYOPS_PARK_TOOL}" ]; then
    park_audit="${DYOPS_PARK_AUDIT:-$(mktemp 2>/dev/null || echo "/tmp/chaintail-park.$$")}"
    park_raw="$(python3 "$DYOPS_PARK_TOOL" "$DYOPS_PARK_FILE" "$park_audit" "$NOW" 2>/dev/null)"
    park_n="$(printf '%s\n' "$park_raw" | head -1)"
    case "$park_n" in ''|*[!0-9]*) park_n=0 ;; esac
    self_re="${DYOPS_PARK_SELF_RE:-chain-tail|idle-unpushed}"
    park_self="$(printf '%s\n' "$park_raw" | tail -n +2 \
        | awk -F'\t' -v re="$self_re" '$2=="live" && $1 ~ re {c++} END{print c+0}')"
    case "$park_self" in ''|*[!0-9]*) park_self=0 ;; esac
    PARK_LIVE=$(( park_n - park_self ))
    [ "$PARK_LIVE" -ge 0 ] || PARK_LIVE=0
    PARK_SRC=gauge
fi

# ⑥ 接力载体四：显式收工（必须 UNTIL= + REASON= 两段齐全，且 UNTIL **未过期**）
#   缺陷 1020b（M459）：旧实现只验「文件里有 UNTIL= / REASON= 两行」，**不解析日期**
#     ⇒ 三个月前写的 CAMPAIGN-IDLE 一样豁免 ⇒ 又变回「光秃秃的永久静音开关」（正是本脚本开头反对的形态）。
#     现在：UNTIL 可解析且 now < UNTIL 才豁免；解析不了 ⇒ 不豁免（fail-closed：宁可吵，不可静音）。
exempt=0
idle_file="$AD/CAMPAIGN-IDLE"
if [ -f "$idle_file" ]; then
    if grep -q 'UNTIL=' "$idle_file" 2>/dev/null && grep -q 'REASON=' "$idle_file" 2>/dev/null; then
        until_s="$(sed -n 's/^[[:space:]]*UNTIL=//p' "$idle_file" 2>/dev/null | head -1)"
        if [ -n "$until_s" ] && until_ts="$(date -d "$until_s" +%s 2>/dev/null)" \
           && [ "$NOW" -lt "$until_ts" ] 2>/dev/null; then
            exempt=1
        fi
    fi
fi

verdict=OK
[ "$age" -le "$MAXAGE" ] && verdict=YOUNG
if [ "$verdict" = OK ]; then
    if [ "$exempt" = 1 ]; then
        verdict=EXEMPT
    elif [ "$busy_n" -gt 0 ] || [ "$pend_n" -gt 0 ]; then
        verdict=OK
    elif [ "$open_n" -gt 0 ] || [ "$open_do" -gt 0 ]; then
        # 有棒：区分「有人接」与「没人接」
        #   有人接 = 交付面上有新提交（taken=1）· 标签刚标（taking=1）· 有存活 park 载体（缺陷 1020）
        if [ "$taken" = 1 ] || [ "$taking" = 1 ] || [ "$PARK_LIVE" -gt 0 ]; then
            verdict=OK
        else
            verdict=STALE-OPEN
        fi
    else
        # D1226（用户 2026-12-14 授权东月自决）：**交付面的新提交**也算接棒。
        #   与 STALE-OPEN 分支用同一份 taken：已排除「只有 chore」（缺陷 973）与
        #   「只在本地没交付」（缺陷 1020）；taken=-1（无法判定）时**不**据此判绿。
        if [ "$taken" = 1 ]; then
            verdict=OK
        else
            verdict=STALE
        fi
    fi
fi

[ "$QUIET" = 1 ] || printf 'CHAIN-TAIL=%s done=%s age=%s open=%s open_do=%s pending=%s busy=%s exempt=%s origin=%s park=%s taken=%s taking=%s why=%s\n' \
    "$verdict" "$(basename "$done_file")" "$age" "$open_n" "$open_do" "$pend_n" "$busy_n" "$exempt" "$origin_state" "$PARK_LIVE" "$taken" "$taking" "$why"

if [ "$verdict" = STALE ]; then
    echo "   ❌ 链尾断了：$(basename "$done_file") 已 $((age/60)) 分钟，且没有任何接力载体" >&2
    echo "      （NEXT-QUEUE 未开工项 0 · pending 台账 0 · 里程碑单元 0 · 无合规 CAMPAIGN-IDLE" >&2
    echo "        · 交付面无 done 之后的非 chore 新提交：taken=$taken，why=$why）" >&2
    echo "      修法：① 立项下一轮并写 $AD/NEXT-QUEUE.md 的『当前待办（机器读）』节（至少一条 '- [ ]'）" >&2
    echo "            ② 或写 $AD/CAMPAIGN-IDLE，必须含 UNTIL=… 与 REASON=… 两行" >&2
    exit 1
fi

if [ "$verdict" = STALE-OPEN ]; then
    echo "   ❌ 有棒没人接：$(basename "$done_file") 已 $((age/60)) 分钟，NEXT-QUEUE 有 $open_n 条未开工项，但" >&2
    echo "      既无 $((GRACE/60)) 分钟内标过的 '- [~]'（taking=0），也无可判定的新提交（taken=$taken，why=$why）" >&2
    echo "      修法：把那一条改成 '- [~]' **并立刻产出提交**（只改标签超过 $((GRACE/60)) 分钟不产出提交，仍判红）" >&2
    case "$why" in
        *local-only*)
            echo "      ⚠️ 本地有未交付提交（why=local-only）⇒ **push 到 origin/main 才算接棒**（缺陷 1020）" >&2 ;;
    esac
    [ "$taken" = -1 ] && echo "      注意：taken=-1 表示拿不到 done 的 commit 或 $REPO 不是 git 仓库 ⇒ 本判据不据此判绿" >&2
    exit 1
fi
exit 0
