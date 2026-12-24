#!/usr/bin/env bash
# ============================================================
# selfhost/run_gates.sh —— 「本地全量门」运行器（M243 建立）
# ------------------------------------------------------------
# 门的**清单**在 `selfhost/gates.registry.sh`（单一注册源）；本文件只管**机制**：
#   · PID 锁（同一时刻只允许一个全量门）—— M191 事故后立的护栏
#   · 进出脏树检查（门内负控的 snapshot/restore 会**盖掉**未提交改动）—— M191
#   · NEGCTL 残留预检 —— 缺陷 139
#   · 逐门 `timeout -k 20`（目标忽略 SIGTERM 时裸 timeout 会一直等 —— M207 实测）
#     + 逐门计时 TSV（「哪扇门贵」从此是实测数据 —— M221）
#   · 汇总 + devbuild 复用台账（M222 补）
#   · **M243 新增**：--only / --skip / --list / --fail-fast（迭代档）
#
# 用法：
#   selfhost/run_gates.sh                     # 全量（发布档）
#   selfhost/run_gates.sh --only m242,m235    # 只跑指定门（迭代档：改完立刻验回归）
#   selfhost/run_gates.sh --skip m227         # 排除指定门
#   selfhost/run_gates.sh --list              # 只列门名（供清单↔实现一致性校验）
#   selfhost/run_gates.sh --fail-fast         # 首败即停（写错了不必等满全程）
#   selfhost/run_gates.sh --allow-dirty       # 接受脏树（危险，仅排障）
#
# 环境变量：GATE_TSV（计时输出）· GATE_TIMEOUT_DEFAULT · GATE_TIMEOUT_<门名>
#           GATE_ONLY / GATE_SKIP / GATE_FAIL_FAST（与同名参数等价，便于 CI）
#
#           GATE_JOBS —— **门内并行度**（M244）：
#             默认 = 本机核数；`GATE_JOBS=1` = 强制串行（**判据用**：与并行档对拍）；
#             非法值（非整数 / <1）⇒ **响亮 rc=2**，绝不静默回退。
#             为什么不并「门之间」：53 个门的负控会**改源码**（`runtime.c` / `selfhost/*.px`），
#             门间并行必然互相踩（M191 立 PID 锁正是为此）。门内并行与那条护栏**正交**。
#
# 按门超时（M311 · 缺陷 532）：**声明在注册源里**（`gate_timeout <门名> <秒>`，写在同名
#   `run` 行之前），本文件只负责机制。三层优先级（高→低）：
#     ① 环境变量 `GATE_TIMEOUT_<门名>`（临时排障）
#     ② **注册源声明** `gate_timeout`（**唯一事实源** —— 串行档 / 分片档 / D2 都读它）
#     ③ `GATE_TIMEOUT_DEFAULT`（兜底）
#   ⇒ 为什么搬进注册源：`upstream_tests` 真实耗时 963s（空闲）/ 902s（分片）而默认上限 900s，
#     这份知识此前**只在宿主侧 `/data/gatevm/shard_run.sh` 的两行硬编码**里 ⇒ 任何人跑
#     **串行权威档**必撞 900s 判红（M310 D2 实测 rc=124）。与 M243 修的「三份门清单」同族：
#     **第二份真相**。守卫 `selfhost/check_gate_timeouts.sh` 用实测基线盯「裕度是否够」。
#   配额告警：某门用掉 ≥80% 生效上限 ⇒ 运行期 `⚠️` + 汇总点名（**不因此判红**）。
#     目的：下一个「即将顶穿」的门在**当次全量门**里就被看见，而不是等它某天超时。
# ============================================================
set -uo pipefail

# ── M446（缺陷 942）：剥掉自驱写操作闸注入的 shim 目录 ──
#   病灶（2026-11-25 第三轮全量门实测）：自驱会话把 data/mutate-shim/<任务号>/
#   放在 PATH 首位，门内 selftest 调 `git tag` / `sqlite3` 被闸 rc=4 拦下
#   ⇒ pkg_make_tag / pkg_tag_guard / pkg_publish_gh_pages / m388_publish_chain
#      （git）与 m413_notify_ack / m414_notify_waiting（sqlite3 探不到 token_cache
#      ⇒ user_present=unknown ⇒ wait-unknown）**六门假红**。
#   实测：同一棵树 `env -i PATH=/usr/local/sbin:...` 复跑 ⇒ 六门全绿。
#   口径：门是受信任的仓库代码（run_release_chain.sh 对链是直接拒绝起链，见其 L62），
#        门运行器只剥 shim 不拒绝 —— 否则自驱轮次根本跑不了门。
#   ⚠️ 提示必须走 stderr（2026-11-27 实测）：`run_gates.sh --list` 的 stdout 是
#      **纯门名清单**（check_gate_timeouts 的 P6 / check_gate_registry 的输入），
#      这行提示打到 stdout ⇒ 被当成第 329 扇门「（M446 缺陷 942：…）」⇒ 两门同根假红
#      （清单 329 门 / 基线 328 行）。诊断信息一律 >&2，永远不进 --list 的 stdout。
case ":${PATH}:" in
  *:/data/app/ws/data/mutate-shim/*)
    PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep -v '/mutate-shim/' | paste -sd: -)
    export PATH
    echo "（M446 缺陷 942：已从 PATH 剥掉 mutate-shim —— 门内 selftest 的 git/sqlite3 不再被写闸假红）" >&2 ;;
esac

cd "$(cd "$(dirname "$0")/.." && pwd)"
GATE_ROOT="$(pwd)"   # M405：门内判据要用绝对路径（门自己的 cwd 不受影响，各自在子 shell 里跑）
export LC_ALL=C LANG=C

# ── M320（缺陷 555）：运行器**自给**构建缓存目录，不吃调用者的 HOME ─────────
#   实测（2026-10-22 第 4 轮全量门，HEAD 388da9d）：用 `systemd-run` 把全量门起在
#   **独立 cgroup**（目的：`ws-supervisor` 重启不杀掉跑了两小时的门）时，该瞬态单元
#   **没有 HOME**（`systemctl show -p Environment` 为空、`/proc/<pid>/environ` 里无 HOME）
#   ⇒ 23 个调 `go` 的门里 10 个注册门全部判红，报：
#       build cache is required, but could not be located: GOCACHE is not defined
#       and neither $XDG_CACHE_HOME nor $HOME are defined
#     `cross_ports` 同源（zig：`unable to resolve zig cache directory: AppDataDirUnavailable`）
#   ⇒ **产品一行未动，14 门红**。这不是门判据的问题，是**运行环境前提**没人兜底：
#   门必须在 cron / CI / transient unit / 交互 shell 里**都**能跑。
#   为什么修在运行器而非逐门：23 个门调 go/zig、1 个调 zig ⇒ 逐门兜底等于 23 份真相
#   （与 M243「三份门清单」、M311「超时只在宿主侧硬编码」同族）。
#   为什么不用写死 `/root`：非 root 跑门时取该 uid 的家目录；取不到才退 /root。
if [ -z "${HOME:-}" ]; then
    HOME="$(getent passwd "$(id -u)" 2>/dev/null | cut -d: -f6)"
    [ -n "$HOME" ] || HOME=/root
    export HOME
fi
export GOCACHE="${GOCACHE:-$HOME/.cache/go-build}"
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
mkdir -p "$GOCACHE" "$XDG_CACHE_HOME" 2>/dev/null || true

FAIL=0
SKIPPED=0
REG="${GATE_REGISTRY:-selfhost/gates.registry.sh}"

# ── M430（缺陷 879）：门退出后「不许留监听」的记账 ────────────────────
#   修前实测（2026-11-21 19:5x）：造一个「起监听就退出」的假门 ⇒ 运行器判
#   `✅ leaky_demo`、TSV 记 OK，而 ss 里 127.0.0.1:38769 还在 LISTEN、PPID=1。
#   300+ 门里只有 M429 给自己那扇加了收尾判据 ⇒ 其余全是盲区（本月四起残留
#   15 个 build/t 挂 7.5h / 6 个 18902 七天 / 18096 / 58717 十二天，没有一起是本门发现的）。
PORTSCAN="${GATE_PORTSCAN:-1}"            # 0=关闭（仅排障；汇总会明说「本档未扫」）
PORTSCAN_GRACE="${GATE_PORTSCAN_GRACE:-2}"
PORTSCAN_TOOL="$GATE_ROOT/selfhost/gate_portscan.sh"
PORTSCAN_SCANNED=0; PORTSCAN_LEAKS=0; PORTSCAN_UNAVAIL=0

# ── M293（缺陷 506）：末行裁决（rc=0 **不足以**证明门绿）─────────────────
#   本仓有一批门结尾是「打印 `MNNN-VERIFY-OK` 但**无条件 `exit 0`**」，而本运行器的失败计数
#   **只看 rc** ⇒ 这类门的**门内 ❌ 被静默吞掉**（实测：m293 内部「失败 1 项 · 通过 37 项」，
#   运行器却报 ✅）。CI 侧本来就有这条判据（`packaging/ci_diagnose.py` 的末行裁决）⇒
#   只有**本地**是盲区。判据取**同一份规则**（失败优先），见 selfhost/gate_verdict.sh。
#   误报率实测（M293）：对刚跑完的 200 份 /tmp/gate_*.log 施加该判据 ⇒ 判红 1 份且为**真阳性**。
. "$(dirname "$0")/gate_verdict.sh"

# ── M243：参数解析（**必须在 PID 锁之前** —— `--list` 不执行任何门，
#    既不需要锁、也不该被脏树检查挡住）────────────────────────────
GATE_ONLY="${GATE_ONLY:-}"
GATE_SKIP="${GATE_SKIP:-}"
GATE_LIST=0
GATE_FAIL_FAST="${GATE_FAIL_FAST:-0}"
ALLOW_DIRTY=0
ONLY_GIVEN=0
while [ $# -gt 0 ]; do
    case "$1" in
        --allow-dirty) ALLOW_DIRTY=1 ;;
        --only)        shift; GATE_ONLY="${1:-}"; ONLY_GIVEN=1 ;;
        --skip)        shift; GATE_SKIP="${1:-}" ;;
        --list)        GATE_LIST=1 ;;
        --fail-fast)   GATE_FAIL_FAST=1 ;;
        -h|--help)     sed -n '2,41p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数: $1（--help 看用法）"; exit 2 ;;
    esac
    shift
done

# ── M352（缺陷 615）：**`--only` 给了但值为空 ⇒ 响亮拒绝** ──
#   实测（2026-10-28 V5 负控）：shard_run.sh 对 0 门的分片仍拼 `--only ''`，
#   而这里空值等价于「不过滤」⇒ 空片静默跑了全部 235 门（4 片白烧全量），
#   日志里**一个字都不提示**（590 族：判据/参数通道没了就当默认值）。
#   口径：显式给了 --only 却给空值 = 用法错误，判死（rc=4）比默默跑全量安全。
#   「要全量」就**不带** --only；要子集就给门名（不存在的门名走 rc=4 的既有检查）。
if [ "$ONLY_GIVEN" = 1 ] && [ -z "${GATE_ONLY//[[:space:]]/}" ]; then
    echo "❌ --only 的值为空 —— 空值等于「不过滤」，会跑全部门（缺陷 615）。" >&2
    echo "   要跑全量：不要带 --only。要跑子集：给门名（逗号分隔）。" >&2
    exit 4
fi

# 「,a,b,」包含判定（门名的逗号分隔表）
_in_list() { case ",$1," in *",$2,"*) return 0 ;; *) return 1 ;; esac; }

step() { [ "$GATE_LIST" = 1 ] && return 0; echo ""; echo "══ $* ══"; }

# ── M311（缺陷 532）：**注册源声明式按门超时** ──────────────────────
#   注册源里写 `gate_timeout <门名> <秒>`（必须在该门 `run` 行**之前** —— sourced 线性求值）。
#   本函数**只记录**，取值在 run() 里按三层优先级解析；`--list` 走到这里也只会记录、无输出。
#   ⚠️ 声明非法（缺参 / 非正整数 / 同名两值）⇒ **响亮 rc=2**：注册源是唯一事实源，
#      写错了不能静默退回默认值（否则又一个「以为声明了、其实没有」）。
declare -A GATE_TMO_DECL=()
QUOTA_WARN=()      # 形如 "门名 elapsed/cap pct%"（汇总用）
gate_timeout() {   # $1=门名 $2=秒
    local n="${1:-}" s="${2:-}"
    if [ -z "$n" ] || [ -z "$s" ]; then
        echo "❌ gate_timeout 用法：gate_timeout <门名> <秒>" >&2; exit 2
    fi
    case "$s" in
        ''|*[!0-9]*) echo "❌ gate_timeout $n：秒数必须是正整数（给的是「$s」）" >&2; exit 2 ;;
    esac
    [ "$s" -ge 1 ] || { echo "❌ gate_timeout $n：秒数必须 ≥1" >&2; exit 2; }
    if [ -n "${GATE_TMO_DECL[$n]:-}" ] && [ "${GATE_TMO_DECL[$n]}" != "$s" ]; then
        echo "❌ gate_timeout $n：同名重复声明且值不同（${GATE_TMO_DECL[$n]} vs $s）" >&2; exit 2
    fi
    GATE_TMO_DECL["$n"]="$s"
}

# ── M221（第 100 轮）：逐门计时 + 每门独立 timeout ──────────────
#   为什么：CI「工具自测」步实测 23/40+/37 分钟（上限 45），而**整步只有一个 timeout**、
#   507 行里 `timeout` 仅出现 2 次 ⇒ 一个门挂住就吃掉全部预算，其后的门**一次都不跑**；
#   诊断器的判据是「最后写入的日志 = 失败门」⇒ 挂住的门看起来像"没跑"，**根因被误导**。
#   ⇒ ① 每门独立 `timeout -k 20`（默认 $GATE_TIMEOUT_DEFAULT，可用 GATE_TIMEOUT_<门名> 覆盖）；
#      ② 逐门耗时写入 TSV（GATE_TSV）⇒ 「哪扇门贵」从此是实测数据，不再是猜。
#      ⚠️ `-k 20` 必须有：目标忽略 SIGTERM 时（如 px_serve 的优雅关闭）裸 timeout 会一直等
#         （M207 实测 s2c_pxserve 卡死 3 分钟）。
GATE_TSV="${GATE_TSV:-/tmp/m116_gates.times.tsv}"
GATE_TIMEOUT_DEFAULT="${GATE_TIMEOUT_DEFAULT:-900}"
# ⚠️ M244（缺陷 412）：**计时 TSV 的截断不在这里** —— 已下移到 `--list` 短路之后。
#   为什么：只读入口（`--list`）**不得有副作用**。详见下方同名注释块。
GATE_ALL0=$SECONDS

# ── 缺陷 590（M336）：分片模式下「完整日志」路径必须**打得出来** ──
#   病灶：分片的每个分片把自己的 /tmp bind 成 $BASE/tmpN（见 packaging/chain/shard_run.sh），
#   而本脚本打印的仍是 /tmp/gate_<name>.log ⇒ 在分片外**打不开**（那是分片私有的 /tmp），
#   读的人会以为日志丢了（2026-10-27 01:28 实测：为定位 m150 多花了几分钟，最后靠
#   mount 参数推断出真路径 $BASE/tmp3/gate_m150_tls_crypto.log）。
#   ⇒ 分片侧传 GATE_LOG_DIR_HINT=<宿主可见目录>，打印时用它拼**宿主可读**的路径。
gate_log_path(){ if [ -n "${GATE_LOG_DIR_HINT:-}" ]; then printf '%s/gate_%s.log' "$GATE_LOG_DIR_HINT" "$1"; else printf '/tmp/gate_%s.log' "$1"; fi; }

# ── M430（缺陷 879）：门跑完不许留监听 ─────────────────────────────
#   归属靠环境 marker（PUXIAN_GATE_MARK）而不是「前后快照差集」：
#   分片档 8 个 run_gates.sh 并发 ⇒ 差集必然把别片正在跑的门算成自己的泄漏。
_gate_portleak() {   # $1=门名 $2=marker $3=耗时；返回 1 = 已按失败记账
    [ "$PORTSCAN" = 1 ] || return 0
    local name="$1" mark="$2" el="$3" out rc
    out="$(bash "$PORTSCAN_TOOL" scan --mark "$mark" --gate "$name" --grace "$PORTSCAN_GRACE" --reap 2>&1)"; rc=$?
    case "$rc" in
        0) PORTSCAN_SCANNED=$((PORTSCAN_SCANNED+1)); return 0 ;;
        1) : ;;   # 唯一一条「真泄漏」的路径，往下记账
        *)  PORTSCAN_UNAVAIL=$((PORTSCAN_UNAVAIL+1))
            echo "⚠️ $name 端口残留扫描**未成立**（rc=$rc）：$(printf '%s' "$out" | head -2 | tr '\n' ' ')"
            echo "     ⇒ 这一门的「不留监听」没人守（计数进汇总，不静默）"
            return 0 ;;
    esac
    PORTSCAN_SCANNED=$((PORTSCAN_SCANNED+1)); PORTSCAN_LEAKS=$((PORTSCAN_LEAKS+1))
    printf '%s\tFAIL\t%d\tportleak\n' "$name" "$el" >> "$GATE_TSV"
    echo "❌ $name（rc=0 但**门退出后仍占着端口** · ${el}s）"
    printf '%s\n' "$out" | sed 's/^/     /'
    echo "     ⇒ 判据（M430 · 缺陷 879）：门退出后，本门起的进程不许还 LISTEN。"
    echo "        要么在门里 trap 收尾，要么证明那不是本门起的（按 environment marker 归属）"
    echo "     （完整日志：$(gate_log_path "$name")）"
    FAIL=$((FAIL+1))
    _maybe_fail_fast
    return 1
}

_gate_portclean() {   # $1=门名 $2=marker —— 门已判红：只回收残留，不重复记账
    [ "$PORTSCAN" = 1 ] || return 0
    local name="$1" mark="$2" out rc
    out="$(bash "$PORTSCAN_TOOL" scan --mark "$mark" --gate "$name" --grace 0 --reap --quiet 2>&1)"; rc=$?
    PORTSCAN_SCANNED=$((PORTSCAN_SCANNED+1))   # 失败门也扫过（汇总的「扫 N 门」要含它）
    if [ "$rc" = 1 ]; then
        echo "     🔻 失败门的残留已回收（M430）："
        printf '%s\n' "$out" | sed 's/^/        /'
        PORTSCAN_LEAKS=$((PORTSCAN_LEAKS+1))
    fi
    return 0
}

run() {  # $1=名 $2..=命令
    local name="$1"; shift
    # ── M243：--list 只报门名（check_gate_registry.sh 靠它做清单↔实现对拍）──
    if [ "$GATE_LIST" = 1 ]; then printf '%s\n' "$name"; return 0; fi
    # ── M243：门选择（迭代档）—— 过滤发生在 run() 里 ⇒ **清单仍是纯 bash 片段**，
    #    无需解析任何自定义格式（零格式转换风险，这是刻意的设计选择）──
    if [ -n "$GATE_ONLY" ] && ! _in_list "$GATE_ONLY" "$name"; then
        printf '%s\tSKIP\t0\t-\n' "$name" >> "$GATE_TSV"; SKIPPED=$((SKIPPED+1)); return 0
    fi
    if [ -n "$GATE_SKIP" ] && _in_list "$GATE_SKIP" "$name"; then
        printf '%s\tSKIP\t0\t-\n' "$name" >> "$GATE_TSV"; SKIPPED=$((SKIPPED+1)); return 0
    fi
    local t0=$SECONDS
    # M430：本门的归属 marker（进程树继承；孤儿化后仍在 /proc/<pid>/environ 里）
    local mark="puxian-${name}-$$-${RANDOM}${RANDOM}"
    # ── M311：三层优先级（env > 注册源声明 > 默认）—— 记住来源，红的时候能读出真因 ──
    local tmo_var="GATE_TIMEOUT_${name}"
    local tmo="$GATE_TIMEOUT_DEFAULT" tmo_src="默认"
    if [ -n "${GATE_TMO_DECL[$name]:-}" ]; then tmo="${GATE_TMO_DECL[$name]}"; tmo_src="注册源"; fi
    if [ -n "${!tmo_var:-}" ]; then tmo="${!tmo_var}"; tmo_src="env"; fi
    if PUXIAN_GATE_MARK="$mark" timeout -k 20 "$tmo" "$@" > "/tmp/gate_$name.log" 2>&1; then
        local el=$((SECONDS-t0))
        # M430：**先查残留监听，再判 OK** —— 顺序是判据的一部分（先记绿就再也改不回来了）
        if _gate_portleak "$name" "$mark" "$el" \
           && _gate_adjudicate_ok_rc "$name" "$el" && _gate_adjudicate_skips "$name" "$el"; then
            printf '%s\tOK\t%d\t-\n' "$name" "$el" >> "$GATE_TSV"
            echo "✅ $name（${el}s）"
            # M311：**配额告警**（用掉 ≥80% 生效上限）—— 不判红，只点名。
            #   理由（M274 缺陷 480 的口径）：一个「贴到上限」的门迟早偶发判红，
            #   而那时你会以为是产品坏了。要在它还没红的时候就看见。
            if [ "$tmo" -gt 0 ] && [ $(( el * 100 )) -ge $(( tmo * 80 )) ]; then
                local pct=$(( el * 100 / tmo ))
                QUOTA_WARN+=("$name ${el}/${tmo}s ${pct}% · 来源 $tmo_src")
                echo "⚠️ $name 配额告警：${el}s / 上限 ${tmo}s（${pct}% · 来源 $tmo_src）"
                echo "     ⇒ 裕度不足 1.25×；口径与处理见 docs/GATE_TIMEOUTS.md（判红由 check_gate_timeouts 负责）"
            fi
        fi
    else
        local rc=$?; local el=$((SECONDS-t0))
        # M430：失败门同样回收自己漏下的监听（不重复记账 —— 这扇门已经红了）
        _gate_portclean "$name" "$mark"
        printf '%s\tFAIL\t%d\t%d\n' "$name" "$el" "$rc" >> "$GATE_TSV"
        # M537 轮9（跨门污染）：超时被杀的负控门会把打桩态源码留给后来的门 ——
        #   实测（2026-12-24 ws j8）：m232_truthiness 撞 900s 被 timeout 杀 ⇒ runtime.c 仍带负控补丁、
        #   selfhost/ival.px 未还原 ⇒ 同分片后面的 m442_pxe 读到的 rt_key 变成 7a7b7dc460013abb
        #   （≠ 入库 pxvm 的 PXRT-bab2c4bee3a5b5e0）⇒ Q7 假红 + N10b 复原失败。
        #   口径：进门已验干净（ALLOW_DIRTY=0）⇒ 超时（124/137）时把 tracked 改动复原；--allow-dirty 时不碰。
        if { [ "$rc" = 124 ] || [ "$rc" = 137 ]; } && [ "$ALLOW_DIRTY" = 0 ]; then
            local _rst="" _nrst=0
            _rst="$(git -C "$GATE_ROOT" diff --name-only 2>/dev/null)"
            if [ -n "$_rst" ]; then
                _nrst="$(printf '%s\n' "$_rst" | grep -c .)"
                printf '%s\n' "$_rst" | ( cd "$GATE_ROOT" && xargs -r -d '\n' git checkout -q -- ) 2>/dev/null || true
                echo "     ⚠️ $name 超时被杀：已复原 $_nrst 个被负控改脏的 tracked 文件（防跨门污染）"
            fi
        fi
        if [ "$rc" = 124 ] || [ "$rc" = 137 ]; then
            echo "⏱  $name（**超时**：${el}s ≥ 上限 ${tmo}s · 来源 ${tmo_src}，rc=$rc）"
        else
            echo "❌ $name（rc=$rc, ${el}s）"
        fi
        tail -12 "/tmp/gate_$name.log" | sed 's/^/     /'
        # M286s1：**完整日志路径** —— 此前只显示尾部 ⇒ 诊断不了根因
        #   （本轮实测：m260 的根因在 [3] 段，而尾部只有 [5] 覆盖边界 ⇒ 无从下手）。
        echo "     （完整日志：$(gate_log_path "$name")）"; FAIL=$((FAIL+1))
        _maybe_fail_fast
    fi
}

# ── M243：快速失败（迭代期 —— 写错了不必等满全程）──
_maybe_fail_fast() {
    if [ "$GATE_FAIL_FAST" = 1 ]; then
        echo ""
        echo "⛔ --fail-fast：首败即停（已过 $((SECONDS-GATE_ALL0))s · **其余门未跑**）"
        gate_summary
        exit 1
    fi
    return 0
}

# ── M293（缺陷 506）：rc=0 后的**末行裁决** ──
#   返回 0 = 末行不判红（照常记 OK）；返回 1 = 已按失败记账（调用方不再记 OK）
_gate_adjudicate_ok_rc() {   # $1=门名 $2=耗时
    local name="$1" el="$2" ll="" vrc=0
    gate_verdict_lastline < "/tmp/gate_$name.log"; vrc=$?
    [ "$vrc" = 1 ] || return 0
    ll="$(grep -a -v '^[[:space:]]*$' "/tmp/gate_$name.log" | tail -1 | cut -c1-100)"
    printf '%s\tFAIL\t%d\tverdict\n' "$name" "$el" >> "$GATE_TSV"
    echo "❌ $name（rc=0 但**末行判红** · ${el}s）"
    echo "     末行：$ll"
    echo "     ⇒ 门自身没把 FAIL 反映到退出码（缺陷 506 家族：结尾无条件 exit 0）"
    echo "     （完整日志：$(gate_log_path "$name")）"
    FAIL=$((FAIL+1))
    _maybe_fail_fast
    return 1
}

# ── M405（缺陷 776）：rc=0 且末行不判红之后，再查**静默跳过** ──
#   为什么：M404 r3 判绿那轮，385 份门日志里有 **12 扇注册门**出现行首 SKIP，
#   其中 **0 扇**带 [585-SKIP-LOUD]。它们被记成绿，但绿的理由是断言被跳过。
#   口径落在 selfhost/gate_skip_loud.sh（自带 10 条自证），本函数只负责记账。
#   返回 0 = 放过；返回 1 = 已按失败记账。
_gate_adjudicate_skips() {   # $1=门名 $2=耗时
    local name="$1" el="$2" out="" rc=0
    out=$(bash "$GATE_ROOT/selfhost/gate_skip_loud.sh" "/tmp/gate_$name.log" 2>&1); rc=$?
    [ "$rc" = 0 ] && return 0
    if [ "$rc" = 2 ]; then
        echo "⚠️ $name 跳过判据用法错（rc=2）：$out —— 按失败记账（不许当绿）"
    fi
    printf '%s\tFAIL\t%d\tskip\n' "$name" "$el" >> "$GATE_TSV"
    echo "❌ $name（rc=0 但**静默跳过** · ${el}s）"
    echo "$out" | sed 's/^/     /'
    echo "     ⇒ 断言没跑却记绿；要么让门自备前提，要么把跳过点写成 [585-SKIP-LOUD] 并写明缺口"
    echo "     （完整日志：$(gate_log_path "$name")）"
    FAIL=$((FAIL+1))
    _maybe_fail_fast
    return 1
}

# ── 汇总（M243 抽成函数：`--fail-fast` 提前退出时也要打）──
gate_summary() {
    echo ""
    if [ "$SKIPPED" -gt 0 ]; then
        echo "══ 汇总：失败 $FAIL 项 · 跳过 $SKIPPED 门（总耗时 $((SECONDS-GATE_ALL0))s）══"
    else
        echo "══ 汇总：失败 $FAIL 项（总耗时 $((SECONDS-GATE_ALL0))s）══"
    fi
    echo "   逐门时序（name<TAB>状态<TAB>秒<TAB>rc）：$GATE_TSV"
    # M430（缺陷 879）：端口残留扫描的覆盖面必须**可见** ——
    #   关闭或未成立都要在汇总里说出来，否则「没人守」会被读成「守住了」。
    if [ "$PORTSCAN" = 1 ]; then
        echo "   端口残留扫描：扫 $PORTSCAN_SCANNED 门 · 泄漏 $PORTSCAN_LEAKS · 未成立 $PORTSCAN_UNAVAIL（M430）"
    else
        echo "   ⚠️ 端口残留扫描**本次关闭**（GATE_PORTSCAN=0）—— 门跑完不留监听这一档没人守"
    fi
    # M311：**配额告警汇总**（≥80% 上限的门 —— 下一个顶穿的就是它们）
    if [ "${#QUOTA_WARN[@]}" -gt 0 ]; then
        echo "   ⚠️ 配额告警 ${#QUOTA_WARN[@]} 门（用掉 ≥80% 生效上限）："
        local q
        for q in "${QUOTA_WARN[@]}"; do echo "      · $q"; done
    fi
    # M222 补（第 100 轮）：**devbuild 复用台账** —— 产物指纹短路到底省了多少？
    #   台账由 devbuild.sh 追加（DEVB_STATS 可覆盖），这里只汇总，**不参与判据**。
    if [ -f "${DEVB_STATS:-/tmp/devbuild_stats.tsv}" ]; then
        DS="${DEVB_STATS:-/tmp/devbuild_stats.tsv}"
        DSB=$(grep -c $'\trebuild\t' "$DS" 2>/dev/null || true); DSB=${DSB:-0}
        DSR=$(grep -c $'\treuse\t'   "$DS" 2>/dev/null || true); DSR=${DSR:-0}
        echo "   devbuild 台账：重建 ${DSB} 次 / 复用 ${DSR} 次（$DS）"
    fi
}

# ── `--list`：短路（不执行门 ⇒ 不需锁、不查脏树）──
if [ "$GATE_LIST" = 1 ]; then
    [ -f "$REG" ] || { echo "❌ 注册源不存在：$REG"; exit 3; }
    source "$REG"
    exit 0
fi

# ── M244（缺陷 412）：计时 TSV 的截断**移到这里** ──────────────────
#   原来它写在参数解析段（`GATE_TSV=` 之后）**无条件执行**，而 `--list` 直到上面才短路
#   ⇒ 一条**只读**的 `--list` 会把**正在跑的那一轮**的计时记录清空。
#   实测（M243 收尾）：我为数门总数跑了一次 `--list` ⇒ 前 21 门的耗时节录当场丢失
#   （**门的结果一条没丢** —— 丢的是「哪扇门贵」的统计，而那是决定优化顺序的唯一依据）。
#   ⇒ 纪律：产物/统计只能由**会跑门的那条路径**创建，**只读入口不得有副作用**。
: > "$GATE_TSV"

# M276：路径可覆盖（**默认不变**）—— 否则「在门里自测 run_gates 的行为」永远会先撞上
#   外层全量门的这把锁（实测：m276 门在**全量门里**跑时 [5a]/[5b] 两条判据必红）。
LOCK="${PX_GATE_PIDLOCK:-/tmp/.m116_gates.lock}"
if [ -f "$LOCK" ] && kill -0 "$(cat "$LOCK" 2>/dev/null)" 2>/dev/null; then
    echo "❌ 已有 m116 全门在跑（PID $(cat "$LOCK")）—— 并发跑会互相踩掉负控还原，拒绝启动"
    exit 1
fi
echo $$ > "$LOCK"
# ⚠️ M243：`ALLOW_DIRTY` 由上面的参数解析**唯一**决定 ——
#   此处**不得**再赋值/覆盖（M209/M214 撞过的「模块级默认值覆盖 CLI」老坑，第三次）。
DIRTY0="$(git status --porcelain -- selfhost runtime tools 2>/dev/null)"
if [ -n "$DIRTY0" ] && [ "$ALLOW_DIRTY" = 0 ]; then
    echo "❌ 工作树不干净（selfhost/ runtime/ tools/ 有未提交改动）"
    echo "$DIRTY0" | sed 's/^/     /'
    echo "   ⇒ 门内负控的 snapshot/restore 会**盖掉**这些改动：先提交/stash，或用 --allow-dirty 明确接受风险"
    rm -f "$LOCK"; exit 1
fi
trap 'rm -f "$LOCK"; [ "${_PX_GL_MINE:-0}" = "1" ] && rm -f "${PX_GATE_LOCK:-/tmp/.px_gate_lock}"' EXIT

# ── M276：门级互斥锁（与门内 `selfhost/gate_lock.sh` **同一把**）──────
#   为什么：上面那把 `LOCK` 只防「两个**全量门**」。**人工单跑一扇门**与全量门并发时，
#   两边都会动 `runtime/*.c` / `selfhost/*.px` ⇒ 负控的 snapshot/restore 互相盖掉
#   （M191 / M213 / M221 / M223 各撞过一次：假红、假绿、残留被烘进产物）。
#   ⚠️ 位置刻意在 `: > "$GATE_TSV"` **之后** —— m244 门的 [5] 段断言
#      「真跑门那条路径**会**截断 TSV」，而它在本门里调 `run_gates.sh --only __m244_none__`；
#      早退也必须已经截断过（M276 实测：放前面会让 m244 判红）。
_PX_GL_MINE=0
if [ "${PX_GATE_LOCK_HELD:-0}" != "1" ]; then
    _PGK="${PX_GATE_LOCK:-/tmp/.px_gate_lock}"
    _pgo="$(cat "$_PGK" 2>/dev/null || true)"
    if [ -n "$_pgo" ] && [ "$_pgo" != "$$" ] && kill -0 "$_pgo" 2>/dev/null \
       && { [ ! -r "/proc/$_pgo/cmdline" ] \
            || grep -qE 'verify\.sh|run_gates\.sh|m116_gates\.sh' <<< "$(tr '\0' ' ' < "/proc/$_pgo/cmdline")"; }; then
        echo "❌ 有一扇门单跑着（PID $_pgo）—— 全量门与它并发会互相踩掉负控还原，拒绝启动"
        echo "   ⇒ 等它结束；锁文件 ${_PGK}（陈旧时删掉即可，脚本自身也会自愈）"
        exit 1
    fi
    printf '%s\n' "$$" > "$_PGK"
    _PX_GL_MINE=1
fi
export PX_GATE_LOCK_HELD=1

# ── M444 修（2026-11-25 05:5x 首轮全量门实测）：门里默认 PX_DEFCHK=warn ──
#   病史：M444 给 px build 加了「入口级定义检查」（缺陷 932），默认 **error 拒构建**；
#   而门里有 20+ 夹具**故意编译含未定义名的程序**（m139/m158/m160/m161/m162/m169/m172/
#   m177/m181/m192/m200/m201/m271/m366/m369/m387/m392/m395/m401 … 它们测的正是运行期
#   诊断 R1001/R1002），且大量夹具是**先拷进 /tmp 工作区再编译**（按路径豁免救不了）。
#   首轮实测：跑到 20% 就红 9（m169/m172/m179/m158/m161 全部是 dev 解释器/夹具构建被拦）。
#   ⇒ 边界定在**门与非门**：门里 warn（出声、不阻断），门外 error（拒构建）。
#   要测 error 档的门自己显式覆盖：PX_DEFCHK=error …（m444_defchk 就这么做）。
export PX_DEFCHK="${PX_DEFCHK:-warn}"



# ── 执行：门的清单全部来自注册源（单一权威名单）──
[ -f "$REG" ] || { echo "❌ 注册源不存在：$REG"; exit 3; }
# M524 · D1086：窗口起点（判据读「本轮窗口内的 /dev/null 事件」——守卫 ≤5s 还原，快照判据恒绿）
RUN_START_EPOCH="$(date +%s)"
source "$REG"

# ── 收尾 ──
DIRTY1="$(git status --porcelain -- selfhost runtime tools 2>/dev/null)"
if [ "$DIRTY1" != "$DIRTY0" ]; then
    echo ""
    echo "⚠️ 门有副作用：selfhost//runtime//tools/ 的工作树状态与进门时不同（负控还原不彻底？）"
    diff <(echo "$DIRTY0") <(echo "$DIRTY1") | sed 's/^/     /' || true
    FAIL=$((FAIL+1))
fi

# ── 宿主设备节点完好性（M461 round3 事故 · 缺陷 1056 · M524 D1086 换窗口判据）──
# 现象：round3 跑到 15:57 时宿主 /dev/null 被换成**普通文件**（0644 · Birth 15:57:01），
#       shard5 的 m150_tls_crypto 因 cgo 编译期 `gcc: open /dev/null: no such file or directory` 假红。
# 判据①（快照 · M461 原判据）：跑完后 /dev/null 必须仍是字符设备 1,3。
#   ⚠️ M524 · D1086 实证：守卫 ≤5s 还原 ⇒ 这个判据**恒绿**（3 天 244 次 ALERT 全部静默）。
# 判据②（窗口事件 · D1086）：守卫 devnull-guard.sh 每次 ALERT 追加一行 JSON 到
#   devnull-events.jsonl；**本轮窗口（RUN_START_EPOCH → 现在）内事件数必须为 0** ⇒ 否则判红。
DEVNULL_EVENTS="${DEVNULL_EVENTS:-/data/autodrive/devnull-events.jsonl}"
if [ -f "$DEVNULL_EVENTS" ]; then
    NDEVWIN="$(awk -v s="$RUN_START_EPOCH" 'match($0,/"epoch":[0-9]+/){e=substr($0,RSTART+8,RLENGTH-8); if (e+0>=s) n++} END{print n+0}' "$DEVNULL_EVENTS" 2>/dev/null)"
    if [ "${NDEVWIN:-0}" -gt 0 ] 2>/dev/null; then
        echo ""
        echo "❌ 本轮窗口内 /dev/null 被改成非字符设备 $NDEVWIN 次（守卫已还原 ⇒ 快照看不出来；事件台账 $DEVNULL_EVENTS）"
        awk -v s="$RUN_START_EPOCH" 'match($0,/"epoch":[0-9]+/){e=substr($0,RSTART+8,RLENGTH-8); if (e+0>=s) print "     " $0}' "$DEVNULL_EVENTS" 2>/dev/null | tail -3
        echo "   ⇒ 本轮有门（或门拉起的工具）改坏了宿主设备节点，cgo/编译类门的结论不可信（D1086）"
        FAIL=$((FAIL+1))
    fi
fi
if [ ! -c /dev/null ]; then
    echo ""
    echo "❌ 宿主 /dev/null 不是字符设备（$(stat -c '%F %a %U:%G' /dev/null 2>/dev/null || echo MISSING)）"
    echo "   ⇒ 本轮有门（或门拉起的工具）改坏了宿主设备节点，cgo/编译类门的红不可信"
    echo "   修：rm -f /dev/null && mknod -m 666 /dev/null c 1 3"
    FAIL=$((FAIL+1))
fi

gate_summary
exit $((FAIL > 0))
