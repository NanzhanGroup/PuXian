#!/usr/bin/env bash
# ============================================================
# m523_selective_import —— 缺陷 1066：选择性导入（from m import x）三条空白
# ------------------------------------------------------------
# 病史（修前 0.2.522）：`from a import Nope` rc=0 零提示（跑到才 R1001）；
#   内层 import 的名字不受过滤（扁平 AST 模型下的设计边界，见 docs/spec.md §8.2）。
# 修法（M523）：cg_module.px 在 selective 分支记 sel_hit 并对「本模块定义 ∪ 内层 import 导出」
#   做未匹配名判定 ⇒ 默认警告；PX_STRICT_MODULE=1 ⇒ E4008。
# 判据：A1 未匹配名告警（含模块名与名字）· A2 strict ⇒ E4008 · A3 存在名零告警
#       · A4 TypeConst 名零告警 · B1 设计边界（内层名仍可调用）· C1 解释补正控。
# 用法：bash examples/m523_selective_import/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
TMP=$(mktemp -d /tmp/m523selimp.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
export PX_STDLIB="$ROOT/stdlib"
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }
has() { case "$1" in *"$2"*) return 0;; *) return 1;; esac; }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P0 二进制：$V" ;; *) bad "P0 不可用：$V"; exit 3 ;; esac

cat > "$TMP/b.px" <<'PXEOF'
def bb() -> int:
    return 2
PXEOF
cat > "$TMP/a.px" <<'PXEOF'
import "b.px"
def aa() -> int:
    return 1
PXEOF
cat > "$TMP/col.px" <<'PXEOF'
type Color const (Red = 1, Green = 2)
PXEOF
cat > "$TMP/m1.px" <<'PXEOF'
from a import bb
print(str(bb()))
PXEOF
cat > "$TMP/m3.px" <<'PXEOF'
from a import Nope
print("1")
PXEOF
cat > "$TMP/m4.px" <<'PXEOF'
from a import aa
print(str(bb()))
PXEOF
cat > "$TMP/m5.px" <<'PXEOF'
from col import Color
print(str(Color.Red))
PXEOF

"$PX" run "$TMP/m3.px" > "$TMP/m3.log" 2>&1; r=$?
if [ "$r" = 0 ] && has "$(cat "$TMP/m3.log")" "没有这些名字" && has "$(cat "$TMP/m3.log")" "Nope" \
   && has "$(cat "$TMP/m3.log")" "a" ; then
    ok "A1 未匹配名：rc=0 + 告警含模块名与 Nope"
else
    bad "A1 未匹配名无告警（rc=$r out=$(head -c 160 "$TMP/m3.log")）"
fi

PX_STRICT_MODULE=1 "$PX" run "$TMP/m3.px" > "$TMP/m3s.log" 2>&1; r=$?
[ "$r" != 0 ] && has "$(cat "$TMP/m3s.log")" "E4008" \
  && ok "A2 strict：rc=$r + E4008" \
  || bad "A2 strict 未拒（rc=$r out=$(head -c 160 "$TMP/m3s.log")）"

"$PX" run "$TMP/m1.px" > "$TMP/m1.log" 2>&1; r=$?
if [ "$r" = 0 ] && [ "$(cat "$TMP/m1.log")" = "2" ] && ! has "$(cat "$TMP/m1.log")" "没有这些名字"; then
    ok "A3 存在名（内层导出 bb）：零告警 + 输出 2（不误报）"
else
    bad "A3 存在名误报或行为错（rc=$r out=$(head -c 160 "$TMP/m1.log")）"
fi

"$PX" run "$TMP/m5.px" > "$TMP/m5.log" 2>&1; r=$?
if [ "$r" = 0 ] && [ "$(cat "$TMP/m5.log")" = "1" ] && ! has "$(cat "$TMP/m5.log")" "没有这些名字"; then
    ok "A4 TypeConst 名零告警"
else
    bad "A4 TypeConst 名误报（rc=$r out=$(head -c 160 "$TMP/m5.log")）"
fi

"$PX" run "$TMP/m4.px" > "$TMP/m4.log" 2>&1; r=$?
[ "$r" = 0 ] && [ "$(cat "$TMP/m4.log")" = "2" ] \
  && ok "B1 设计边界：from a import aa 后内层 bb() 仍可调用（扁平合并）" \
  || bad "B1 设计边界变了（rc=$r out=$(head -c 160 "$TMP/m4.log")）"

"$PX" build "$TMP/m3.px" > "$TMP/m3b.log" 2>&1; r=$?
{ [ "$r" = 0 ] && has "$(cat "$TMP/m3b.log")" "没有这些名字"; } \
  && ok "C1 编译轨同口径（build rc=0 + 同告警）" \
  || bad "C1 编译轨未给告警（rc=$r out=$(head -c 160 "$TMP/m3b.log")）"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M523-SELECTIVE-IMPORT-OK"; exit 0; }
echo "M523-SELECTIVE-IMPORT-RED"; exit 1
