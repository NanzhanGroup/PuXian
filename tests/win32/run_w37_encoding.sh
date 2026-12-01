#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w37_encoding.sh —— Windows 编辑器默认存档必须直接能编译
# ------------------------------------------------------------
# 覆盖两样东西，都是「Windows 用户不动设置就会得到」的：
#   ① UTF-8 BOM（EF BB BF）   —— 记事本 / VS Code「UTF-8 with BOM」
#   ② CRLF（\r\n）            —— 所有 Windows 编辑器的默认行尾
#
# 不修的后果（两条轨都报废，而且报错完全指不到编码上）：
#   BOM  ⇒ 首个 token 变成 "\ufeffprint" ⇒ 编译轨 L002 / 解释轨 R1001
#   CRLF ⇒ 行尾 '\r' 不是空白 ⇒ E1001 非法字符
#   后者比前者更致命：BOM 只是一部分编辑器默认，CRLF 是**全部** Windows 编辑器默认。
#
# 判据（都对着「用户真正会走到的那一份」取 —— W36 教训：判据不能对着刚编出来的那份）：
#   ① 等价性：LF / BOM / CRLF 三种存档编出的 C 产物**逐字节相同**
#      （归一化必须发生在词法入口，且不得改变任何 token 位置）
#   ② 解释轨：pxi 跑 BOM 文件、CRLF 文件 ⇒ rc=0 且输出各自的标记
#      （pxi 与 pxc 是两个不同产物、不同构建历史 —— W36 就是栽在这上面）
#   ③ 静态检查：pxlint 对 BOM / CRLF 文件不得报 E L002
#      （`px build` 的构建前定义检查走的就是它；它不修，用户照样被拒）
#   ④ 负控 A：文件头连写两个 BOM ⇒ 必须仍然失败（证明只剥开头一个）
#   ⑤ 负控 B：孤立 '\r'（不是 CRLF）⇒ 必须仍然报错（证明只把 CRLF 归一，
#      没有把 '\r' 当空白一律吞掉 —— 那会让「行尾多余字符」永远不被发现）
#   ⑥ import 链：被 import 的模块带 BOM 也要能编能跑（lex_tokens 是逐文件入口）
#
# 退出码：0 全绿 / 1 有断言失败 / 2 缺前置（入库二进制不在，本机不可判）
# 用法：tests/win32/run_w37_encoding.sh
#       PXC=… PXI=… PXLINT=… 可指向别的产物（例如解压出来的 Windows 包经 wine 跑）
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)

PXC=${PXC:-$ROOT/bootstrap/pxc}
PXI=${PXI:-$ROOT/bootstrap/pxi}
PXLINT=${PXLINT:-$ROOT/bootstrap/pxlint}

for b in "$PXC" "$PXI" "$PXLINT"; do
    [ -x "$b" ] || { echo "⚠️  缺前置可执行件: $b ⇒ 本机不可判（rc=2）" >&2; exit 2; }
done

WORK=$(mktemp -d /tmp/w37_enc.XXXXXX)
trap 'rm -rf "$WORK"' EXIT

BOM=$(printf '\xef\xbb\xbf')
fail=0
ok()  { echo "  ✅ $*"; }
bad() { echo "  ❌ $*"; fail=$((fail + 1)); }

# ---------- fixtures ----------
printf 'print("OK")\n'                                   > "$WORK/lf.px"
printf '%sprint("OK")\n'                    "$BOM"       > "$WORK/bom.px"
printf 'print("OK")\r\n'                                 > "$WORK/crlf.px"
printf '%s%sprint("OK")\n'                  "$BOM" "$BOM" > "$WORK/bom2.px"
printf 'print("OK")\r'                                   > "$WORK/lonecr.px"
printf '%sdef lib_msg():\n    return "LIB BOM OK"\n' "$BOM" > "$WORK/lib_bom.px"
printf 'import "lib_bom.px"\nprint(lib_msg())\n'          > "$WORK/import_main.px"

echo "── ① C 产物等价性（LF / BOM / CRLF 三种存档，逐字节）"
"$PXC" build "$WORK/lf.px"   > "$WORK/lf.c"   2> "$WORK/lf.err"   || true
"$PXC" build "$WORK/bom.px"  > "$WORK/bom.c"  2> "$WORK/bom.err"  || true
"$PXC" build "$WORK/crlf.px" > "$WORK/crlf.c" 2> "$WORK/crlf.err" || true
if [ -s "$WORK/lf.c" ] && cmp -s "$WORK/lf.c" "$WORK/bom.c" && cmp -s "$WORK/lf.c" "$WORK/crlf.c"; then
    ok "三份 C 产物逐字节相同（$(wc -c < "$WORK/lf.c") B）"
else
    bad "C 产物不全相同（lf=$(wc -c < "$WORK/lf.c") B / bom=$(wc -c < "$WORK/bom.c") B / crlf=$(wc -c < "$WORK/crlf.c") B）"
    head -3 "$WORK/bom.err" "$WORK/crlf.err"
fi

echo "── ② 解释轨（pxi）：BOM 与 CRLF 各跑一次"
"$PXI" "$WORK/bom.px" > "$WORK/pxi_bom.log" 2>&1;  brc=$?
"$PXI" "$WORK/crlf.px" > "$WORK/pxi_crlf.log" 2>&1; crc=$?
if [ "$brc" = 0 ] && grep -q "OK" "$WORK/pxi_bom.log"; then
    ok "pxi 跑 BOM 文件 rc=0"
else
    bad "pxi 跑 BOM 文件 rc=$brc"; tail -2 "$WORK/pxi_bom.log"
fi
if [ "$crc" = 0 ] && grep -q "OK" "$WORK/pxi_crlf.log"; then
    ok "pxi 跑 CRLF 文件 rc=0"
else
    bad "pxi 跑 CRLF 文件 rc=$crc"; tail -2 "$WORK/pxi_crlf.log"
fi

echo "── ③ 静态检查（pxlint = px build 的构建前定义检查）"
"$PXLINT" "$WORK/bom.px"  > "$WORK/lint_bom.log" 2>&1
"$PXLINT" "$WORK/crlf.px" > "$WORK/lint_crlf.log" 2>&1
if grep -q "E L002" "$WORK/lint_bom.log"; then
    bad "pxlint 对 BOM 文件仍报 L002"; grep -n "L002" "$WORK/lint_bom.log" | head -2
else
    ok "pxlint 对 BOM 文件无 L002"
fi
if grep -q "E L002" "$WORK/lint_crlf.log"; then
    bad "pxlint 对 CRLF 文件仍报 L002"; grep -n "L002" "$WORK/lint_crlf.log" | head -2
else
    ok "pxlint 对 CRLF 文件无 L002"
fi

echo "── ④ 负控 A：连写两个 BOM 必须仍然失败"
"$PXI" "$WORK/bom2.px" > "$WORK/bom2.log" 2>&1; rc2=$?
if [ "$rc2" != 0 ]; then
    ok "两个 BOM ⇒ rc=$rc2（正确：只剥开头一个）"
else
    bad "两个 BOM 竟然通过了（剥过了头）"
fi

echo "── ⑤ 负控 B：孤立 \\r（非 CRLF）必须仍然报错"
"$PXI" "$WORK/lonecr.px" > "$WORK/lonecr.log" 2>&1; rc3=$?
if [ "$rc3" != 0 ]; then
    ok "孤立 \\r ⇒ rc=$rc3（正确：只归一 CRLF，没有把 \\r 当空白吞掉）"
else
    bad "孤立 \\r 竟然通过了（口径过宽：行尾垃圾将永远不被发现）"
fi

echo "── ⑥ import 链：被 import 的模块带 BOM"
"$PXI" "$WORK/import_main.px" > "$WORK/imp.log" 2>&1; irc=$?
if [ "$irc" = 0 ] && grep -q "LIB BOM OK" "$WORK/imp.log"; then
    ok "BOM 模块被 import 后正常运行"
else
    bad "import 链失败 rc=$irc"; tail -3 "$WORK/imp.log"
fi

echo "── ⑦ 随包样本自身（tests/win32/bom.px、crlf.px —— 即 verify/ 里那两个）必须能编"
#   为什么单列：本轮真机上正是栽在这里 —— ①~⑥ 的生成式 fixture 全绿，而随包的
#   tests/win32/bom.px 被我写成了 `rem ...`（PuXian 用 `#` 注释）⇒ 真机 E1005。
#   判据必须对着**要发出去的那一份**取，不能对着「脚本里现造的一份」取（W36 教训）。
for s in bom crlf; do
    src="$ROOT/tests/win32/$s.px"
    if [ ! -f "$src" ]; then bad "缺随包样本 $src"; continue; fi
    "$PXC" build "$src" > "$WORK/$s.ship.c" 2> "$WORK/$s.ship.err"
    if [ -s "$WORK/$s.ship.c" ]; then
        ok "tests/win32/$s.px 编译通过（$(wc -c < "$WORK/$s.ship.c") B）"
    else
        bad "tests/win32/$s.px 编译失败"; head -2 "$WORK/$s.ship.err"
    fi
done

echo "────────────────────────────────────────────"
if [ "$fail" = 0 ]; then
    echo "W37 ENCODING GATE: PASS"
    exit 0
fi
echo "W37 ENCODING GATE: FAIL ($fail 项)"
exit 1
