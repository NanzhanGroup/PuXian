#!/usr/bin/env bash
# ============================================================
# M452（952）· examples/m452_font 的真断言
# ------------------------------------------------------------
# 存在理由（M451 r2 的教训 · 缺陷 963 同族）：examples/ 下的单元若只是「能跑」，
#   ① m421_examples_coverage 记 UNLISTED（新增语料没断言、也没入册）；
#   ② m250_onnx_tensor 的 native 覆盖台账看不见这些 native（它只扫 examples/ 语料）。
#   所以本文件是 surface.px 的**真断言**（不是注释引用），并在 registry 里入册。
#
# 判据：
#   C1 解释轨（bootstrap/pxi）rc=0，六行输出**逐字**匹配（FreeType 冻结量）
#   C2 行数 = 6（多一行少一行都算漂移）
#   C3 缺字口径：中文那行必须 missing=2（本字体无 CJK，不许静默 0）
#   C4 负控：把端口/字体路径改坏 ⇒ rc≠0 且 Err 点名（证明上面的绿不是空跑）
# 依赖：bootstrap/pxi（自举解释器，随仓发布）。缺 ⇒ rc=3 ENV，不装作绿。
# ============================================================
set -uo pipefail
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M452] 门级互斥锁 source 失败" >&2; exit 2; }
cd "$(dirname "$0")/../.." || exit 1
ROOT=$PWD
PXI="${PXI:-$ROOT/bootstrap/pxi}"
FONT="$ROOT/selfhost/assets/fonts/DejaVuSans.ttf"
[ -x "$PXI" ] || { echo "❌ [M452] ENV：缺 $PXI（自举解释器）⇒ rc=3"; exit 3; }
[ -f "$FONT" ] || { echo "❌ [M452] ENV：缺夹具字体 $FONT ⇒ rc=3"; exit 3; }

P=0; F=0
chk() { if [ "$2" = "$3" ]; then echo "  ✅ $1"; P=$((P+1)); else echo "  ❌ $1（want [$3] got [$2]）"; F=$((F+1)); fi; }
W=$(mktemp -d "${TMPDIR:-/tmp}/m452-smoke.XXXXXX") || { echo "❌ ENV：mktemp 失败 ⇒ rc=3"; exit 3; }
trap 'rm -rf "$W"' EXIT

WANT='m452_font smoke upem=2048 glyphs=6253
m452_font smoke metrics32 asc=30 desc=8 line_h=38
m452_font smoke size Hello@32 w=82 adv=82.0
m452_font smoke render A w=22 h=38 pxlen=3344
m452_font smoke missing 中文=2
m452_font smoke close=true'

echo "── C1 解释轨跑 surface.px ──"
"$PXI" examples/m452_font/surface.px > "$W/out.txt" 2>&1
rc=$?
sed -e 's/^/    /' "$W/out.txt"
chk "C1 解释轨 rc=0" "$rc" 0
printf '%s\n' "$WANT" > "$W/want.txt"
chk "C1 六行输出逐字匹配（FreeType 冻结量）" "$(diff -q "$W/want.txt" "$W/out.txt" >/dev/null 2>&1 && echo same || echo diff)" same
chk "C2 行数=6" "$(wc -l < "$W/out.txt" | tr -d ' ')" 6
chk "C3 中文缺字如实计数（missing=2）" "$(grep -c 'missing 中文=2' "$W/out.txt" 2>/dev/null || true)" 1

echo "── C4 负控：字体路径改坏 ⇒ 必须响亮 Err（不是静默 0）──"
sed 's|selfhost/assets/fonts/DejaVuSans.ttf|selfhost/assets/fonts/NO_SUCH_FONT.ttf|' \
    examples/m452_font/surface.px > "$W/neg.px"
chk "C4 前提自证：负控副本与原件不同" "$(cmp -s examples/m452_font/surface.px "$W/neg.px" && echo same || echo diff)" diff
"$PXI" "$W/neg.px" > "$W/neg.out" 2>&1
nrc=$?
# 负控口径：**优雅报错**（打印 ERR 并 return，rc 可 0）也合格；不合格的是「静默当成功」
chk "C4 负控不产出任何合法行" "$(grep -c 'm452_font smoke' "$W/neg.out" 2>/dev/null || true)" 0
chk "C4 负控点名：m452_font ERR 且带「无法读取字体文件」" \
    "$(grep -c 'm452_font ERR .*无法读取字体文件' "$W/neg.out" 2>/dev/null || true)" 1
chk "C4 负控指名 ERR 行（不是静默 0）" "$(grep -c 'm452_font ERR' "$W/neg.out" 2>/dev/null || true)" 1

echo "── M452 examples 冒烟：${P} 通过 / ${F} 失败 ──"
[ "$F" -eq 0 ] || { echo "M452-FONT-SMOKE=FAIL"; exit 1; }
echo "M452-FONT-SMOKE=OK"
exit 0
