#!/usr/bin/env bash
# ============================================================
# m523_flow_static —— 缺陷 1067（顶层 return）+ 1068（循环外 break/continue）
# ------------------------------------------------------------
# 病史（修前 0.2.522）：
#   · 顶层 `return`：px build rc=0（产物按 return 退），main 被吞；lint 0/0
#   · 循环外 break/continue：run R1005 · build rc=1 但漏内部符号 `bc_emit_stmt_inner ... R2001`；lint 0/0
# 修法（M523 第二段 · commit a31e86d6）：cg_module.px 加 cgm_flow_walk / cgm_check_flow，
#   Return 且 in_func==0 ⇒ E4006；Break/Continue 且 loops==0 ⇒ E4007；lint_core.px 同构一份。
# 判据：C1-C3 三桩（顶层 return / 循环外 break / 循环外 continue）build 必须拒且点名错误码；
#       C4 lint 同样报；P1-P4 正控（函数 return / for+while 里 break/continue / 嵌套）不得误伤。
# 用法：bash examples/m523_flow_static/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
TMP=$(mktemp -d /tmp/m523flow.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }
has() { case "$1" in *"$2"*) return 0;; *) return 1;; esac; }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P0 二进制：$V" ;; *) bad "P0 不可用：$V"; exit 3 ;; esac

cat > "$TMP/topret.px" <<'PXEOF'
print("before")
return 7
print("after")
PXEOF
cat > "$TMP/brk.px" <<'PXEOF'
def main():
    print("x")
    break
PXEOF
cat > "$TMP/cont.px" <<'PXEOF'
def main():
    print("x")
    continue
PXEOF
cat > "$TMP/ok_loops.px" <<'PXEOF'
def f(n: int) -> int:
    var s = 0
    for i in range(n):
        if i == 3:
            continue
        if i > 8:
            break
        s = s + i
    var j = 0
    while true:
        j = j + 1
        if j >= 2:
            break
    return s + j

def main():
    print(str(f(20)))
PXEOF

"$PX" build "$TMP/topret.px" > "$TMP/topret.log" 2>&1; r=$?
chk_top=$r
[ "$r" != 0 ] && has "$(cat "$TMP/topret.log")" "E4006" \
  && ok "C1 顶层 return：build rc=$r + E4006" \
  || bad "C1 顶层 return 未静态拒（rc=$r out=$(head -c 120 "$TMP/topret.log")）"

"$PX" build "$TMP/brk.px" > "$TMP/brk.log" 2>&1; r=$?
[ "$r" != 0 ] && has "$(cat "$TMP/brk.log")" "E4007" \
  && ok "C2 循环外 break：build rc=$r + E4007" \
  || bad "C2 循环外 break 未静态拒（rc=$r out=$(head -c 120 "$TMP/brk.log")）"

"$PX" build "$TMP/cont.px" > "$TMP/cont.log" 2>&1; r=$?
[ "$r" != 0 ] && has "$(cat "$TMP/cont.log")" "E4007" \
  && ok "C3 循环外 continue：build rc=$r + E4007" \
  || bad "C3 循环外 continue 未静态拒（rc=$r out=$(head -c 120 "$TMP/cont.log")）"

"$PX" lint "$TMP/topret.px" > "$TMP/lint.log" 2>&1; r=$?
[ "$r" != 0 ] && has "$(cat "$TMP/lint.log")" "E4006" \
  && ok "C4 lint 也报 E4006（rc=$r）" \
  || bad "C4 lint 未报（rc=$r out=$(head -c 120 "$TMP/lint.log")）"

"$PX" run "$TMP/topret.px" > "$TMP/run.log" 2>&1; r=$?
[ "$r" != 0 ] && has "$(cat "$TMP/run.log")" "E4006" \
  && ok "C5 解释轨也拒 E4006（rc=$r）" \
  || bad "C5 解释轨未拒（rc=$r out=$(head -c 120 "$TMP/run.log")）"

rm -rf "$TMP/build"
"$PX" build "$TMP/ok_loops.px" > "$TMP/ok.log" 2>&1; r=$?
if [ "$r" = 0 ] && [ -x "$TMP/build/ok_loops" ]; then
    out="$(timeout 15 "$TMP/build/ok_loops" 2>&1)"; r2=$?
    [ "$r2" = 0 ] && [ "$out" = "35" ] \
      && ok "P1 正控：合法循环/函数 return build+run 通过（输出 $out）" \
      || bad "P1 正控产物行为异常（rc=$r2 out=$out）"
else
    bad "P1 正控被误伤（rc=$r out=$(head -c 120 "$TMP/ok.log")）"
fi

"$PX" run "$TMP/ok_loops.px" > "$TMP/okrun.out" 2>&1; r=$?
[ "$r" = 0 ] && [ "$(cat "$TMP/okrun.out")" = "35" ] \
  && ok "P2 解释轨正控输出 35" \
  || bad "P2 解释轨正控异常（rc=$r out=$(head -c 80 "$TMP/okrun.out")）"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M523-FLOW-STATIC-OK"; exit 0; }
echo "M523-FLOW-STATIC-RED"; exit 1
