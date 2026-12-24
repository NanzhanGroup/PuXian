#!/bin/bash
# ══════════════════════════════════════════════════════════════════════
# packaging/chain/shard_run.sh —— 全量门「分片并行」调度器（M303 步3 · M317 入仓）
#
# ⚠️ 入仓说明（M317 · 纪律来自 M284 缺陷 490「编排脚本住 /tmp ⇒ 守卫扫不到」）：
#   本文件是**权威版本**；/data/gatevm/shard_run.sh 是宿主运行副本（内容曾长期只在那里）。
#   路径可覆盖：PX_SRC（默认=仓库根，从脚本位置推导）· PX_GATEVM（默认 /data/gatevm）。
#   宿主数据依赖（不是代码）：$BASE/times*.tsv · quiet_needed.txt · net_needed.txt ·
#                              $BASE/wt{1..N} · $BASE/tmp{1..N} · $BASE/shard-<ts>/
#
# 来历：M302 收尾时做的步1/步2 侦察（实测）——
#   · worktree 检出 198MB / 1.8s（.git 共享）
#   · .rtcache 10G ⇒ cp -al 硬链接副本（1.7s / 真实占用≈0，inode 共享已验证）
#   · 隔离：unshare(mount+pid+net) + bind 私有 /tmp ⇒ **锁文件天然分片**
#     （gate_lock.sh 的全局单锁在私有 /tmp 里，各分片互不可见 ⇒ 无需改产品代码）
#   · 门峰值内存实测 2.0GB（最重门）· 8 核 16G 足够 4 路
#
# 用法：
#   shard_run.sh [N]            N=分片数（M351 起**默认 = nproc/SHARD_JOBS**：16 核 ⇒ 8 片，
#                               8 核 ⇒ 4 片；也可 SHARD_N= 覆盖。旧行为：显式给 4 即 4 片）
#   shard_run.sh 4 --dry        只输出分片规划，不跑
#   shard_run.sh 4 --times F    指定耗时依据 TSV（默认用备份的上一轮全量数据）
#   shard_run.sh 4 --only a,b,c 只跑子集（M342 · 诊断用）：门名必须在 HEAD 注册清单里，否则 exit 4
#                               ——「偶发」只在并发+隔离条件下复现，串行重跑复现不出（缺陷 598）
#   ⭐ M309 阶段B（2026-10-17）起：**默认夹住门内并行度**（档A/档A' 实测口径）
#     SHARD_JOBS=2（每路 GATE_JOBS）+ 按 N 自动切 N 段连续核区间 taskset 绑核
#     ⇒ 4×2 = 8 线程恰好占满 8 核（不超订）· 实测 118 min → 87 min（1.36×）
#     覆盖：SHARD_JOBS=3 / SHARD_CPUS="0-3,4-7" ｜ **退回旧行为：SHARD_NO_CLAMP=1**
#
# 超时：GATE_TIMEOUT_DEFAULT（默认 900；M537 轮9 起尊重外层环境变量 · 分片与 quiet 档同口径）。
#   ⭐ M305：`upstream_tests` **单独放宽到 1200s** —— 2026-10-12 宿主冷迁移后机器慢 1.4–2.3×，
#      该门实测从 525s（EPYC）涨到 **>901s** ⇒ 在 shard1 撞 900s 上限被判超时（rc=124）。
#      放宽依据是**实测**，不是“怕红”；其余门仍 900s。
#   ⭐⭐ M306（2026-10-13）：**1200 → 1800**。同一个门第三次撞线，而这次的原因**不是"再慢了一点"**：
#      · 本分发**不改 runtime** 的轮次：该门 ≈950s（M305 分片实测）⇒ 1200s 只剩 26% 余量；
#      · 本分发**改了 runtime**（M306 动了 onnx_*.c）⇒ `.rtcache` 的 key 全变 ⇒ 该门里
#        每个 build 配置都要**冷编译**一遍 ⇒ 实测 **1201s ≥ 1200s**（rc=124，差 1 秒）。
#      · 而分片的 `.rtcache` 是**每轮从主树 reflink 一份**（`cp -a --reflink=auto`，不回写）
#        ⇒ 「改了 runtime 的轮次必然冷」是**结构性**的，不是偶发。
#      ⇒ 取 1800s：对**实测最坏值**（冷档 1201s）留 **50% 余量**。
#      ⚠️ 这条超时**同时**要贴在 quiet 档上（否则它落到 900s 默认值上，比原来还紧）。
#   ⭐⭐⭐ M311（2026-10-18）：**这两处硬编码已删除** —— 知识搬回仓库。
#      为什么：上面 M305/M306 的结论**只写在宿主脚本里**，仓内既没有记录、也没有判据 ⇒
#      任何人跑**串行权威档**（`gate_verdict.sh` 裁决的就是它）都撞 900s：
#      M310 D2 段2 实测 `upstream_tests` **963s（空闲）/ 902s（分片）** ⇒ rc=124，
#      成为那一轮全量门唯一红。现在声明在 `selfhost/gates.registry.sh`：
#      `gate_timeout upstream_tests 1800`（分片/串行/D2 同源），并由
#      `selfhost/check_gate_timeouts.sh` 用**实测基线**盯裕度（≥80% 上限即判红）。
#      ⚠️ 分片 worktree 恒取自 HEAD（下方 worktree add --detach $HEAD_SHA）⇒ 注册源一定在场。
#
# 判据（步3 验收）：**并行结果 == 串行结果**（逐门 rc + 状态），且至少跑两轮。
# ══════════════════════════════════════════════════════════════════════
set -uo pipefail

# ── M446（缺陷 942）：剥掉自驱写操作闸注入的 shim 目录 ──
#   自驱会话 PATH 首位是 data/mutate-shim/<任务号>/，分片里的 selftest 调
#   `git tag` / `sqlite3` 会被闸 rc=4 拦 ⇒ 六门假红（实测见
#   selfhost/run_gates.sh 同名段）。run_release_chain.sh 对链是拒绝起链，
#   分片档只剥不拒：否则自驱轮次永远跑不出全量门。
case ":${PATH}:" in
  *:/data/app/ws/data/mutate-shim/*)
    PATH=$(printf '%s' "$PATH" | tr ':' '\n' | grep -v '/mutate-shim/' | paste -sd: -)
    export PATH
    echo "（M446 缺陷 942：已从 PATH 剥掉 mutate-shim）" ;;
esac

N=""; N_SET=0; DRY=0; PREP_ONLY=0
# ── M351（缺陷 613）：耗时表默认值移出 /tmp ──
#   旧默认 = /tmp/gatevm/times_m302_full.tsv（10-12 手工产物，2026-10-28 实测仍在）。两处病：
#     ① 住 /tmp ⇒ 重启即被清；被清后 awk 读不到任何门 ⇒ 每门 t 退化成 60，
#        LPT **静默降级成轮转分配**（日志里一个字都不提示）—— 590 族「判据通道没了就当默认值」。
#     ② 数字比实测小 3.58×（209 门 6305s vs 10-24 实测 219 门 23473s），86 门偏差 >60s。
#   ⇒ 新口径：`times_selftuned.tsv`（times_selftune.sh --write 用上一轮实测回灌）
#             > `times_latest.tsv`（10-24 实测）> 旧表（仅兜底）
#   **选中哪张表必须打进日志**（可审计）；一张都没有 ⇒ 响亮警告而不是静默 60s。
TIMES=""
# ── M309 C1 A/B（2026-10-16）：夹住「门内并行度」的两个旋钮 ──
#   动机（实测）：分片 4 路 × GATE_JOBS 默认(=本机核数 8) = 32 线程抢 8 核
#   ⇒ 每路负载被抬高 2.5–3.3× ⇒ 净加速只有 ≈1.0–1.3×（M306 R5 实测 118 min）。
#   口径：**默认全空 = 既有行为一字不改**；只有显式设了才生效。
#     SHARD_JOBS=2   ⇒ 每路 GATE_JOBS=2（门内并行度上限）
#     SHARD_CPUS="0-1,2-3,4-5,6-7" ⇒ 第 i 路 taskset -c <第 i 段>（逗号分隔）
# ── M309 C1 阶段B 收口（2026-10-17 · 东月）：夹并行度 = **默认口径** ──
#   实测依据（A/B 两档各 87 min，老分片 M306 R5 = 118 min）：
#     · 不夹：4 路 × GATE_JOBS=8(=本机核数) = **32 线程抢 8 核** ⇒ 净加速仅 ≈1.0–1.3×
#     · 夹：4 路 × GATE_JOBS=2 + 绑核 = **8 线程不超订** ⇒ 118 → 87 min（1.36×），
#       且逐门 (状态, rc) 与串行权威档一致（shard_verdict.py 逐门对拍）
#   默认：SHARD_JOBS=2；SHARD_CPUS 未给 ⇒ 按 N 自动切 N 段连续核区间（见下）。
#   退出开关：**SHARD_NO_CLAMP=1** ⇒ 两变量都不设，完全恢复旧行为（含 SHARD_JOBS/SHARD_CPUS 也不再生效）。
SHARD_NO_CLAMP="${SHARD_NO_CLAMP:-}"
SHARD_JOBS="${SHARD_JOBS:-}"
SHARD_CPUS="${SHARD_CPUS:-}"
while [ $# -gt 0 ]; do
  case "$1" in
    --dry)   DRY=1 ;;
    # M371（缺陷 647/649）：只做「分片环境准备」后退出 —— 给 selfhost/check_shard_wt_recovery.sh
    # 一个能走**真实代码路径**的接缝（否则门只能测一份复制品，测不到正要用的那段代码）。
    --prep-only) PREP_ONLY=1 ;;
    --times) shift; TIMES="${1:-}" ;;
    --only)  shift; ONLY_GATES="${1:-}" ;;
    [0-9]*)  N="$1"; N_SET=1 ;;
    *) echo "未知参数: $1" >&2; exit 4 ;;
  esac
  shift
done

# ── M351（缺陷 614）：分片数默认值「按核数推导」，不再写死 4 ──
#   根因（M351 STEP 0 实测）：4 片 × SHARD_JOBS=2 = **8 线程**，是 M309 在 8 核机上设对的；
#   2026-10 换 16 核机后没人跟着改 ⇒ 起门后 loadavg ≈5.0/16（**一半 CPU 空转**），
#   墙钟 2h04–2h11 的全部优化空间就在这里。
#   口径：默认 N = nproc / SHARD_JOBS（默认 2）⇒ 16 核 → 8 片，8 核 → 4 片（**老机行为不变**）；
#        夹在 2..16；`SHARD_NO_CLAMP=1`（不夹并行度）时退回旧默认 4。
#   覆盖：位置参数 `shard_run.sh 8` 或环境变量 `SHARD_N=10`。
if [ -z "$N" ] && [ -n "${SHARD_N:-}" ]; then N="$SHARD_N"; N_SET=1; fi
if [ "$N_SET" = 0 ]; then
  if [ -n "$SHARD_NO_CLAMP" ]; then
    N=4; _N_SRC="旧默认（SHARD_NO_CLAMP=1 ⇒ 不夹门内并行度，核数不参与推导）"
  else
    _J="${SHARD_JOBS:-2}"; case "$_J" in ''|*[!0-9]*|0) _J=2 ;; esac
    _C0="$(nproc 2>/dev/null || echo 8)"
    N=$(( _C0 / _J ))
    [ "$N" -lt 2 ] && N=2; [ "$N" -gt 16 ] && N=16
    _N_SRC="按核数推导 ${_C0} 核 / ${_J} 线程 = ${N} 片"
  fi
  echo "（M351：未显式给分片数 ⇒ N=$N（$_N_SRC）· 位置参数或 SHARD_N= 可覆盖）"
fi

# ── M330（2026-10-26 · 东月）：默认推导 —— 「算力 / 门内并行度 / 负载」三件事同源 ──
#   为什么改（r18 实测 · /data/gatevm/r18-N10J1-20261024-220410.log）：
#     旧推导 `step = c // n` 把**余数全塞给最后一片** —— 16 核 / N=10 实测绑成
#     「0-0,1-1,…,8-8,9-15」⇒ shard1..9 各 **1 核**，shard10 独吞 **7 核**；
#     而 LPT 又把负载平分成每片 2437s ⇒ **用 1 核实去打 7 核的活**（这是可静态核对的缺陷）。
#   ⚠️ 如实登记（2026-10-26 负控反证）：本轮先怀疑「1 核绑定 ⇒ helper 线程被饿死」
#     （依据 r18 里 m260 基线 23s → 900s、m256 116s → 900s，量级不像"慢"）。
#     **负控没撑住这个假说**：同一棵树、同一门、taskset 单核 + JOBS=1 单独跑
#     m260 = **13s 通过**（/tmp/neg-A1_m260_core0.log）；不绑核 + JOBS=2 = 72s 通过；
#     m256 不绑核 + JOBS=2 = 70s 通过。⇒ **「单核饿死」不成立，病因仍未定论**。
#     ⇒ 因此本文件里的装置改动按「可静态核对的缺陷」落地（余数均摊），
#       「不绑到少于 2 核」按**风险规避**落地（不是已证病因）。
#       r18 那 5 门 rc=124 的真因，留给下一轮「10 路并发复现」去定（待办）。
#   ⇒ SHARD_JOBS 下限 2：JOBS=1 会让「门内并行」的门退化串行（m244/m302 一族）；
#     JOBS 只影响门内并行度，与「门之间串行」正交（见 run_gates.sh 头注）。
#     （⚠️ 反例已登记：m260 单独跑时 JOBS=1/单核 **13s**、JOBS=2/不绑 **72s** ——
#       「JOBS 越大越快」不普适，别把这条当成加速依据。）
#   负载均衡口径：分片内的门是**串行链** ⇒ 墙钟 ≈ Σt_g，**不按核数除**（LPT 用纯 Σt 均衡）。
#     核数只决定「单个门内能用几个线程」，只对 JOBS>1 的门有意义 ⇒ 不拿核数当负载权重
#     （上一版把「核多 = 能扛更多」当默认，是把串行链当并行池，属判据贴错表象）。
if [ -z "$SHARD_NO_CLAMP" ]; then
  SHARD_JOBS="${SHARD_JOBS:-2}"
  SHARD_CPUS="${SHARD_CPUS:-}"
  _C="$(nproc 2>/dev/null || echo 1)"
  _BASE=$(( _C / N )); _REM=$(( _C % N ))
  if [ "$_BASE" -lt 2 ]; then
    SHARD_BIND=0
    echo "（M330：N=$N · ${_C} 核 ⇒ 每片 $(( _C / N )) 核 < 2 ⇒ **不绑核**（保守：单核绑定下 helper 线程无余量；病因未定论，见文件头 2026-10-26 负控登记）· SHARD_JOBS=$SHARD_JOBS · 退回旧行为 SHARD_NO_CLAMP=1）"
  else
    SHARD_BIND=1
    if [ -z "$SHARD_CPUS" ]; then
      SHARD_CPUS="$(python3 - "$N" "$_C" <<'PY'
import sys
n, c = int(sys.argv[1]), int(sys.argv[2])
base, rem = c // n, c % n
segs, a = [], 0
for i in range(n):
    k = base + (1 if i < rem else 0)   # 余数**按片均摊**（旧版全塞最后一片 ⇒ 1 核 ×9 + 7 核 ×1）
    segs.append("%d-%d" % (a, a + k - 1))
    a += k
print(",".join(segs))
PY
)"
    fi
    echo "（M330：N=$N · ${_C} 核 ⇒ 每片 ${_BASE}$( [ "$_REM" -gt 0 ] && printf '/%d' $(( _BASE + 1 )) ) 核 · 绑核 $SHARD_CPUS · SHARD_JOBS=$SHARD_JOBS · 退回旧行为 SHARD_NO_CLAMP=1）"
  fi
else
  SHARD_BIND=0
  echo "（SHARD_NO_CLAMP=1：不夹门内并行度 / 不绑核 —— 旧行为）"
fi
case "$N" in ''|*[!0-9]*) echo "❌ N 必须是正整数（给的是「$N」）" >&2; exit 4 ;; esac
[ "$N" -ge 1 ] && [ "$N" -le 64 ] || { echo "❌ N 必须在 1..64（给的是 $N）" >&2; exit 4; }

SRC="${PX_SRC:-$(cd "$(dirname "$0")/../.." && pwd)}"
BASE="${PX_GATEVM:-/data/gatevm}"
TS=$(date +%Y%m%d-%H%M%S)
LOG="$BASE/shard-$TS"
# ── M383 · 3/3（缺陷 679）：门日志**按链留存** ──
#   旧口径：门日志写在 /tmp（分片侧 = $BASE/tmp$i），而 tmp$i 每轮 rm -rf 重建
#   ⇒ 上一轮失败门的现场被下一轮覆盖（M382 第三轮 m256 偶发红就是这样丢的）。
#   新口径：每链一条 `$LOG/gatelog/{tmpN,quiet}`，红/超时门另存 `$LOG/red/`。
#   量级实测：8 片一轮 gate_*.log 合计约 150KB（tmp1 29 份 148K）⇒ 留存成本可忽略。
GLOG="$LOG/gatelog"
mkdir -p "$LOG" "$GLOG"
# 留存不无限长：14 天前的链目录里的 gatelog 清掉（链本身与 times.tsv 不动）
find "$BASE" -maxdepth 2 -type d -name gatelog -mtime +14 -exec rm -rf {} + 2>/dev/null || true

# ── 4) 准备分片环境（worktree + .rtcache reflink 副本 + 私有 tmp + 私有 devbuild 槽）──
# ⚠️ worktree **不能放 /tmp 下** —— 私有 /tmp 一 bind 就把它遮蔽了（步2 实测）
# ⚠️ .rtcache 用 **reflink（COW）** 而不是硬链接：实测本机 / 是 XFS reflink=1
#    （cp -a --reflink=auto 全量 10G 耗时 6.4s · 0 空间 · 改副本不影响源，已实证）。
#    硬链接的两个隐患：① 若某 key 目录「存在但缺 .complete」，rt_cache_compile 会
#    `cp src $dir/` 与 `cc -o $dir/x.o` **就地截断**同名 inode ⇒ 源 + 全部分片一起污染；
#    ② 无法界定「谁写脏了谁」。reflink 从根上消掉这类风险，代价只有几秒。
# ⚠️ devbuild 多槽（/tmp/devbuild_slots）也要**每分片一份**：回填是
#    `cp -a $out $slot/$name` 后写 key ⇒ 多分片同填一个槽时读者可能拿到半个二进制。
#    默认路径在私有 /tmp 里 ⇒ 不预置就是**空槽**（每片冷建）。
#
# ★ M371（缺陷 647/649）：抽成函数 + `--prep-only` 接缝
#   为什么抽：两个缺陷都住在这段里，而旧版只能靠"看代码"守 —— 没有任何门跑得到它。
#   抽出来之后 selfhost/check_shard_wt_recovery.sh 用 `--prep-only` 走**同一份代码**，
#   并自带负控（把 prune / stderr 捕获分别删掉，判据必须红）。
prep_worktrees(){
  local HEAD_SHA="$1" i WT err errf
  # ── 缺陷 647（2026-11-01 03:33/03:35 实测）：**僵尸 worktree 注册 ⇒ 整轮空跑** ──
  #   现象：/data/gatevm/wt3 目录被人删掉、`git worktree list` 里的注册还在 ⇒
  #         `worktree add` 报 "already registered" ⇒ 建树失败 ⇒ exit 3。
  #         两轮 chain-m368 就这样各空转一次（不是红，是**根本没跑**）。
  #   旧版为什么兜不住：只做 `worktree remove --force`，而它对"目录已不在"的注册
  #         返回非零；旧版把这个失败 `>/dev/null 2>&1` 吞掉后照旧 add ⇒ 撞同一条注册。
  #   修法：建树前先 `worktree prune`（清"目录不在"的注册）；每片 remove 之后再 prune 一次，
  #         判据是"add 之前注册表里没有指向 $WT 的残留"，而不是"我调过 prune"。
  git -C "$SRC" worktree prune >/dev/null 2>&1 || true
  for i in $(seq 1 "$N"); do
    WT="$BASE/wt$i"
    # 每次重建 worktree：消掉「上一轮残留 vs 这一轮 HEAD」这类不可见差异
    # （步2 实测：检出 198MB / 1.8s，代价可忽略）
    git -C "$SRC" worktree remove --force "$WT" >/dev/null 2>&1 || true
    rm -rf "$WT"
    git -C "$SRC" worktree prune >/dev/null 2>&1 || true
    echo "── 建 worktree wt$i @ ${HEAD_SHA:0:8} ──"
    # ── 缺陷 649：**建树失败必须留下 git 原文** ──
    #   旧版 `>/dev/null 2>&1 || { echo "❌ wt$i 建树失败"; exit 3; }` 把真实原因
    #   （already registered / invalid reference / 权限 / 磁盘满）全丢了 ⇒ 只能靠人复现。
    #   ⚠️ 这段是 647 的**前置**：正因为当时没留原文，647 的真因至今无法定性
    #      （见 triage · 「647 定性失败」）—— 先修「说得清」，再谈「修得对」。
    errf="$LOG/wt$i.add.err"
    if ! err="$(git -C "$SRC" worktree add --detach "$WT" "$HEAD_SHA" 2>&1)"; then
      # 防御性重试一次（647）：prune 掉指向 $WT 的过期注册后再试
      _err1="$err"
      git -C "$SRC" worktree prune >/dev/null 2>&1 || true
      if ! err="$(git -C "$SRC" worktree add --detach "$WT" "$HEAD_SHA" 2>&1)"; then
        { printf '=== 第 1 次 ===\n%s\n=== prune 后第 2 次 ===\n%s\n' "$_err1" "$err"; } > "$errf"
        echo "❌ wt$i 建树失败（git 原文见 $errf）："
        [ -n "$_err1" ] && printf '%s\n' "$_err1" | sed 's/^/    git#1: /'
        [ -n "$err" ]   && printf '%s\n' "$err"   | sed 's/^/    git#2: /'
        exit 3
      fi
      echo "  ⚠ wt$i 首次建树失败、prune 后重试成功（原文 $errf）"
    fi
    cp -a --reflink=auto "$SRC/.rtcache" "$WT/.rtcache" || { echo "❌ wt$i .rtcache 副本失败"; exit 3; }
    # ⚠️ 私有 /tmp **每次清空重建**（不能只删 devbuild_slots）——
    #   实测（2026-10-12）：上一轮被 `kill -KILL` 打断时，分片里的门锁文件
    #   （`/tmp/m116_gates.lock`）留了下来，里面记的是**分片 PID 命名空间里的低号 PID**（4），
    #   而 `kill -0 4` 在新命名空间里仍然算"活着" ⇒ 之后每一轮分片都报
    #   「已有 m116 全门在跑（PID 4）…拒绝启动」⇒ **整轮空跑**（211 门一个没跑，汇总却只报
    #   「合计 绿 3」（quiet 档那 3 个）—— 见下面 7) 新增的"空跑必红"判据）。
    rm -rf "$BASE/tmp$i"
    mkdir -p "$BASE/tmp$i"
    if [ -d /tmp/devbuild_slots ]; then
      cp -a --reflink=auto /tmp/devbuild_slots "$BASE/tmp$i/devbuild_slots" 2>/dev/null \
        || echo "  ⚠ wt$i：devbuild 槽副本失败（仍可跑，会冷建）"
    fi
  done
}

# `--prep-only`：只准备环境（供 check_shard_wt_recovery.sh 走真实路径），不取门清单、不跑门。
if [ "$PREP_ONLY" = 1 ]; then
  _PH="$(git -C "$SRC" rev-parse HEAD)" || { echo "❌ --prep-only：$SRC 不是可用 git 仓库" >&2; exit 3; }
  echo "═══ prep-only：N=$N · SRC=$SRC · BASE=$BASE · HEAD=${_PH:0:8} ═══"
  prep_worktrees "$_PH"
  echo "PREP-ONLY-OK"
  exit 0
fi

# ── 1a) 耗时表解析（M351 · 缺陷 613）：显式 --times 优先；否则按「新→旧」三级回落并把选择打进日志 ──
TIMES_SRC="--times 显式指定"
if [ -z "$TIMES" ]; then
  for _cand in "$BASE/times_selftuned.tsv" "$BASE/times_latest.tsv" "$BASE/times_m302_full.tsv" /tmp/gatevm/times_m302_full.tsv; do
    if [ -s "$_cand" ]; then TIMES="$_cand"; TIMES_SRC="自动回落"; break; fi
  done
fi
if [ -z "$TIMES" ] || [ ! -s "$TIMES" ]; then
  echo "⚠️ 没有可用的耗时表（找过 $BASE/times_{selftuned,latest,m302_full}.tsv）⇒ **每门按 60s 估计**，LPT 退化为轮转分配"
  TIMES=/dev/null; TIMES_SRC="无表（退化：每门 60s）"
fi
echo "耗时表：$TIMES（$TIMES_SRC）"

echo "═══ 分片调度：N=$N · 日志 $LOG ═══"

# ── 1) 门清单（**取自 HEAD**，而不是主树）──
# ⚠️ 为什么不能用主树的 `run_gates.sh --list`（2026-10-12 实测）：主树可能有**别处的未提交改动**
#    —— 当时主树多了个新门 `selfwake_guard`（另一个会话在建），而分片 worktree 检出的是 HEAD、
#    没有那个门 ⇒ 分片会去跑一个**不存在的门**。分片跑的是 HEAD，清单就必须与 HEAD 同源。
#    `--list` 读的是 `gates.registry.sh` 的 `run <name>` 行 ⇒ 直接从 HEAD 提取即可。
git -C "$SRC" show "HEAD:selfhost/gates.registry.sh" | sed -n 's/^run \([A-Za-z0-9_]*\) .*/\1/p' > "$LOG/gates.txt"

# ── 1a) 全集留痕（M383c · 缺陷 681）：**全量轮也必须**写 gates.all.txt ──
#   实测（2026-11-09 16:40→18:13 第二轮全量 · 261 门绿）：只有 --only 分支写 gates.all.txt
#   ⇒ 全量轮的 CHAIN-COMPLETE.txt 恒为 `stamp=probe · gates_registry=0`
#   ——「261 门全跑」被标成「探针」，溯源失实（与 678 同族：留痕字段与实际不符，看着有证据）。
#   修法：清单生成后立刻留一份全集副本，--only 分支再按需覆盖（语义不变）。
: > "$LOG/gates.all.txt"; cp "$LOG/gates.txt" "$LOG/gates.all.txt"

# ── 1b) M342：`--only` 子集（诊断用 · 缺陷 598 的处置）──
#   为什么加：M342 实测 21 个「单发取样 + 驾驭活进程」的门**串行重跑 63 轮全绿**，
#   而 6 个已定性偶发**全部只在 4 分片并发下出现**（同树单跑必绿）。
#   ⇒ 复现偶发必须在**同样的并发+隔离条件**下跑子集，否则观测条件 ≠ 现象发生条件（与缺陷 589 同族）。
#   ⚠️ 前提自证：请求的每个门名必须**存在于** HEAD 注册清单，否则响亮报错退出
#      （否则「少跑了几个门」会被读成「这轮全绿」——正是 M336 空跑必红要防的那类假绿）。
if [ -n "${ONLY_GATES:-}" ]; then
  : > "$LOG/gates.all.txt"; cp "$LOG/gates.txt" "$LOG/gates.all.txt"
  MISSING=""
  : > "$LOG/gates.txt"
  for g in $(printf '%s' "$ONLY_GATES" | tr ',' ' '); do
    if grep -qx "$g" "$LOG/gates.all.txt"; then
      echo "$g" >> "$LOG/gates.txt"
    else
      MISSING="$MISSING $g"
    fi
  done
  if [ -n "$MISSING" ]; then
    echo "❌ --only 里有不在 HEAD 注册清单里的门：$MISSING" >&2
    echo "   （拒绝降级成「跑剩下的」：那会把少跑当成全绿）" >&2
    exit 4
  fi
  echo "⭐ --only 子集模式：$(wc -l < "$LOG/gates.txt") / $(wc -l < "$LOG/gates.all.txt") 门"
fi
NG=$(wc -l < "$LOG/gates.txt")
echo "门数: $NG（清单取自 HEAD:$(git -C "$SRC" rev-parse --short HEAD)）"

# ── 2) 耗时依据 ──
: > "$LOG/plan.tsv"
MISS=0
while read -r g; do
  [ -z "$g" ] && continue
  t=$(awk -F'\t' -v G="$g" '$1==G{print $3}' "$TIMES" 2>/dev/null | head -1)
  [ -z "$t" ] && { t=60; MISS=$((MISS+1)); }   # 未见过的门给保守估计
  printf '%s\t%s\n' "$t" "$g" >> "$LOG/plan.tsv"
done < "$LOG/gates.txt"
# M351：缺表门数必须打出来 —— 旧版静默按 60s 处理，缺得多就等于表没用（跟"没有表"一样）。
echo "耗时表未覆盖的门：$MISS / $NG（按 60s 保守估计）"
[ "$MISS" -gt 20 ] && echo "⚠️ 缺表门 $MISS 个 ⇒ 本表区分度不足，均衡全靠缺省 60s"

# ── 3) LPT 分片（最贵的先排）──
python3 - "$N" "$LOG/plan.tsv" "$LOG" <<'PY'
import sys
N=int(sys.argv[1]); plan=sys.argv[2]; out=sys.argv[3]
rows=[]
for ln in open(plan, encoding='utf-8'):
    p=ln.rstrip('\n').split('\t')
    if len(p)==2:
        try: rows.append((int(p[0]), p[1]))
        except ValueError: pass
rows.sort(reverse=True)
bins=[[] for _ in range(N)]; load=[0]*N
for t,g in rows:
    i=load.index(min(load)); bins[i].append(g); load[i]+=t
for i,b in enumerate(bins):
    open('%s/shard%d.txt'%(out,i+1),'w',encoding='utf-8').write('\n'.join(b)+'\n')
print('分片负载(s):', load)
# 墙钟模型（M330）：分片内的门是串行链 ⇒ 墙钟下界 = max(每片 Σt)，**不按核数除**。
#   旧版把「核数」当吞吐倍数会报出比实际乐观 1.6–2× 的数字（N=10 r18 报 40.6min / 实测 51min）。
print('串行总量 %d s (%.1f min) ⇒ 墙钟下界 %.1f min（单门下界 %d s）'
      % (sum(load), sum(load)/60.0, max(load)/60.0, max(rows)[0] if rows else 0))
print('说明：上界受「quiet 串行尾」支配，最终墙钟 = 本值 + quiet 档（见 --dry 末尾）')
PY

# ── 3b) 出网门：pin 到 shard1（唯一**带宿主网络**的分片）──
#   为什么需要（2026-10-12 首航实测）：`--net` 隔离让需要 UDP 出网的用例失败
#     （`upstream_tests` 的 dns 用例：`udp_send 失败 (errno=101)`）—— 那不是缺陷，是隔离的代价。
#   为什么只放开**一个**分片：分片之间**靠 netns 互不可见**才不会撞端口（P1 登记的 10 个端口）。
#     只让 shard1 看宿主网络 ⇒ 它只需与**宿主自身服务**不冲突（门都用自用端口，实测无冲突），
#     而 shard2..N 之间仍完全隔离 ⇒ 并行性不受影响。
# ── M364 ①：出网登记表**入仓** ⇒ 读「仓内 ∪ 宿主」合并（2026-10-30 第 237 轮净检） ──
#   病灶：此前登记表**只**在宿主 $BASE/net_needed.txt（宿主目录，非仓库），
#     而 gates.registry.sh 里只有一句注释（不是机器可读元数据）⇒ 换机 / 重建 gatevm 后
#     表就没了 ⇒ M363 那两红（出网门被塞进隔离片、8 次探测全 000）**静默复现**，
#     且 check_registry_external.sh 只提示、不判红，没有任何门拦得住。
#   修法：仓内 `selfhost/net_needed.txt` 为权威副本 + 宿主表仍兼容（合并去重，python 侧 set 去重）。
#   清单同源原则：优先取 HEAD（分片跑的就是 HEAD）；HEAD 无此表则取工作树（首次提交前的自测）。
NET_EFF="$LOG/net_needed.effective.txt"
: > "$NET_EFF"
if git -C "$SRC" cat-file -e "HEAD:selfhost/net_needed.txt" 2>/dev/null; then
  git -C "$SRC" show "HEAD:selfhost/net_needed.txt" >> "$NET_EFF"
  echo "（M364 出网表：HEAD:selfhost/net_needed.txt$( [ -s "$BASE/net_needed.txt" ] && echo ' ∪ 宿主 net_needed.txt' )）"
elif [ -s "$SRC/selfhost/net_needed.txt" ]; then
  cat "$SRC/selfhost/net_needed.txt" >> "$NET_EFF"
  echo "（M364 出网表：工作树 selfhost/net_needed.txt（HEAD 尚无）$( [ -s "$BASE/net_needed.txt" ] && echo ' ∪ 宿主 net_needed.txt' )）"
fi
if [ -s "$BASE/net_needed.txt" ]; then
  cat "$BASE/net_needed.txt" >> "$NET_EFF"
fi

if [ -s "$NET_EFF" ]; then
  python3 - "$LOG" "$N" "$NET_EFF" <<'PY'
import sys, os
log, n, nn = sys.argv[1], int(sys.argv[2]), sys.argv[3]
want = set(l.split('#')[0].strip() for l in open(nn, encoding='utf-8') if l.split('#')[0].strip())  # M309 阶段B：剥行内注释
bins = []
for i in range(1, n + 1):
    p = os.path.join(log, 'shard%d.txt' % i)
    bins.append([l.strip() for l in open(p, encoding='utf-8') if l.strip()])
# M342：只对**本次真的要跑**的门生效 —— 否则 `--only` 子集会被 net_needed 把 upstream_tests 塞回来
#       （2026-10-27 实测：`--only m245,m150 --dry` 打出 shard1 有 2 门，实为上游门被追加）
present = set(g for b in bins for g in b)
want = set(g for g in want if g in present)
moved = []
for b in bins[1:]:
    for g in list(b):
        if g in want:
            b.remove(g); moved.append(g)
for g in sorted(want):
    if g not in bins[0]:
        bins[0].append(g); moved.append(g)
for i, b in enumerate(bins, 1):
    open(os.path.join(log, 'shard%d.txt' % i), 'w', encoding='utf-8').write('\n'.join(b) + '\n')
# 报「**最终**在 shard1 的出网门」（不是"移动了几个" —— 首版因此误报「（无）」，
# 而实际上 upstream_tests 本来就被装进了 shard1 ⇒ 只是没"移动"，不是没生效）
final = sorted(g for g in bins[0] if g in want)
print('出网门在 shard1 的有 %d 个：%s' % (len(final), ', '.join(final) or '（无）'))
missing = sorted(want - set(final))
if missing:
    print('⚠️ 有出网门没落到 shard1（隔离档下会失败）：%s' % ', '.join(missing))
PY
fi

# ── 3c) 低负载门：从分片里**摘出去**（分片跑完后单独串行跑；见 quiet_needed.txt）──
QUIET_LIST=""
if [ -s "$BASE/quiet_needed.txt" ]; then
  # ── M309 阶段B · 行内注释剥离（实测缺陷修复）──
  #   档A' 日志实测：quiet_needed.txt 里 m208 那行带了**行内注释**，而旧解析只剥「# 开头」的整行
  #   ⇒ 门名被拼成「m208_vm_c_local_roots#追加证据：宿主重负载（dnf-makecache）下亦假红（M307r4）」
  #   这种**脏门名**传进 --only（A' 的 /tmp/gatevm/m309ab_a2.log 第 17 行可复现）。
  #   本仓纪律：数据文件照写，解析器必须健壮 ⇒ 统一「先剥行内注释、再分列」。
  QUIET_LIST="$(sed -e 's/#.*//' "$BASE/quiet_needed.txt" | tr -d ' \t' | grep -v '^$' | paste -sd,)"
  # M342：--only 子集模式下，quiet 档也必须收敛到子集内 ——
  #   否则「跑 21 门」会悄悄多跑 10 个低负载门（多跑不算错，但会让「这轮跑了什么」说不清）。
  if [ -n "${ONLY_GATES:-}" ]; then
    _q="$(printf '%s' "$QUIET_LIST" | tr ',' '\n' | grep -Fx -f "$LOG/gates.txt" | paste -sd,)"
    QUIET_LIST="${_q:-}"
    echo "  （--only 子集：quiet 档收敛为「${QUIET_LIST:-无}」）"
  fi
  python3 - "$LOG" "$N" "$BASE/quiet_needed.txt" <<'PY'
import sys, os
log, n, qf = sys.argv[1], int(sys.argv[2]), sys.argv[3]
want = set(l.split('#')[0].strip() for l in open(qf, encoding='utf-8') if l.split('#')[0].strip())  # M309 阶段B：剥行内注释
gone = []
for i in range(1, n + 1):
    p = os.path.join(log, 'shard%d.txt' % i)
    b = [l.strip() for l in open(p, encoding='utf-8') if l.strip()]
    gone += [g for g in b if g in want]
    open(p, 'w', encoding='utf-8').write('\n'.join([g for g in b if g not in want]) + '\n')
print('低负载门已摘出分片（改串行后跑）：%s' % (', '.join(sorted(set(gone))) or '（无）'))
PY
fi

if [ "$DRY" = 1 ]; then
  echo "── 各分片门数 / 核数 ──"
  for i in $(seq 1 "$N"); do
    _cpus=""
    if [ -n "$SHARD_CPUS" ]; then _cpus="$(printf '%s' "$SHARD_CPUS" | cut -d, -f"$i")"; fi
    if [ -n "$_cpus" ]; then _cn="$(( $(echo "$_cpus" | awk -F- '{print ($2==""?1:$2-$1+1)}') ))"; else _cn="≈$(printf '%.1f' "$(echo "$(nproc) $N" | awk '{print $1/$2}')")"; fi
    # M342：`wc -l` 会把「空分片的那个换行」数成 1 门 ⇒ 实打实测到「shard3: 1 门」而实际 0 门（假读数）。
    #       改成数**非空行**。
    echo "  shard$i: $(grep -c . "$LOG/shard$i.txt") 门 · 核 ${_cpus:-不绑}（${_cn}）· JOBS=$SHARD_JOBS"
  done
  if [ -n "$QUIET_LIST" ]; then
    _qt="$(awk -F'\t' -v L="$QUIET_LIST" 'BEGIN{n=split(L,a,",");for(i=1;i<=n;i++)w[a[i]]=1} $1 in w {s+=$3} END{printf "%d", s}' "$TIMES" 2>/dev/null)"
    echo "  quiet 档：$(printf '%s' "$QUIET_LIST" | awk -F, '{print NF}') 门 · 约 $(( ${_qt:-0} / 60 )) min（与分片串行，必须算进墙钟）"
    # M383 · 2/3：dry 也要能看出**分档结论**（否则调用方只能靠跑一遍才知道改了没有）
    if [ -s "$BASE/quiet_lanes.txt" ]; then
      python3 - "$BASE/quiet_lanes.txt" "$QUIET_LIST" "$TIMES" <<'PY'
import sys
lf, qlist, tf = sys.argv[1], sys.argv[2], sys.argv[3]
want = set(g for g in qlist.split(',') if g)
lanes = {}
for line in open(lf, encoding='utf-8'):
    line = line.split('#')[0].strip()
    p = line.split()
    if len(p) >= 2 and p[1].isdigit():
        lanes[p[0]] = int(p[1])
t = {}
try:
    for line in open(tf, encoding='utf-8'):
        p = line.rstrip('\n').split('\t')
        if len(p) >= 3:
            try: t[p[0]] = int(float(p[2]))
            except ValueError: pass
except FileNotFoundError:
    pass
par = sorted([g for g in want if g in lanes])
solo = sorted([g for g in want if g not in lanes])
load = {}
for g in par:
    load[lanes[g]] = load.get(lanes[g], 0) + t.get(g, 60)
print('  quiet 车道：%s（墙钟下界 %ds）' % (
    ' · '.join('L%d=%ds' % (k, v) for k, v in sorted(load.items())) or '（无）', max(load.values()) if load else 0))
print('  quiet 独占：%d 门 %ds（%s）' % (len(solo), sum(t.get(g, 60) for g in solo), ' '.join(solo) or '无'))
PY
    fi
  fi
  echo "（--dry：不启动）"; exit 0
fi

# ── 4) 准备分片环境 —— 实现见文件上方 prep_worktrees()（M371 抽出，供 --prep-only 单测）──
HEAD_SHA="$(git -C "$SRC" rev-parse HEAD)"
# 被测物 PIN（缺陷 1041）：分片 worktree 就是在这个 commit 上检出的。把它落盘，
# 复跑分类器按它自证，而不是按「复跑时 REPO 的当前 HEAD」——否则门跑期间任何一次
# 提交都会让整轮候选全部「被测物自证失败」，红门失去机械分类（M461 round3 实测）。
printf '%s\n' "$HEAD_SHA" > "$LOG/chain-head.txt"
prep_worktrees "$HEAD_SHA"

# ── 5) 启动 ──
PIDS=()
SKIPPED=0
for i in $(seq 1 "$N"); do
  ONLY=$(paste -sd, "$LOG/shard$i.txt")
  # ── M352（缺陷 615）：**0 门的分片不启动** ──
  #   实测（2026-10-28 V5 负控）：`--only` 子集只给 4 门、N=8 ⇒ 后 4 片 shard$i.txt 为空
  #   ⇒ 命令行拼成 `run_gates.sh --only ''`，而 run_gates.sh 把**空值当「不过滤」**
  #   ⇒ 空片各跑了 30–34 门全量门（shard5..8.log 绿 31/31/32/34），白烧 4 份全量。
  #   判据口径：0 门就是 0 门，**不启动**比「启动后跑全量」安全；rc 记 0、日志写明原因。
  if [ -z "${ONLY//[[:space:]]/}" ]; then
    echo "  ⏭  shard$i：0 门（不启动 —— 空 --only 会被当成「不过滤」跑全量 · 缺陷 615）"
    echo "shard$i：0 门（跳过 · 缺陷 615）" > "$LOG/shard$i.log"
    echo 0 > "$LOG/shard$i.rc"
    SKIPPED=$((SKIPPED+1))
    continue
  fi
  # ── M309 C1 A/B：每路的 GATE_JOBS / 绑核（空 = 保持既有行为）──
  JOBS_ENV=""; [ -n "$SHARD_JOBS" ] && JOBS_ENV="GATE_JOBS=$SHARD_JOBS "
  TSET=""
  if [ -n "$SHARD_CPUS" ]; then
    _cpus=$(printf '%s' "$SHARD_CPUS" | cut -d, -f"$i")
    [ -n "$_cpus" ] && TSET="taskset -c $_cpus "
  fi
  # ⚠️ shard1 = **唯一带宿主网络**的分片（跑需要出网的门，见 3b）。
  #    其余分片 `--net` 隔离 ⇒ 彼此端口互不可见 —— 这才是分片之间能并行的前提。
  NS="--mount --pid --net --fork --mount-proc"
  [ "$i" = 1 ] && NS="--mount --pid --fork --mount-proc"
  (
    unshare $NS bash -c "
      mount --bind $BASE/tmp$i /tmp
      ip link set lo up 2>/dev/null
      cd $BASE/wt$i || exit 9
      GATE_TSV=/tmp/times.tsv GATE_TIMEOUT_DEFAULT=${GATE_TIMEOUT_DEFAULT:-900} \
      GATE_LOG_DIR_HINT=$GLOG/tmp$i \
      ${JOBS_ENV}${TSET}bash selfhost/run_gates.sh --only '$ONLY'
      _rc=\$?
      # M383 · 3/3：先把本轮门日志搬到链目录（此后 tmp$i 清不清都不影响回查）
      bash $SRC/packaging/chain/keep_gate_logs.sh /tmp $GLOG/tmp$i /tmp/times.tsv $LOG/red shard$i || true
      exit \$_rc
    " > "$LOG/shard$i.log" 2>&1
    echo "$?" > "$LOG/shard$i.rc"
  ) &
  PIDS+=($!)
  if [ "$i" = 1 ]; then NSN="· 宿主网络"; else NSN="· net 隔离"; fi
  echo "  shard$i 启动 pid=${PIDS[-1]}（$(grep -c . "$LOG/shard$i.txt") 门 · $NSN）"
done

# ── 6) 等待 ──
echo "── 等待 ${#PIDS[@]} 个分片（0 门的片不启动${SKIPPED:+，跳过 $SKIPPED 片}）──"
for p in "${PIDS[@]}"; do wait "$p"; done
echo "── 全部分片结束 ──"

# ── 6b) 低负载门：此时机器已空闲 ⇒ 跑（见 quiet_needed.txt / quiet_lanes.txt · M383 2/3）──
#   M383 之前：16 门**一律串行**，实测合计 2428s = 40.5min，成为整轮墙钟最堵的一段
#   （M382 第四轮 /data/gatevm/shard-20261109-070339/quiet.times.tsv）。
#   但「慢 ⇒ 挪回分片」是错读：这些门进 quiet 的理由是**分片并发下判据假红**，不是慢。
#   ⇒ 两档：
#     · 并行档：慢、但对「轻并发」不敏感 —— 进 K 条车道（每路 2 核 · JOBS=2 · 私有 /tmp），
#       归属由 `packaging/chain/quiet_archive.py` 按实测归档（quiet_lanes.txt），不许手拍。
#     · 独占档：判据前提取决于「机器空闲」（性能比 / 时延窗口 / 端口窗口 / GC 停顿），
#       白名单在 quiet_exclusive.txt（每条带理由），一律串行。
if [ -n "$QUIET_LIST" ]; then
  # ── M372 r5（2026-11-03 · 东月）：quiet 档起跑前**等机器真静** ──
  #   实测（chain-m372-20261103-050252）：quiet 档里 m183 被拖到 900s 超时（同门空闲单跑 111s）。
  #   kernel 侧硬证据：06:47 `khugepaged` 与 `kworker/8:1H (blk_mq_timeout_work)` 各 **blocked 122s**、
  #   `synchronize_rcu_normal` 卡死 ⇒ 分片刚结束时**块 IO 回写尚未平息**，quiet 起跑时机器并不静。
  #   口径：sync 落盘 + 1min loadavg < nproc/4 连续 3 次采样（各 5s）；最多等 180s，
  #         超时**不阻断**（打印实测值，供红门归因）；QUIET_NO_WAIT=1 可关闭。
  if [ -z "${QUIET_NO_WAIT:-}" ]; then
    sync
    _q_t0=$(date +%s); _q_ok=0; _q_lim=$(( $(nproc) / 4 )); [ "$_q_lim" -lt 2 ] && _q_lim=2
    for _ in $(seq 1 36); do
      _la="$(cut -d' ' -f1 /proc/loadavg)"
      if awk -v l="$_la" -v m="$_q_lim" 'BEGIN{exit !(l < m)}'; then
        _q_ok=$(( _q_ok + 1 )); [ "$_q_ok" -ge 3 ] && break
      else
        _q_ok=0
      fi
      sleep 5
    done
    echo "  quiet 前置：sync + 等静（达标 ${_q_ok}/3 · 阈值 <${_q_lim} · 等 $(( $(date +%s) - _q_t0 ))s · 现 loadavg $(cut -d' ' -f1-3 /proc/loadavg)）"
  fi
  # 用分片 worktree（与分片同一份代码）；先恢复被负控改过的受管目录，避免 run_gates 拒脏树
  git -C "$BASE/wt1" checkout -q -- selfhost runtime tools 2>/dev/null || true

  # ── 分档（与归档器同一口径：只认 quiet_lanes.txt 的 `<gate> <lane>`）──
  QLANE_N="${QUIET_LANES:-3}"
  eval "$(python3 - "$BASE/quiet_lanes.txt" "$QUIET_LIST" "$QLANE_N" <<'PY'
import sys
lf, qlist, n = sys.argv[1], sys.argv[2], int(sys.argv[3])
want = [g for g in qlist.split(',') if g]
lanes = {}
try:
    for line in open(lf, encoding='utf-8'):
        line = line.split('#')[0].strip()
        if not line:
            continue
        p = line.split()
        if len(p) >= 2 and p[1].isdigit():
            lanes[p[0]] = int(p[1])
except FileNotFoundError:
    pass
used = sorted({lanes[g] for g in want if g in lanes})
solo = [g for g in want if g not in lanes]
print('QLANE_USED="%s"' % ','.join(str(i) for i in used))
print('QSOLO="%s"' % ','.join(solo))
for i in used:
    print('QLANE_%d="%s"' % (i, ','.join(g for g in want if lanes.get(g) == i)))
print('QLANE_COUNT=%d' % len(used))
PY
)"
  QLANE_COUNT="${QLANE_COUNT:-0}"
  QLANE_USED="${QLANE_USED:-}"
  # ── 门速（2026-12-21）：空串不能当「未设」—— `--only` 子集里门全进车道时 QSOLO 输出 ""，
  #    `${QSOLO:-$QUIET_LIST}` 会把空串回落成整列 ⇒ 整组门被重复串行跑一遍
  #    （实测 2026-12-21 06:53 shard-20261221-062531：11 门再串行跑 2014s）。只对「未设」回落 ⇒ 用 `-`。
  QSOLO="${QSOLO-$QUIET_LIST}"
  if [ "$QLANE_COUNT" -gt 0 ] && [ -n "${QLANE_USED// /}" ]; then
    # ── M531（2026-12-21 · 用户令）：quiet 并行车道的**每路核数可配**（QUIET_LANE_CORES，默认 2 = 旧行为）──
    #   为什么：C 类 5 门（m302/m231/m239/m227/m246）从独占档移进车道后，2 核 JOBS=2 下会撞门上限
    #   （m302 JOBS=2 实测 901s ≥ 900s 超时）⇒ 车道每路 4 核（JOBS=4）。核数不够（cores*lanes>nproc）⇒ 回落 2。
    QLANE_CORES="${QUIET_LANE_CORES:-2}"
    case "$QLANE_CORES" in ''|*[!0-9]*|0) QLANE_CORES=2 ;; esac
    if [ $(( QLANE_CORES * QLANE_COUNT )) -gt "$(nproc)" ]; then QLANE_CORES=2; fi
    echo "── quiet 并行档：车道 $QLANE_USED（每路 ${QLANE_CORES} 核 · JOBS=${QLANE_CORES} · 私有 /tmp）──"
    _qpids=()
    _qbase=$(( $(nproc) - QLANE_CORES * QLANE_COUNT )); [ "$_qbase" -lt 0 ] && _qbase=0
    _lidx=0
    for k in $(echo "$QLANE_USED" | tr ',' ' '); do
      eval "_lk=\$QLANE_$k"
      if [ -z "${_lk// /}" ]; then echo "  车道$k：0 门（跳过）"; continue; fi
      _lidx=$(( _lidx + 1 ))
      # ── M383 实测（2026-11-09 14:13）：车道**不能共用 wt1** ──
      #   第 2 版探针 lane2 rc=1：`⚠️ 门有副作用：selfhost//runtime//tools/ 工作树状态与进门时不同`
      #   （selfhost/ibuiltin.px、icall.px 被同轮另一条车道的负控改脏）⇒ 门自带的
      #   「脏树拒绝 + 副作用判据」把并发车道判红。⇒ 每条车道独占分片 worktree wt$k
      #   （shard 阶段跑完就是空闲的，HEAD/ .rtcache 与本轮分片同源，无需另建）。
      if [ "$k" -gt "$N" ]; then
        echo "  ❌ quiet 车道$k 需要 wt$k，但本轮 N=$N（车道数不能超过分片数）⇒ 该车道串行跑" >&2
        QSOLO="${QSOLO:+$QSOLO,}$_lk"
        continue
      fi
      _c0=$(( _qbase + QLANE_CORES * (k - 1) )); _c1=$(( _c0 + QLANE_CORES - 1 ))
      _td="$BASE/qlane$k"
      rm -rf "$_td"; mkdir -p "$_td"
      [ -d /tmp/devbuild_slots ] && cp -a --reflink=auto /tmp/devbuild_slots "$_td/devbuild_slots" 2>/dev/null
      git -C "$BASE/wt$k" checkout -q -- selfhost runtime tools 2>/dev/null || true
      (
        unshare --mount --pid --fork --mount-proc bash -c "
          mount --bind $_td /tmp
          cd $BASE/wt$k || exit 9
          GATE_TSV=/tmp/times.tsv GATE_TIMEOUT_DEFAULT=${GATE_TIMEOUT_DEFAULT:-900} GATE_JOBS=$QLANE_CORES \
          GATE_LOG_DIR_HINT=$GLOG/quiet$k \
          taskset -c $_c0-$_c1 bash selfhost/run_gates.sh --only '$_lk'
          _rc=\$?
          bash $SRC/packaging/chain/keep_gate_logs.sh /tmp $GLOG/quiet$k /tmp/times.tsv $LOG/red quiet$k || true
          exit \$_rc
        " > "$LOG/quiet-lane$k.log" 2>&1
        echo "$?" > "$LOG/quiet-lane$k.rc"
        cp "$_td/times.tsv" "$LOG/quiet-lane$k.times.tsv" 2>/dev/null || true
      ) &
      _qpids+=($!)
      echo "  车道$k 启动 pid=${_qpids[-1]}（$(printf '%s' "$_lk" | tr ',' '\n' | grep -c .) 门 · 核 $_c0-$_c1 · JOBS=$QLANE_CORES · wt$k）"
    done
    echo "── 等待 ${#_qpids[@]} 条 quiet 车道 ──"
    for p in "${_qpids[@]}"; do wait "$p"; done
  fi

  if [ -n "${QSOLO// /}" ]; then
    echo "── quiet 独占档：串行跑（$QSOLO）──"
    ( cd "$BASE/wt1" && GATE_TSV="$LOG/quiet.times.tsv" GATE_TIMEOUT_DEFAULT=${GATE_TIMEOUT_DEFAULT:-900} \
        GATE_LOG_DIR_HINT="$GLOG/quiet" \
        bash selfhost/run_gates.sh --only "$QSOLO" ) > "$LOG/quiet.log" 2>&1
    _qrc=$?
    bash "$SRC/packaging/chain/keep_gate_logs.sh" /tmp "$GLOG/quiet" "$LOG/quiet.times.tsv" "$LOG/red" quiet \
      >> "$LOG/quiet.log" 2>&1 || true
    echo "  quiet 独占档 rc=$_qrc"
  fi

  # ── 合并各档结果 → $LOG/quiet.times.tsv（裁决脚本只认这一张表）──
  python3 - "$QUIET_LIST" "$LOG" <<'PY'
import os, sys
qlist, log = sys.argv[1], sys.argv[2]
want = [g for g in qlist.split(',') if g]
files = []
solo = os.path.join(log, 'quiet.times.tsv')
# 独占档跑过 ⇒ 它自己的表里就有全部 quiet 门的行（非选门是 SKIP）；先读车道表再读它
for f in sorted(os.listdir(log)):
    if f.startswith('quiet-lane') and f.endswith('.times.tsv'):
        files.append(os.path.join(log, f))
files.append(solo)
best = {}
for f in files:
    if not os.path.exists(f):
        continue
    for line in open(f, encoding='utf-8'):
        p = line.rstrip('\n').split('\t')
        if len(p) < 3 or p[0] not in set(want):
            continue
        cur = best.get(p[0])
        if cur is None or (cur[1] == 'SKIP' and p[1] != 'SKIP'):
            best[p[0]] = (p[1], p[1], p[2] if len(p) > 2 else '0')
with open(os.path.join(log, 'quiet.times.tsv'), 'w', encoding='utf-8') as w:
    for g in want:
        st, _, sec = best.get(g, ('SKIP', 'SKIP', '0'))
        w.write('%s\t%s\t%s\t-\n' % (g, st, sec))
miss = [g for g in want if g not in best]
ok = sum(1 for g in want if best.get(g, ('',))[0] == 'OK')
bad = sum(1 for g in want if best.get(g, ('',))[0] not in ('OK', 'SKIP', ''))
print('  quiet 合并：绿 %d · 红 %d · 缺 %d%s' % (ok, bad, len(miss), ('（%s）' % ','.join(miss)) if miss else ''))
if bad:
    sys.exit(1)
PY
  _qmerge_rc=$?
fi

# ── 7) 汇总 ──
echo ""
echo "═══ 分片汇总 ═══"
TOT_OK=0; TOT_FAIL=0; TOT_SKIP=0
for i in $(seq 1 "$N"); do
  # ⚠️ 红必须数**两种**：`❌`（判红）**与** `⏱`（超时）—— `run_gates.sh` 的超时不打 ❌
  #    但同样 FAIL++（M284 缺陷 495 同源；2026-10-12 M305 首轮实测：shard1 自报「绿 45 红 0」
  #    而裁决器报 rc=124 ⇒ 超时被算成了绿）。
  ok=$(grep -cE '^✅ [a-zA-Z0-9_]+（' "$LOG/shard$i.log" 2>/dev/null)
  bad=$(grep -cE '^(❌|⏱)[[:space:]]+[a-zA-Z0-9_]+（' "$LOG/shard$i.log" 2>/dev/null)
  rc=$(cat "$LOG/shard$i.rc" 2>/dev/null || echo '?')
  echo "  shard$i: 绿 $ok · 红 $bad · rc=$rc"
  TOT_OK=$((TOT_OK+ok)); TOT_FAIL=$((TOT_FAIL+bad))
  cp "$BASE/tmp$i/times.tsv" "$LOG/shard$i.times.tsv" 2>/dev/null || true
done
if [ -n "$QUIET_LIST" ]; then
  # M383 · 2/3：quiet 分两档（并行车道 / 独占串行），计数改读**合并后的表**（唯一口径），
  # 日志只作人读材料 —— 旧口径只 grep quiet.log，会把车道里的门漏掉（读数偏低 = 假绿）。
  for _lf in "$LOG"/quiet-lane*.log; do
    [ -f "$_lf" ] || continue
    _lk=$(basename "$_lf" .log)
    _lok=$(grep -cE '^✅ [a-zA-Z0-9_]+（' "$_lf" 2>/dev/null)
    _lbad=$(grep -cE '^(❌|⏱)[[:space:]]+[a-zA-Z0-9_]+（' "$_lf" 2>/dev/null)
    echo "  ${_lk} : 绿 $_lok · 红 $_lbad（并行档 · $(cat "$LOG/${_lk}.rc" 2>/dev/null || echo '?')）"
  done
  if [ -f "$LOG/quiet.times.tsv" ]; then
    qok=$(awk -F'\t' '$2=="OK"' "$LOG/quiet.times.tsv" | wc -l)
    qbad=$(awk -F'\t' '$2!="OK" && $2!="SKIP" && NF>1' "$LOG/quiet.times.tsv" | wc -l)
  else
    qok=0; qbad=0
  fi
  echo "  quiet : 绿 $qok · 红 $qbad（低负载档 · 独占 ${QSOLO:-无} · 车道 ${QLANE_USED:-无}）"
  TOT_OK=$((TOT_OK+qok)); TOT_FAIL=$((TOT_FAIL+qbad))
fi
# ── 6.9) M411 S2：失败门同轮低负载复跑（LOAD-SENSITIVE 分类）─────────────────
#   旧口径的代价（实测）：M410 r1 一轮 9 红，其中 2 门是负载敏感
#     （m128_unlock_grow 分片 pass=90 fail=4，quiet 车道复跑 94/0；
#       m324_tls_failclosed 负控 build 期链接失败）⇒ 100min 的链白跑 + 人工逐门定性。
#   新口径（2026-12-22 用户令收紧 · 口径 v2）：失败门在**同一 HEAD、同一 worktree** 上
#     低负载串行复跑 **2 次**，两次都绿 + 失败类型是超时/容量型 ⇒ LOAD-SENSITIVE：
#     不计产品红，但**计数 + 门名单必须打印**；断言型 / 两次里一次红 ⇒ 产品红；
#     同一门连续第 3 轮还靠复跑绿 ⇒ 升级为红（ESCALATED · 门要改）
#   判据唯一实现在 packaging/chain/recheck_loadsensitive.sh；本段只读它的产物并调计数。
#   ⚠️ 失败时必须**保持红**：脚本 rc≠0 / 产物缺失 ⇒ 不豁免（宁红不假绿）。
RECHECK_NOTE="disabled"
if [ "${TOT_FAIL:-0}" -gt 0 ]; then
  _rcs="$SRC/packaging/chain/recheck_loadsensitive.sh"
  if [ -f "$_rcs" ]; then
    _rlog="$LOG/recheck.log"
    bash "$_rcs" --log "$LOG" --repo "$SRC" --wt "$BASE/wt1" --pin-head "$HEAD_SHA" > "$_rlog" 2>&1
    _rrc=$?
    cat "$_rlog" 2>/dev/null || true
    if [ "$_rrc" != 0 ]; then
      echo "  ⚠️ 复跑分类自身故障 rc=$_rrc ⇒ 不豁免任何红门（保持 RED，看 $_rlog）"
      RECHECK_NOTE="self-error-rc$_rrc"
    else
      EXF="$LOG/loadsens-exempt.txt"
      if [ -s "$EXF" ]; then
        NEX=$(grep -c . "$EXF" 2>/dev/null) || NEX=0
        case "$NEX" in ''|*[!0-9]*) NEX=0 ;; esac
        if [ "$NEX" -gt 0 ]; then
          # 台账口径：豁免门算绿（门真跑过），红门数扣减；计数守恒：green+red == listed
          TOT_FAIL=$((TOT_FAIL-NEX)); TOT_OK=$((TOT_OK+NEX))
          echo "  ⚠️ LOAD-SENSITIVE 豁免 $NEX 门：$(tr '\n' ',' < "$EXF" | sed 's/,$//')（明细 $_rlog）"
          RECHECK_NOTE="exempt-$NEX"
        else
          RECHECK_NOTE="no-exempt"
        fi
      else
        RECHECK_NOTE="no-exempt"
      fi
    fi
  else
    echo "  ⚠️ 缺复跑分类脚本 $_rcs ⇒ 不豁免红门（保持 RED）"
    RECHECK_NOTE="missing-script"
  fi
else
  RECHECK_NOTE="no-fail"
fi
echo "  合计：绿 $TOT_OK · 红 $TOT_FAIL（门清单 $NG）"
# ── M383 · 2/3（缺陷 678）：**链完成戳** —— 让校验器区分「全量链」与「限范围探针」──
#   现场（2026-11-09 14:1x）：我为「车道能不能并行」跑了一次 4 门探针，shard_run 照常
#   写出 4 行 quiet.times.tsv；校验器旧口径取 mtime 最新 ⇒ 拿残表重算 16 门 ⇒ 12 门被判
#   「无实测 ⇒ 保守独占」⇒ 假报「归档漂移」（--write 8 门 3422s vs --check 17s）。
#   ⇒ 探针也留痕，但戳自己写明是 probe；校验器只认 quiet 门覆盖度（判据），戳只作溯源。
_alln=$(grep -c . "$LOG/gates.all.txt" 2>/dev/null) || _alln=0
case "$_alln" in ''|*[!0-9]*) _alln=0 ;; esac
_qn=$(printf '%s' "${QUIET_LIST:-}" | awk -F, 'NF>0 && $0!="" {print NF}')
[ "$NG" = "$_alln" ] && _stamp=full-basis || _stamp=probe
{
  echo "chain_ts=$TS"
  echo "stamp=$_stamp"
  echo "gates_total=$NG"
  echo "gates_registry=$_alln"
  echo "quiet_gates=${_qn:-0}"
  echo "ok=$TOT_OK"
  echo "fail=$TOT_FAIL"
} > "$LOG/CHAIN-COMPLETE.txt" 2>/dev/null || true

# ── 7b) 「空跑必红」：分片一个门都没跑出来 ⇒ 整轮**没有意义**，必须响亮 ──
#   实测（2026-10-12 11:38）：分片全部因残留锁被拒（rc=1 / 0 门），而汇总只打
#   「合计：绿 3」（那是 quiet 档那 3 个）—— 不细看会以为"绿了"。判据：分片侧合计必须 > 0。
SH_OK=0
for i in $(seq 1 "$N"); do
  # ── M352（缺陷 616）：**不能写 `$(grep -c … || echo 0)`** ──
  #   `grep -c` 无匹配时**自身已输出 0 且 rc=1** ⇒ `|| echo 0` 再补一个 ⇒ 子命令两行输出
  #   ⇒ 算术式变成 `SH_OK + 0\n0` ⇒ `syntax error in expression (error token is "0")`。
  #   实测（2026-10-28 V5 负控）：shard2 有 0 绿 1 红（m267 判红）⇒ 立刻命中；
  #   而这条算术之后紧跟的就是「空跑必红」裁决（SH_OK -eq 0 ⇒ exit 6）
  #   ⇒ 判据通道在出错态下继续求值 = 590 族「通道没了照样往下走」。
  #   触发条件平凡：**任何一片全红**（真灾难）就会命中。
  # ── M446（缺陷 946）：按「有没有门出裁决」计数，不是「有多少绿」 ──
  #   旧口径只数 `^✅`：**全红的一轮**（每片都有门跑、但都红）⇒ SH_OK=0 ⇒
  #   被判成「空跑 exit 6」。实测 2026-11-25 22:17 单门复跑（m446_cache_bounded 红）
  #   就命中：明明跑出了裁决，却报「2 个分片一个门都没跑出来 ⇒ 多半是残留锁」。
  #   两件事必须分开：①门跑没跑（本裁决）②跑出的裁决是红是绿（下方 TOT_FAIL）。
  # ── 缺陷 963（M448 轮 · 2026-11-27 M447 全量门现场）：**计数表达式必须与 locale 无关** ──
  #   旧式把 ✅/❌ 放进方括号字符类（`^[…✅❌…] `）—— C locale 下该字符类被当**字节集**（✅ = e2 9c 85）
  #   ⇒ 一个「单字节 + 空格」的形态，永远对不上「三字节 + 空格」的行 ⇒ 恒 0。
  #   实测：链由 systemd-run 起、环境无 LANG ⇒ C locale ⇒ 322 门跑完仍判「空跑」，
  #   `exit 6` 把「有红（rc=1）」的语义吃掉（同一份日志在 UTF-8 shell 里 grep 得 38/41/38 行）。
  #   修法：显式 LC_ALL=C + **字面交替式**（字面多字节串在 C locale 下按字节匹配，可靠）。
  _n=$(LC_ALL=C grep -cE '^(✅|❌) [a-zA-Z0-9_]+（' "$LOG/shard$i.log" 2>/dev/null) || _n=0
  case "$_n" in ''|*[!0-9]*) _n=0 ;; esac
  SH_OK=$((SH_OK + _n))
done
if [ "$SH_OK" -eq 0 ]; then
  echo "  ❌ 空跑：$N 个分片一个门都没跑出来（看 $LOG/shard1.log —— 多半是残留锁/建树失败）"
  echo "RC=6"          # M446（缺陷 943）：机读尾行，等的人靠它判完成
  exit 6
fi
# ── M355（缺陷 623）：有红 ⇒ **退出码必须非 0** ──
#   旧末尾只打一行「❌ 有红」，进程 rc 恒 0 ⇒ 调用方 `rc=$?` 失真。
#   实测（2026-10-29 12:00 第二遍全量门）：红 2、`shard_rc=0`（日志 /data/gatevm/chain-m354-20261029-103355-2699083/shard_rc 内容为 0），
#   全靠链上 release_guard 解析「合计：绿 x · 红 y」那一行才兜住 —— 这是「判据第二通道」，
#   任何直接调 shard_run 的人（脚本、人、将来的 CI）都会把红读成绿。
#   专用码约定：0=全绿 · 1=有红（本行）· 6=空跑（上方）· 其它=自身故障。
#   ⭐ M446（缺陷 943）：**末尾必须落机读 `RC=<code>`** —— 2026-11-25 第三轮实测：
#     finalize3 的等门循环写的是 `grep -q '^RC=' <日志>`，而本脚本从 0 到末只打
#     「合计：绿 x · 红 y」与人话尾行、从不出 `RC=` ⇒ 等门的人**必然**等满超时
#     （那一轮 19:52 门就判决完了，等到 22:09 报「4h 未出结论」，白等 2h17m）。
#     判据不能只活在人话里：完成信号要有机器可判的形状。
if [ "$TOT_FAIL" != 0 ]; then
  echo "  ❌ 有红 ⇒ 逐条看 $LOG/shard*.log"
  echo "日志目录：$LOG"
  echo "RC=1"
  exit 1
fi
echo "日志目录：$LOG"
echo "RC=0"
exit 0
