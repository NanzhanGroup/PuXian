#!/usr/bin/env bash
# ============================================================
# M523 · px fmt 语法闸（缺陷 1079）—— 改自立项草案 verify.sh（20261206-D1079-FMT）
# ------------------------------------------------------------
# 病史（2026-12-06 实测 px 0.2.467）：
#   A `px fmt bad.px`        ⇒ rc=0，打出「格式化结果」（该文件 pxpar/pxlint 均 rc=1 语法错误）
#   B `px fmt bad.px -w`     ⇒ rc=0 +「已格式化」+ **覆盖写**（改写后仍语法错误）
#   C `px fmt bad.px --check`⇒ 报「格式需要调整（运行 pxc fmt -w 修复）」—— 指引用户执行 B
#   根因：tools/pxfmt.px 只经 lex_tokens_keep + fmt_format，全程不经 parser。
#   正确形态参照 gofmt：语法错误 ⇒ rc≠0、不输出、不写盘。
#
# 本门判据（10 条）：P1 前提 · C1/C2/C3 三条假成功面 · C4-C7 正控不误伤 · C9 全仓抽样不升
# 负控件 = 修复前的 pxfmt 本身（C1/C2/C3 在它上面必然红）。
# 注意：本门内一律用重定向 + 变量判 rc，**不用 `cmd | grep -q`**（pipefail 棘轮 pkg_pipe_grep）。
#
# 用法: bash verify.sh [--px <px 二进制>] [--root <仓库根>]
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -u
cd "$(dirname "$0")/../.."
ROOT="$(pwd)"
PX="$ROOT/tools/px"
[ -x "$PX" ] || PX="/usr/bin/px"
while [ $# -gt 0 ]; do
  case "$1" in
    --px) PX="$2"; shift 2 ;;
    --root) ROOT="$2"; shift 2 ;;
    *) echo "未知选项 $1" >&2; exit 2 ;;
  esac
done
WORK="$(mktemp -d /tmp/m523_fmt.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
PASS=0; FAIL=0
ok(){ echo "  ✅ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ❌ $1"; FAIL=$((FAIL+1)); }
has(){ case "$1" in *"$2"*) return 0;; *) return 1;; esac; }

# ---------- 夹具 ----------
# 语法错误：`:` 后同行语句（parser 拒绝 E2001，lexer 接受）
cat > "$WORK/bad.px" <<'PXEOF'
def main()->int:
  for i in range(3):print(i)
  return 0
PXEOF
# 合法但格式极乱（正控用）
cat > "$WORK/ugly1.px" <<'PXEOF'
def  add( x:int , y:int )->int:
    return x+y
def main():
      print( add( 1 , 2 ) )
PXEOF
cat > "$WORK/ugly2.px" <<'PXEOF'
def main():
      let m={"k":1}
      for k in m:
            print( k , m[k] )
PXEOF
cp "$ROOT/examples/hello.px" "$WORK/legal1.px" 2>/dev/null || printf 'def main():\n    print("hi")\n' > "$WORK/legal1.px"

pxpar_bin="$ROOT/bootstrap/pxpar"
[ -x "$pxpar_bin" ] || pxpar_bin=""

# ---------- P1 前提 ----------
"$PX" fmt "$WORK/bad.px" >"$WORK/pre.out" 2>"$WORK/pre.err"; pre_rc=$?
if [ -n "$pxpar_bin" ]; then
  "$pxpar_bin" "$WORK/bad.px" >"$WORK/par.out" 2>&1; par_rc=$?
  par_who="pxpar"
else
  "$PX" lint "$WORK/bad.px" >"$WORK/par.out" 2>&1; par_rc=$?
  par_who="pxlint"
fi
if [ "$par_rc" -ne 0 ]; then
  ok "P1 前提：夹具确为语法错误（$par_who rc=$par_rc）"
else
  bad "P1 前提不成立：夹具被 $par_who 接受（判据无意义）"; head -3 "$WORK/par.out"
fi

# ---------- C1 语法错误 + stdout ----------
if [ "$pre_rc" -ne 0 ] && has "$(cat "$WORK/pre.err")" "语法错误" && ! has "$(cat "$WORK/pre.out")" "for i in range"; then
  ok "C1 语法错误 + stdout：rc=$pre_rc 且报语法错误、无格式化输出"
else
  bad "C1 假成功：rc=$pre_rc（期望非 0）stdout=$(head -1 "$WORK/pre.out")"
fi

# ---------- C2 语法错误 + -w 不得写盘 ----------
cp "$WORK/bad.px" "$WORK/bad_w.px"
sha0=$(sha256sum "$WORK/bad_w.px" | cut -d' ' -f1)
"$PX" fmt "$WORK/bad_w.px" -w >"$WORK/w.out" 2>"$WORK/w.err"; w_rc=$?
sha1=$(sha256sum "$WORK/bad_w.px" | cut -d' ' -f1)
if [ "$w_rc" -ne 0 ] && [ "$sha0" = "$sha1" ]; then
  ok "C2 语法错误 + -w：rc=$w_rc 且文件未被改写"
else
  bad "C2 破坏性写入：rc=$w_rc sha ${sha0:0:8}→${sha1:0:8}（期望 rc≠0 且 sha 不变）"
fi

# ---------- C3 语法错误 + --check 必须报语法错误 ----------
"$PX" fmt "$WORK/bad.px" --check >"$WORK/ck.out" 2>"$WORK/ck.err"; ck_rc=$?
msg="$(cat "$WORK/ck.out")$(cat "$WORK/ck.err")"
if [ "$ck_rc" -ne 0 ] && has "$msg" "语法错误" && ! has "$msg" "格式需要调整"; then
  ok "C3 --check：rc=$ck_rc 且报语法错误（不再误导去 -w）"
else
  bad "C3 误导：rc=$ck_rc msg=$(echo "$msg" | head -1)"
fi

# ---------- C4 合法文件 -w 仍工作且 lint rc 不升 ----------
cp "$WORK/legal1.px" "$WORK/legal1_w.px"
"$PX" lint "$WORK/legal1_w.px" >/dev/null 2>&1; l0=$?
"$PX" fmt "$WORK/legal1_w.px" -w >"$WORK/l.out" 2>"$WORK/l.err"; l_rc=$?
"$PX" lint "$WORK/legal1_w.px" >/dev/null 2>&1; l1=$?
if [ "$l_rc" -eq 0 ] && [ "$l1" -le "$l0" ]; then
  ok "C4 合法文件 + -w：rc=0 且 lint rc 不升（$l0→$l1）"
else
  bad "C4 合法文件被误拒/改坏：rc=$l_rc lint $l0→$l1"
fi

# ---------- C5 幂等 ----------
"$PX" fmt "$WORK/legal1.px" >"$WORK/i1.px" 2>/dev/null
"$PX" fmt "$WORK/i1.px" >"$WORK/i2.px" 2>/dev/null
if cmp -s "$WORK/i1.px" "$WORK/i2.px"; then
  ok "C5 幂等：fmt(fmt(x)) == fmt(x)"
else
  bad "C5 不幂等"; diff "$WORK/i1.px" "$WORK/i2.px" | head -4
fi

# ---------- C6 语义等价（hello / fib） ----------
sem_bad=0
for nm in hello fib; do
  src="$ROOT/examples/$nm.px"
  [ -f "$src" ] || continue
  "$PX" run "$src" >"$WORK/$nm.o" 2>&1
  "$PX" fmt "$src" >"$WORK/$nm.f" 2>/dev/null
  cp "$WORK/$nm.f" "$WORK/$nm.fp.px"
  "$PX" run "$WORK/$nm.fp.px" >"$WORK/$nm.n" 2>&1
  cmp -s "$WORK/$nm.o" "$WORK/$nm.n" || { sem_bad=$((sem_bad+1)); echo "     ⚠ $nm 输出不同"; }
done
[ "$sem_bad" -eq 0 ] && ok "C6 合法文件语义等价（examples/hello/fib）" || bad "C6 有 $sem_bad 个文件输出改变"

# ---------- C7 正控不误伤：格式极乱但合法 ⇒ 仍能格式化 ----------
u_ok=0
for u in ugly1 ugly2; do
  "$PX" fmt "$WORK/$u.px" >"$WORK/$u.f" 2>"$WORK/$u.e"; urc=$?
  if [ "$urc" -eq 0 ] && [ -s "$WORK/$u.f" ]; then u_ok=$((u_ok+1)); else echo "     ⚠ $u rc=$urc $(head -1 "$WORK/$u.e")"; fi
done
[ "$u_ok" -eq 2 ] && ok "C7 正控：合法乱格式 2/2 仍被格式化（未一律拒绝）" || bad "C7 正控失败 $u_ok/2 —— 可能是「一律拒绝」的假修"

# ---------- C9 全仓抽样 12 个：fmt 产物 lint rc 不升 ----------
n=0; rise=0
while IFS= read -r f; do
  [ -n "$f" ] || continue
  "$PX" lint "$f" >/dev/null 2>&1; a=$?
  "$PX" fmt "$f" >"$WORK/s.px" 2>/dev/null || continue
  "$PX" lint "$WORK/s.px" >/dev/null 2>&1; b=$?
  n=$((n+1))
  if [ "$a" -eq 0 ] && [ "$b" -ne 0 ]; then rise=$((rise+1)); echo "     ⚠ 引入新错：$f"; fi
done <<EOF
$(find "$ROOT" -name '*.px' -not -path "$ROOT/bootstrap/*" 2>/dev/null | head -12)
EOF
[ "$rise" -eq 0 ] && ok "C9 抽样 $n 个 .px：fmt 不引入新诊断错误" || bad "C9 有 $rise 个文件被格式化后 lint 转红"

echo
echo "══ 汇总：通过 $PASS · 失败 $FAIL ══"
[ "$FAIL" -eq 0 ] && echo "M523-FMT-PARSE-GATE-OK"
exit $([ "$FAIL" -eq 0 ] && echo 0 || echo 1)
