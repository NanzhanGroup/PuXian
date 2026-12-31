#!/usr/bin/env bash
# ============================================================
# selfhost/check_m518_win32_gates.sh —— M518 门：Windows 轨聚合进发布链
# ------------------------------------------------------------
# 为什么有它（M518-PLAN.md）：
#   grep -icE "win32|w25|wine" selfhost/gates.registry.sh → 0
#   ⇒ 主链「378/378 绿」只证明 Linux 轨；tests/win32/run_all.sh 的 24 条子门命令没人跑。
#   M518 走方案 B：run_all.sh 作为**一条聚合门**进链，内部展开；失败时把子门名带回来
#   （run_all.sh 每个子门打一行 `SUBRESULT <name>=OK|FAIL|ENV|SKIP rc=N`）。
#
# 判据：
#   P1 台账完整：SUBRESULT 行数 == EXPECT_SUBGATES（run_all.sh 的 gate 命令数；改 run_all.sh 要同步）
#   P2 红 0：rc=1 才算红 —— 子门 rc=2 记 ENV-UNJUDGED，**不记红，也绝不冒充绿**（本门 rc=2）
#   P3 跳过集 == EXCLUDED 台账（多一个少一个都判红 —— 防 run_all.sh 改名后静默跳过）
#   P4 正控：绿 = EXPECT_SUBGATES − |EXCLUDED|，跳过 = |EXCLUDED| ⇒ rc=0（M519 起按 EXCLUDED 动态算）
# 负控（--self-test 夹具 + 端到端见 M518-PLAN §八）：
#   任一子门 FAIL ⇒ rc=1 且输出里带子门名（`❌ 红子门：<name>(rc=N)`）。
#
# 排除台账（未进链 · **0 门** · M547 清空）：
#   M547（2026-12-31）：run_w21_kinds / run_w22_route 收编进链（EXCLUDED 清空 ⇒ 26 子门全跑）。
#   它们此前被排是因为 700 并发正控 ok<700 ⇒ rc=2（ENV）；M546 已把两门判据订正为
#   「合法拒绝三条件（拒绝形态 + 被拒≤256 + 服务端 accept-reject-queue-full 日志）」
#   + W21 接 steal 同轮自基准（门槛仍 1.5×）⇒ 单跑 rc=0。
#   （M519 已把 run_w43_storm / run_w32_pkg 收进链：负控走 Toolhelp32 的 pxkill.exe、
#     门内自给临时包 + 负控常跑 + 内容判据自证。）
#
# 用法：bash selfhost/check_m518_win32_gates.sh [--group all|func|lat] [--self-test]
#   M548 拆两组（用户 2026-12-31 11:53 令）：
#     --group lat  → 门 m518_win32_gates（独占串行 · 时延/并发 12 子门）
#     --group func → 门 m518_win32_func （并行分片 · 功能/静态 14 子门）
#     --group all  → 全部 26 子门（人工单跑）
#   两组共用 tests/win32/run_all.sh 同一份清单（那边用 RUN_ALL_ONLY 选子集）。
# 退出码：0 = 全绿 · 1 = 有红子门（打印子门名）· 2 = ENV-UNJUDGED / 前提或台账不成立
# ============================================================
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
cd "$ROOT" || exit 2

# M547（2026-12-31）：排除台账清空 —— run_w21_kinds / run_w22_route 已收编进链
#   （M546 判据订正后两门单跑 rc=0：dy 实测 W21 155s · W22-route 40s）。
EXCLUDED=""
EXPECT_SUBGATES=26

# ── M548（2026-12-31 用户令「拆 M518」）：26 子门拆两组 ────────────────────────
#   FUNC = 功能/静态 14 门 → 并行分片车道（门 m518_win32_func）—— 不判时延，卡在负载下判据也成立
#   LAT  = 时延/并发正控 12 门 → 留独占串行（门 m518_win32_gates）—— 判据前提「宿主空闲 + 独占 podman」
#   分组依据（逐门核过脚本判据）：LAT = 用 lat_lib/env_steal 自基准的 9 门（run_w19_evloop run_w20_pool
#     run_w21_kinds run_w22_route run_w22_tls run_w23_vhost run_w23_mw run_w24_stall run_w40_accept）
#     + w14_coop 2 门（gc_ms 时延正/负控）+ run_w18_epcap（700 并发唤醒）；其余 14 门只判对拍/产物/静态。
#   ⚠ 两组必须「不交 + 合起来正好 26 门」—— premise_group() 当场对账（缺一门/重一门/拼错都 rc=2）。
FUNC="lat_lib_selftest retry_selftest win32_diff run_w12_lock run_w19_fdidx run_w25_quic run_w32_pkg run_w37_enc run_w38_iocp run_w41_binprov run_w43_storm run_w5x_h2 run_w62_conscp run_w63_fmtparse"
LAT="w14_coop_linux w14_coop_win run_w18_epcap run_w19_evloop run_w20_pool run_w21_kinds run_w22_tls run_w22_route run_w23_vhost run_w23_mw run_w24_stall run_w40_accept"
GROUP=all
if [ "${1:-}" = "--group" ]; then GROUP="${2:-deep}"; fi

# ── judge <ledger file> ─────────────────────────────────────
#   0 全绿（绿 EXPECT_SUBGATES−|EXCLUDED| + 跳过 |EXCLUDED|）· 1 红子门（打印名）· 2 ENV-UNJUDGED（打印名）· 3 台账不成立
judge() {
  local f="$1" ok fail env skip total got want
  ok=$(grep -c '^SUBRESULT .*=OK rc=0$' "$f" 2>/dev/null || true)
  fail=$(grep -c '^SUBRESULT .*=FAIL rc=' "$f" 2>/dev/null || true)
  env=$(grep -c '^SUBRESULT .*=ENV rc=2$' "$f" 2>/dev/null || true)
  skip=$(grep -c '^SUBRESULT .*=SKIP rc=-$' "$f" 2>/dev/null || true)
  total=$((ok + fail + env + skip))
  echo "  子门台账：绿 $ok · 红 $fail · 环境错 $env · 跳过 $skip · 合计 $total（应 $EXPECT_SUBGATES）"
  if [ "$fail" -gt 0 ]; then
    echo "  ❌ 红子门：$(grep '^SUBRESULT .*=FAIL rc=' "$f" | sed -n 's/^SUBRESULT \([^=]*\)=FAIL rc=\(.*\)/\1(rc=\2)/p' | tr '\n' ' ')"
    return 1
  fi
  if [ "$env" -gt 0 ]; then
    echo "  ⚠ ENV-UNJUDGED 子门：$(grep '^SUBRESULT .*=ENV rc=2$' "$f" | sed -n 's/^SUBRESULT \([^=]*\)=ENV rc=2$/\1/p' | tr '\n' ' ')"
    return 2
  fi
  if [ "$total" != "$EXPECT_SUBGATES" ]; then
    echo "  ❌ 台账不完整：$total 条 SUBRESULT（应 $EXPECT_SUBGATES）—— run_all.sh 未跑完 / 子门数变了"
    return 3
  fi
  want=$(for g in $EXCLUDED; do echo "$g"; done | sort | tr '\n' ' ')
  got=$(grep '^SUBRESULT .*=SKIP rc=-$' "$f" | sed -n 's/^SUBRESULT \([^=]*\)=SKIP rc=-$/\1/p' | sort | tr '\n' ' ')
  if [ "$got" != "$want" ]; then
    echo "  ❌ 跳过集不符：得到 [$got] 应为 [$want]"
    return 3
  fi
  return 0
}

# ── judge_set <ledger> <期望名单> ──────────────────────────
#   M548 分组判：名单里每一门必须**恰好一条 OK rc=0 台账**，且台账里没有名单外的行
#   0 全绿 · 1 有红 · 2 有 ENV · 3 台账不成立（缺门/多门/重复）
judge_set() {
  local f="$1" want="$2" g c n total fail env
  fail=$(grep -c '^SUBRESULT .*=FAIL rc=' "$f" 2>/dev/null || true)
  env=$(grep -c '^SUBRESULT .*=ENV rc=2$' "$f" 2>/dev/null || true)
  n=$(echo $want | wc -w)
  total=$(grep -c '^SUBRESULT ' "$f" 2>/dev/null || true)
  echo "  子门台账：本组 $n 门 · 实收 $total 条（红 $fail · 环境错 $env）"
  if [ "$fail" -gt 0 ]; then
    echo "  ❌ 红子门：$(grep '^SUBRESULT .*=FAIL rc=' "$f" | sed -n 's/^SUBRESULT \([^=]*\)=FAIL rc=\(.*\)/\1(rc=\2)/p' | tr '\n' ' ')"
    return 1
  fi
  if [ "$env" -gt 0 ]; then
    echo "  ⚠ ENV-UNJUDGED 子门：$(grep '^SUBRESULT .*=ENV rc=2$' "$f" | sed -n 's/^SUBRESULT \([^=]*\)=ENV rc=2$/\1/p' | tr '\n' ' ')"
    return 2
  fi
  for g in $want; do
    c=$(grep -c "^SUBRESULT $g=OK rc=0\$" "$f" 2>/dev/null || true)
    [ "$c" = 1 ] || { echo "  ❌ 本组子门 $g 的 OK 台账 $c 条（应恰好 1 条）—— 缺跑/重复/名字拼错"; return 3; }
  done
  [ "$total" = "$n" ] || { echo "  ❌ 台账 $total 条 ≠ 本组 $n 门（有名单外的行）"; return 3; }
  return 0
}

# ── premise_group ───────────────────────────────────────────
#   M548 拆组前提：GROUP 合法 · FUNC+LAT 不交 · 并起来正好覆盖 run_all.sh 全部 gate 命令 · 名字都是真子门
premise_group() {
  local total want g
  case "$GROUP" in all|func|lat) ;; *) echo "❌ --group 只认 all|func|lat（得到「$GROUP」）" >&2; return 2 ;; esac
  total=$(grep -cE '^[[:space:]]*gate[[:space:]]' tests/win32/run_all.sh || true)
  want=$(( $(echo $FUNC | wc -w) + $(echo $LAT | wc -w) ))
  if [ "$total" != "$want" ]; then
    echo "❌ 拆组前提不成立：run_all.sh $total 条 gate 命令 ≠ FUNC+LAT $want 门（有子门掉队或重复）" >&2; return 2
  fi
  for g in $FUNC $LAT; do
    grep -qE "^[[:space:]]*gate[[:space:]]+$g([[:space:]]|$)" tests/win32/run_all.sh || {
      echo "❌ 分组名 $g 不是 run_all.sh 的子门（拼错 ⇒ 静默漏跑）" >&2; return 2; }
  done
  for g in $FUNC; do
    case " $LAT " in *" $g "*) echo "❌ 子门 $g 同时出现在 FUNC 与 LAT" >&2; return 2 ;; esac
  done
  return 0
}

selftest() {
  local P=0 F=0 T out r
  T=$(mktemp -d /tmp/m518_selftest.XXXXXX) || exit 2
  ck() { if [ "$2" = "$3" ]; then echo "  ✅ $1（$2）"; P=$((P + 1)); else echo "  ❌ $1：期望 $3 得到 $2"; F=$((F + 1)); fi; }
  mkledger() {   # $1=out $2=mutation(none|fail|env|drop|skipone|skipswap)
    local out="$1" g ng
    : > "$out"
    for g in $EXCLUDED; do printf 'SUBRESULT %s=SKIP rc=-\n' "$g" >> "$out"; done
    ng=$((EXPECT_SUBGATES - $(echo $EXCLUDED | wc -w)))
    for g in $(seq -w 1 "$ng"); do printf 'SUBRESULT g%s=OK rc=0\n' "$g" >> "$out"; done
    case "${2:-none}" in
      fail)     sed -i 's/^SUBRESULT g01=OK rc=0$/SUBRESULT g01=FAIL rc=1/' "$out" ;;
      env)      sed -i 's/^SUBRESULT g01=OK rc=0$/SUBRESULT g01=ENV rc=2/' "$out" ;;
      drop)     sed -i '$d' "$out" ;;
      skipone)  sed -i 's/^SUBRESULT g02=OK rc=0$/SUBRESULT g02=SKIP rc=-/' "$out" ;;
      skipswap) if [ -n "$EXCLUDED" ]; then
                  sed -i 's/^SUBRESULT run_w21_kinds=SKIP rc=-$/SUBRESULT run_w21_kinds=OK rc=0/' "$out"
                else
                  # M547 空排除集：往台账里塞一条 SKIP（应跳 0 门却跳了 1 门）⇒ 仍须 rc=3
                  sed -i 's/^SUBRESULT g02=OK rc=0$/SUBRESULT g02=SKIP rc=-/' "$out"
                fi ;;
    esac
  }
  echo "=== M518 自证（judge 判据 + 前提） ==="
  mkledger "$T/a" none;     out=$(judge "$T/a"); r=$?; ck "正控：$((EXPECT_SUBGATES - $(echo $EXCLUDED | wc -w))) 绿 + $(echo $EXCLUDED | wc -w) 跳过 ⇒ 0" "$r" 0
  mkledger "$T/b" fail;     out=$(judge "$T/b"); r=$?; ck "负控：一个 FAIL ⇒ 1" "$r" 1
  case "$out" in *"g01(rc=1)"*) ck "负控：输出含红子门名 g01(rc=1)" yes yes ;; *) ck "负控：输出含红子门名 g01(rc=1)" "$out" "含 g01(rc=1)" ;; esac
  mkledger "$T/c" env;      out=$(judge "$T/c"); r=$?; ck "ENV 子门 ⇒ rc=2（不记红也不冒充绿）" "$r" 2
  mkledger "$T/d" drop;     out=$(judge "$T/d"); r=$?; ck "台账缺一行 ⇒ 3" "$r" 3
  mkledger "$T/e" skipone;  out=$(judge "$T/e"); r=$?; ck "多跳过一门 ⇒ 3" "$r" 3
  mkledger "$T/f" skipswap; out=$(judge "$T/f"); r=$?; ck "跳过集被改 ⇒ 3" "$r" 3
  local n g miss=""
  n=$(grep -cE '^[[:space:]]*gate[[:space:]]' tests/win32/run_all.sh || true)
  ck "前提：run_all.sh gate 命令数 == EXPECT_SUBGATES" "$n" "$EXPECT_SUBGATES"
  for g in $EXCLUDED; do grep -qE "^[[:space:]]*gate[[:space:]]+$g[[:space:]]" tests/win32/run_all.sh || miss="$miss $g"; done
  ck "前提：EXCLUDED 都在 run_all.sh 里" "${miss:-none}" "none"
  # ── M548：分组判据（judge_set）+ 拆组前提（FUNC/LAT 覆盖 26 门且不交）──
  printf 'SUBRESULT g1=OK rc=0\nSUBRESULT g2=OK rc=0\n' > "$T/gs_ok"
  out=$(judge_set "$T/gs_ok" "g1 g2"); r=$?; ck "分组正控：2 门各 1 条 OK ⇒ 0" "$r" 0
  printf 'SUBRESULT g1=OK rc=0\n' > "$T/gs_miss"
  out=$(judge_set "$T/gs_miss" "g1 g2"); r=$?; ck "分组负控：缺一门 ⇒ 3" "$r" 3
  printf 'SUBRESULT g1=OK rc=0\nSUBRESULT g2=OK rc=0\nSUBRESULT g3=OK rc=0\n' > "$T/gs_extra"
  out=$(judge_set "$T/gs_extra" "g1 g2"); r=$?; ck "分组负控：名单外多一行 ⇒ 3" "$r" 3
  printf 'SUBRESULT g1=OK rc=0\nSUBRESULT g2=FAIL rc=1\n' > "$T/gs_fail"
  out=$(judge_set "$T/gs_fail" "g1 g2"); r=$?; ck "分组负控：有红 ⇒ 1" "$r" 1
  printf 'SUBRESULT g1=OK rc=0\nSUBRESULT g2=ENV rc=2\n' > "$T/gs_env"
  out=$(judge_set "$T/gs_env" "g1 g2"); r=$?; ck "分组负控：有 ENV ⇒ 2" "$r" 2
  local gf="$FUNC" gl="$LAT" gg="$GROUP"
  GROUP=lat; premise_group >/dev/null 2>&1; r=$?; ck "拆组前提：FUNC+LAT 覆盖 run_all.sh 全部子门且不交 ⇒ 0" "$r" 0
  FUNC="$FUNC g1"; premise_group >/dev/null 2>&1; r=$?; ck "拆组负控：多登记一门（覆盖不了 26）⇒ 2" "$r" 2
  FUNC="$(echo "$gf" | sed 's/run_w63_fmtparse/run_w40_accept/')"; premise_group >/dev/null 2>&1; r=$?; ck "拆组负控：FUNC 与 LAT 重叠（门数不变）⇒ 2" "$r" 2
  FUNC="$(echo "$gf" | sed 's/run_w63_fmtparse/run_w63_fmtparseX/')"; premise_group >/dev/null 2>&1; r=$?; ck "拆组负控：名字拼错 ⇒ 2" "$r" 2
  FUNC="$gf"; GROUP=bogus; premise_group >/dev/null 2>&1; r=$?; ck "拆组负控：--group 非法值 ⇒ 2" "$r" 2
  FUNC="$gf"; LAT="$gl"; GROUP="$gg"
  rm -rf "$T"
  echo "自证：通过 $P · 失败 $F"
  if [ "$F" = 0 ]; then echo "M518-SELFTEST-OK"; exit 0; fi
  exit 1
}

if [ "${1:-}" = "--self-test" ]; then selftest; fi

# 门级互斥（M276）：人工单跑撞全量门时 rc=2 响亮退出；上层已持锁则短路
. "$HERE/gate_lock.sh"

# M548：分组前提（组名合法 · FUNC+LAT 不交且并起来覆盖 run_all.sh 全部子门 · 每个名字都是真子门）
premise_group || exit 2

# 前提：EXPECT_SUBGATES 与 run_all.sh 的 gate 命令数一致；EXCLUDED 都是真实子门名
n_gate=$(grep -cE '^[[:space:]]*gate[[:space:]]' tests/win32/run_all.sh || true)
if [ "$n_gate" != "$EXPECT_SUBGATES" ]; then
  echo "❌ 前提不成立：tests/win32/run_all.sh 有 $n_gate 条 gate 命令 ≠ EXPECT_SUBGATES=$EXPECT_SUBGATES" >&2
  exit 2
fi
for g in $EXCLUDED; do
  grep -qE "^[[:space:]]*gate[[:space:]]+$g[[:space:]]" tests/win32/run_all.sh || {
    echo "❌ 排除台账里的 $g 不是 run_all.sh 的子门名（拼错 ⇒ 静默失效）" >&2; exit 2; }
done

LOG="$(mktemp /tmp/m518_win32_gates.XXXXXX)" || exit 2
trap 'rm -f "$LOG"' EXIT
SEL=""; TAG=""
case "$GROUP" in
  func) SEL="$FUNC"; TAG=" · m518_win32_func 功能/静态 组" ;;
  lat)  SEL="$LAT";  TAG=" · m518_win32_gates 时延/并发 组" ;;
esac
t0=$SECONDS
if [ -n "$SEL" ]; then
  echo "═══ M518 · Windows 轨聚合门$TAG（$(echo $SEL | wc -w) 子门 · RUN_ALL_ONLY 选子集）═══"
  echo "   分组理由见 selfhost/check_m518_win32_gates.sh 顶部（M548 拆组）"
  RUN_ALL_ONLY="$SEL" bash tests/win32/run_all.sh 2>&1 | tee "$LOG"
  rr=${PIPESTATUS[0]}
  el=$((SECONDS - t0))
  echo "── run_all rc=$rr · 用时 ${el}s ──"
  judge_set "$LOG" "$SEL"; jr=$?
else
  echo "═══ M518 · Windows 轨聚合门（tests/win32/run_all.sh · $EXPECT_SUBGATES 子门 − $(echo $EXCLUDED | wc -w) 排除台账）═══"
  echo "排除台账（未进链 · 记账）：${EXCLUDED:-（无 · M547 已清空）}"
  echo "   理由见 selfhost/check_m518_win32_gates.sh 顶部 · /data/autodrive/M518-PLAN.md"
  RUN_ALL_SKIP="$EXCLUDED" bash tests/win32/run_all.sh 2>&1 | tee "$LOG"
  rr=${PIPESTATUS[0]}
  el=$((SECONDS - t0))
  echo "── run_all rc=$rr · 用时 ${el}s ──"
  judge "$LOG"; jr=$?
fi
case "$jr" in
  0) if [ -n "$SEL" ]; then
       echo "M518-WIN32-GATES[$GROUP] PASS（绿 $(grep -c '^SUBRESULT .*=OK rc=0$' "$LOG") · 红 0 · 环境错 0 · ${el}s）"
     else
       echo "M518-WIN32-GATES PASS（绿 $(grep -c '^SUBRESULT .*=OK rc=0$' "$LOG") · 跳过 $(grep -c '^SUBRESULT .*=SKIP rc=-$' "$LOG")（排除台账）· 红 0 · 环境错 0 · ${el}s）"
     fi
     exit 0 ;;
  1) echo "M518-WIN32-GATES VERIFY-FAIL（红子门见上）"; exit 1 ;;
  2) echo "M518-WIN32-GATES ENV-UNJUDGED（有子门 rc=2 本机不可判 —— 不记红，也绝不冒充绿）"; exit 2 ;;
  *) echo "M518-WIN32-GATES PREMISE-FAIL（台账不成立，见上）"; exit 2 ;;
esac
