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
# 用法：bash selfhost/check_m518_win32_gates.sh [--self-test]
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
  rm -rf "$T"
  echo "自证：通过 $P · 失败 $F"
  if [ "$F" = 0 ]; then echo "M518-SELFTEST-OK"; exit 0; fi
  exit 1
}

if [ "${1:-}" = "--self-test" ]; then selftest; fi

# 门级互斥（M276）：人工单跑撞全量门时 rc=2 响亮退出；上层已持锁则短路
. "$HERE/gate_lock.sh"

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
echo "═══ M518 · Windows 轨聚合门（tests/win32/run_all.sh · $EXPECT_SUBGATES 子门 − $(echo $EXCLUDED | wc -w) 排除台账）═══"
echo "排除台账（未进链 · 记账）：${EXCLUDED:-（无 · M547 已清空）}"
echo "   理由见 selfhost/check_m518_win32_gates.sh 顶部 · /data/autodrive/M518-PLAN.md"
t0=$SECONDS
RUN_ALL_SKIP="$EXCLUDED" bash tests/win32/run_all.sh 2>&1 | tee "$LOG"
rr=${PIPESTATUS[0]}
el=$((SECONDS - t0))
echo "── run_all rc=$rr · 用时 ${el}s ──"
judge "$LOG"; jr=$?
case "$jr" in
  0) echo "M518-WIN32-GATES PASS（绿 $(grep -c '^SUBRESULT .*=OK rc=0$' "$LOG") · 跳过 $(grep -c '^SUBRESULT .*=SKIP rc=-$' "$LOG")（排除台账）· 红 0 · 环境错 0 · ${el}s）"; exit 0 ;;
  1) echo "M518-WIN32-GATES VERIFY-FAIL（红子门见上）"; exit 1 ;;
  2) echo "M518-WIN32-GATES ENV-UNJUDGED（有子门 rc=2 本机不可判 —— 不记红，也绝不冒充绿）"; exit 2 ;;
  *) echo "M518-WIN32-GATES PREMISE-FAIL（台账不成立，见上）"; exit 2 ;;
esac
