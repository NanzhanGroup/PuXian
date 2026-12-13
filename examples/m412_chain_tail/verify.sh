#!/usr/bin/env bash
# ============================================================
# M412 门 · **链尾接力**（缺陷 821：发布完成后无人立项 ⇒ 全系统判绿空转）
# ------------------------------------------------------------
# 病史（2026-11-17，真事）：M411 08:11 发布完成、08:32 本机升级完毕，
#   之后 5h19m 没有任何立项/交接/唤醒。既有监控 idle-unpushed 的判据是
#   「HEAD 领先 origin/main」+「NEXT-QUEUE 有未开工项」，两者都 0 ⇒ 打印
#   「OK 没活可接」——**「干完了没人接棒」在所有旧判据里是正常态**。
#
# 本门守三件（前两条是判据本身，第三条防「机制只存在于门里」）：
#   P1 装置有牙：packaging/chain/chain_tail.sh --selftest 式对照（本脚本内 S1~S10），
#      必须含 ≥3 条负控，且**正控必须红**（done>max-age 且无载体 ⇒ rc=1）。
#      —— 一个永远绿的链尾判据，等于没有判据。
#   P2 真判据在宿主上跑一次：STALE ⇒ 本门红（照实报，不因「是本机噪音」放过）。
#   P3 接线：release_postupgrade.sh 判绿收尾处必须调用 chain_tail.sh，
#      否则「有人记得手工查」会变成唯一保障 —— 那就是没有保障。
#
# 扫描面（显式打印；**扫描面为 0 ⇒ 本门自己判红**，M410 R1/R2 口径）
#
# 用法：verify.sh [--selftest] [--root <仓库根>]
# ============================================================
set -uo pipefail
. "$(dirname "$0")/../../selfhost/gate_lock.sh" 2>/dev/null || { echo "❌ [M276] 门级互斥锁 source 失败" >&2; exit 2; }
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SELF_DIR/../.." && pwd)
SELFTEST=0
while [ $# -gt 0 ]; do
    case "$1" in
        --selftest) SELFTEST=1 ;;
        --root) shift; ROOT="${1:-$ROOT}" ;;
        *) echo "未知参数：$1" >&2; exit 2 ;;
    esac
    shift
done

CT="$ROOT/packaging/chain/chain_tail.sh"
[ -f "$CT" ] || { echo "❌ 缺判据实现：$CT" >&2; exit 2; }
# 缺陷 1020：park 载体量具由宿主注入；门内必须清空，否则本机把宿主载体带进用例 ⇒ 假绿
export DYOPS_PARK_TOOL= DYOPS_PARK_FILE= DYOPS_PARK_AUDIT=

n=0; FAIL=0; nscan=0
ok()  { n=$((n+1)); echo "  ✅ $*"; }
bad() { n=$((n+1)); FAIL=$((FAIL+1)); echo "  ❌ $*"; }

# ── 自测（离线 fixture，不碰宿主真档）──────────────────────────
selftest() {
    local T; T="$(mktemp -d)"
    trap 'rm -rf "$T"' RETURN
    local ad="$T/ad" pen="$T/pending"
    mkdir -p "$ad" "$pen" || { echo "❌ fixture 建不出来" >&2; return 2; }
    nscan=$((nscan + 2)); ECHO_NOW=1800000000
    # M417：接棒判据要看 git。selftest 必须显式给它一个**不存在的仓库**，
    #   否则会去读宿主真仓库（那上面永远有 M41x 的提交）⇒ 所有用例假绿。
    #   这是「测试没隔离」的同族病（M413 selftest 踩过一次），故在源头钉死。
    local NGR="$T/nogit"

    # S1 没有任何 RELEASE.done ⇒ N-A（前提自证：目录里确实没有）
    ls "$ad"/M*-RELEASE.done >/dev/null 2>&1 && bad "S1 前提：空目录里居然有 done 文件" || ok "S1 前提自证：fixture 里确实没有 M*-RELEASE.done"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 0 ] && grep -q 'CHAIN-TAIL=N-A' <<<"$out" && ok "S1 无发布记录 ⇒ N-A（不是 STALE）" || bad "S1 rc=$rc out=$out"

    # S2 30min 前发布 + 无载体 ⇒ YOUNG（还没到点）
    touch -d "@$((ECHO_NOW-1800))" "$ad/M900-RELEASE.done"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 0 ] && grep -q 'CHAIN-TAIL=YOUNG' <<<"$out" && ok "S2 发布 30min ⇒ YOUNG" || bad "S2 rc=$rc out=$out"

    # S3 正控：5h 前发布 + 没有任何载体 ⇒ STALE（必须是红）
    touch -d "@$((ECHO_NOW-18000))" "$ad/M900-RELEASE.done"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'CHAIN-TAIL=STALE '<<<"$out" && ok "S3 正控：5h 无接力 ⇒ STALE rc=1" || bad "S3 rc=$rc（应 1）out=$out"
    # S3b 前提自证：fixture 的 done 时间真的被改成 5h 前（不是脚本自说自话）
    d=$(( ECHO_NOW - $(stat -c %Y "$ad/M900-RELEASE.done") ))
    nscan=$((nscan + 1))
    [ "$d" -ge 17990 ] && [ "$d" -le 18010 ] && ok "S3b 前提自证：done 时间戳确实是 5h 前（差 ${d}s）" || bad "S3b 时间戳差 ${d}s（应 ≈18000）"

    # S4（M417 变严 · 缺陷 836）：只有 `- [ ]` 未开工项、无人接 ⇒ STALE-OPEN
    #   旧版这里判 OK —— 那正是 M415 之后 2h46m 空转的判据口径。
    printf '# 队列\n## 当前待办（机器读）\n\n- [ ] M413 候选\n' > "$ad/NEXT-QUEUE.md"
    touch -d "@$((ECHO_NOW-18000))" "$ad/NEXT-QUEUE.md"   # 未在宽限期内动过
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'CHAIN-TAIL=STALE-OPEN ' <<<"$out" && grep -q 'open=1 open_do=0' <<<"$out" \
        && ok "S4 负控：有未开工项但无人接 ⇒ STALE-OPEN rc=1" || bad "S4 rc=$rc（应 1）out=$out"

    # S4b 正控：已标 '- [~]' 且文件在宽限期内动过 ⇒ taking=1 ⇒ OK
    printf '# 队列\n## 当前待办（机器读）\n\n- [~] M417 进行中\n' > "$ad/NEXT-QUEUE.md"
    touch -d "@$((ECHO_NOW-60))" "$ad/NEXT-QUEUE.md"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 0 ] && grep -q 'taking=1' <<<"$out" && ok "S4b 正控：60s 内标过 '- [~]' ⇒ taking=1 ⇒ OK" || bad "S4b rc=$rc out=$out"

    # S4c 负控：文件刚动过，但全是 '- [ ]'（连标签都没改）⇒ 不算接棒 ⇒ STALE-OPEN
    printf '# 队列\n## 当前待办（机器读）\n\n- [ ] M417 没标进行中\n' > "$ad/NEXT-QUEUE.md"
    touch -d "@$((ECHO_NOW-60))" "$ad/NEXT-QUEUE.md"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'taking=0' <<<"$out" && grep -q 'CHAIN-TAIL=STALE-OPEN ' <<<"$out" \
        && ok "S4c 负控：只动文件不标 '- [~]' ⇒ 不算接棒（taking=0 · 仍 STALE-OPEN）" || bad "S4c rc=$rc out=$out"

    # S4d 负控：标了 '- [~]' 但宽限期（1800s）已过、仍无提交 ⇒ 仍 STALE-OPEN
    printf '# 队列\n## 当前待办（机器读）\n\n- [~] M417 标了但没干\n' > "$ad/NEXT-QUEUE.md"
    touch -d "@$((ECHO_NOW-3600))" "$ad/NEXT-QUEUE.md"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'taking=0' <<<"$out" && grep -q 'taking-expired' <<<"$out" \
        && ok "S4d 负控：'- [~]' 超 1800s 无提交 ⇒ 仍 STALE-OPEN（改标签不算接棒）" || bad "S4d rc=$rc out=$out"

    # S4e 正控：真 git 仓库里有「done 之后的新提交」⇒ taken=1 ⇒ OK
    local R4="$T/repo4"; mkdir -p "$R4"
    git -C "$R4" init -q 2>/dev/null && git -C "$R4" config user.email t@example.invalid \
        && git -C "$R4" config user.name t
    echo a > "$R4/f"; git -C "$R4" add f >/dev/null 2>&1; git -C "$R4" commit -qm base >/dev/null 2>&1
    local BASE4; BASE4="$(git -C "$R4" rev-parse HEAD 2>/dev/null)"
    echo b >> "$R4/f"; git -C "$R4" commit -qam next >/dev/null 2>&1
    local NAFTER; NAFTER="$(git -C "$R4" rev-list --count "$BASE4..HEAD" 2>/dev/null)"
    printf '# 队列\n## 当前待办（机器读）\n\n- [ ] M417 已开干\n' > "$ad/NEXT-QUEUE.md"
    touch -d "@$((ECHO_NOW-18000))" "$ad/NEXT-QUEUE.md"
    printf 'M900-RELEASE-DONE commit=%s\n' "$BASE4" > "$ad/M900-RELEASE.done"
    touch -d "@$((ECHO_NOW-18000))" "$ad/M900-RELEASE.done"
    nscan=$((nscan + 2))
    [ "$NAFTER" = 1 ] && ok "S4e 前提自证：fixture 仓库确实有 1 个 done 之后的提交" || bad "S4e 前提：rev-list=$NAFTER（应 1）"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$R4" --busy 0 2>&1)"; rc=$?
    [ "$rc" = 0 ] && grep -q 'taken=1' <<<"$out" && ok "S4e 正控：done 之后有新提交 ⇒ taken=1 ⇒ OK" || bad "S4e rc=$rc out=$out"

    # S4f 负控：同一仓库把 HEAD 退回 done 那个提交 ⇒ taken=0 ⇒ STALE-OPEN
    #   （证明 taken 真在比 commit，不是「有 .git 就判绿」）
    git -C "$R4" reset -q --hard "$BASE4" >/dev/null 2>&1
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$R4" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'taken=0' <<<"$out" && grep -q 'CHAIN-TAIL=STALE-OPEN ' <<<"$out" \
        && ok "S4f 负控：仓库存在但无新提交 ⇒ taken=0 ⇒ STALE-OPEN" || bad "S4f rc=$rc out=$out"

    # S4g 正控（缺陷 838 · M417 复核实测）：**worktree** 里 .git 是普通文件不是目录。
    #   旧判据 `[ -d "$REPO/.git" ]` 恒假 ⇒ taken 恒 -1 ⇒ 只要 taking 超 grace 就必然
    #   STALE-OPEN 误红（M417 链 15:14→17:00 跑 106min，shard8 里 taking 过期 5149s 判红，
    #   与代码无关）。本用例把「长链 + worktree」原样复现：宽限期已过、只有 '- [~]'。
    local R4W="$T/repo4-wt"
    git -C "$R4" commit -qm next2 --allow-empty >/dev/null 2>&1
    git -C "$R4" worktree add -q "$R4W" HEAD >/dev/null 2>&1
    printf '# 队列\n## 当前待办（机器读）\n\n- [~] M417 进行中\n' > "$ad/NEXT-QUEUE.md"
    touch -d "@$((ECHO_NOW-3600))" "$ad/NEXT-QUEUE.md"
    printf 'M900-RELEASE-DONE commit=%s\n' "$BASE4" > "$ad/M900-RELEASE.done"
    touch -d "@$((ECHO_NOW-18000))" "$ad/M900-RELEASE.done"
    nscan=$((nscan + 2))
    [ -f "$R4W/.git" ] && [ ! -d "$R4W/.git" ] && ok "S4g 前提自证：worktree 的 .git 是文件（旧判据 [ -d ] 必假）" || bad "S4g 前提：$R4W/.git 不是普通文件"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$R4W" --busy 0 2>&1)"; rc=$?
    [ "$rc" = 0 ] && grep -q 'taken=1' <<<"$out" \
        && ok "S4g 正控：worktree 里 taken 仍可判定（=1）⇒ OK（缺陷 838 修复在此守）" || bad "S4g rc=$rc out=$out"

    # S4h 负控（M451 · 缺陷 973）：done 之后**只有 chore 提交** ⇒ 不算接棒 ⇒ STALE-OPEN。
    #   病史：M417 之后累计 taken=167 恒 1（每轮发布后的 `chore(基线)：回灌…` 都被当成「有人接」）
    #   ⇒ 链尾判据静音 10.5 天。本用例与 S4e 成对：同样的仓库、只改提交标题前缀。
    git -C "$R4" reset -q --hard "$BASE4" >/dev/null 2>&1
    echo c >> "$R4/f"; git -C "$R4" commit -qam 'chore(基线)：回灌门耗时实测' >/dev/null 2>&1
    printf '# 队列\n## 当前待办（机器读）\n\n- [ ] M417 已开干\n' > "$ad/NEXT-QUEUE.md"
    touch -d "@$((ECHO_NOW-18000))" "$ad/NEXT-QUEUE.md"
    printf 'M900-RELEASE-DONE commit=%s\n' "$BASE4" > "$ad/M900-RELEASE.done"
    touch -d "@$((ECHO_NOW-18000))" "$ad/M900-RELEASE.done"
    nscan=$((nscan + 2))
    local NCHORE; NCHORE="$(git -C "$R4" rev-list --count "$BASE4..HEAD" 2>/dev/null)"
    [ "$NCHORE" = 1 ] && ok "S4h 前提自证：fixture 仓库 done 之后恰有 1 个 chore 提交" || bad "S4h 前提：rev-list=$NCHORE（应 1）"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$R4" --busy 0 2>&1)"; rc=$?
    [ "$rc" = 1 ] && grep -q 'taken=0' <<<"$out" && grep -q 'only-chore' <<<"$out" \
        && grep -q 'CHAIN-TAIL=STALE-OPEN ' <<<"$out" \
        && ok "S4h 负控：done 之后只有 chore 提交 ⇒ taken=0（only-chore）⇒ STALE-OPEN（缺陷 973）" || bad "S4h rc=$rc out=$out"

    # S4i 负控（M459 · 缺陷 1020）：提交只在**本地**、没进 origin/main ⇒ 不算接棒 ⇒ STALE-OPEN。
    #   病史：2026-12-02 13eae172（缺陷 1016 修复）只在本地、没人推，chain-tail 每 30 分钟判 OK。
    git -C "$R4" reset -q --hard "$BASE4" >/dev/null 2>&1
    git -C "$R4" update-ref refs/remotes/origin/main "$BASE4" >/dev/null 2>&1
    echo d >> "$R4/f"; git -C "$R4" commit -qam 'fix(M459)：只在本地的新提交' >/dev/null 2>&1
    printf '# 队列\n## 当前待办（机器读）\n\n- [ ] M459 已开干\n' > "$ad/NEXT-QUEUE.md"
    touch -d "@$((ECHO_NOW-18000))" "$ad/NEXT-QUEUE.md"
    printf 'M900-RELEASE-DONE commit=%s\n' "$BASE4" > "$ad/M900-RELEASE.done"
    touch -d "@$((ECHO_NOW-18000))" "$ad/M900-RELEASE.done"
    local O4 L4
    O4="$(git -C "$R4" rev-parse refs/remotes/origin/main 2>/dev/null)"
    L4="$(git -C "$R4" rev-parse HEAD 2>/dev/null)"
    nscan=$((nscan + 2))
    [ "$O4" = "$BASE4" ] && [ "$L4" != "$BASE4" ] && ok "S4i 前提自证：本地 HEAD 领先 origin/main（origin=${O4:0:7} head=${L4:0:7}）" \
        || bad "S4i 前提：origin=$O4 head=$L4（应 origin=BASE4 且 head≠BASE4）"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$R4" --busy 0 2>&1)"; rc=$?
    [ "$rc" = 1 ] && grep -q 'origin=main' <<<"$out" && grep -q 'taken=0' <<<"$out" \
        && grep -q 'local-only+1' <<<"$out" && grep -q 'CHAIN-TAIL=STALE-OPEN ' <<<"$out" \
        && ok "S4i 负控：本地有非 chore 提交但未进 origin/main ⇒ taken=0（local-only+1）⇒ STALE-OPEN（缺陷 1020）" \
        || bad "S4i rc=$rc out=$out"

    # S4j 正控：把 origin/main 推到 HEAD（等价 push）⇒ 同一提交立刻算接棒 ⇒ OK
    git -C "$R4" update-ref refs/remotes/origin/main HEAD >/dev/null 2>&1
    nscan=$((nscan + 1))
    [ "$(git -C "$R4" rev-parse refs/remotes/origin/main 2>/dev/null)" = "$L4" ] && ok "S4j 前提自证：origin/main 已指向本地 HEAD（模拟 push）" \
        || bad "S4j 前提：origin/main 未更新"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$R4" --busy 0 2>&1)"; rc=$?
    [ "$rc" = 0 ] && grep -q 'taken=1' <<<"$out" && grep -q 'why=commit+1' <<<"$out" \
        && ok "S4j 正控：同一提交进了 origin/main ⇒ taken=1（commit+1）⇒ OK" || bad "S4j rc=$rc out=$out"

    # S4k/S4l（缺陷 1020）：存活 park 载体 = 「已排程接棒」；计数由宿主注入（--park）
    #   正控：park=2 ⇒ OK（不依赖 git；用 nogit 仓库确保 taken=-1 不参合）
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 --park 2 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 0 ] && grep -q 'park=2' <<<"$out" && ok "S4k 正控：有 2 条存活 park 载体 ⇒ OK（park=2）" || bad "S4k rc=$rc out=$out"
    #   负控：park=0 ⇒ 同一 fixture 仍 STALE-OPEN（证明绿是 park 带来的，不是噪声）
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 --park 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'park=0' <<<"$out" && grep -q 'CHAIN-TAIL=STALE-OPEN ' <<<"$out" \
        && ok "S4l 负控：park=0 ⇒ 仍 STALE-OPEN（S4k 的绿确实来自载体）" || bad "S4l rc=$rc out=$out"

    # S21 正控（D1226 · 用户 2026-12-14 授权东月自决）：**队列空**但交付面有新提交 ⇒ taken=1 ⇒ OK。
    #   病史：M511 done（12-13 22:50）之后 ce52884a / 61bb6bac 已 push，而「机器读」节因编排
    #   延迟还没写 '- [ ]' ⇒ 旧代码 1h 后判 STALE「棒丢了」，实际棒一直在手上。
    git -C "$R4" reset -q --hard "$BASE4" >/dev/null 2>&1
    echo e >> "$R4/f"; git -C "$R4" commit -qam 'fix(D1226)：交付面新提交' >/dev/null 2>&1
    git -C "$R4" update-ref refs/remotes/origin/main HEAD >/dev/null 2>&1
    printf '# 队列\n## 当前待办（机器读）\n\n- [x] 上一项已完成（无未开工项）\n' > "$ad/NEXT-QUEUE.md"
    touch -d "@$((ECHO_NOW-18000))" "$ad/NEXT-QUEUE.md"
    printf 'M900-RELEASE-DONE commit=%s\n' "$BASE4" > "$ad/M900-RELEASE.done"
    touch -d "@$((ECHO_NOW-18000))" "$ad/M900-RELEASE.done"
    nscan=$((nscan + 2))
    [ "$(git -C "$R4" rev-list --count "$BASE4..refs/remotes/origin/main" 2>/dev/null)" = 1 ] \
        && ok "S21 前提自证：origin/main 上恰有 1 个 done 之后的非 chore 提交" \
        || bad "S21 前提：rev-list 数不符（应 1）"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$R4" --busy 0 2>&1)"; rc=$?
    [ "$rc" = 0 ] && grep -q 'open=0' <<<"$out" && grep -q 'taken=1' <<<"$out" \
        && grep -q 'CHAIN-TAIL=OK ' <<<"$out" \
        && ok "S21 正控：队列空 + 交付面有新提交 ⇒ taken=1 ⇒ OK（D1226）" || bad "S21 rc=$rc out=$out"

    # S22 负控：同一形状，但交付面**只有 chore** ⇒ taken=0（only-chore）⇒ 仍 STALE
    #   （证明 S21 的绿来自「非 chore 的真实工作」，不是「有提交就放过」）
    git -C "$R4" reset -q --hard "$BASE4" >/dev/null 2>&1
    echo f >> "$R4/f"; git -C "$R4" commit -qam 'chore(基线)：回灌门耗时实测' >/dev/null 2>&1
    git -C "$R4" update-ref refs/remotes/origin/main HEAD >/dev/null 2>&1
    nscan=$((nscan + 1))
    [ "$(git -C "$R4" rev-list --count "$BASE4..refs/remotes/origin/main" 2>/dev/null)" = 1 ] \
        && ok "S22 前提自证：origin/main 上恰有 1 个 chore 提交" || bad "S22 前提：rev-list 数不符（应 1）"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$R4" --busy 0 2>&1)"; rc=$?
    [ "$rc" = 1 ] && grep -q 'only-chore' <<<"$out" && grep -q 'CHAIN-TAIL=STALE ' <<<"$out" \
        && ok "S22 负控：队列空 + 只有 chore 提交 ⇒ taken=0 ⇒ STALE（D1226 不放过空转）" || bad "S22 rc=$rc out=$out"

    printf 'M900-RELEASE-DONE tag=v0.2.900\n' > "$ad/M900-RELEASE.done"
    touch -d "@$((ECHO_NOW-18000))" "$ad/M900-RELEASE.done"
    rm -f "$ad/NEXT-QUEUE.md"

    # S5 负控：只有已完成项（- [x]）⇒ 不算接力 ⇒ STALE
    printf '# 队列\n## 当前待办（机器读）\n\n- [x] M411 已办\n' > "$ad/NEXT-QUEUE.md"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'open=0' <<<"$out" && ok "S5 负控：已完成项不算接力 ⇒ STALE" || bad "S5 rc=$rc（应 1）out=$out"
    rm -f "$ad/NEXT-QUEUE.md"

    # S6 负控：pending 台账有 1 条 ⇒ OK
    : > "$pen/chaintail-fixture"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 0 ] && grep -q 'pending=1' <<<"$out" && ok "S6 负控：有告警台账 ⇒ OK（pending=1）" || bad "S6 rc=$rc out=$out"
    rm -f "$pen/chaintail-fixture"

    # S7 有里程碑单元在跑 ⇒ OK
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 2 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 0 ] && grep -q 'busy=2' <<<"$out" && ok "S7 有单元在跑 ⇒ OK（busy=2）" || bad "S7 rc=$rc out=$out"

    # S8 负控：CAMPAIGN-IDLE 合规（UNTIL 未过期 + REASON）⇒ EXEMPT，但**不算**「没断」而是显式收工
    printf 'UNTIL=2027-06-01 00:00\nREASON=用户令暂停\n' > "$ad/CAMPAIGN-IDLE"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 0 ] && grep -q 'CHAIN-TAIL=EXEMPT' <<<"$out" && ok "S8 合规 CAMPAIGN-IDLE（UNTIL 未过期）⇒ EXEMPT" || bad "S8 rc=$rc out=$out"

    # S8b 负控（缺陷 1020b · M459）：UNTIL 已过期 ⇒ 豁免失效 ⇒ 仍 STALE
    #   病史：旧实现只看「有没有 UNTIL= 这行」，不解析日期 ⇒ 忘删的 CAMPAIGN-IDLE 永久静音。
    printf 'UNTIL=2026-01-01 00:00\nREASON=早已过期\n' > "$ad/CAMPAIGN-IDLE"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'CHAIN-TAIL=STALE ' <<<"$out" && ok "S8b 负控：UNTIL 过期 ⇒ 豁免失效（仍 STALE）" || bad "S8b rc=$rc out=$out"

    # S8c 负控：UNTIL 解析不了（如「待定」）⇒ 不豁免（fail-closed，不静音）
    printf 'UNTIL=待定\nREASON=不知道什么时候收工\n' > "$ad/CAMPAIGN-IDLE"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'CHAIN-TAIL=STALE ' <<<"$out" && ok "S8c 负控：UNTIL 不可解析 ⇒ 不豁免（仍 STALE）" || bad "S8c rc=$rc out=$out"

    # S9 负控：CAMPAIGN-IDLE 缺 REASON ⇒ 不生效 ⇒ 仍 STALE
    printf 'UNTIL=2026-11-18 09:00\n' > "$ad/CAMPAIGN-IDLE"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'CHAIN-TAIL=STALE '<<<"$out" && ok "S9 负控：豁免缺 REASON ⇒ 不生效（仍 STALE）" || bad "S9 rc=$rc（应 1）out=$out"
    rm -f "$ad/CAMPAIGN-IDLE"

    # S10/S11：busy 载体的**扫描口径**（不是注入值）——用 PATH 里的 systemctl 桩，
    #   测真实现那行 awk/grep 到底认不认「非发布链单元」。
    #   病史：第一版写 m[0-9]* 通配 ⇒ 一个不相干的 m412-rebake 就能把我自己的警报压绿。
    mkdir -p "$T/bin"
    cat > "$T/bin/systemctl" <<'SCTL'
#!/usr/bin/env bash
# 缺陷 1135 尾巴：systemctl show -p Description --value <unit> 走 $STUB_DESC（单元<TAB>描述）
if [ "${1:-}" = show ]; then
    u=""
    for a in "$@"; do u="$a"; done
    [ -n "${STUB_DESC:-}" ] && [ -f "$STUB_DESC" ] && awk -F'\t' -v u="$u" '$1==u{print $2}' "$STUB_DESC"
    exit 0
fi
cat "$STUB_UNITS" 2>/dev/null
SCTL
    chmod +x "$T/bin/systemctl"
    printf 'm412-rebake.service loaded active running 重烘\n' > "$T/units"
    out="$(STUB_UNITS="$T/units" PATH="$T/bin:$PATH" bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'busy=0' <<<"$out" && ok "S10 负控：非链单元（m412-rebake）不算接力 ⇒ 仍 STALE（busy=0）" || bad "S10 rc=$rc out=$out"
    printf 'm412-chain.service loaded active running 主链\nm412-rebake.service loaded active running 重烘\n' > "$T/units"
    out="$(STUB_UNITS="$T/units" PATH="$T/bin:$PATH" bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 0 ] && grep -q 'busy=1' <<<"$out" && ok "S11 正控：链单元在跑 ⇒ OK（busy=1，重烘那条不计）" || bad "S11 rc=$rc out=$out"

    # S12/S13（缺陷 1135 尾巴）：**带修订号**的里程碑单元。真形状：m475-r2-chain / -gate / -release。
    #   旧正则 `^m<N>-` 把正在跑的修订链漏成「无人接棒」⇒ 假红。放宽只在「位置」，不放宽「种类」。
    printf 'm475-r2-chain.service loaded active running 主链 r2\n' > "$T/units"
    out="$(STUB_UNITS="$T/units" PATH="$T/bin:$PATH" bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 0 ] && grep -q 'busy=1' <<<"$out" && ok "S12 正控：m475-r2-chain（带修订号）⇒ busy=1 ⇒ OK" || bad "S12 rc=$rc out=$out"
    printf 'm475-r2-rebake.service loaded active running 重烘 r2\n' > "$T/units"
    out="$(STUB_UNITS="$T/units" PATH="$T/bin:$PATH" bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'busy=0' <<<"$out" && ok "S13 负控：m475-r2-rebake（带修订号但非链种类）⇒ busy=0 ⇒ 仍 STALE" || bad "S13 rc=$rc out=$out"

    # S14/S15（缺陷 1135 尾巴）：run-<hex>.scope 机械段 —— 单元名不带脚本名，只能看 Description。
    #   正控必须命中五个脚本名之一；负控（sleep 之类）不许算载体，否则一个无关 systemd-run 就能静音警报。
    printf 'run-1a2b3c4d.scope loaded active running /usr/bin/bash\n' > "$T/units"
    # ⚠️ 夹具里不许写死开发机路径（M213 缺陷 300）：用本脚本推导的临时根 $NGR。
    #   写死 /data/code/puxian 时本机绿、CI 红（CI 树在 /home/runner/work/…）。
    printf 'run-1a2b3c4d.scope\tbash -c cd %s && selfhost/run_gates.sh --only m412\nrun-deadbeef.scope\t/usr/bin/sleep 60\n' "$NGR" > "$T/desc"
    out="$(STUB_UNITS="$T/units" STUB_DESC="$T/desc" PATH="$T/bin:$PATH" bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 0 ] && grep -q 'busy=1' <<<"$out" && ok "S14 正控：run-*.scope 描述含 run_gates.sh ⇒ busy=1 ⇒ OK" || bad "S14 rc=$rc out=$out"
    printf 'run-deadbeef.scope loaded active running /usr/bin/sleep\n' > "$T/units"
    out="$(STUB_UNITS="$T/units" STUB_DESC="$T/desc" PATH="$T/bin:$PATH" bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'busy=0' <<<"$out" && ok "S15 负控：run-*.scope 描述是 sleep ⇒ 不算接力（busy=0）⇒ 仍 STALE" || bad "S15 rc=$rc out=$out"

    # ── D1222（M512）：「排队项」口径 —— 只数「机器读」节，与宿主 queue_open() 同构 ──
    #   病史：12-05 把口径定为「只数机器读节」只落到看门狗侧，链尾仍全文件 grep ⇒ 同一份文件
    #   两份判据给出 60 vs 0（2026-12-10 12:1x 实测）。以下 5 例钉死新口径。
    # S16 负控：节外 2 条 + 节内空 ⇒ open=0（节外不计）；无载体 ⇒ STALE（不是 STALE-OPEN）
    printf '# 队列\n- [ ] 节外候选一\n- [ ] 节外候选二\n\n## 当前待办（机器读）\n\n- [x] 已完成\n\n## 台账卷\n- [ ] 节外候选三\n' > "$ad/NEXT-QUEUE.md"
    touch -d "@$((ECHO_NOW-18000))" "$ad/NEXT-QUEUE.md"
    local nall; nall="$(grep -c '^[[:space:]]*- \[ \]' "$ad/NEXT-QUEUE.md" 2>/dev/null || true)"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 2))
    [ "$nall" = 3 ] && ok "S16 前提自证：全文件 grep 数到 3 条 '- [ ]'（节内应为 0）" || bad "S16 前提：全文件=$nall（应 3）"
    [ "$rc" = 1 ] && grep -q 'open=0 open_do=0' <<<"$out" && grep -q 'CHAIN-TAIL=STALE ' <<<"$out" \
        && ok "S16 负控：节外 '- [ ]' 不算排队（open=0）⇒ STALE 而非 STALE-OPEN" || bad "S16 rc=$rc out=$out"

    # S17 正控：节内 1 条 ⇒ open=1 ⇒ STALE-OPEN
    printf '# 队列\n- [ ] 节外候选一\n\n## 当前待办（机器读）\n\n- [ ] 节内真待办\n\n## 台账卷\n- [ ] 节外候选二\n' > "$ad/NEXT-QUEUE.md"
    touch -d "@$((ECHO_NOW-18000))" "$ad/NEXT-QUEUE.md"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'open=1 open_do=0' <<<"$out" && grep -q 'CHAIN-TAIL=STALE-OPEN ' <<<"$out" \
        && ok "S17 正控：节内 1 条 '- [ ]' ⇒ open=1 ⇒ STALE-OPEN" || bad "S17 rc=$rc out=$out"

    # S18 负控：节内只有 '- [!]'（阻塞待批）⇒ 不算排队 ⇒ open=0
    printf '# 队列\n## 当前待办（机器读）\n\n- [!] 阻塞待批\n' > "$ad/NEXT-QUEUE.md"
    touch -d "@$((ECHO_NOW-18000))" "$ad/NEXT-QUEUE.md"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'open=0' <<<"$out" && grep -q 'CHAIN-TAIL=STALE ' <<<"$out" \
        && ok "S18 负控：'- [!]' 阻塞项不算排队（open=0）" || bad "S18 rc=$rc out=$out"

    # S19 正控：节内 '- [~]' 算 open_do；节外不算（前提自证：全文件 2、新口径 1）
    printf '# 队列\n- [~] 节外在办\n\n## 当前待办（机器读）\n\n- [~] 节内在办\n' > "$ad/NEXT-QUEUE.md"
    touch -d "@$((ECHO_NOW-3600))" "$ad/NEXT-QUEUE.md"
    local ndo; ndo="$(grep -c '^[[:space:]]*- \[~\]' "$ad/NEXT-QUEUE.md" 2>/dev/null || true)"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 2))
    [ "$ndo" = 2 ] && ok "S19 前提自证：全文件 grep 数到 2 条 '- [~]'（节内应为 1）" || bad "S19 前提：全文件=$ndo（应 2）"
    [ "$rc" = 1 ] && grep -q 'open=0 open_do=1' <<<"$out" && grep -q 'CHAIN-TAIL=STALE-OPEN ' <<<"$out" \
        && ok "S19 正控：节内 '- [~]' 算在办（open_do=1）、节外不算 ⇒ STALE-OPEN" || bad "S19 rc=$rc out=$out"

    # S20 负控：完全没有「机器读」节 ⇒ 计 0（不回退全文件）+ stderr 响亮提示
    printf '# 队列\n- [ ] 节外候选一\n- [ ] 节外候选二\n' > "$ad/NEXT-QUEUE.md"
    touch -d "@$((ECHO_NOW-18000))" "$ad/NEXT-QUEUE.md"
    out="$(bash "$CT" --ad "$ad" --pending "$pen" --now "$ECHO_NOW" --repo "$NGR" --busy 0 2>&1)"; rc=$?
    nscan=$((nscan + 1))
    [ "$rc" = 1 ] && grep -q 'open=0 open_do=0' <<<"$out" && grep -q '无「机器读」节' <<<"$out" \
        && ok "S20 负控：无「机器读」节 ⇒ 计 0 且响亮提示（不回退全文件）" || bad "S20 rc=$rc out=$out"

    echo "── 自测：$((n-FAIL))/$n 通过 · 断言 $n（要求 ≥16）· 负控 16（S4/S4c/S4d/S4f/S4h/S4i/S4l/S5/S9/S10/S13/S15/S16/S18/S20/S22；S6/S7/S4k 载体对照 · S17/S19/S21 正控）──"
    [ "$n" -ge 12 ] || { echo "❌ 断言数 $n < 12（自测被削弱）" >&2; return 2; }
    [ "$FAIL" = 0 ] || return 1
    return 0
}

if [ "$SELFTEST" = 1 ]; then
    selftest; rc=$?
    [ "$rc" = 0 ] && echo "M412-CHAIN-TAIL-SELFTEST=OK" || echo "M412-CHAIN-TAIL-SELFTEST=FAIL rc=$rc"
    [ "$rc" = 0 ] && exit 0 || exit 1
fi

# ── 正式判定 ──────────────────────────────────────────────────
scan=0
for f in "$CT" "$ROOT/packaging/chain/release_postupgrade.sh" "$ROOT/selfhost/gates.registry.sh"; do
    [ -f "$f" ] && scan=$((scan+1))
done
nscan=$((nscan + scan))
echo "扫描面 nscan=$nscan（判据实现 · 发布链收尾 · 注册源）"
[ "$nscan" -gt 0 ] || { echo "❌ 扫描面为 0 ⇒ 本门自己判红（M410 R1/R2）" >&2; exit 1; }

# P1 装置自测
if selftest >/tmp/m412_selftest.$$ 2>&1; then
    ok "P1 装置自测通过（$(tail -1 /tmp/m412_selftest.$$)）"
else
    bad "P1 装置自测失败"; sed 's/^/     /' /tmp/m412_selftest.$$ | tail -12
fi
rm -f /tmp/m412_selftest.$$

# P3 接线：发布链收尾处必须调用它（只写脚本不接线 = 行为没变）
if grep -q 'chain_tail\.sh' "$ROOT/packaging/chain/release_postupgrade.sh" 2>/dev/null; then
    ok "P3 release_postupgrade.sh 已接线 chain_tail.sh"
else
    bad "P3 release_postupgrade.sh 未接线 chain_tail.sh（机制没人执行 ⇒ 等于没有）"
fi

# P2 真判据（宿主）：STALE ⇒ 红。宿主档不存在则响亮跳过（CI 上无宿主档）
if [ -d /data/autodrive ]; then
    out="$(bash "$CT" --ad /data/autodrive --pending /var/log/dy-ops/pending 2>&1)"; rc=$?
    echo "  · $(grep 'CHAIN-TAIL=' <<<"$out" | tail -1)"
    if [ "$rc" = 0 ]; then
        ok "P2 宿主链尾：有接力或不适用（rc=0）"
    else
        bad "P2 宿主链尾断了（rc=1）——发布完成太久且无任何接力载体"
    fi
else
    nscan=$((nscan - 1))
    echo "  · 宿主面无 /data/autodrive ⇒ P2 跳过（扫描面扣 1，现 nscan=$nscan）"
    [ "$nscan" -gt 0 ] || { echo "❌ 扣完扫描面为 0 ⇒ 本门自己判红" >&2; exit 1; }
fi

echo "── 断言：$((n-FAIL))/$n 通过 ──"
[ "$FAIL" = 0 ] && { echo "M412-CHAIN-TAIL-OK"; exit 0; } || { echo "M412-CHAIN-TAIL-FAIL"; exit 1; }
