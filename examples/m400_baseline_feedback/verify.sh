#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════════════
# M400 · 缺陷 763 收口：门耗时基线的**输入回路**（判据自证门）
# ---------------------------------------------------------------------------
# 缺陷 763 的现场（M400 实测，不是推测）：
#   · selfhost/gate_time_baseline.tsv 上次生成 = 10-26 14:30（18 天前），233 行
#   · 门清单 274 门 ⇒ 41 门 check_gate_timeouts 的 P2 **从来判不到**（静默绿）
#   · 生成器口径写得完备（只收非 SKIP / 同门取最大 / 带来源标签），但
#     grep 全仓：**没有任何自动化调用它**，只有 docs 写着「手工跑」
#   · 每轮全量门都产出 shardN.times.tsv / quiet*.times.tsv，**从未被消费**
#   · packaging/release_preflight.sh 的计时表跑完就 rm —— 而历史上最高占用恰恰
#     只在那张被删的表里（m187 提交前门 747~755s/900s = 83~84%）
#   ⇒ 「判据的输入必须可复算」这条纪律，卡在「谁去喂」上。
#
# 本轮四条口径（每条都在下面有判据）：
#   T1 selfhost/refresh_gate_baseline.sh 自证：窗口下界 / rc=124 丢弃 / retain 只补缺 / 幂等 / 缺口 rc=1
#   T2 check_gate_timeouts.sh 自证：P6 覆盖 / P7 新鲜度 各有负控 + 正控
#   T3 真基线：形态合法 + **行数 == 门清单数**（覆盖锚点，本轮的核心数字）
#   T4 rc=124 端到端：某门只有「被砍断」的一行 ⇒ 基线保留旧值，绝不写 899
#   负控：N1 删门 ⇒ P6 必红；N2 造假「已完成」stamp ⇒ P7 必红；两者都有正控
# ═══════════════════════════════════════════════════════════════════════════
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT="$PWD"
TMP="${TMPDIR:-/tmp}/m400_baseline.$$"
rm -rf "$TMP"; mkdir -p "$TMP"
trap 'rm -rf "$TMP"' EXIT

pass=0; fail=0
ok()  { pass=$((pass+1)); echo "  ✅ $*"; }
bad() { fail=$((fail+1)); echo "  ❌ $*"; }

BASE="$ROOT/selfhost/gate_time_baseline.tsv"
GEN="$ROOT/selfhost/gate_time_baseline.sh"
REF="$ROOT/selfhost/refresh_gate_baseline.sh"
CHK="$ROOT/selfhost/check_gate_timeouts.sh"
./selfhost/run_gates.sh --list 2>/dev/null | grep -v '^[[:space:]]*$' | sort -u > "$TMP/gates.txt"
NG="$(grep -c . "$TMP/gates.txt" || true)"
NB="$(grep -vc '^#' "$BASE" || true)"

# ── T1 回灌器自证 ──────────────────────────────────────────────
if "$REF" --self-test > "$TMP/t1.log" 2>&1; then
    ok "T1 回灌器自证：$(grep -o 'refresh 自测：[0-9]*/[0-9]*' "$TMP/t1.log" | awk 'END{print}')"
else
    bad "T1 回灌器自证失败（见下）"; grep '❌' "$TMP/t1.log" | head -5 | sed 's/^/      /'
fi

# ── T2 超时守卫自证（P6/P7 的牙在自证里）──────────────────────
if "$CHK" --self-test > "$TMP/t2.log" 2>&1; then
    ok "T2 超时守卫自证：$(grep -o '自证：[0-9]* 通过 / [0-9]* 失败' "$TMP/t2.log" | awk 'END{print}')"
else
    bad "T2 超时守卫自证失败"; grep '❌' "$TMP/t2.log" | head -5 | sed 's/^/      /'
fi

# ── T2b 负控（M545 补）：把判据改哑一处 ⇒ --self-test 必须 rc=1 ────────────
#   为什么要有：改为 --no-selftest 之后，T2 成了「自证此刻是绿的」**唯一**见证
#   （8 个夹具此前每次调用都顺带跑一遍自证 —— 9 遍里的 8 遍就是这么来的）。
#   若 T2 这一行恒绿（自证被改哑 / st_fail 计数坏了），就再没人发现 ⇒ 当场做个
#   「改哑 ⇒ 必须红」的负控：把 NEAR_ON=1 改成 0（P2 贴上限永不再红）⇒ 自证的 S3 必须报红。
#   ⚠️ CHK 开头 cd $(dirname $0)/.. 且自证要 ./selfhost/run_gates.sh ⇒ 沙箱根 R 里放 selfhost 符号链接，
#      副本放在 R/sub/ 下（这样 cd .. 正好落在 R）。
NEGR="$TMP/negroot"; mkdir -p "$NEGR/sub"
ln -sfn "$ROOT/selfhost" "$NEGR/selfhost"
sed 's/^NEAR_ON=1$/NEAR_ON=0/' "$CHK" > "$NEGR/sub/check_gate_timeouts.sh"
if cmp -s "$CHK" "$NEGR/sub/check_gate_timeouts.sh"; then
    bad "T2b 前提缺失：NEAR_ON=1 的注入没命中（副本与原文件逐字节相同）"
elif bash "$NEGR/sub/check_gate_timeouts.sh" --self-test > "$TMP/t2b.log" 2>&1; then
    bad "T2b 负控失败：把 P2 关掉后自证仍 rc=0 ⇒ 自证恒绿，T2 的 ok 没牙"
elif grep -q 'S3 贴上限应判红' "$TMP/t2b.log"; then
    ok "T2b 负控：把 P2 关掉 ⇒ 自证 rc=1 且指名 S3（T2 的 ok 有牙，不是恒绿）"
else
    bad "T2b 自证 rc≠0 但不是 S3 报的红：$(grep '❌' "$TMP/t2b.log" | head -2 | tr '\n' ' ')"
fi

# ── T3 真基线：形态 + 覆盖锚点 ────────────────────────────────
if "$GEN" --check > "$TMP/t3.log" 2>&1; then
    ok "T3a 基线形态合法（$(grep -o '[0-9]* 行' "$TMP/t3.log" | head -1)）"
else
    bad "T3a 基线形态非法"; grep '❌' "$TMP/t3.log" | head -3 | sed 's/^/      /'
fi
if [ "$NG" = "$NB" ] && [ "$NG" -ge 250 ]; then
    ok "T3b 覆盖锚点：门清单 $NG 门 == 基线 $NB 行（且 ≥250，防提取器塌缩）"
else
    bad "T3b 覆盖不全：门清单 $NG / 基线 $NB（M400 前是 274/233 —— 41 门 P2 判不到）"
fi
# 前提自证：基线里每个门名都真在门清单里（反向包含，防「凑数补行」）
comm -13 "$TMP/gates.txt" <(awk -F'\t' '!/^#/{print $1}' "$BASE" | sort -u) > "$TMP/extra.txt"
[ ! -s "$TMP/extra.txt" ] && ok "T3c 前提自证：基线没有门清单以外的行（不是凑数）" \
                          || bad "T3c 基线含非门清单行：$(head -3 "$TMP/extra.txt" | tr '\n' ' ')"

# ── 负控用的夹具基底：真基线 + 「门清单里有、基线里还没行」的占位行 ─────────
#   为什么要这一步：本门自己也新增了门 —— **首次入册时它自己的基线行还不存在**。
#   若负控直接拿真基线当「期望绿」的对照，就会因为这个缺口先把绿判成红（首跑实测：
#   N1b/N2b/N2c/N3 四条全假红）。T3b 该判的是**真**覆盖，负控该判的是**判据本身**，两者分开。
cp "$BASE" "$TMP/full.tsv"
comm -23 "$TMP/gates.txt" <(awk -F'\t' '!/^#/{print $1}' "$BASE" | sort -u) > "$TMP/norow.txt"
while IFS= read -r g; do
    [ -n "$g" ] || continue
    printf '%s\t1\tOK\tsynthetic\n' "$g" >> "$TMP/full.tsv"
done < "$TMP/norow.txt"
[ -s "$TMP/norow.txt" ] && echo "  ℹ️  基线暂缺 $(grep -c . "$TMP/norow.txt") 门口（首次入册/待回灌）：$(head -3 "$TMP/norow.txt" | tr '\n' ' ')"

# ── T4 rc=124 端到端：砍断值不许进基线 ───────────────────────
#   夹具：旧基线 gX=100（retain 兜底），输入只有一行 gX FAIL 899 rc=124
printf '# old\ngX\t100\tOK\tseed\n' > "$TMP/old.tsv"
printf 'gX\tFAIL\t899\t124\n' > "$TMP/in.tsv"
if "$GEN" --from "$TMP/in.tsv" --label to124 --retain "$TMP/old.tsv" --out "$TMP/o1.tsv" > "$TMP/t4.log" 2>&1; then
    v="$(awk -F'\t' '$1=="gX"{print $2}' "$TMP/o1.tsv")"
    [ "$v" = 100 ] && ok "T4 rc=124 被丢：gX=100（retain 旧值，不是砍断值 899）" \
                   || bad "T4 gX=$v（应 100；899 说明砍断值被当成耗时）"
    # 负控：把丢弃关掉 ⇒ 必须变成 899（证明 T4 的红/绿来自这条排除，而不是碰巧）
    "$GEN" --from "$TMP/in.tsv" --label to124 --keep-timeout-rows --out "$TMP/o2.tsv" > /dev/null 2>&1
    v2="$(awk -F'\t' '$1=="gX"{print $2}' "$TMP/o2.tsv")"
    [ "$v2" = 899 ] && ok "T4b 负控：--keep-timeout-rows ⇒ gX=899（排除确实是起作用的那一步）" \
                    || bad "T4b 负控 gX=$v2（应 899）"
else
    bad "T4 生成器 rc≠0"; sed -n '1,3p' "$TMP/t4.log" | sed 's/^/      /'
fi

# ── T5 幂等：同输入两次生成，**数据行**逐字节相同 ──────────────
#   文件头含「生成时间」是设计（可追溯），所以只对数据行比对
#   ⚠️ 先证「两个文件都真生成了」—— 否则 cmp 两个缺失文件会**假绿**（首跑实测踩到）
"$GEN" --from "$TMP/in.tsv" --label idem --retain "$TMP/old.tsv" --out "$TMP/i1.tsv" > /dev/null 2>&1
sleep 1
"$GEN" --from "$TMP/in.tsv" --label idem --retain "$TMP/old.tsv" --out "$TMP/i2.tsv" > /dev/null 2>&1
if [ ! -s "$TMP/i1.tsv" ] || [ ! -s "$TMP/i2.tsv" ]; then
    bad "T5 前提缺失：生成物不存在（i1=$( [ -s "$TMP/i1.tsv" ] && echo 有 || echo 无) i2=$( [ -s "$TMP/i2.tsv" ] && echo 有 || echo 无)）"
elif cmp -s <(grep -v '^#' "$TMP/i1.tsv") <(grep -v '^#' "$TMP/i2.tsv"); then
    ok "T5 幂等：数据行逐字节相同（跨秒仍一致）"
else
    bad "T5 非幂等"
fi

# ── N1 P6 负控：删一门 ⇒ 必红且指名；正控：原样 ⇒ 绿 ─────────
awk -F'\t' '!/^#/ && $1!="check_defect_refs"{print}' "$TMP/full.tsv" > "$TMP/gap.tsv"
"$CHK" --no-selftest --baseline "$TMP/gap.tsv" --list-file "$TMP/gates.txt" --no-fresh > "$TMP/n1.log" 2>&1
rc=$?
if [ "$rc" = 1 ] && grep -qE '基线缺 [0-9]+ /' "$TMP/n1.log" && grep -q '· check_defect_refs' "$TMP/n1.log"; then
    ok "N1 负控：删掉 check_defect_refs ⇒ P6 判红且指名"
else
    bad "N1 负控失败 rc=$rc：$(grep '❌' "$TMP/n1.log" | head -2 | tr '\n' ' ')"
fi
# 前提自证：扰动真发生了（少了一行）
[ "$(grep -vc '^#' "$TMP/gap.tsv")" = "$(( $(grep -vc '^#' "$TMP/full.tsv") - 1 ))" ] && ok "N1 前提自证：夹具确实少了一行" \
                                                    || bad "N1 前提自证失败（夹具没少行，判据无效）"
"$CHK" --no-selftest --baseline "$TMP/full.tsv" --list-file "$TMP/gates.txt" --no-fresh > "$TMP/n1b.log" 2>&1
[ "$?" = 0 ] && ok "N1b 正控：完整基线 ⇒ P6 绿（红确实来自缺失）" || bad "N1b 正控失败：$(grep '❌' "$TMP/n1b.log" | head -1)"

# ── N2 P7 负控：造一个更新的「已完成且判绿」链 ⇒ 必红；正控：拿掉 ⇒ 绿 ─
mkdir -p "$TMP/md/shard-20991231-000000"
printf 'chain_ts=20991231-000000\nok=1\n' > "$TMP/md/shard-20991231-000000/CHAIN-COMPLETE.txt"
printf 'GATE-VERDICT=GREEN\n' > "$TMP/md/shard-20991231-000000/GATE-VERDICT"
printf 'gX\tOK\t5\t-\n' > "$TMP/md/shard-20991231-000000/shard1.times.tsv"
"$CHK" --no-selftest --baseline "$TMP/full.tsv" --list-file "$TMP/gates.txt" --measured-dir "$TMP/md" > "$TMP/n2.log" 2>&1
rc=$?
if [ "$rc" = 1 ] && grep -q '未回灌' "$TMP/n2.log" && grep -q '20991231-000000' "$TMP/n2.log"; then
    ok "N2 负控：有更新的已完成且判绿链未回灌 ⇒ P7 判红且指名链号"
else
    bad "N2 负控失败 rc=$rc：$(grep '❌' "$TMP/n2.log" | head -2 | tr '\n' ' ')"
fi
# 负控的负控：只有目录、**没有** CHAIN-COMPLETE.txt（= 正在跑的链）⇒ 不许判红
rm -f "$TMP/md/shard-20991231-000000/CHAIN-COMPLETE.txt"
"$CHK" --no-selftest --baseline "$TMP/full.tsv" --list-file "$TMP/gates.txt" --measured-dir "$TMP/md" > "$TMP/n2b.log" 2>&1
# 缺陷 862（M423 补4 · 2026-11-20）：本行原写作 `[ "$?" = 0 ] && ok || bad` 且失败时不打印任何证据。
#   病史：11-20 02:16 preflight 这一行判红（「未完成链被计入 ⇒ P7 会自激」），当天复跑 17/17 全绿 ⇒
#   **无法定性**：rc=1（P7 真有牙地误判）与 rc=3（前提不成立：注册源/基线/清单读不到）被并成一句话，
#   n2b.log 也没落盘，现场永久丢失。判据的失败必须说得出「哪一条、什么原因」——这是 M371 就立过的纪律。
rc=$?
if [ "$rc" = 0 ] && grep -q '没有已判绿的完成链' "$TMP/n2b.log"; then
    ok "N2b 未完成的链不计入（否则判据会读自己）· 绿的理由是「无已判绿链」而非别处"
elif [ "$rc" = 3 ]; then
    bad "N2b rc=3 前提不成立（不是 P7 有牙）：$(grep -E '前提不成立|❌' "$TMP/n2b.log" | head -1)"
elif [ "$rc" = 0 ]; then
    bad "N2b rc=0 但不是因为「无已判绿链」（判据的绿来路不明）：$(grep -E '没有|跳过|基线已回灌' "$TMP/n2b.log" | head -2 | tr '\n' ' ')"
else
    bad "N2b 未完成链被计入 ⇒ P7 会自激 rc=$rc：$(grep '❌' "$TMP/n2b.log" | head -2 | tr '\n' ' ')"
fi
# ── N2d 红链不算「该回灌的实测」（M400 首跑 r2 的锁死形态：红链永不发布 ⇒ 永不回灌）──
printf 'chain_ts=20991231-000000\nok=1\n' > "$TMP/md/shard-20991231-000000/CHAIN-COMPLETE.txt"
printf 'GATE-VERDICT=RED reason=no-go\n' > "$TMP/md/shard-20991231-000000/GATE-VERDICT"
"$CHK" --no-selftest --baseline "$TMP/full.tsv" --list-file "$TMP/gates.txt" --measured-dir "$TMP/md" > "$TMP/n2d.log" 2>&1
rc=$?
if [ "$rc" = 0 ] && grep -q '跳过 1 条已完成但未判绿' "$TMP/n2d.log"; then
    ok "N2d 负控：已完成但未判绿的链不要求回灌（链不会自锁死）"
else
    bad "N2d 红链被当成该回灌的实测 rc=$rc：$(grep '❌' "$TMP/n2d.log" | head -1)"
fi
# N2e 前提自证：同夹具改回 GREEN ⇒ 必须重新判红（证明 N2d 的绿确有来源）
printf 'GATE-VERDICT=GREEN\n' > "$TMP/md/shard-20991231-000000/GATE-VERDICT"
"$CHK" --no-selftest --baseline "$TMP/full.tsv" --list-file "$TMP/gates.txt" --measured-dir "$TMP/md" > "$TMP/n2e.log" 2>&1
[ "$?" = 1 ] && ok "N2e 前提自证：改回 GREEN ⇒ 重新判红（N2d 的绿来自 RED 标记）" \
             || bad "N2e 前提自证失败：改回 GREEN 仍绿 ⇒ N2d 不是由标记驱动"
rm -rf "$TMP/md"
"$CHK" --no-selftest --baseline "$TMP/full.tsv" --list-file "$TMP/gates.txt" --measured-dir "$TMP/md" > "$TMP/n2c.log" 2>&1
[ "$?" = 0 ] && ok "N2c 正控：目录不存在 ⇒ P7 只 ℹ️ 不判红（异机/CI 可用）" || bad "N2c 目录缺失时判红"

# ── N3 P7 与 P6 互不顶替：只关 P7，P6 仍要能红 ────────────────
"$CHK" --no-selftest --baseline "$TMP/gap.tsv" --list-file "$TMP/gates.txt" --no-fresh > "$TMP/n3.log" 2>&1
[ "$?" = 1 ] && grep -qE '基线缺 [0-9]+ /' "$TMP/n3.log" && ok "N3 判据隔离：--no-fresh 不影响 P6" \
                                                    || bad "N3 关掉 P7 后 P6 也没红（判据互相顶替）"

echo
echo "════════════════════════════════════"
echo "m400_baseline_feedback: pass=$pass fail=$fail（门清单 $NG / 基线 $NB）"
[ "$fail" -eq 0 ] || exit 1
exit 0
