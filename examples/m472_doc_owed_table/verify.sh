#!/usr/bin/env bash
# ============================================================
# m472_doc_owed_table —— 缺陷 D1110：MINI_SUBSET 的「语言欠账」陈述
#   5 处已被后续里程碑修复的限制，仍以「限制 / 仍不隔离」呈现，且无修复标记
# ------------------------------------------------------------
# 为什么这是缺陷（不是文风问题）：
#   这张表是仓库里唯一告诉读者「这些能力不能用」的地方。读它的人（尤其 AI）
#   会照「规避」列写代码：webhook 只能 dry-run、不可用 spawn 隔离风险调用、
#   数值转换前加白名单、动态 dict 一律 json_parse("{}") 创建。实测这些限制**都已消失**：
#     · http_post 连接拒绝 ⇒ Err(net: 连接 127.0.0.1:1 失败 (111))，进程继续
#     · spawn worker 内 panic ⇒ 「[px-coro] 协程运行时错误已隔离」，宿主继续（rc=1）
#     · int("0.45")/int("123abc") ⇒ R1002（M184 严格解析）
#     · let d = {}; d["k"]=1 ⇒ {k: 1}（M129 起是空 dict）
#   ⇒ 过度防御 + 误信关键健壮性缺失，且让真正未修的项无法被区分。
# 判据：任一「欠账陈述」行必须带修复标记（已修 / M<数字> / 已根除 / ~~划掉~~），
#       或该行已被删除（视为已处置）。
# 负控：抹掉标记（cp 到 tmp + sed）⇒ 带标记行数必须下降；无标记可抹时 SKIP（前提不成立）。
# 用法：bash verify.sh [--neg-skip]
# 退出码：0=绿 1=红 2=门自身前置失败
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败" >&2; exit 2; }
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="${PX_ROOT:-$(cd "$HERE/../.." && pwd)}"
DOC="$ROOT/docs/MINI_SUBSET.md"
[ -f "$DOC" ] || { echo "❌ 找不到 $DOC" >&2; exit 2; }

pass=0; fail=0
chk(){ if eval "$2" >/dev/null 2>&1; then echo "  PASS $1"; pass=$((pass+1)); else echo "  FAIL $1"; fail=$((fail+1)); fi; }
marker_re='已修|已根除|M[0-9]+|~~'

ANCHORS=(
  "网络失败即 panic"
  "spawn 协程不隔离"
  "前缀截断，非全串校验"
  "空 dict 字面量不可靠"
  "仍不隔离"
)

echo "=== [1] 前置自证 ==="
chk "C1 文档存在且非空" '[ -s "$DOC" ]'
chk "C2 文档确实含欠账表（至少 1 个锚点命中）" \
    'grep -qF -e "网络失败即 panic" -e "spawn 协程不隔离" -e "前缀截断，非全串校验" -e "空 dict 字面量不可靠" -e "仍不隔离" "$DOC"'

echo "=== [2] 欠账陈述必须带修复标记 ==="
missing=0
for a in "${ANCHORS[@]}"; do
  line="$(grep -F "$a" "$DOC" | head -1)"
  if [ -z "$line" ]; then
    echo "  ·  「$a」行已不存在（视为已处置）"; pass=$((pass+1)); continue
  fi
  if printf '%s' "$line" | grep -qE "$marker_re"; then
    echo "  PASS 「$a」带修复标记"; pass=$((pass+1))
  else
    echo "  FAIL 「$a」无修复标记：$(printf '%s' "$line" | cut -c1-100)"
    fail=$((fail+1)); missing=$((missing+1))
  fi
done

echo "=== [3] 负控（抹标记必红）==="
if [ "${1:-}" != "--neg-skip" ]; then
  T=/tmp/m472doc_neg; rm -rf "$T"; mkdir -p "$T"
  cp "$DOC" "$T/doc.md"
  sed -i -E 's/已修[^|）]*//g; s/M[0-9]+[^|）]*//g; s/~~//g' "$T/doc.md"
  before=0; after=0
  for a in "${ANCHORS[@]}"; do
    l1="$(grep -F "$a" "$DOC" | head -1)"; l2="$(grep -F "$a" "$T/doc.md" | head -1)"
    [ -z "$l1" ] && continue
    printf '%s' "$l1" | grep -qE "$marker_re" && before=$((before+1)) || true
    printf '%s' "$l2" | grep -qE "$marker_re" && after=$((after+1)) || true
  done
  if [ "$before" -eq 0 ]; then
    echo "  SKIP N1/N2 负控（无带标记行可抹 ⇒ 负控空操作；缺陷面已由 [2] 判红）"
  else
    chk "N1 负控前提自证（当前带标记行数 $before ≥1）" '[ "$before" -ge 1 ]'
    chk "N2 负控判红（抹后带标记行数 $after < $before）" '[ "$after" -lt "$before" ]'
  fi
else
  echo "  ·  --neg-skip：跳过负控"
fi

echo "════ m472_doc_owed_table: PASS=$pass FAIL=$fail（无标记欠账行 $missing）════"
[ "$fail" -eq 0 ] || exit 1
exit 0
