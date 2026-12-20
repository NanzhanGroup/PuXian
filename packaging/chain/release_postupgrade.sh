#!/usr/bin/env bash
# ============================================================================
# release_postupgrade.sh —— 判绿后「自动把本机升到新版」伴生单元（M393）
#
# 病史（2026-11-12 实测）：M392 22:04 起链时手敲了 m392-postupgrade，
#   但 r1 判红它 SKIP-CHAIN-RED 退出；r2 23:50 重跑判绿 01:31 —— 这个单元**没有跟着重启**
#   ⇒ 自动 dnf 升级从未触发，06:27 才由人手工补。根因：伴生单元靠手敲，链重启就丢。
#   修法：由 launch_release_chain.sh 统一起，且本脚本**不因一次 NO-GO 就退出**——
#   STAMP 可能是上一轮的红（链已重跑），只在「STAMP 文件 mtime 晚于本单元启动」时才采信。
#
# 判据链（全部满足才升级）：
#   ① STAMP 含 CHAIN-VERDICT=GREEN 且 mtime ≥ 本进程启动时间
#   ② 镜像 version.json 的 version == v0.2.<ms>（两站都 200）
#   ③ 当前 rpm 版本 != 目标 ⇒ 才 dnf upgrade（幂等）
#   ④ 升级后自验 rpm -q 与 px --version 都等于目标
#
# 用法：release_postupgrade.sh --ms 393 [--mirror URL] [--interval 120]
#                              [--max-hours 6] [--dry-run] [--self-test]
# 退出码：0 已升级或本就最新 / 1 失败已 p1 / 2 参数错 / 3 超时
# ============================================================================
set -uo pipefail

MS=""; MIRROR="${PU_MIRROR:-https://soft.xiusoft.cn/puxian}"; INTERVAL="${PU_INTERVAL:-120}"
MAXH=6; DRY=0; SELF=0; STAMP=""
NOTIFY_SH="${DY_NOTIFY_BIN:-/usr/local/sbin/dy-notify.sh}"
LOG="${PU_LOG:-/data/autodrive/postupgrade-$(date +%Y%m%d).log}"

while [ $# -gt 0 ]; do
    case "$1" in
        --ms)        MS="${2:-}"; shift 2 ;;
        --stamp)     STAMP="${2:-}"; shift 2 ;;
        --mirror)    MIRROR="${2:-}"; shift 2 ;;
        --interval)  INTERVAL="${2:-120}"; shift 2 ;;
        --max-hours) MAXH="${2:-6}"; shift 2 ;;
        --dry-run)   DRY=1; shift ;;
        --self-test) SELF=1; shift ;;
        -h|--help)   sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

say() { printf '[%s] %s\n' "$(date +%F' '%T)" "$*" >> "$LOG" 2>/dev/null || true; }
alert() { say "ALERT $1 $2"; [ -x "$NOTIFY_SH" ] && DY_NOTIFY_MUTATE=publish "$NOTIFY_SH" p1 "$1" "$2" "$3" >/dev/null 2>&1 || true; }

mirror_ver() {  # 取镜像 version.json 的 version 字段；取不到回空
    # 自测缝：PU_MIRROR_CMD 是**一段命令**（如 printf '{"version":"0.2.999"}'），
    #   必须经 bash -c 执行；直接 "$PU_MIRROR_CMD" 会把它当成单个文件名 ⇒ 取不到版本 ⇒ 空等超时
    #   （首跑 124s 超时就是这么来的：判据没取到值，却被当成"镜像没齐"）。
    if [ -n "${PU_MIRROR_CMD:-}" ]; then bash -c "$PU_MIRROR_CMD"; return $?; fi
    timeout 20 curl -fsS "$MIRROR/version.json" 2>/dev/null \
        | tr -d ' \n' | grep -oE '"version":"[^"]+"' | head -1 | cut -d'"' -f4
}

# HTTP/1.1 兜底（2026-12-20 M527 实测）：镜像 soft.xiusoft.cn 的 HTTP/2 在 ~16MiB
# 处断流（curl: (92) HTTP/2 stream 0 was not closed cleanly: PROTOCOL_ERROR），68MB 的 rpm
# 经 dnf（走 h2）永远下不下来，dnf 重试 2 次全败 ⇒ postupgrade-mismatch；
# 同 URL 用 curl --http1.1 一次成功（59.6s，sha 与 rpm -K 验签通过）。
# 兜底：dnf 两次未达目标 ⇒ repoquery 取 NEVRA → curl --http1.1 下载 → rpm -K → dnf 本地装。
dl_h1_upgrade() {
    local nevra url tmpd rc_d arch
    arch="$(uname -m)"
    nevra="$(dnf -q repoquery --available --latest-limit 1 \
        --qf '%{name}-%{version}-%{release}.%{arch}' puxian 2>/dev/null | tail -1)"
    [ -n "$nevra" ] || { say "③b repoquery 取不到 NEVRA"; return 1; }
    url="$MIRROR/rpm/9/$arch/${nevra}.rpm"
    tmpd="$(mktemp -d /var/tmp/pu-h1.XXXXXX)" || return 1
    say "③b HTTP/1.1 兜底：curl --http1.1 $url"
    if ! curl -fsS --http1.1 --max-time 900 -o "$tmpd/${nevra}.rpm" "$url" >> "$LOG" 2>&1; then
        say "③b curl --http1.1 下载失败"; rm -rf "$tmpd"; return 1
    fi
    if ! rpm -K "$tmpd/${nevra}.rpm" >> "$LOG" 2>&1; then
        say "③b rpm -K 验签失败"; rm -rf "$tmpd"; return 1
    fi
    dnf -y upgrade "$tmpd/${nevra}.rpm" >> "$LOG" 2>&1; rc_d=$?
    rm -rf "$tmpd"
    say "③b dnf upgrade(本地 rpm) rc=$rc_d"
    return "$rc_d"
}

run_pu() {
    [ -n "$MS" ] || { echo "--ms 必填" >&2; return 2; }
    local TARGET="0.2.$MS" TAG="v0.2.$MS"
    STAMP="${STAMP:-/data/autodrive/M${MS}-GATE-DONE}"
    local start; start=$(date +%s)
    local deadline=$(( start + MAXH * 3600 ))
    say "=== postupgrade start ms=$MS target=$TARGET mirror=$MIRROR dry=$DRY pid=$$ ==="

    # ① 等本轮的 GREEN —— 判据来源**两选一**（2026-12-04 M460 升级超时收口）
    #   病史：M460 的发布走的是 postgate 直调 make_tag（不经 run_release_chain.sh），
    #     而 M<MS>-GATE-DONE 只有链会写 ⇒ 本单元空等 6h 后 rc=3，本机连着 459/460 两版没升。
    #     判据绑死在某一条链路的产物上 = 换条发布路径就必然超时。
    #   E1 链 STAMP：含 CHAIN-VERDICT=GREEN 且 mtime 在本轮容差内（原口径，容差理由见下）
    #     不能用「mtime ≥ 本进程启动」严格比：两者都是秒级精度，同一秒起单元/写 STAMP 会判成「旧」，
    #     结果是等满 6h 都不升级（自测首跑就是这样卡死 124s 超时的）。给 300s 容差：
    #     容差内 ⇒ 认作本轮；早于容差 ⇒ 一定是上一轮遗留（不采信，这就是 M392 的漏）。
    #   E2 全量门标记 M<MS>-PIPELINE-EXIT=OK（M461 起 local_full_gate.sh 是唯一机械入口，缺陷 1038）：
    #     新鲜度用**内容**判而不是 mtime —— 标记每轮覆盖写，里面的 head=<sha> 指向本轮被测 commit，
    #     与当前 HEAD 不一致就说明「门测的不是这棵树」，比时间窗更硬。
    #     没有 head 字段（或不在 git 仓里）⇒ 退回 mtime 容差口径。
    #   ⚠️ 两者都不成立 ⇒ 照旧等满超时；**绝不把「tag 已经推出去了」当成绿**。
    local GRACE=${PU_STAMP_GRACE:-300}
    local OPS="${DY_OPS_DIR:-/data/autodrive}"
    local EXITMARK="$OPS/M${MS}-PIPELINE-EXIT"
    local repo_root head_short
    repo_root="${PU_REPO:-$(cd "$(dirname "$0")/../.." 2>/dev/null && pwd)}"
    head_short="$(cd "$repo_root" 2>/dev/null && git rev-parse --short HEAD 2>/dev/null || true)"
    local src mtime_ok eh e2_rej=0 e2_n=${PU_E2_ALERT_N:-3}
    while :; do
        src=""; mtime_ok=0
        [ -f "$STAMP" ] && [ "$(stat -c %Y "$STAMP" 2>/dev/null || echo 0)" -ge $((start - GRACE)) ] && mtime_ok=1
        if [ "$mtime_ok" = 1 ] && grep -q 'CHAIN-VERDICT=GREEN' "$STAMP" 2>/dev/null; then
            src="stamp($STAMP)"
        elif [ -f "$EXITMARK" ] && grep -qE "^M${MS}-PIPELINE-EXIT=OK( |\$)" "$EXITMARK" 2>/dev/null; then
            eh="$(grep -oE 'head=[0-9a-f]+' "$EXITMARK" 2>/dev/null | head -1 | cut -d= -f2)"
            if [ -n "$head_short" ] && [ -n "$eh" ]; then
                if [ "$eh" = "$head_short" ]; then
                    src="pipeline-exit(head=$eh)"
                else
                    # M466（缺陷 1064）：postgate 判绿后先做基线回灌（chore 提交）再打 tag ⇒ HEAD 前移，
                    #   标记里的 head 永远 ≠ HEAD，本单元空等满 6h（M466 12:41 实测：marker head=6d5551c5
                    #   vs HEAD=d2195d2e，diff 只有 selfhost/gate_time_baseline.tsv）。
                    #   放宽（不是取消）：标记 head 必须是 HEAD 的**祖先**，且之间只动了基线数据文件；
                    #   碰过任何代码 ⇒ 仍不认（负控 N6）。
                    local gr="${PU_REPO:-$repo_root}" anames="" badname="" anc=0
                    if [ -n "$gr" ] && git -C "$gr" merge-base --is-ancestor "$eh" HEAD 2>/dev/null; then
                        anc=1
                        anames="$(git -C "$gr" diff --name-only "$eh"..HEAD 2>/dev/null | tr '\n' ' ')"
                        for badname in $anames; do
                            case "$badname" in
                                selfhost/gate_time_baseline.tsv) ;;
                                *) anc=0; break ;;
                            esac
                        done
                        [ "$anc" = 1 ] && src="pipeline-exit(ancestor head=$eh diff=${anames:-无})"
                    fi
                    if [ -z "$src" ]; then
                        say "① E2 不采信：head=$eh ≠ HEAD=$head_short（祖先=$anc · diff=${anames:-?}）"
                        # M524 · 缺陷 1101：E2 拒绝连续 N 次（默认 3）即 p1 —— 老行为是每 2 分钟
                        #   静默打一行、只等 6h 超时才出声（v0.2.469 就是这样静默了 6h）。
                        e2_rej=$((e2_rej+1))
                        if [ "$e2_rej" -eq "$e2_n" ]; then
                            alert "m${MS}-postupgrade-e2-reject" \
                                "M${MS} postupgrade 连续 ${e2_rej} 次不采信 E2 标记（head=$eh ≠ HEAD=$head_short）" \
                                "祖先=$anc diff=${anames:-?} —— 判绿之后很可能有未过门的提交（缺陷 1101）；本机未升级"
                        fi
                    fi
                fi
            elif [ "$mtime_ok" = 1 ]; then
                src="pipeline-exit(mtime)"
            fi
        fi
        if [ -n "$src" ]; then say "① GREEN（来源=$src）"; break; fi
        # 本轮判红 ⇒ 等用户/东月修完重跑，本单元不退出（这正是 M392 的漏）
        [ "$(date +%s)" -ge "$deadline" ] && {   # -ge：--max-hours 0 首轮即到点（N1 钉这条；-gt 会死循环）
            alert "m${MS}-postupgrade-timeout" "M${MS} 升级等待超时（${MAXH}h）" \
                "绿判据两条都不成立：STAMP=$STAMP（本轮 ${GRACE}s 内无 CHAIN-VERDICT=GREEN）· EXIT=$EXITMARK（无 M${MS}-PIPELINE-EXIT=OK，或 head≠${head_short:-?}）；本机未升级。"
            return 3
        }
        sleep "$INTERVAL"
    done

    # ①' M400（缺陷 763）：判绿后把这一轮的实测耗时**回灌**进基线。
    #   为什么挂在这里而不是 publish 里：publish 要求树净，回灌会产生一个 chore 提交；
    #   而这一步本来就在「发布已完成」之后，多一个提交不影响 tag（tag 打的是发布提交）。
    #   失败**不挡升级**（升级是本单元的主职）：告警 + 让下一轮 gate_timeouts 的 P7 出面。
    baseline_refresh() {
        # 路径按**脚本位置**推导，不写死开发机绝对路径（缺陷 300 / check_gate_paths 门；
        #   M400 首跑就因这一行判红）。PU_REPO 仍可显式覆盖（分片 worktree / 异地部署）。
        local here root
        here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
        root=$(cd "$here/../.." && pwd)
        local repo="${PU_REPO:-$root}"
        local rf="$repo/selfhost/refresh_gate_baseline.sh"
        if [ ! -x "$rf" ]; then say "①' 跳过基线回灌（$rf 不存在或不可执行）"; return 0; fi
        if [ "$DRY" = "1" ]; then
            say "①' DRY-RUN 基线回灌（只报不动）"
            "$rf" --repo "$repo" --dry-run >> "$LOG" 2>&1 || say "①' DRY-RUN 回灌报错（不影响）"
            return 0
        fi
        if "$rf" --repo "$repo" --commit --push >> "$LOG" 2>&1; then
            say "①' 基线回灌 OK"
        else
            # M417（缺陷 836）：失败原因必须透传。旧文案只写「基线回灌失败」，
            #   而 M416 那轮的真实原因只是 push 超时（commit 已成功、本地领先 origin）——
            #   台账把它写成「失败」，人就分不清是「数据不全」还是「网络抖一下」。
            local rline
            rline="$(grep -E 'REFRESH-(PUSH|COMMIT|COVERAGE)=' "$LOG" 2>/dev/null | tail -3 | tr '\n' ' ' | cut -c1-300)"
            say "①' 基线回灌 FAIL ⇒ ${rline:-（日志里没留下 REFRESH-* 结论行）}"
            alert "m${MS}-baseline-refresh" "M${MS} 基线回灌失败" \
                "原因：${rline:-无结论行}；手工：$rf --commit --push（幂等：已提交则只续推）；日志 $LOG"
        fi
        return 0
    }

    baseline_refresh     # ①' 判绿后立刻回灌（在等镜像之前做：不依赖镜像，早做早收口）

    # ② 等镜像齐
    while :; do
        local mv; mv="$(mirror_ver)"
        if [ "$mv" = "$TARGET" ] || [ "$mv" = "$TAG" ]; then say "② 镜像=$mv 已齐"; break; fi
        if [ "$(date +%s)" -ge "$deadline" ]; then
            alert "m${MS}-mirror-stale" "M${MS} 已发布但镜像仍为 ${mv:-取不到}" \
                "目标 $TARGET；本机未升级（等镜像）。mirror=$MIRROR"
            return 3
        fi
        say "② 等待镜像（现=${mv:-取不到} want=$TARGET）"
        sleep "$INTERVAL"
    done

    # ③ 幂等：已经是最新就不动
    local cur; cur="$(rpm -q --qf '%{VERSION}\n' puxian 2>/dev/null | head -1)"
    if [ "$cur" = "$TARGET" ]; then say "③ 已是 $TARGET，无需升级"; return 0; fi
    if [ "$DRY" = "1" ]; then say "③ DRY-RUN 只报不动：cur=${cur:-none} want=$TARGET"; return 0; fi

    # ③ dnf 升级 —— 两步都不能省（M393 首跑实测踩到的两个真 bug）
    #   bug-a：镜像已到 v0.2.393（synced_at 10:40:22），但本机 dnf metadata 缓存是 09:45 的
    #          ⇒ `dnf -y upgrade puxian` 输出 "Nothing to do!" ⇒ 升了个寂寞。
    #          修：升级前 dnf -q makecache --refresh。
    #   bug-b：只做一次升级、不核对结果就报成功/失败 ⇒ 缓存半新半旧时一次失败就 p1。
    #          修：升级后自验 rpm 版本，不符则刷新缓存重试（最多 2 次），仍不符才 p1。
    say "③ dnf makecache --refresh"
    dnf -q makecache --refresh >> "$LOG" 2>&1 || say "③ makecache 返回非 0（继续，下面会自验结果）"
    local try=1 nowv
    while [ "$try" -le 2 ]; do
        say "③ dnf -y upgrade puxian（第 $try 次，cur=${cur:-none} → $TARGET）"
        dnf -y upgrade puxian >> "$LOG" 2>&1
        rc_up=$?
        nowv="$(rpm -q --qf '%{VERSION}\n' puxian 2>/dev/null | head -1)"
        say "③ 第 $try 次 rc=$rc_up ⇒ rpm=${nowv:-none}"
        [ "${nowv:-}" = "$TARGET" ] && break
        [ "$try" -ge 2 ] && break
        say "③ 未达目标 ⇒ 再刷一次 metadata 重试"
        dnf -q makecache --refresh >> "$LOG" 2>&1 || true
        try=$((try+1))
    done
    # ③b dnf 没升上去 ⇒ HTTP/1.1 兜底（见 dl_h1_upgrade 注释）；PU_SKIP_H1_FALLBACK=1 可关
    if [ "${nowv:-}" != "$TARGET" ] && [ "${PU_SKIP_H1_FALLBACK:-0}" != 1 ]; then
        say "③ dnf 两次未达目标 ⇒ 走 HTTP/1.1 兜底"
        dl_h1_upgrade || true
        nowv="$(rpm -q --qf '%{VERSION}\n' puxian 2>/dev/null | head -1)"
        say "③b 兜底后 rpm=${nowv:-none}"
    fi

    # ④ 自验（不是"dnf 说成功就算成功"）—— nowv 已在 ③ 的循环里 refresh 过
    local binv
    nowv="$(rpm -q --qf '%{VERSION}\n' puxian 2>/dev/null | head -1)"
    binv="$(px --version 2>/dev/null | grep -oE '[0-9]+\.[0-9]+\.[0-9]+' | head -1)"
    say "④ rpm=$nowv px=$binv want=$TARGET"
    if [ "$nowv" != "$TARGET" ] || [ "$binv" != "$TARGET" ]; then
        alert "m${MS}-postupgrade-mismatch" "M${MS} 升级后版本不符" \
            "rpm=${nowv:-无} px=${binv:-无} want=$TARGET（dnf 说成功不等于升上了）"
        return 1
    fi
    # ⑤ M412 · 缺陷 821：链尾接力状态必须打出来。
    #   病史：M411 08:11 发布完成 / 08:32 本机升级完毕，之后 5h19m 无人立项，
    #   而当时所有既有判据（idle-unpushed 等）都判绿 —— 「干完了没人接棒」是盲区。
    #   判据唯一实现 = packaging/chain/chain_tail.sh（门 m412_chain_tail 守它）。
    #   ⚠️ 这里**注入 busy=0**：本进程自己正在跑，若让它去扫 systemctl 会把「自己还在跑」
    #      当成接力载体 ⇒ 永远绿。要判的是「除我之外还有没有人在干活」。
    local ct_repo ct_out ct_rc
    ct_repo="$(cd "$(dirname "$0")/../.." 2>/dev/null && pwd)/packaging/chain/chain_tail.sh"
    if [ -f "$ct_repo" ]; then
        ct_out="$(bash "$ct_repo" --busy 0 2>&1)"; ct_rc=$?
        say "⑤ 链尾接力：$(grep 'CHAIN-TAIL=' <<<"$ct_out" | tail -1)"
        if [ "$ct_rc" != 0 ]; then
            alert "m${MS}-chain-tail" "M${MS} 发布完成但没有接力载体" "$ct_out"
        fi
    else
        say "⑤ 链尾接力：判据实现缺失（$ct_repo）—— 响亮跳过，绝不静默当绿"
    fi
    say "===DONE 本机已升到 $TARGET==="
    return 0
}

if [ "$SELF" = 1 ]; then
    T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
    cat > "$T/notify" <<'STUB'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$STUB_ALERTS"
exit 0
STUB
    chmod +x "$T/notify"
    export STUB_ALERTS="$T/alerts.txt"; : > "$STUB_ALERTS"
    export DY_NOTIFY_BIN="$T/notify" PU_LOG="$T/pu.log" PU_INTERVAL=0
    # 自测不许碰真仓库：PU_REPO 指向不存在的目录 ⇒ ①' 走「跳过回灌」分支
    #   （既隔离，又顺带证明「缺件不挡升级」）
    export PU_REPO="$T/norepo"
    # E2 判据隔离：PIPELINE-EXIT 一律读夹具目录，绝不读真 /data/autodrive
    export DY_OPS_DIR="$T/ops"; mkdir -p "$DY_OPS_DIR"
    n=0; FAIL=0
    ok()  { n=$((n+1)); echo "  ✅ $*"; }
    bad() { n=$((n+1)); FAIL=$((FAIL+1)); echo "  ❌ $*"; }

    # P1 正控：本轮 GREEN + 镜像齐 + 已是目标版 ⇒ rc=0 且不叫人不升级
    printf 'CHAIN-VERDICT=GREEN\n' > "$T/stamp"
    PU_MIRROR_CMD="echo 0.2.999" MS=999 STAMP="$T/stamp" PU_RPM_VER=0.2.999 \
        bash "$0" --ms 999 --stamp "$T/stamp" --dry-run >/dev/null 2>&1
    rc=$?; [ "$rc" = 0 ] && ok "P1 正控：GREEN+镜像齐+dry ⇒ rc=0" || bad "P1 rc=$rc"

    # N1 负控：STAMP 是**上一轮**遗留（mtime 早于启动）⇒ 不许采信 ⇒ 超时 rc=3 并叫人
    printf 'CHAIN-VERDICT=GREEN\n' > "$T/old"
    touch -d '2020-01-01' "$T/old"
    : > "$STUB_ALERTS"
    MS=996 STAMP="$T/old" PU_MIRROR_CMD="echo 0.2.996" \
        bash "$0" --ms 996 --stamp "$T/old" --max-hours 0 >/dev/null 2>&1
    rc=$?; [ "$rc" = 3 ] && ok "N1 负控：旧 STAMP 不采信 ⇒ 超时 rc=3" || bad "N1 rc=$rc（应 3）"
    grep -q 'postupgrade-timeout' "$STUB_ALERTS" 2>/dev/null && ok "N1 报出 postupgrade-timeout" || bad "N1 没报警"

    # N2 负控：GREEN 本轮但镜像没齐 ⇒ 超时 rc=3，键 mirror-stale
    printf 'CHAIN-VERDICT=GREEN\n' > "$T/stamp2"
    : > "$STUB_ALERTS"
    MS=995 STAMP="$T/stamp2" PU_MIRROR_CMD="echo 0.2.900" \
        bash "$0" --ms 995 --stamp "$T/stamp2" --max-hours 0 >/dev/null 2>&1
    rc=$?; [ "$rc" = 3 ] && ok "N2 负控：镜像滞后 ⇒ rc=3" || bad "N2 rc=$rc（应 3）"
    grep -q 'mirror-stale' "$STUB_ALERTS" 2>/dev/null && ok "N2 报出 mirror-stale" || bad "N2 键不对"

    # ── E2（M<MS>-PIPELINE-EXIT=OK）判据的四例：正控 / FAIL / head 不一致 / 前提自证 ──
    # 夹具仓：只为造 head=<sha> 与当前 HEAD 的一致性/不一致性，不碰真仓库
    git init -q "$T/repo" 2>/dev/null || true
    ( cd "$T/repo" && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m x ) >/dev/null 2>&1 || true
    FH="$( cd "$T/repo" && git rev-parse --short HEAD 2>/dev/null || echo nosha )"
    PU_REPO_FIX="$T/repo"

    # P2 正控：OK + head 与夹具 HEAD 一致 ⇒ 认绿（STAMP 根本不存在，只能来自 E2）
    printf 'M993-PIPELINE-EXIT=OK ts=x green=341 head=%s log=/dev/null\n' "$FH" > "$DY_OPS_DIR/M993-PIPELINE-EXIT"
    : > "$PU_LOG"
    PU_REPO="$PU_REPO_FIX" STAMP="$T/nostamp993" PU_MIRROR_CMD="echo 0.2.993" \
        bash "$0" --ms 993 --stamp "$T/nostamp993" --dry-run >/dev/null 2>&1
    rc=$?; [ "$rc" = 0 ] && ok "P2 正控：EXIT=OK 且 head 一致 ⇒ rc=0" || bad "P2 rc=$rc（应 0）"
    grep -q '来源=pipeline-exit(head=' "$PU_LOG" 2>/dev/null && ok "P2 日志写明绿判据来源（可审计）" || bad "P2 没写来源"

    # N4 负控：EXIT=fullgate-FAIL ⇒ 不许认绿 ⇒ 超时 rc=3
    printf 'M992-PIPELINE-EXIT=fullgate-FAIL rc=1 red=x ts=x log=/dev/null\n' > "$DY_OPS_DIR/M992-PIPELINE-EXIT"
    : > "$STUB_ALERTS"
    PU_REPO="$PU_REPO_FIX" STAMP="$T/nostamp992" PU_MIRROR_CMD="echo 0.2.992" \
        bash "$0" --ms 992 --stamp "$T/nostamp992" --max-hours 0 >/dev/null 2>&1
    rc=$?; [ "$rc" = 3 ] && ok "N4 负控：EXIT=FAIL 不认绿 ⇒ rc=3" || bad "N4 rc=$rc（应 3）"
    grep -q 'postupgrade-timeout' "$STUB_ALERTS" 2>/dev/null && ok "N4 报出 postupgrade-timeout" || bad "N4 没报警"

    # N5 负控：EXIT=OK 但 head 不是当前 HEAD（门测的是别的树）⇒ 不许认绿 ⇒ rc=3
    printf 'M991-PIPELINE-EXIT=OK ts=x green=341 head=deadbeef log=/dev/null\n' > "$DY_OPS_DIR/M991-PIPELINE-EXIT"
    : > "$STUB_ALERTS"
    PU_REPO="$PU_REPO_FIX" STAMP="$T/nostamp991" PU_MIRROR_CMD="echo 0.2.991" \
        bash "$0" --ms 991 --stamp "$T/nostamp991" --max-hours 0 >/dev/null 2>&1
    rc=$?; [ "$rc" = 3 ] && ok "N5 负控：head 不一致（门测的不是这棵树）⇒ rc=3" || bad "N5 rc=$rc（应 3）"
    # 前提自证：夹具 HEAD 确实不是 deadbeef（否则 N5 的「不认」不成立）
    [ -n "$FH" ] && [ "$FH" != "deadbeef" ] && ok "N5 前提自证：夹具 HEAD=$FH ≠ deadbeef" || bad "N5 前提缺失：夹具 HEAD 取不到或恰为 deadbeef"

    # N3 负控：缺 --ms ⇒ rc=2
    bash "$0" >/dev/null 2>&1; [ "$?" = 2 ] && ok "N3 负控：缺 --ms ⇒ rc=2" || bad "N3 没报错"

    # ── M466（缺陷 1064）：postgate 基线回灌后 HEAD 前移 ⇒ 祖先口径的正/负控 ──
    # P3 正控：标记 head=父提交，本提交只改基线数据文件 ⇒ 认绿（rc=0）
    git init -q "$T/repo2" 2>/dev/null || true
    ( cd "$T/repo2" && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m base ) >/dev/null 2>&1 || true
    FH2="$( cd "$T/repo2" && git rev-parse --short HEAD 2>/dev/null || echo nosha )"
    ( cd "$T/repo2" && mkdir -p selfhost && printf '# base\n' > selfhost/gate_time_baseline.tsv \
      && git add -A && git -c user.email=t@t -c user.name=t commit -q -m 'chore(基线)' ) >/dev/null 2>&1 || true
    printf 'M990-PIPELINE-EXIT=OK ts=x green=355 head=%s log=/dev/null\n' "$FH2" > "$DY_OPS_DIR/M990-PIPELINE-EXIT"
    : > "$PU_LOG"
    PU_REPO="$T/repo2" STAMP="$T/nostamp990" PU_MIRROR_CMD="echo 0.2.990" \
        bash "$0" --ms 990 --stamp "$T/nostamp990" --dry-run >/dev/null 2>&1
    rc=$?; [ "$rc" = 0 ] && ok "P3 正控：祖先 head + 仅基线数据 diff ⇒ rc=0" || bad "P3 rc=$rc（应 0）"
    grep -q '来源=pipeline-exit(ancestor head=' "$PU_LOG" 2>/dev/null && ok "P3 日志写明祖先口径来源（可审计）" || bad "P3 没写来源"
    # N6 负控：同样的祖先关系，但中间提交改了代码 ⇒ 仍不认绿 ⇒ 超时 rc=3
    git init -q "$T/repo3" 2>/dev/null || true
    ( cd "$T/repo3" && git -c user.email=t@t -c user.name=t commit -q --allow-empty -m base ) >/dev/null 2>&1 || true
    FH3="$( cd "$T/repo3" && git rev-parse --short HEAD 2>/dev/null || echo nosha )"
    ( cd "$T/repo3" && mkdir -p runtime && printf 'int x;\n' > runtime/x.c \
      && git add -A && git -c user.email=t@t -c user.name=t commit -q -m 'fix(runtime)' ) >/dev/null 2>&1 || true
    printf 'M989-PIPELINE-EXIT=OK ts=x green=355 head=%s log=/dev/null\n' "$FH3" > "$DY_OPS_DIR/M989-PIPELINE-EXIT"
    : > "$STUB_ALERTS"
    PU_REPO="$T/repo3" STAMP="$T/nostamp989" PU_MIRROR_CMD="echo 0.2.989" \
        bash "$0" --ms 989 --stamp "$T/nostamp989" --max-hours 0 >/dev/null 2>&1
    rc=$?; [ "$rc" = 3 ] && ok "N6 负控：祖先 head 但中间改了代码 ⇒ rc=3" || bad "N6 rc=$rc（应 3）"
    grep -q 'postupgrade-timeout' "$STUB_ALERTS" 2>/dev/null && ok "N6 报出 postupgrade-timeout" || bad "N6 没报警"

    # ── M524 · 缺陷 1101：E2 拒绝连续 N 次即 p1（不等 6h 超时）──
    # N7 正控：PU_E2_ALERT_N=1 ⇒ 第 1 次不采信就报 e2-reject（与 timeout 并报）
    : > "$STUB_ALERTS"
    PU_REPO="$T/repo3" PU_E2_ALERT_N=1 STAMP="$T/nostamp989" PU_MIRROR_CMD="echo 0.2.989" \
        bash "$0" --ms 989 --stamp "$T/nostamp989" --max-hours 0 >/dev/null 2>&1
    grep -q 'postupgrade-e2-reject' "$STUB_ALERTS" 2>/dev/null && ok "N7 正控：E2 拒绝达 N 次 ⇒ p1（postupgrade-e2-reject）" || bad "N7 没报 e2-reject"
    # N7b 负控：N 未到（默认 3 · 本轮只 1 次不采信）⇒ 不许误报 e2-reject
    : > "$STUB_ALERTS"
    PU_REPO="$T/repo3" STAMP="$T/nostamp989" PU_MIRROR_CMD="echo 0.2.989" \
        bash "$0" --ms 989 --stamp "$T/nostamp989" --max-hours 0 >/dev/null 2>&1
    grep -q 'postupgrade-e2-reject' "$STUB_ALERTS" 2>/dev/null && bad "N7b 误报：仅 1 次不采信就报了 e2-reject（默认 N=3 应等到第 3 次）" || ok "N7b 负控：不采信次数 <N ⇒ 不报 e2-reject（不误报）"

    # 前提自证：假 notify 真被调用
    [ -s "$STUB_ALERTS" ] && ok "前提自证：notify 真被调用（$(( $(wc -l < "$STUB_ALERTS") )) 次）" \
                         || bad "前提缺失：notify 从未被调用"

    echo "── postupgrade 自测：$((n-FAIL))/$n 通过 ──"
    [ "$FAIL" = 0 ] || exit 1
    exit 0
fi

run_pu
