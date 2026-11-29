#!/usr/bin/env bash
# ============================================================
# M453（981/982）· examples/m453_builtin 的真断言
# ------------------------------------------------------------
# 存在理由（同 M451/M452 的教训）：
#   examples/ 下的单元若只是「能跑」，① m421_examples_coverage 记 UNLISTED；
#   ② m250 的 native 覆盖台账看不见 mime_of（它只扫 examples/ 语料）。
#   所以本文件是 surface.px 的**真断言**（不是注释引用），并在 registry 里入册。
#
# 判据：
#   C1 解释轨（bootstrap/pxi）rc=0，五行输出**逐字**匹配
#   C2 行数 = 5
#   C3 回归锚：输出里不得出现 .svg→text/xml / .md→text/plain 这两个旧错值
#   C4 负控：把 mime_of("a.md") 改成 mime_of("a.zzz") ⇒ 逐字比对必红（证明绿不是空跑）
# 依赖：bootstrap/pxi。缺 ⇒ rc=3 ENV。
# ============================================================
set -uo pipefail
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M453] 门级互斥锁 source 失败" >&2; exit 2; }
cd "$(dirname "$0")/../.." || exit 1
ROOT=$PWD
PXI="${PXI:-$ROOT/bootstrap/pxi}"
[ -x "$PXI" ] || { echo "❌ [M453] ENV：缺 $PXI（自举解释器）⇒ rc=3"; exit 3; }

P=0; F=0
chk() { if [ "$2" = "$3" ]; then echo "  ✅ $1"; P=$((P+1)); else echo "  ❌ $1（want [$3] got [$2]）"; F=$((F+1)); fi; }
W=$(mktemp -d "${TMPDIR:-/tmp}/m453-smoke.XXXXXX") || { echo "❌ ENV：mktemp 失败 ⇒ rc=3"; exit 3; }
trap 'rm -rf "$W"' EXIT

WANT='m453 mime svg=image/svg+xml
m453 mime md=text/markdown; charset=utf-8
m453 mime xml=text/xml; charset=utf-8
m453 mime ext=image/svg+xml
m453 mime unknown=application/octet-stream'

echo "── C1 解释轨跑 surface.px ──"
"$PXI" examples/m453_builtin/surface.px > "$W/out.txt" 2>&1
rc=$?
sed -e 's/^/    /' "$W/out.txt"
chk "C1 解释轨 rc=0" "$rc" 0
printf '%s\n' "$WANT" > "$W/want.txt"
chk "C1 五行输出逐字匹配" "$(diff -q "$W/want.txt" "$W/out.txt" >/dev/null 2>&1 && echo same || echo diff)" same
chk "C2 行数=5" "$(wc -l < "$W/out.txt" | tr -d ' ')" 5
chk "C3 无旧错值 .svg→text/xml" "$(grep -c 'mime svg=text/xml' "$W/out.txt" 2>/dev/null || true)" 0
chk "C3 无旧错值 .md→text/plain" "$(grep -c 'mime md=text/plain' "$W/out.txt" 2>/dev/null || true)" 0

echo "── C4 负控：改一条输入 ⇒ 逐字比对必红 ──"
sed 's|mime_of("a.md")|mime_of("a.zzz")|' examples/m453_builtin/surface.px > "$W/neg.px"
chk "C4 前提自证：负控副本与原件不同" "$(cmp -s examples/m453_builtin/surface.px "$W/neg.px" && echo same || echo diff)" diff
"$PXI" "$W/neg.px" > "$W/neg.out" 2>&1
chk "C4 负控输出与期望不同（判据真的在比内容）" "$(diff -q "$W/want.txt" "$W/neg.out" >/dev/null 2>&1 && echo same || echo diff)" diff

echo "── M453 examples 冒烟：${P} 通过 / ${F} 失败 ──"
[ "$F" -eq 0 ] || { echo "M453-BUILTIN-SMOKE=FAIL"; exit 1; }
echo "M453-BUILTIN-SMOKE=OK"
exit 0
