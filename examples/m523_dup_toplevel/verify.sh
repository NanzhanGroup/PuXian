#!/usr/bin/env bash
# ============================================================
# m523_dup_toplevel（缺陷 1082）· 门草案改自 m470_dup_toplevel（立项 20261207-D1082-1084-ERRCODES）
#   口径修正（2026-12-07 01:5x，量面后）：
#     ✗ 原设计「跨模块重名 = 错误」**会打死自举工具链** —— 实测 184 处跨文件重名声明是
#       「主文件重声明 parser/lexer 全局」的既有惯例（156 处首行逐字相同，28 处仅注释不同），
#       且 library 文件各带一个 `def main()`（codegen/parser 各有一个，靠「后者胜」让主文件 main 生效）。
#     ✓ 现行判据：① 同一文件内重复且**定义不同** ⇒ 构建必须给警告 E4001（rc 不变）
#                 ② 同一文件内**逐字相同**的重复声明 ⇒ 不许出警告（零噪声正控）
#                 ③ lint 的 L005 必须覆盖顶层 let/var/const（同文件）
#                 ④ 跨文件重名：只记录现状（文档需写明「后者覆盖前者」），不判红
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
WORK=$(mktemp -d /tmp/m523dup.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
fails=0; pass=0; nscan=0
ok(){ echo "  PASS  $*"; pass=$((pass+1)); }
bad(){ echo "  FAIL  $*"; fails=$((fails+1)); }
chk(){ nscan=$((nscan+1)); }
say(){ echo "── $*"; }
has(){ case "$1" in *"$2"*) return 0;; *) return 1;; esac; }

echo "══ m470_dup_toplevel · PX=$PX ($($PX --version 2>&1)) ══"
mkdir -p "$WORK/m"

cat > "$WORK/m/dup_fn.px" <<'PXEOF'
def f():
    return 1

def f():
    return 2

def main():
    print(str(f()))
PXEOF
cat > "$WORK/m/dup_struct.px" <<'PXEOF'
struct P:
    x: int

struct P:
    y: int

def main():
    print(str(P(7)))
PXEOF
cat > "$WORK/m/dup_var.px" <<'PXEOF'
var g = 1
var g = 2

def main():
    print(str(g))
PXEOF
# 零噪声正控：逐字相同的重复声明（工具链 idiom 的最小复现）
cat > "$WORK/m/same_decl.px" <<'PXEOF'
var counter = 0
var counter = 0

def bump():
    return counter

def main():
    print(str(bump()))
PXEOF
# idiom 正控：库文件自带 main，主文件也有 main（后者胜）
cat > "$WORK/m/libmain.px" <<'PXEOF'
def helper():
    return 41

def main():
    print("lib-main")
PXEOF
cat > "$WORK/m/appmain.px" <<'PXEOF'
import "libmain"

def main():
    print("app-main:" + str(helper()))
PXEOF
# 跨模块：同名函数、不同体（记录现状，不判红）
cat > "$WORK/m/mod_a.px" <<'PXEOF'
def who():
    return "a"
PXEOF
cat > "$WORK/m/mod_b.px" <<'PXEOF'
def who():
    return "b"
PXEOF
cat > "$WORK/m/app.px" <<'PXEOF'
import "mod_a"
import "mod_b"

def main():
    print(who())
PXEOF
cat > "$WORK/m/clean.px" <<'PXEOF'
def add(a, b):
    return a + b

def main():
    print(str(add(1, 2)))
PXEOF

build_rc(){ timeout 60 "$PX" build "$1" > "$WORK/$2.log" 2>&1; return $?; }
lint_rc(){ timeout 30 "$PX" lint "$1" > "$WORK/$2.log" 2>&1; return $?; }

# P2 前提自证
cnt=$(grep -c '^def f(' "$WORK/m/dup_fn.px")
chk; [ "$cnt" = 2 ] && ok "P2 前提：dup_fn.px 含 2 个 def f()" || bad "P2 前提不成立（命中 $cnt）"

say "[1] C1 同文件重复函数（定义不同）⇒ 构建须给警告 E4001，且不得改变 rc"
build_rc "$WORK/m/dup_fn.px" c1; r=$?
chk
if has "$(cat "$WORK/c1.log")" "E4001"; then ok "C1 有 E4001 警告（rc=$r）"
else bad "C1 无任何重复定义提示（rc=$r，输出：$(head -c 80 "$WORK/c1.log")）"; fi
chk; [ "$r" = 0 ] && ok "C1b rc=0（警告不阻断构建）" || bad "C1b rc=$r（不应阻断）"

say "[2] C2 口径边界：同文件重复 struct 由 lint 兜（构建层不提示，属已登记限制）"
build_rc "$WORK/m/dup_struct.px" c2b; rb=$?
lint_rc "$WORK/m/dup_struct.px" c2; r=$?
chk
if [ "$r" != 0 ] && has "$(cat "$WORK/c2.log")" "L005"; then
  ok "C2 lint 报 L005（rc=$r）· 构建 rc=$rb 仍静默（限制已登记）"
else bad "C2 lint 未报 L005（rc=$r）"; fi

say "[3] C3 顶层 var 重复 ⇒ lint 必须报 L005（Error）"
lint_rc "$WORK/m/dup_var.px" c3; r=$?
chk; if [ "$r" != 0 ] && has "$(cat "$WORK/c3.log")" "L005"; then ok "C3 lint L005（rc=$r）"
else bad "C3 lint rc=$r（应 rc=1 且含 L005；现状：$(head -c 80 "$WORK/c3.log")）"; fi

say "[4] C4 正控 · idiom：库文件自带 main + 主文件 main ⇒ 构建绿、跑主文件 main"
build_rc "$WORK/m/appmain.px" c4; r=$?
chk; [ "$r" = 0 ] && ok "C4 build rc=0（不误伤 idiom）" || bad "C4 误伤：rc=$r $(head -1 "$WORK/c4.log")"
if [ -x "$WORK/m/build/appmain" ]; then
  ( cd "$WORK/m" && timeout 15 ./build/appmain > "$WORK/c4.out" 2>&1 )
  chk; has "$(cat "$WORK/c4.out" 2>/dev/null)" "app-main:41" && ok "C4b 跑的是主文件 main" || bad "C4b 输出不符：$(head -c 100 "$WORK/c4.out" 2>/dev/null)"
else
  chk; bad "C4b 无产物"
fi

say "[5] C5 正控 · 零噪声：逐字相同的重复声明不得出 E4001"
build_rc "$WORK/m/same_decl.px" c5; r=$?
chk; r2=$(has "$(cat "$WORK/c5.log")" "E4001" && echo hit || echo none)
[ "$r" = 0 ] && [ "$r2" = none ] && ok "C5 无警告、rc=0" || bad "C5 rc=$r / 警告=$r2（zero-noise 正控失败）"

say "[6] C6 正控 · 干净程序 build/lint 不误伤"
build_rc "$WORK/m/clean.px" c6; r=$?
chk; [ "$r" = 0 ] && ok "C6 build rc=0" || bad "C6 build 误伤 rc=$r"
lint_rc "$WORK/m/clean.px" c6b; r=$?
chk; [ "$r" = 0 ] && ok "C6b lint rc=0" || bad "C6b lint 误伤 rc=$r"

say "[7] C7 正控 · lint 对函数重复仍报 L005（防改坏）"
lint_rc "$WORK/m/dup_fn.px" c7; r=$?
chk; [ "$r" != 0 ] && has "$(cat "$WORK/c7.log")" "L005" && ok "C7 L005 仍在" || bad "C7 lint 回归（rc=$r）"

say "[8] C8 记录现状（不判红）· 跨模块同名函数：后者覆盖前者"
build_rc "$WORK/m/app.px" c8 >/dev/null 2>&1
if [ -x "$WORK/m/build/app" ]; then
  ( cd "$WORK/m" && timeout 15 ./build/app > "$WORK/c8.out" 2>&1 )
  echo "  NOTE  C8 产物输出 = $(head -c 40 "$WORK/c8.out" 2>/dev/null)（文件顺序：mod_a 先、mod_b 后）"
else echo "  NOTE  C8 无产物"; fi

say "[9] C9 诊断可定位：提示须点名冲突名 'f'"
chk
if has "$(cat "$WORK/c1.log")" "'f'"; then ok "C9 点名 'f'"; else bad "C9 未点名冲突名（现：$(head -c 80 "$WORK/c1.log")）"; fi

if [ "$nscan" -eq 0 ]; then echo "❌ 扫描面为 0 ⇒ 判红"; exit 3; fi
echo "── 扫描面 nscan=$nscan · 通过 $pass · 失败 $fails"
[ "$fails" -eq 0 ] || exit 1
echo "M523-DUP-TOPLEVEL-OK nscan=$nscan"
