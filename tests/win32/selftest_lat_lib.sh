#!/usr/bin/env bash
# ============================================================
# tests/win32/selftest_lat_lib.sh —— 量具自测：lat_lib 是否真的「取最好的一次」
# ------------------------------------------------------------
# 为什么要有它：W24b 把时延判据从「采一次」改成「k 次取最好」。这类改动最容易
#   悄悄放水（比如永远返回第一次、或把少成功/有坏响应的那次也当候选）。
#   本脚本用**假探针**构造已知答案的序列，断言 lat_best_of 的选择与判据结论都正确。
#   ⇒ 量具必须先自证，再拿来判代码（纪律见 handoff §4）。
# 退出码：0 全过 / 1 有断言失败 / 2 环境错
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
command -v awk >/dev/null 2>&1 || { echo "缺 awk（环境错）" >&2; exit 2; }
. tests/win32/lat_lib.sh

TMP="$(mktemp -d)"; trap 'rm -rf "$TMP"' EXIT
fail=0

# 构造「采样序列」：每次 mk_put <序号> <n> <ok> <bad> <p99> 写一个文件
mk_put() {
  printf 'N=%s elapsed=1.0s ok=%s bad=%s\nt_r1    n=%s p50=1 p90=2 p99=%s max=%s\n' \
    "$2" "$3" "$4" "$2" "$5" "$5" >"$TMP/seq.$1"
}
# 假探针：按 CNT 递增，返回对应序号的文件内容
fake_probe() {
  local cnt="$TMP/cnt" n
  n=$(( $(cat "$cnt" 2>/dev/null || echo 0) + 1 )); echo "$n" >"$cnt"
  cat "$TMP/seq.$n"
}
reset() { rm -f "$TMP/cnt" "$TMP"/seq.*; }
get() { printf '%s\n' "$1" | awk "/^$2 /{for(i=1;i<=NF;i++){n=split(\$i,a,\"=\");if(n==2&&a[1]==\"$3\"){print a[2];exit}}}"; }
check() {   # $1=标题 $2=实际 $3=期望
  if [ "$2" = "$3" ]; then echo "  ✅ $1（=$2）"; else echo "  ❌ $1：实际「$2」，期望「$3」"; fail=1; fi
}

echo "── 用例 1：1 慢 2 快 ⇒ 必须取到快的（300）────────────────"
reset; mk_put 1 700 700 0 1200; mk_put 2 700 700 0 300; mk_put 3 700 700 0 900
OUT="$(LAT_RANK_LINE=t_r1 LAT_RANK_FIELD=p99 lat_best_of 3 fake_probe 2>/dev/null)"
check "取到的 p99" "$(get "$OUT" t_r1 p99)" "300"

echo "── 用例 2：三次都慢 ⇒ 仍取 1200（判据因此判红，不放水）──"
reset; mk_put 1 700 700 0 1200; mk_put 2 700 700 0 1300; mk_put 3 700 700 0 1250
OUT="$(LAT_RANK_LINE=t_r1 LAT_RANK_FIELD=p99 lat_best_of 3 fake_probe 2>/dev/null)"
check "取到的 p99" "$(get "$OUT" t_r1 p99)" "1200"
P99="$(get "$OUT" t_r1 p99)"
if [ "${P99:-9999}" -ge 500 ]; then echo "  ✅ 判据结论：红（${P99}ms ≥ 500ms）"; else echo "  ❌ 判据结论：绿，但应红"; fail=1; fi

echo "── 用例 3：少成功（ok<n）那次 p99 更低 ⇒ 不得入选 ────────"
reset; mk_put 1 700 650 0 100; mk_put 2 700 700 0 800; mk_put 3 700 700 0 900
OUT="$(LAT_RANK_LINE=t_r1 LAT_RANK_FIELD=p99 lat_best_of 3 fake_probe 2>/dev/null)"
check "取到的 p99（应来自 ok=700 的采样）" "$(get "$OUT" t_r1 p99)" "800"

echo "── 用例 4：bad>0 那次 p99 更低 ⇒ 同样不得入选 ────────────"
reset; mk_put 1 700 700 5 100; mk_put 2 700 700 0 700; mk_put 3 700 700 0 950
OUT="$(LAT_RANK_LINE=t_r1 LAT_RANK_FIELD=p99 lat_best_of 3 fake_probe 2>/dev/null)"
check "取到的 p99（应来自 bad=0 的采样）" "$(get "$OUT" t_r1 p99)" "700"

echo "── 用例 5：探针缺目标行 ⇒ 该次不作候选（v=999999）────────"
reset
printf 'N=700 elapsed=1s ok=700 bad=0\n' >"$TMP/seq.1"
mk_put 2 700 700 0 640
OUT="$(LAT_RANK_LINE=t_r1 LAT_RANK_FIELD=p99 lat_best_of 2 fake_probe 2>/dev/null)"
check "取到的 p99" "$(get "$OUT" t_r1 p99)" "640"

echo "── 用例 6：全都不含目标行 ⇒ 返回不可用值，判据必红 ────────"
reset
printf 'N=700 elapsed=1s ok=700 bad=0\n' >"$TMP/seq.1"
printf 'N=700 elapsed=1s ok=700 bad=0\n' >"$TMP/seq.2"
OUT="$(LAT_RANK_LINE=t_r1 LAT_RANK_FIELD=p99 lat_best_of 2 fake_probe 2>/dev/null)"
V="$(get "$OUT" t_r1 p99)"
check "取到的 p99" "${V:-999999}" "999999"

# ── lat_rel_verdict（W29）：相对判据的三值裁决 ──────────────
# 为什么也要自证：这是本轮把 ⑨⑩⑪⑫ 的绝对门槛换成相对判据的**依据**，
# 若它会把「负控没变差」判成绿，就等于把 4 道门一起放空。
rcv() { lat_rel_verdict "$@" >/dev/null 2>&1; echo $?; }

echo "── 用例 7：正控 500 / 负控 1200（2.4×）⇒ 相对达标（rc=0）──"
check "rc" "$(rcv T 500 1200)" "0"

echo "── 用例 8：正控 5000 / 负控 6000（1.2×）⇒ 本机不可判（rc=2）"
check "rc" "$(rcv T 5000 6000)" "2"

echo "── 用例 9：正控缺失 ⇒ rc=2（不得当成「绿」）──────────────"
check "rc" "$(rcv T '' 9000)" "2"

echo "── 用例 10：负控缺失 ⇒ rc=2 ───────────────────────────────"
check "rc" "$(rcv T 800 '')" "2"

echo "── 用例 11：边界 800 / 1200（正好 150%）⇒ rc=0 ────────────"
check "rc" "$(rcv T 800 1200)" "0"

echo "── 用例 12：边界 801 / 1201（149%）⇒ rc=2 ─────────────────"
check "rc" "$(rcv T 801 1201)" "2"

echo "── 用例 13：真回归形态（正控=负控）⇒ rc=2，绝不判绿 ──────"
check "rc" "$(rcv T 3000 3000)" "2"

# ── lat_rel_verdict_steal（M544 轮6 方案A）：steal 闸的同轮自基准 ──────
# 判据改了就必须证明「该红的还红、该绿的才绿」：
#   · steal <5% 必须走原主档（不放宽）；steal ≥5% 只换尺子（同一条 1.5×）
#   · 高 steal + 自基准档不达标 ⇒ 仍 rc=2（不是「高 steal 就绿」）
#   · 自基准档缺数据 ⇒ rc=2（不得拿空值当绿）
rcvs() { lat_rel_verdict_steal "$@" >/dev/null 2>&1; echo $?; }
modev() { LAT_VERDICT_MODE=; lat_rel_verdict_steal "$@" >/dev/null 2>&1; echo "$LAT_VERDICT_MODE"; }

echo "── 用例 14：steal=0 走主档 500/1200 ⇒ rc=0（mode=ABS）────"
check "rc" "$(rcvs T 500 1200 150 0 5000 6000)" "0"
check "mode" "$(modev T 500 1200 150 0 5000 6000)" "ABS"

echo "── 用例 15：steal=4 边界仍走主档；主档 1.2× ⇒ rc=2 ────────"
check "rc" "$(rcvs T 5000 6000 150 4 '' '')" "2"
check "mode" "$(modev T 500 1200 150 4 '' '')" "ABS"

echo "── 用例 16：steal=5 边界 ⇒ 走自基准档（mode=REL）──────────"
check "mode" "$(modev T 8803 7086 150 5 72 2963)" "REL"
check "rc"   "$(rcvs T 8803 7086 150 5 72 2963)" "0"

echo "── 用例 17：steal=10 recheck5 实数（主档不成立）+ 自基准 41× ⇒ rc=0 ──"
check "rc" "$(rcvs 'W20 2000 档' 8803 7086 150 10 72 2963)" "0"

echo "── 用例 18：steal=10 但自基准档 1.2× ⇒ rc=2（不放绿）──────"
check "rc" "$(rcvs T 8803 7086 150 10 5000 6000)" "2"

echo "── 用例 19：steal=10 自基准档缺数据 ⇒ rc=2（不得当绿）──────"
check "rc" "$(rcvs T 8803 7086 150 10 '' '')" "2"
check "rc" "$(rcvs T 8803 7086 150 10 0 9000)" "2"

echo "── 用例 20：steal=10 自基准档真回归（100/100）⇒ rc=2 ───────"
check "rc" "$(rcvs T 8803 7086 150 10 100 100)" "2"

echo "── 用例 21：steal=10 自基准档边界（800/1200）⇒ rc=0；801/1201⇒rc=2 ──"
check "rc" "$(rcvs T 8803 7086 150 10 800 1200)" "0"
check "rc" "$(rcvs T 8803 7086 150 10 801 1201)" "2"

echo "── 用例 22：steal 非数字/缺失 ⇒ 当 0 走主档（不静默走 REL）──"
check "mode" "$(modev T 500 1200 150 '' 72 2963)" "ABS"

echo
if [ "$fail" = 0 ]; then echo "selftest_lat_lib: ALL PASS"; else echo "selftest_lat_lib: FAILED"; fi
exit "$fail"
