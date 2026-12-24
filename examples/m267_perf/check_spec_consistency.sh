#!/usr/bin/env bash
# ══════════════════════════════════════════════════════════════
# examples/m267_perf/check_spec_consistency.sh
#   —— 自校验《性能基线 v2 指标口径》(docs/PERF_BASELINE_METRICS_SPEC.md)
#      的「SPEC-PARAMS」声明与既有脚本 / 基线表 / 门注册 / 实机环境是否一致。
#
# 目的（任务 #166/t1）：口径说明必须能**机器核对**，不能只是"人读着像"。
#   判定：全部一致 ⇒ 输出 SPEC-CONSISTENCY-OK 且 rc=0；任一不符 ⇒ rc=1。
# 只读：不修改任何被检文件。
# ══════════════════════════════════════════════════════════════
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
SPEC="${SPEC_FILE:-$ROOT/docs/PERF_BASELINE_METRICS_SPEC.md}"   # SPEC_FILE 可覆盖（负控自测用）
VERIFY="$ROOT/examples/m267_perf/verify.sh"
BASELINES="${M267_BASELINES:-$ROOT/examples/m267_perf/baselines}"     # ⭐ M305：环境感知档目录（每机一档）· M267_BASELINES 供 --neg 负控指沙箱
REG="$ROOT/selfhost/gates.registry.sh"
PX="$ROOT/tools/px"
# machine_sig() 与 verify.sh 共用**同一份实现**（避免“同一条语义两份实现”）
. "$ROOT/examples/m267_perf/machine_sig.sh" || { echo "❌ 缺 machine_sig.sh"; exit 2; }

PASS=0; FAIL=0
ok()  { echo "  ✅ $*"; PASS=$((PASS+1)); }
bad() { echo "  ❌ $*"; FAIL=$((FAIL+1)); }
eq()  { # $1=项 $2=声明 $3=实际
  if [ "$2" = "$3" ]; then ok "$1 = $3（声明=$2）"; else bad "$1 不一致：声明=[$2] 实际=[$3]"; fi
}

echo "══ 口径一致性自校验 ══  spec=$SPEC"

[ -f "$SPEC" ] || { echo "❌ 缺 spec"; exit 2; }
[ -f "$VERIFY" ] || { echo "❌ 缺 verify.sh"; exit 2; }
[ -d "$BASELINES" ] || { echo "❌ 缺 baselines/ 目录（M305 环境感知档）"; exit 2; }
[ -f "$REG" ] || { echo "❌ 缺 gates.registry.sh"; exit 2; }

# ── [D] 判据负控自测（--neg · M537 轮9）──────────────────────────
#   为什么有：M537 轮9 把 [D] 的两条判据按用户拍板改写（CPU 型号归一化比 / 工具链降记录项），
#   必须自证「改完仍带牙、且放掉的确实是该放的那条」。
#   做法：造一份本机签名的临时档（真档拷贝 + 改 machine-sig / 生成机 / 工具链），
#   用 M267_BASELINES 指过去跑本脚本，逐例断言 rc；P1 是前提自证（沙箱本身能绿）。
if [ "${1:-}" = "--neg" ]; then
  SIG0=$(machine_sig); RAW0=$(machine_model)
  T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT
  SRC_TSV="$ROOT/examples/m267_perf/baselines/intel-xeon-e5-2682-v4.tsv"
  mk() { # $1=子目录名 $2=生成机型号串 $3=工具链版本 → 回显沙箱根
    local d="$T/$1"; mkdir -p "$d/baselines"
    awk -v sig="$SIG0" -v model="$2" -v pv="$3" '
      /^# machine-sig: /{print "# machine-sig: " sig; next}
      /^# 生成机：/{print "# 生成机：testhost · " model " · 8 核 · gcc 11.5.0 · Test Linux"; next}
      /^# 工具链：/{print "# 工具链：px " pv; next}
      {print}' "$SRC_TSV" > "$d/baselines/$SIG0.tsv"
    printf '%s' "$d"
  }
  nP=0; nF=0
  run() { # $1=标签 $2=期望rc $3=沙箱根
    local out rc
    out=$(M267_BASELINES="$3/baselines" bash "$0" 2>&1); rc=$?
    if [ "$rc" = "$2" ]; then echo "  ✅ $1（rc=$rc 期望=$2）"; nP=$((nP+1))
    else echo "  ❌ $1（rc=$rc 期望=$2）"; printf '%s\n' "$out" | grep -E '❌|结果' | head -5; nF=$((nF+1)); fi
  }
  V="${RAW0//CPU /}"; V="${V// @*/}"          # 同一签名、不同写法（去 CPU 与 @频率）
  run "P1 正控：原文型号一致 ⇒ rc=0"           0 "$(mk p1 "$RAW0" 0.2.537)"
  run "P2 正控：同签名不同写法 ⇒ rc=0"         0 "$(mk p2 "$V" 0.2.537)"
  run "N1 负控：归一化后型号不同 ⇒ rc=1"       1 "$(mk n1 "Zzz Fake CPU 9999" 0.2.537)"
  run "P3 降级项：工具链 px 旧版本 ⇒ 仍 rc=0"  0 "$(mk p3 "$RAW0" 0.1.0)"
  echo "══ --neg 结果：$nP 通过 / $nF 失败 ══"
  [ "$nF" = 0 ]; exit $?
fi

# ── 解析 SPEC-PARAMS 块 ────────────────────────────────────────
declare -A D
while IFS='=' read -r k v; do
  [ -n "$k" ] && D["$k"]="$v"
done < <(awk '/# >>> SPEC-PARAMS >>>/{f=1;next} /# <<< SPEC-PARAMS <<</{f=0} f && /=/ && $0 !~ /^#/{print}' "$SPEC")
[ "${#D[@]}" -gt 0 ] && ok "SPEC-PARAMS 块可解析（${#D[@]} 项）" || { bad "SPEC-PARAMS 块缺失/为空"; exit 2; }

echo
echo "[A] verify.sh（门实现）"
# 钉核
A=$(grep -oE 'PIN="[^"]+"' "$VERIFY" | head -1 | sed 's/PIN="//;s/"//')
eq "pin" "${D[pin]}" "$A"
# run 轮次
A=$(grep -oE 'REPS:-[0-9]+' "$VERIFY" | head -1 | grep -oE '[0-9]+$')
eq "run_reps" "${D[run_reps]}" "$A"
# run 统计量（min：sort -n | head -1）
if grep -Fq 'sort -n | head -1' "$VERIFY"; then ok "run_stat = min（sort -n | head -1 在位）"; else bad "run_stat 未找到 min 实现"; fi
# 启动次数
if grep -Fq 'seq 200' "$VERIFY" && grep -Fq '/200' "$VERIFY"; then ok "startup_runs = 200（seq 200 且 /200）"; else bad "startup_runs != 200"; fi
# 热构建预热
if grep -Fq 'for _ in 1 2; do' "$VERIFY"; then ok "build_warmups = 2"; else bad "build_warmups != 2"; fi
# warn / fail
A=$(grep -oE 'WARN:-[0-9.]+' "$VERIFY" | head -1 | grep -oE '[0-9.]+$')
eq "warn_ratio" "${D[warn_ratio]}" "$A"
A=$(grep -oE 'FAIL:-[0-9.]+' "$VERIFY" | head -1 | grep -oE '[0-9.]+$')
eq "fail_ratio" "${D[fail_ratio]}" "$A"
# 两轮确认
if grep -Fq 'got2=$(measure_one' "$VERIFY"; then ok "confirm_rounds = 2（首轮超 fail 复测取 min）"; else bad "未找到两轮确认实现"; fi
# 门内负载
A=$(grep -oE '^LOADS="[^"]*"' "$VERIFY" | head -1 | sed 's/LOADS="//;s/"//')
eq "gate_loads" "${D[gate_loads]}" "$A"
# 身份自检
if grep -Fq "grep -c '^fn_'" "$VERIFY" && grep -Fq '[ "$n" -ge 1 ]' "$VERIFY" && grep -Fq '[ "$n" -eq 0 ]' "$VERIFY"; then
  ok "identity：C≥1 / VM=0（grep -c '^fn_' 在位）"
else
  bad "identity 自检判据与声明不符"
fi

echo
echo "[B] baselines/（环境感知档 · M305）"
NTSV=$(ls "$BASELINES"/*.tsv 2>/dev/null | wc -l)
MINN="${D[baseline_min_count]:-1}"
[ "$NTSV" -ge "$MINN" ] && ok "档数 = $NTSV（声明下限 $MINN）" || bad "档数 $NTSV < 声明下限 $MINN"
# 每档同一套结构检查（单一判据 —— 避免“新档没人管”）
for f in "$BASELINES"/*.tsv; do
  [ -f "$f" ] || continue
  b=$(basename "$f")
  if grep -q '格式：' "$f" && grep -q 'run|startup|build' "$f"; then ok "$b 表头格式在位"; else bad "$b 表头格式不符"; fi
  BADD=$(grep -v '^#' "$f" | grep -v '^$' | awk 'NF<4{n++}END{print n+0}')
  [ "$BADD" = 0 ] && ok "$b 数据行均 ≥4 段" || bad "$b $BADD 行字段不足"
  RN=$(grep -v '^#' "$f" | awk '$2=="run"{n++}END{print n+0}'); eq "$b run 行数" "8" "$RN"
  NPAIR=$(grep -v '^#' "$f" | awk '$2=="run"{print $1}' | sed 's/_[vc]m\?$//' | sort | uniq -c | awk '$1!=2{n++}END{print n+0}')
  [ "$NPAIR" = 0 ] && ok "$b 每条 run 负载 vm/c 成对" || bad "$b $NPAIR 条 run 负载未成对"
  SN=$(grep -v '^#' "$f" | awk '$2=="startup"{n++}END{print n+0}'); eq "$b startup 行数" "1" "$SN"
  BN=$(grep -v '^#' "$f" | awk '$2=="build"{n++}END{print n+0}');   eq "$b build 行数"   "1" "$BN"
  # ⭐ M305：档头注必须自带环境（**环境随档**，不再由 SPEC 写死“实机必须匹配”）
  for k in ${D[baseline_env_keys]}; do
    grep -q "$k" "$f" && ok "$b 头注含「$k」" || bad "$b 头注缺「$k」"
  done
done

echo
echo "[C] 门注册（单一注册源）"
if grep -Fxq "${D[gate_registry_line]}" "$REG"; then ok "registry: ${D[gate_registry_line]}"; else bad "registry 未登记 m267_perf"; fi

echo
echo "[D] 「档 ⇄ 实机」自洽（M305：环境随档，不再由 SPEC 写死「实机必须匹配」）"
SIG=$(machine_sig)
OWN_TSV="$BASELINES/$SIG.tsv"
if [ ! -f "$OWN_TSV" ]; then
  ok "无本机档（sig=$SIG）⇒ 跨机核对 **SKIP**（跨机绝对值不可比；门此时走「各档 max」合成档）"
else
  ok "本机档存在：$SIG.tsv"
  A=$(grep -m1 '^# machine-sig: ' "$OWN_TSV" | sed 's/^# machine-sig: //'); eq "档 machine-sig" "$SIG" "$A"
  # 档头注：「# 生成机：<host> · <CPU 型号> · <N> 核 · ...」
  #   ⭐ M537 轮9（2026-12-24 用户拍板）：型号按 model_to_sig() **归一化后**比对，
  #     不再要求原文子串一致 —— 「AMD EPYC 7K62」vs 原文「AMD EPYC 7K62 48-Core Processor」
  #     是同一签名的两种写法，不是不一致。判据仍有牙：归一化后签名不同即红（--neg N1）。
  M_RAW=$(grep -m1 '^# 生成机：' "$OWN_TSV" | sed 's/^# 生成机：//' | awk -F' · ' '{print $2}')
  eq "档记载的 CPU 型号（归一化）" "$SIG" "$(model_to_sig "$M_RAW")"
  # ⭐ M537 轮9：工具链 px 版本 = **记录项，不判红**（原为硬判据）。
  #   档是冻结点快照，px 版本只增不减 ⇒ 这条等式在任何有本机档的机器上每轮必红、追不上；
  #   它想防的「跨工具链比值无意义」由「换 px 版本必须重定基」的纪律 + m267_perf 比值判据承担。
  TV=$(grep -m1 '^# 工具链：' "$OWN_TSV" | grep -oE 'px [0-9]+\.[0-9]+\.[0-9]+' | awk '{print $2}')
  echo "  ℹ️  记录项：档工具链 px ${TV:-?} · 实机 px $("$PX" --version 2>/dev/null | head -1 | awk '{print $2}')（不判红）"
fi

echo
echo "[E] 声明路径与实体"
for k in gate_script; do
  p="${D[$k]}"; [ -f "$ROOT/$p" ] && ok "$k 存在：$p" || bad "$k 不存在：$p"
done
p="${D[baseline_dir]}"; [ -d "$ROOT/$p" ] && ok "baseline_dir 存在：$p" || bad "baseline_dir 不存在：$p"

echo
if [ "$FAIL" = 0 ]; then
  echo "══ 结果：$PASS 通过 / 0 失败 ══"
  echo "SPEC-CONSISTENCY-OK"
  exit 0
else
  echo "══ 结果：$PASS 通过 / $FAIL 失败 ══"
  exit 1
fi
