#!/usr/bin/env bash
# ============================================================
# m528_ctrack_parity —— 缺陷 1081 / 1082 的 C 轨同步（M528 · 在册红门两条的销账门）
# ------------------------------------------------------------
# 病史（只命中 aarch64 CI）：aarch64 runner 无 VM 轨编译器（bootstrap/pxc_vm 是 x86_64 件）
#   ⇒ tools/px 自动落 C 轨（engine=c）。M523 落地的 D1081/D1082 语义只在 VM/解释轨：
#     · D1082 重复顶层 def：C 轨把两条 def f() 都发射 ⇒ gcc `redefinition of fn_f` ⇒ rc=1
#       （VM 轨：E4001 警告 + rc=0 + 后者胜）；
#     · D1081 无限递归：C 轨编成原生 C 递归 ⇒ 8MiB 栈打穿 SIGSEGV(139)，无 R2003。
# 修法（M528）：
#   · codegen.px（C 轨）：cg_generate 只由**最后一个**同名 FuncDef 生成 C 函数并注册
#     （与 VM/解释轨同语义：后者胜）⇒ cg_last_def；
#   · runtime.c（C 轨）：px_srcfunc / px_srcpos（cg 必发）里判栈深 ⇒ R2003；判据 =
#     pthread_getattr_np 的栈界 + margin（RLIMIT_STACK=unlimited 时退回 px_call 帧深计数
#     200000，与 VM 轨同值）。守卫**不能放 px_call**（会让 GCC 丢尾调用：aarch64 每层
#     80B→224B，m508 P2 的 f(100000) 反被误杀）。
# 判据：
#   C1 C 轨跑 m523_dup_toplevel（PX_BUILD_ENGINE=c）⇒ rc=0
#   C2 C 轨跑 m523_fatal_uncatchable（PX_BUILD_ENGINE=c）⇒ rc=0
#   P1 C 轨 dup 夹具：build rc=0 · E4001 警告在 · 跑出 2（后者胜 · 与 VM 轨同值）· dup.c 只有 1 个 fn_f 定义
#   P2 正控 · 守卫不得误杀：C 轨 f(100000) 深递归 ⇒ rc=0 输出 100000（= m508 P2 的正控面）
#   N1 负控 · 守卫关掉（PX_C_STACK_GUARD=0）⇒ 无限递归必回到信号退出（非 R2003）
#   N2 负控 · 生成 C 再复制一份 fn_f（模拟未去重）⇒ cc 必报 redefinition
#   S1 静态守卫：runtime.c 两处调用点在位 · codegen.px cg_last_def 在位
# 用法：bash examples/m528_ctrack_parity/verify.sh
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
RT="$ROOT/runtime/runtime.c"
CG="$ROOT/selfhost/codegen.px"
TMP=$(mktemp -d /tmp/m528ct.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }
has() { case "$1" in *"$2"*) return 0;; *) return 1;; esac; }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P0 二进制：$V" ;; *) bad "P0 不可用：$V"; exit 3 ;; esac

echo "── 夹具 ──"
M="$TMP/m"; mkdir -p "$M"
cat > "$M/dup.px" <<'PXEOF'
def f():
    return 1

def f():
    return 2

def main():
    print(str(f()))
PXEOF
cat > "$M/rec.px" <<'PXEOF'
def rec(n: int) -> int:
    return rec(n + 1)
def main():
    print(str(rec(0)))
main()
PXEOF
cat > "$M/deep.px" <<'PXEOF'
def f(n: int) -> int:
    if n <= 0:
        return 0
    return 1 + f(n - 1)
print(str(f(100000)))
PXEOF

echo "── C1/C2：在册两门以 C 轨（PX_BUILD_ENGINE=c）重跑 ──"
PX_BUILD_ENGINE=c timeout 300 bash examples/m523_dup_toplevel/verify.sh > "$TMP/c1.log" 2>&1; r=$?
if [ "$r" = 0 ] && grep -q 'M523-DUP-TOPLEVEL-OK' "$TMP/c1.log"; then ok "C1 m523_dup_toplevel（C 轨）rc=0"
else bad "C1 m523_dup_toplevel（C 轨）rc=$r：$(grep -E '  FAIL' "$TMP/c1.log" | head -3 | tr '\n' ' ')"; fi
PX_BUILD_ENGINE=c timeout 300 bash examples/m523_fatal_uncatchable/verify.sh > "$TMP/c2.log" 2>&1; r=$?
if [ "$r" = 0 ] && grep -q 'M523-FATAL-UNCATABLE-OK' "$TMP/c2.log"; then ok "C2 m523_fatal_uncatchable（C 轨）rc=0"
else bad "C2 m523_fatal_uncatchable（C 轨）rc=$r：$(grep -E '  ❌' "$TMP/c2.log" | head -3 | tr '\n' ' ')"; fi

echo "── P1：C 轨 dup 夹具（后者胜 · 单一 fn_f 定义）──"
rm -rf "$M/build"
PX_BUILD_ENGINE=c timeout 120 "$PX" build "$M/dup.px" > "$TMP/p1_build.log" 2>&1; r=$?
[ "$r" = 0 ] && ok "P1a C 轨 build rc=0（修前 gcc redefinition ⇒ rc=1）" || bad "P1a C 轨 build rc=$r：$(tail -2 "$TMP/p1_build.log" | tr '\n' ' ')"
has "$(cat "$TMP/p1_build.log")" "E4001" && ok "P1b E4001 警告仍在（诊断不丢）" || bad "P1b 缺 E4001 警告"
if [ -x "$M/build/dup" ]; then
    o=$(timeout 15 "$M/build/dup" 2>&1); r=$?
    [ "$r" = 0 ] && [ "$(printf '%s' "$o" | tail -1)" = "2" ] && ok "P1c 跑出 2（后者胜 · 与 VM 轨同值）" || bad "P1c 实得 rc=$r out=[$o]"
else bad "P1c 无产物"; fi
nf=$(grep -c '^static LXValue fn_f(' "$M/build/dup.c" 2>/dev/null || echo 0)
[ "$nf" = 1 ] && ok "P1d 生成 C 只有 1 个 fn_f 定义（实得 $nf）" || bad "P1d fn_f 定义数=$nf（应 1）"
[ -f "$M/build/dup.c" ] && cp "$M/build/dup.c" "$TMP/dup.c"

echo "── P2：正控 · C 轨深递归 f(100000) 不得被守卫误杀 ──"
rm -rf "$M/build"
PX_BUILD_ENGINE=c timeout 120 "$PX" build "$M/deep.px" > "$TMP/p2_build.log" 2>&1
if [ -x "$M/build/deep" ]; then
    o=$(timeout 60 "$M/build/deep" 2>&1); r=$?
    [ "$r" = 0 ] && [ "$(printf '%s' "$o" | tail -1)" = "100000" ] && ok "P2 C 轨 f(100000) ⇒ 100000（rc=0）" || bad "P2 实得 rc=$r out=[$(printf '%s' "$o" | tail -1)]"
else bad "P2 C 轨 build 失败：$(tail -2 "$TMP/p2_build.log" | tr '\n' ' ')"; fi

echo "── P3：C 轨无限递归 ⇒ R2003（非信号退出）──"
rm -rf "$M/build"
PX_BUILD_ENGINE=c timeout 120 "$PX" build "$M/rec.px" > "$TMP/p3_build.log" 2>&1
if [ -x "$M/build/rec" ]; then
    o=$(timeout 60 "$M/build/rec" 2>&1); r=$?
    if [ "$r" != 0 ] && [ "$r" != 124 ] && [ "$r" -lt 128 ] && has "$o" "R2003"; then
        ok "P3 C 轨无限递归 ⇒ rc=$r + R2003"
    else bad "P3 实得 rc=$r out=[$(printf '%s' "$o" | tail -1)]"; fi
else bad "P3 C 轨 build 失败：$(tail -2 "$TMP/p3_build.log" | tr '\n' ' ')"; fi

echo "── N1 负控 · 守卫关掉（PX_C_STACK_GUARD=0）⇒ 必回到信号退出 ──"
if [ -x "$M/build/rec" ]; then
    o=$(PX_C_STACK_GUARD=0 timeout 60 "$M/build/rec" 2>&1); r=$?
    if [ "$r" -ge 128 ] || [ "$r" = 124 ]; then
        ok "N1 关守卫后 rc=$r（信号/超时 — 非 R2003，证明 P3/C2 的绿由守卫给出）"
    else bad "N1 关守卫后仍 rc=$r（out=$(printf '%s' "$o" | tail -1)）—— 判据无牙"; fi
else bad "N1 跳过（P3 无产物）"; fi

echo "── N2 负控 · 生成 C 再复制一份 fn_f（模拟未去重）⇒ cc 必报 redefinition ──"
if [ -f "$TMP/dup.c" ]; then
    python3 - "$TMP/dup.c" "$TMP/dup2.c" <<'PYEOF'
import sys
s=open(sys.argv[1]).read()
i=s.index("static LXValue fn_f(")
j=s.index("\n}\n", i)+3
open(sys.argv[2],'w').write(s[:j]+"\n"+s[i:j]+s[j:])
PYEOF
    cc -fsyntax-only -I "$ROOT/runtime" -I "$ROOT/runtime/third_party/miniz" -I "$ROOT/runtime/mbedtls/include" \
       -I "$ROOT/runtime/third_party/sqlite3" -I "$ROOT/runtime/third_party/zlib/include" -DPX_NO_QUIC "$TMP/dup2.c" > "$TMP/n2.log" 2>&1
    rc2=$?
    if [ "$rc2" != 0 ] && grep -q 'redefinition of' "$TMP/n2.log"; then
        ok "N2 两份 fn_f ⇒ cc 报 redefinition（P1d 判据有牙）"
    else bad "N2 复制后 cc rc=$rc2（未报 redefinition —— 判据无牙）"; fi
else bad "N2 跳过（无 dup.c）"; fi

echo "── S1 静态守卫 ──"
grep -q 'void px_srcfunc(const char\* name) { g_px_src_func = name; px_c_stack_guard_check(); }' "$RT" \
  && grep -q 'void px_srcpos(const char\* fn, int line) { g_px_src_func = fn; g_px_src_line = line; px_c_stack_guard_check(); }' "$RT" \
  && ok "S1a runtime.c：px_srcfunc / px_srcpos 都挂 px_c_stack_guard_check" || bad "S1a runtime.c 守卫调用点缺失"
grep -q 'cg_last_def' "$CG" && ok "S1b codegen.px：cg_last_def 在位" || bad "S1b codegen.px 缺 cg_last_def"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M528-CTRACK-PARITY-OK"; exit 0; }
echo "M528-CTRACK-PARITY-RED"; exit 1
