#!/usr/bin/env bash
# ============================================================
# M470 · 顶层 「?」 与 try/catch（缺陷 1096）
# ------------------------------------------------------------
# 病灶（修前 px 0.2.469，逐条实测）：
#   A 「try { let v = f()? }」（顶层 · Err）  解释/VM 轨 ⇒ catch 载荷 = {__prop__: Err(boom)}
#                                          C 轨       ⇒ R1004: 顶层不能使用错误传播 ?（仅函数内可用）
#   C 同上但值为 null                       解释/VM 轨 ⇒ {__prop__: null}
#   G 函数内 「try { return f()? }」          解释/VM 轨 ⇒ catch 捕到了 「?」（caught:{__prop__: Err(x)}）·
#                                          C 轨       ⇒ 「?」 传播出函数（v=Err(x)）
#   ⇒ ① 内部表示外泄（「__prop__」 是解释器内部标记）② 轨间不一致（spec §17 要求解释轨与 C 轨一致）
#
# 修法（4 处）：interp.px 加 g_fn_depth · icall.px 在 i_call_function wrapper 里增/减 ·
#   iexpr.px 的 Try 节点在 **「?」 处**做顶层判据（与 cg_expr.px:783 / vm.c:1156 同一落点）·
#   istmt.px 的 TryCatch **不捕获** __prop__（原样上抛）。
#
# 判据：C1..C3 三种形态**解释轨 ⇄ C 轨同文**且不含内部标记；C4..C6 正控（顶层无 try / 取 Ok /
#   函数内传播）；C7 正控（M523 · D1081：R2xxx 不可捕获 ⇒ try 不吞 panic）；
#   C8 静态守卫（修法在位 —— 修前件必红）。
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
TMP=$(mktemp -d /tmp/m470_errprop.XXXXXX); trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

# ---------- 夹具 ----------
cat > "$TMP/A.px" <<'EOF'
def f():
    return Err("boom")

try:
    let v = f()?
    print("no")
catch e:
    print("e=" + str(e))
EOF
cat > "$TMP/B.px" <<'EOF'
def f():
    return Err("boom")

let v = f()?
print("after=" + str(v))
EOF
cat > "$TMP/C.px" <<'EOF'
def f():
    return null

try:
    let v = f()?
    print("no")
catch e:
    print("e=" + str(e))
EOF
cat > "$TMP/D.px" <<'EOF'
def f():
    return 7

try:
    let v = f()?
    print("v=" + str(v))
catch e:
    print("e=" + str(e))
EOF
cat > "$TMP/E.px" <<'EOF'
def f():
    return Err("boom")

def g():
    let v = f()?
    return v

try:
    let r = g()
    print("r=" + str(r))
catch e:
    print("e=" + str(e))
EOF
cat > "$TMP/G.px" <<'EOF'
def f():
    return Err("x")

def g():
    try:
        return f()?
    catch e:
        return "caught:" + str(e)

print("v=" + str(g()))
EOF
cat > "$TMP/P.px" <<'EOF'
try:
    panic("p")
catch e:
    print("panic-caught=" + str(e))
EOF

# 跑一轨：输出 rc + stdout（stderr 单独取）
run_track() {   # $1=track(空=默认) $2=file $3=outprefix
  local tr="$1" f="$2" pre="$3"
  if [ -z "$tr" ]; then
    "$PX" run "$f" > "$pre.out" 2> "$pre.err"; echo $? > "$pre.rc"
  else
    "$PX" run "$tr" "$f" > "$pre.out" 2> "$pre.err"; echo $? > "$pre.rc"
  fi
}
three_track() {   # $1=tag $2=file → 设 TR_* 变量；打印解释轨/C 轨摘要
  local tag="$1" f="$2"
  run_track "" "$f" "$TMP/$tag.vm"
  run_track "--interp" "$f" "$TMP/$tag.ip"
  run_track "--fast" "$f" "$TMP/$tag.cf"
  echo "     各轨 stdout: vm=[$(cat "$TMP/$tag.vm.out")] interp=[$(cat "$TMP/$tag.ip.out")] c=[$(cat "$TMP/$tag.cf.out")]"
  echo "     各轨 rc    : vm=$(cat "$TMP/$tag.vm.rc") interp=$(cat "$TMP/$tag.ip.rc") c=$(cat "$TMP/$tag.cf.rc")"
}
all_same() {   # $1=tag → 0=各轨 stdout+rc 全同
  local t="$1"
  [ "$(cat "$TMP/$t.vm.out")" = "$(cat "$TMP/$t.ip.out")" ] || return 1
  [ "$(cat "$TMP/$t.vm.out")" = "$(cat "$TMP/$t.cf.out")" ] || return 1
  [ "$(cat "$TMP/$t.vm.rc")" = "$(cat "$TMP/$t.ip.rc")" ] || return 1
  [ "$(cat "$TMP/$t.vm.rc")" = "$(cat "$TMP/$t.cf.rc")" ] || return 1
  return 0
}

echo "[1/8] C1 顶层 「?」 落在 try 内 · Err ⇒ 解释轨 ⇄ C 轨同文且不含内部标记"
three_track A "$TMP/A.px"
all_same A && ok "C1 各轨 stdout+rc 一致" || bad "C1 解释轨与 C 轨不一致（解释轨修前给 {__prop__: Err(boom)}）"
grep -q '__prop__' "$TMP/A.vm.out" "$TMP/A.ip.out" "$TMP/A.cf.out" 2>/dev/null && bad "C1 输出外泄内部标记 __prop__" || ok "C1 各轨均不含 __prop__"
grep -q 'R1004' "$TMP/A.vm.out" && ok "C1 catch 载荷是 R1004 文案（不是内部 dict）" || bad "C1 catch 载荷不是 R1004（实得 '$(cat "$TMP/A.vm.out")'）"

echo
echo "[2/8] C2 同上 · 值为 null"
three_track C "$TMP/C.px"
all_same C && ok "C2 解释轨与 C 轨一致" || bad "C2 解释轨与 C 轨不一致（解释轨修前给 {__prop__: null}）"
grep -q '__prop__' "$TMP/C.vm.out" "$TMP/C.ip.out" "$TMP/C.cf.out" 2>/dev/null && bad "C2 输出外泄内部标记" || ok "C2 各轨均不含 __prop__"

echo
echo "[3/8] C3 函数内 try + 「?」 ⇒ 「?」 传播出函数（catch 不截获）"
three_track G "$TMP/G.px"
all_same G && ok "C3 解释轨与 C 轨一致" || bad "C3 解释轨与 C 轨不一致（解释轨修前 caught:{__prop__: …}）"
[ "$(cat "$TMP/G.vm.out")" = "v=Err(x)" ] && ok "C3 结果为 v=Err(x)" || bad "C3 结果不是 v=Err(x)（实得 '$(cat "$TMP/G.vm.out")'）"

echo
echo "[4/8] C4 正控 · 顶层 「?」 无 try ⇒ 两轨 R1004 + rc=1"
three_track B "$TMP/B.px"
all_same B && ok "C4 解释轨与 C 轨一致" || bad "C4 解释轨与 C 轨不一致"
for t in vm ip cf; do
  [ "$(cat "$TMP/B.$t.rc")" = "1" ] || bad "C4 $t rc≠1"
  grep -q 'R1004' "$TMP/B.$t.err" || bad "C4 $t stderr 缺 R1004"
done
grep -q 'R1004' "$TMP/B.vm.err" && grep -q 'R1004' "$TMP/B.ip.err" && grep -q 'R1004' "$TMP/B.cf.err" && ok "C4 各轨 stderr 都是 R1004（rc=1）"

echo
echo "[5/8] C5 正控 · 顶层 「?」 取 Ok ⇒ 不误伤"
three_track D "$TMP/D.px"
all_same D && [ "$(cat "$TMP/D.vm.out")" = "v=7" ] && ok "C5 两轨 v=7" || bad "C5 期望两轨 v=7（实得 '$(cat "$TMP/D.vm.out")'）"

echo
echo "[6/8] C6 正控 · 函数内 「?」 无 try ⇒ 传播为返回值"
three_track E "$TMP/E.px"
all_same E && [ "$(cat "$TMP/E.vm.out")" = "r=Err(boom)" ] && ok "C6 两轨 r=Err(boom)" || bad "C6 期望两轨 r=Err(boom)（实得 '$(cat "$TMP/E.vm.out")'）"

echo
echo "[7/8] C7 正控 · try 不得吞掉进程级致命（M523 · D1081 起 R2xxx 不可捕获）"
three_track P "$TMP/P.px"
all_same P && ok "C7 各轨 stdout+rc 一致" || bad "C7 各轨不一致（stdout/rc 分叉）"
for t in vm ip cf; do
  if [ "$(cat "$TMP/P.$t.rc")" != "0" ] \
     && grep -q 'R2001' "$TMP/P.$t.err" \
     && ! grep -q 'panic-caught' "$TMP/P.$t.out"; then
    ok "C7 $t panic 未被 try 捕获（rc=$(cat "$TMP/P.$t.rc") · R2001 在 stderr）"
  else
    bad "C7 $t 期望 rc≠0 + stderr R2001 + 无 panic-caught（实得 rc=$(cat "$TMP/P.$t.rc") out='$(cat "$TMP/P.$t.out")' err='$(head -c 120 "$TMP/P.$t.err")'）"
  fi
done

echo
echo "[8/8] C8 静态守卫 · 修法在位（修前件必红）"
grep -q 'g_fn_depth' selfhost/iexpr.px && ok "C8a iexpr.px 在 「?」 处做顶层判据（g_fn_depth）" || bad "C8a iexpr.px 缺 g_fn_depth 判据（修法被撤？）"
grep -q 'g_fn_depth' selfhost/icall.px && ok "C8b icall.px 调用边界维护 g_fn_depth" || bad "C8b icall.px 未维护 g_fn_depth"
grep -q '__prop__' selfhost/istmt.px && ok "C8c istmt.px 的 TryCatch 显式识别 __prop__（原样上抛）" || bad "C8c istmt.px 未识别 __prop__（try 仍会捕获传播标记）"

echo
echo "== M470 门结束：pass=$pass fail=$fail"
[ "$fail" = 0 ]
