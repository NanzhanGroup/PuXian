#!/usr/bin/env bash
# ============================================================================
# launch_release_chain.sh —— 全量门链「唯一入口」：起主链 + 全部伴生单元 + 起完自检
#
# 为什么要有它（两次实测事故，同一形状）：
#   ① 2026-11-11 13:49 起 M390 r4：只复制了主链那一条 systemd-run，
#      red-guard / postupgrade 两个伴生单元没起 ⇒ 判红没人叫我、判绿不会自动升级。
#   ② 2026-11-12 01:31 M392 r2 判绿，postupgrade 单元在 r1 判红时已 SKIP 退出、
#      **没有跟着重启** ⇒ 自动 dnf 升级从未触发，06:27 才人工补。
#   根因不在某个脚本写错，而在「起链」这件事每次靠手敲，敲漏一条没人知道。
#   ⇒ 把「起链」收成一个入口：起完立刻 list-units 自检，缺一条就 p1 叫醒。
#
# 用法：launch_release_chain.sh --ms 393 [--repo DIR] [--head SHA] [--dry-run] [--self-test] [--single-machine-ok 原因]
#   ★2026-12-23 用户令：单机链已不是全量门入口（全量门入口 = 五机联跑：先 preflight_joint.sh 再五机联合全量门）
#     ⇒ 不带 --single-machine-ok（或 SR_SINGLE_MACHINE_OK=1）直接拒起（rc=2）。单机只在五机不可用时兜底，
#       且起前必须向用户说明。
# 退出码：0 三单元都起来了 / 2 前置条件不满足 / 3 有单元没起来（已 p1）
#
# 自测缝（全部环境变量，生产不设）：
#   SR_SYSTEMD_RUN  替代 systemd-run   SR_IS_ACTIVE  替代 systemctl is-active
#   SR_SLEEP        起完后的等待秒数（默认 5）      SR_DIRTY=1  假装树脏
# ============================================================================
set -uo pipefail

MS=""; REPO=""; HEAD_SHA=""; DRY=0; SELF=0; SMO=""
SELF_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-$0}")" && pwd)"
NOTIFY_SH="${DY_NOTIFY_BIN:-/usr/local/sbin/dy-notify.sh}"
SLICE="${SR_SLICE:-ws-debug.slice}"
SLEEP="${SR_SLEEP:-5}"
LOG="${SR_LOG:-/data/autodrive/launch-chain-$(date +%Y%m%d).log}"

while [ $# -gt 0 ]; do
    case "$1" in
        --ms)        MS="${2:-}"; shift 2 ;;
        --repo)      REPO="${2:-}"; shift 2 ;;
        --head)      HEAD_SHA="${2:-}"; shift 2 ;;
        --dry-run)   DRY=1; shift ;;
        --self-test) SELF=1; shift ;;
        --single-machine-ok) SMO="${2:-}"; shift 2 ;;
        -h|--help)   sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

say() { printf '[%s] %s\n' "$(date +%F' '%T)" "$*" >> "$LOG" 2>/dev/null || true; }
alert() { say "ALERT $1 $2"; [ -x "$NOTIFY_SH" ] && DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" p1 "$1" "$2" "$3" >/dev/null 2>&1 || true; }

PRE_STOP() {  # PRE_STOP <unit>：停掉同名旧单元 + 清 failed（否则 systemd-run 报 unit already exists）
    if [ -z "${SR_SYSTEMD_RUN:-}" ]; then
        systemctl stop "$1" >/dev/null 2>&1 || true
        systemctl reset-failed "$1" >/dev/null 2>&1 || true
    else
        "$SR_SYSTEMD_RUN" --pre-stop "$1" >/dev/null 2>&1 || true
    fi
}
SYSTEMD_RUN() {  # SYSTEMD_RUN <unit> <desc> <cmd...>
    local unit="$1" desc="$2"; shift 2
    # ★同名单元可能还活着（上一轮 red-guard 报警后退出、postupgrade 还在等镜像）：
    #   不先停/重置 ⇒ systemd-run 报 "unit already exists" 静默失败 ⇒ 新链没有伴生单元。
    #   这就是 M392 的漏（「链重启但伴生单元没跟着重启」）的机制版成因，M393 重跑时实测踩到。
    PRE_STOP "$unit"
    if [ -n "${SR_SYSTEMD_RUN:-}" ]; then "$SR_SYSTEMD_RUN" "$unit" "$@"; return $?; fi
    systemd-run --unit="$unit" --collect --slice="$SLICE" --description="$desc" "$@"
}
IS_ACTIVE() {
    if [ -n "${SR_IS_ACTIVE:-}" ]; then "$SR_IS_ACTIVE" "$1"; return $?; fi
    [ "$(systemctl is-active "$1" 2>/dev/null)" = "active" ]
}

launch() {
    [ -n "$MS" ] || { echo "--ms 必填" >&2; return 2; }

    # ── 单机链闸（2026-12-23 用户令）──
    #   全量门入口 = 五机联跑（preflight_joint.sh 五机快检 → 五机联合全量门）。
    #   单机链只在五机不可用时作兜底，且起前必须向用户说明 ⇒ 必须显式放行才走。
    if [ -z "$SMO" ] && [ "${SR_SINGLE_MACHINE_OK:-0}" != "1" ]; then
        cat >&2 <<EOF
❌ 单机链已不是全量门入口（2026-12-23 用户令）
   正确流程：① 自审清单（对照 PREFLIGHT-LESSONS.md §3）
             ② bash /data/autodrive/scripts/preflight_joint.sh --ms ${MS:-N}   ← 五机联跑快检
             ③ 五机联合全量门（五机分片；不是本脚本）
   单机链只在五机不可用时兜底，起前须向用户说明。
   确要单机跑：加 --single-machine-ok "原因"（或 SR_SINGLE_MACHINE_OK=1）
EOF
        return 2
    fi
    REPO="${REPO:-$(cd "$SELF_DIR/../.." && pwd)}"
    [ -f "$REPO/selfhost/gates.registry.sh" ] || { echo "❌ 不是 PuXian 仓库：$REPO" >&2; return 2; }

    # ① 前置自证：树脏只警告不拒（2026-12-15 用户令撤销树净闸）
    #   门是在 git worktree@HEAD 里跑的（shard_run.sh：HEAD_SHA=$(git rev-parse HEAD)），
    #   主树 WIP 进不了测试面 ⇒ 树脏不是「结果无意义」的理由。
    #   唯一与 WIP 有关的真风险（tools/px 被改 ⇒ make_tag 版本闸读工作树）
    #   由 publish_scope_check.sh 的 wip-version-source 拦着，不靠这道闸。
    if [ "${SR_DIRTY:-0}" = "1" ] || [ -n "$(git -C "$REPO" status --porcelain 2>/dev/null)" ]; then
        say "WARN 工作树有未提交改动（不拦起链：门跑 worktree@HEAD）"
        echo "⚠️ 工作树有未提交改动 —— 不拦起链（测试面=worktree@HEAD；tools/px 的 WIP 由 publish_scope_check 拦）" >&2
    fi
    HEAD_SHA="${HEAD_SHA:-$(git -C "$REPO" rev-parse --short=7 HEAD)}"

    # ①c 前置通行证：**可选快检**（2026-12-15 用户令撤销强制）
    #   历史：M451 曾跳过 release_preflight.sh --gates 直接起链，2h 后 shard 阶段红 5 门，
    #   而这五门**全在前置 43 门清单里**（缺陷 974），所以「先跑前置」是有效建议。
    #   但 2026-12-15 用户令：全量门是验产品的，不是自我设限 ⇒ 缺戳不再拒起链，只记一行日志。
    #   要恢复强制：SR_REQUIRE_PREFLIGHT=1（显式 opt-in）。
    local PF="${AD:-/data/autodrive}/M${MS}-PREFLIGHT-PASS"
    if grep -q "head=$HEAD_SHA" "$PF" 2>/dev/null; then
        say "preflight PASS $(head -1 "$PF" 2>/dev/null)"
    elif [ "${SR_REQUIRE_PREFLIGHT:-0}" = "1" ]; then
        echo "❌ 缺本 HEAD 的前置通行证：$PF（需含 head=$HEAD_SHA；SR_REQUIRE_PREFLIGHT=1）" >&2
        return 2
    else
        say "preflight 未跑或不是本 HEAD（可选快检，不拦起链）head=$HEAD_SHA"
    fi


    local U_MAIN="m${MS}-chain" U_RED="m${MS}-red-guard" U_PU="m${MS}-postupgrade"
    local STAMP="${AD:-/data/autodrive}/M${MS}-GATE-DONE"
    say "=== launch start ms=$MS head=$HEAD_SHA repo=$REPO dry=$DRY ==="

    if [ "$DRY" = "1" ]; then
        echo "DRY-RUN 将起三单元：$U_MAIN $U_RED $U_PU（不执行）"
        return 0
    fi

    # ★起链前先删出上轮的裁决文件（M393 重跑时实测踩到）：
    #   red-guard 一起来就看到**上一轮的** M<ms>-GATE-DONE（里面是 RED）⇒ 当场报警并退出，
    #   自检报 missing: m393-red-guard。这与 postupgrade 的「旧 STAMP 不采信」是同一族病：
    #   把上一轮的结果当成这一轮的。删掉是最干净的处置（主链也会再删一次，幂等）。
    if [ -f "$STAMP" ]; then
        say "rm stale stamp $STAMP（内容：$(head -c 120 "$STAMP" 2>/dev/null)）"
        echo "STALE-STAMP-REMOVED $(head -c 80 "$STAMP" 2>/dev/null)"
        rm -f "$STAMP"
    fi

    # ①b ★先把上一轮的判红守门请下场，再动主链（M395 缺陷 755 的止血点）：
    #   停主链要等满 TimeoutStopSec —— 分片里的 unshare/bash 不吃 SIGTERM，实测 19:14:12 停、
    #   19:15:42 才 SIGKILL，整整 90s。这 90s 里 is-active 输出 deactivating，
    #   上一轮 red-guard 的两次 60s 轮询（19:14:35 / 19:15:35）正好落在窗口里 ⇒ 假报
    #   「主链单元消失且无裁决」p1（19:15:42 链就起来了）。
    #   守门先退场，窗口里就没人看；new guard 在主链起来之后才起（③），看不到停链过程。
    PRE_STOP "$U_RED"
    say "pre-stop $U_RED（防旧守门看到停链窗口）"

    # ② 主链（前置自证 → 全量分片门 → STAMP → publish_on_green）
    SYSTEMD_RUN "$U_MAIN" "M${MS} full gate chain" \
        /bin/bash "$REPO/packaging/chain/run_release_chain.sh" --ms "$MS" --repo "$REPO" >/dev/null 2>&1
    say "start $U_MAIN rc=$?"

    # ③ 判红守门（红/链消失/超时 ⇒ p1）
    SYSTEMD_RUN "$U_RED" "M${MS} red guard" \
        /bin/bash "$REPO/packaging/chain/release_red_guard.sh" --ms "$MS" --unit "$U_MAIN" >/dev/null 2>&1
    say "start $U_RED rc=$?"

    # ④ 判绿后自动升级（等 GREEN + 镜像齐 ⇒ dnf upgrade + 自验）
    SYSTEMD_RUN "$U_PU" "M${MS} post upgrade" \
        /bin/bash "$REPO/packaging/chain/release_postupgrade.sh" --ms "$MS" >/dev/null 2>&1
    say "start $U_PU rc=$?"

    # ⑤ 起完自检（**这是本脚本存在的理由**：三条都 active 才算起成）
    sleep "$SLEEP" 2>/dev/null || true
    local miss="" n=0 u
    for u in "$U_MAIN" "$U_RED" "$U_PU"; do
        if IS_ACTIVE "$u"; then say "check $u ACTIVE"; n=$((n+1))
        else say "check $u NOT-ACTIVE"; miss="$miss $u"; fi
    done
    if [ -n "$miss" ]; then
        echo "LAUNCH-VERDICT=FAIL missing:$miss（已 p1）"
        alert "m${MS}-launch-incomplete" "M${MS} 起链缺伴生单元：$miss" \
            "只有 $n/3 起来。后果：判红没人叫 / 判绿不会自动升级（M390·M392 两次实测的同一根因）。
处置：journalctl -u <单元> 看原因，手工补起后用 systemctl is-active 复核三条。"
        return 3
    fi
    echo "LAUNCH-VERDICT=OK units=3 main=$U_MAIN red=$U_RED pu=$U_PU head=$HEAD_SHA"
    say "=== launch OK ms=$MS ==="
    return 0
}

# ── 自测：1 正控 + 3 负控 + 2 前提自证，全离线 ──────────────────────────────
if [ "$SELF" = 1 ]; then
    T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
    # 假 systemd-run：记录调用，并按 FAKE_ACTIVE 名单决定「单元是否起来」
    cat > "$T/sdrun" <<'STUB'
#!/usr/bin/env bash
if [ "${1:-}" = "--pre-stop" ]; then echo "prestop $2" >> "$STUB_CALLS"; exit 0; fi
unit="$1"; shift
echo "start $unit" >> "$STUB_CALLS"
case " $FAKE_ACTIVE " in *" $unit "*) echo "$unit" >> "$STUB_UP" ;; esac
exit 0
STUB
    cat > "$T/isactive" <<'STUB'
#!/usr/bin/env bash
case " $FAKE_ACTIVE " in *" $1 "*) exit 0 ;; *) exit 1 ;; esac
STUB
    cat > "$T/notify" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_ALERTS"
exit 0
STUB
    chmod +x "$T/sdrun" "$T/isactive" "$T/notify"
    export DY_NOTIFY_BIN="$T/notify" SR_LOG="$T/launch.log" SR_SLEEP=0
    export SR_SINGLE_MACHINE_OK=1   # 既有用例测的是「起链本身」；单机闸另有 G1/G2 专门验
    export SR_SYSTEMD_RUN="$T/sdrun" SR_IS_ACTIVE="$T/isactive" STUB_CALLS="$T/calls" STUB_UP="$T/up"
    : > "$STUB_CALLS"; : > "$T/alerts.txt"; export STUB_ALERTS="$T/alerts.txt"

    # 夹具仓库（自测只判「树净 + 有 gates.registry.sh」，不真跑门）
    mkdir -p "$T/repo/selfhost" "$T/repo/packaging/chain"
    : > "$T/repo/selfhost/gates.registry.sh"
    ( cd "$T/repo" && git init -q && git add -A 2>/dev/null \
          && git -c user.email=a@b -c user.name=t commit -qm init 2>/dev/null )

    # 前置通行证夹具（M451 · 缺陷 974）：起链要求 $AD/M<ms>-PREFLIGHT-PASS 里含本 HEAD。
    #   自测绝不能写真 /data/autodrive（会伪造生产戳）⇒ AD 指到夹具目录。
    export AD="$T/ad"; mkdir -p "$AD"
    HSHA="$(git -C "$T/repo" rev-parse --short=7 HEAD)"
    for _m in 991 992; do
        printf 'head=%s ms=%s gates=1 ver=0.2.%s ts=fixture\n' "$HSHA" "$_m" "$_m" > "$AD/M$_m-PREFLIGHT-PASS"
    done

    n=0; FAIL=0
    ok()  { n=$((n+1)); echo "  ✅ $*"; }
    bad() { n=$((n+1)); FAIL=$((FAIL+1)); echo "  ❌ $*"; }

    # P1 正控：三单元全 active ⇒ rc=0
    FAKE_ACTIVE="m991-chain m991-red-guard m991-postupgrade"
    out="$(FAKE_ACTIVE="$FAKE_ACTIVE" bash "$0" --ms 991 --repo "$T/repo" 2>&1)"; rc=$?
    [ "$rc" = 0 ] && ok "P1 正控：三单元都在 ⇒ rc=0" || bad "P1 rc=$rc（应 0）"
    grep -q 'LAUNCH-VERDICT=OK units=3' <<<"$out" && ok "P1 输出 LAUNCH-VERDICT=OK units=3" || bad "P1 汇总行不对"
    [ "$(grep -c '^start ' "$STUB_CALLS")" = 3 ] && ok "前提自证：systemd-run 真起了 3 个单元" \
                                       || bad "前提缺失：起单元调用数=$(grep -c '^start ' "$STUB_CALLS")（应 3）"
    # N5 负控：每个单元起前必须先 stop + reset-failed（否则同名单元存在 ⇒ systemd-run 静默失败）；
    #   M392 的漏（链重启但伴生单元没跟着重启）就是这条不在时发生的。
    #   M395 缺陷 755 起：red-guard 还要被**提前**停一次（在动主链之前），故总 prestop = 4。
    [ "$(grep -c '^prestop ' "$STUB_CALLS")" = 4 ] && ok "N5 每个单元起前都做了 pre-stop（4 次，含主链前提前停守门）" \
                                              || bad "N5 pre-stop 次数=$(grep -c '^prestop ' "$STUB_CALLS")（应 4）"
    # N6 负控（缺陷 755）：第一条 prestop 必须是 red-guard ⇒ 证明「先请守门下场，再动主链」
    [ "$(grep -m1 '^prestop ' "$STUB_CALLS" | awk '{print $2}')" = "m991-red-guard" ] \
        && ok "N6 顺序正确：先停 red-guard，再动主链" || bad "N6 顺序错：$(grep -m1 '^prestop ' "$STUB_CALLS")"
    # N6a 反向自证：主链的 start 必须晚于 red-guard 的 prestop
    [ "$(grep -n '^prestop m991-red-guard' "$STUB_CALLS" | head -1 | cut -d: -f1)" -lt \
      "$(grep -n '^start m991-chain' "$STUB_CALLS" | head -1 | cut -d: -f1)" ] \
        && ok "N6a 主链 start 在 red-guard prestop 之后" || bad "N6a 顺序不对"

    # N7 新口径（2026-12-15 用户令撤销前置通行证强制）：戳对不上本 HEAD 也照常起链
    #   旧规（M451 · 缺陷 974）：缺本 HEAD 的戳 ⇒ rc=2 拒起链。用户令：全量门是验产品的，
    #   不是自我设限 ⇒ 默认不拦；要强跑用 SR_REQUIRE_PREFLIGHT=1。
    : > "$STUB_CALLS"
    printf 'head=0000000 ms=993 gates=1 ver=0.2.993 ts=fixture\n' > "$AD/M993-PREFLIGHT-PASS"
    FAKE_ACTIVE="m993-chain m993-red-guard m993-postupgrade" bash "$0" --ms 993 --repo "$T/repo" >/dev/null 2>&1
    rc=$?
    [ "$rc" = 0 ] && ok "N7 新口径：戳对不上 HEAD ⇒ 不再拒起链（rc=0）" || bad "N7 rc=$rc（应 0）"
    [ "$(grep -c '^start ' "$STUB_CALLS")" = 3 ] && ok "N7 前提自证：照常起了 3 个单元" \
        || bad "N7 只起了 $(grep -c '^start ' "$STUB_CALLS") 个单元（应 3）"
    # N7b 可选强跑：SR_REQUIRE_PREFLIGHT=1 ⇒ 恢复旧闸（证明强制口还在，只是默认关闭）
    : > "$STUB_CALLS"
    out="$(SR_REQUIRE_PREFLIGHT=1 bash "$0" --ms 993 --repo "$T/repo" 2>&1)"; rc=$?
    [ "$rc" = 2 ] && ok "N7b 可选强跑：SR_REQUIRE_PREFLIGHT=1 且戳对不上 ⇒ rc=2" || bad "N7b rc=$rc（应 2）"
    [ "$(grep -c '^start ' "$STUB_CALLS")" = 0 ] && ok "N7b 前提自证：一个单元都没起" \
        || bad "N7b 仍起了 $(grep -c '^start ' "$STUB_CALLS") 个单元"
    rm -f "$AD/M993-PREFLIGHT-PASS"

    # N1 负控：postupgrade 没起来 ⇒ rc=3 + 点名 + p1（这正是 M390/M392 的事故）
    : > "$T/alerts.txt"
    out="$(FAKE_ACTIVE="m992-chain m992-red-guard" bash "$0" --ms 992 --repo "$T/repo" 2>&1)"; rc=$?
    [ "$rc" = 3 ] && ok "N1 负控：缺 postupgrade ⇒ rc=3" || bad "N1 rc=$rc（应 3）"
    grep -q 'm992-postupgrade' <<<"$out" && ok "N1 点名了缺的那个单元" || bad "N1 没点名"
    grep -q 'launch-incomplete' "$T/alerts.txt" 2>/dev/null && ok "N1 已 p1 叫醒" || bad "N1 没报警"
    [ ! -s "$STUB_UP" ] || true

    # N2 负控：主链没起来 ⇒ rc=3
    #   （N7 收尾删了 993 的戳 ⇒ 这里要补回，否则会先被通行证判据拦成 rc=2，
    #     那样这条负控测的就不是「缺主链」了 —— 前提自证：戳必须在位）
    : > "$T/alerts.txt"
    printf 'head=%s ms=993 gates=1 ver=0.2.993 ts=fixture\n' "$HSHA" > "$AD/M993-PREFLIGHT-PASS"
    FAKE_ACTIVE="m993-red-guard m993-postupgrade" bash "$0" --ms 993 --repo "$T/repo" >/dev/null 2>&1
    [ "$?" = 3 ] && ok "N2 负控：缺主链 ⇒ rc=3" || bad "N2 没判缺主链"

    # N3 新口径（2026-12-15 用户令撤销树净闸）：树脏 ⇒ 警告不拒，照常起链
    : > "$STUB_CALLS"
    FAKE_ACTIVE="m994-chain m994-red-guard m994-postupgrade" SR_DIRTY=1 \
        bash "$0" --ms 994 --repo "$T/repo" >/dev/null 2>"$T/n3.err"
    rc=$?
    [ "$rc" = 0 ] && ok "N3 新口径：树脏只警告不拒起链（rc=0）" || bad "N3 rc=$rc（应 0）"
    grep -q '不拦起链' "$T/n3.err" 2>/dev/null && ok "N3 警告文案已给出" || bad "N3 没给警告"
    [ "$(grep -c '^start ' "$STUB_CALLS")" = 3 ] && ok "N3 前提自证：照常起了 3 个单元" \
        || bad "N3 起单元数=$(grep -c '^start ' "$STUB_CALLS")（应 3）"

    # N4 负控：缺 --ms ⇒ rc=2
    bash "$0" --repo "$T/repo" >/dev/null 2>&1; [ "$?" = 2 ] && ok "N4 负控：缺 --ms ⇒ rc=2" || bad "N4 没报错"

    # G1/G2 单机链闸（2026-12-23 起）：不带放行 ⇒ 拒起（rc=2，0 单元）；带 --single-machine-ok ⇒ 照常起
    : > "$STUB_CALLS"
    out="$(SR_SINGLE_MACHINE_OK=0 FAKE_ACTIVE="m995-chain m995-red-guard m995-postupgrade" bash "$0" --ms 995 --repo "$T/repo" 2>&1)"; rc=$?
    [ "$rc" = 2 ] && ok "G1 负控：不带 --single-machine-ok ⇒ rc=2 拒起" || bad "G1 rc=$rc（应 2）"
    grep -q '五机联跑' <<<"$out" && ok "G1 拒起文案指向五机联跑入口" || bad "G1 没给五机入口指引"
    [ "$(grep -c '^start ' "$STUB_CALLS")" = 0 ] && ok "G1 前提自证：一个单元都没起" || bad "G1 仍起了 $(grep -c '^start ' "$STUB_CALLS") 个单元"
    out="$(SR_SINGLE_MACHINE_OK=0 FAKE_ACTIVE="m995-chain m995-red-guard m995-postupgrade" bash "$0" --ms 995 --repo "$T/repo" --single-machine-ok '五机不可用（自测）' 2>&1)"; rc=$?
    [ "$rc" = 0 ] && ok "G2 正控：带 --single-machine-ok ⇒ rc=0" || bad "G2 rc=$rc（应 0）"
    [ "$(grep -c '^start ' "$STUB_CALLS")" = 3 ] && ok "G2 前提自证：放行后照常起了 3 个单元" || bad "G2 起单元数=$(grep -c '^start ' "$STUB_CALLS")（应 3）"

    echo "── launch 自测：$((n-FAIL))/$n 通过 ──"
    [ "$FAIL" = 0 ] || exit 1
    exit 0
fi

launch
