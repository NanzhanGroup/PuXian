#!/usr/bin/env bash
# ============================================================
# 门（M523 · 缺陷 1083）· 改自 m471_match_exhaustive 立项草案（E3006 match 未穷尽）
#   历史：立项时 C6 写的是「运行期 R1003 现状」；M523 修后编译期就拒 ⇒ C6 改为「无产物」。
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
WORK=$(mktemp -d /tmp/m523match.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
fails=0; pass=0; nscan=0
ok(){ echo "  PASS  $*"; pass=$((pass+1)); }
bad(){ echo "  FAIL  $*"; fails=$((fails+1)); }
chk(){ nscan=$((nscan+1)); }
say(){ echo "── $*"; }
has(){ case "$1" in *"$2"*) return 0;; *) return 1;; esac; }

echo "══ m523_match_exhaustive · PX=$PX ($($PX --version 2>&1)) ══"
mkdir -p "$WORK/m"

# 缺一个变体（Blue），无 case _
cat > "$WORK/m/miss.px" <<'PXEOF'
enum Color:
    Red
    Green
    Blue

def main():
    c = Color.Red
    match c:
        case Red:
            print("red")
        case Green:
            print("green")
PXEOF
# 全覆盖三变体，无 case _
cat > "$WORK/m/full.px" <<'PXEOF'
enum Color:
    Red
    Green
    Blue

def main():
    c = Color.Green
    match c:
        case Red:
            print("red")
        case Green:
            print("green")
        case Blue:
            print("blue")
PXEOF
# 有 case _（任意情况都合法）
cat > "$WORK/m/wild.px" <<'PXEOF'
enum Color:
    Red
    Green
    Blue

def main():
    c = Color.Blue
    match c:
        case Red:
            print("red")
        case _:
            print("other")
PXEOF
# int subject：静态不可穷尽 ⇒ 不得报
cat > "$WORK/m/ints.px" <<'PXEOF'
def main():
    x = 7
    match x:
        case 1:
            print("one")
        case 2:
            print("two")
PXEOF
# 运行期走到缺失分支（现状 = R1003）
cat > "$WORK/m/runtime.px" <<'PXEOF'
enum Color:
    Red
    Green
    Blue

def main():
    c = Color.Blue
    match c:
        case Red:
            print("red")
        case Green:
            print("green")
PXEOF

build_rc(){ timeout 60 "$PX" build "$1" > "$WORK/$2.log" 2>&1; return $?; }
lint_rc(){ timeout 30 "$PX" lint "$1" > "$WORK/$2.log" 2>&1; return $?; }

# P2 前提自证：夹具 enum 3 变体、match 只覆盖 2
nv=$(grep -cE '^    (Red|Green|Blue)$' "$WORK/m/miss.px")
nc=$(grep -c '^        case ' "$WORK/m/miss.px")
chk; [ "$nv" = 3 ] && [ "$nc" = 2 ] && ok "P2 前提：3 变体 / 2 case（确缺 Blue）" || bad "P2 前提不成立（变体 $nv / case $nc）"

say "[1] C1 漏变体 + 无 case _ ⇒ build 必须拒绝并报 E3006"
build_rc "$WORK/m/miss.px" c1; r=$?
chk
if [ "$r" = 0 ]; then bad "C1 build rc=0（无静态穷尽检查）"
else if has "$(cat "$WORK/c1.log")" "E3006"; then ok "C1 rc=$r 且点名 E3006"; else bad "C1 rc=$r 但无 E3006"; fi; fi

say "[2] C2 lint 必须报同一问题"
lint_rc "$WORK/m/miss.px" c2; r=$?
chk; [ "$r" = 0 ] && bad "C2 lint rc=0（0 错误 0 警告）" || ok "C2 lint rc=$r"

say "[3] C3 正控：全覆盖且无 case _ ⇒ build 必须通过"
build_rc "$WORK/m/full.px" c3; r=$?
chk; [ "$r" = 0 ] && ok "C3 全覆盖 build rc=0（不误伤）" || bad "C3 误伤：rc=$r $(head -1 "$WORK/c3.log")"

say "[4] C4 正控：有 case _ ⇒ build 通过"
build_rc "$WORK/m/wild.px" c4; r=$?
chk; [ "$r" = 0 ] && ok "C4 case _ build rc=0" || bad "C4 误伤 rc=$r"

say "[5] C5 正控：int subject 无 case _ ⇒ 不得报（静态不可穷尽）"
build_rc "$WORK/m/ints.px" c5; r=$?
chk; [ "$r" = 0 ] && ok "C5 int match build rc=0（不误伤）" || bad "C5 误伤：把 int match 判成非穷尽 rc=$r"

say "[6] C6 修后：漏变体在编译期就拒（build rc≠0 + E3006，且无产物）"
build_rc "$WORK/m/runtime.px" c6b >/dev/null 2>&1; r=$?
chk; if [ "$r" != 0 ] && has "$(cat "$WORK/c6b.log" 2>/dev/null)" "E3006" && [ ! -x "$WORK/m/build/runtime" ]; then ok "C6 build rc=$r + E3006 且无产物"; else bad "C6 修后仍未静态拒（rc=$r，out=$(head -c 120 "$WORK/c6b.log" 2>/dev/null)）"; fi

say "[7] C7 表达式位置的 match（要求检查器走表达式，不只走语句）"
cat > "$WORK/m/expr.px" <<'PXEOF'
enum Color:
    Red
    Green
    Blue

def pick(c):
    let name = match c:
        case Red:
            "red"
        case Green:
            "green"
    return name

def main():
    print(pick(Color.Red))
PXEOF
build_rc "$WORK/m/expr.px" c7; r=$?
chk
if [ "$r" = 0 ]; then bad "C7 表达式位置 match build rc=0（漏检查）"
else if has "$(cat "$WORK/c7.log")" "E3006"; then ok "C7 rc=$r 且点名 E3006"; else bad "C7 rc=$r 但无 E3006"; fi; fi

if [ "$nscan" -eq 0 ]; then echo "❌ 扫描面为 0 ⇒ 判红"; exit 3; fi
echo "── 扫描面 nscan=$nscan · 通过 $pass · 失败 $fails"
[ "$fails" -eq 0 ] || exit 1
echo "M523-MATCH-EXHAUSTIVE-OK nscan=$nscan"
