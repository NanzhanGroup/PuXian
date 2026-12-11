#!/bin/bash
# ═══════════════════════════════════════════════════════════════════════
# M508 门：解释轨深递归 + `@tailrec`（缺陷 1153）
# ---------------------------------------------------------------
# 修前（0.2.507 实测）：
#   · 解释轨用户递归 **~2400 帧 SIGSEGV**（rc=139），5000 / 20000 / 互递归 5000 /
#     try 包住 5000 全部信号退出 —— 用户拿不到任何错误信息；
#   · docs/ERROR_CODES.md §2.2 早已登记 `R2003 栈溢出`，但实现里 **0 次**出现；
#   · docs/spec.md §6.4 承诺「`@tailrec` 保证栈安全（脚本模式同样生效）」，
#     而 `@` 是**词法错误 E1001**，`TAILCALL` 只在 bc_pxe.px 被**读取**、无发射点。
# 修法（三处，均在本仓）：
#   ① 解释器调用深度守卫：`i_call_function` 超 PX_MAX_CALL_DEPTH(30000) ⇒ R2003
#      （普通运行时错误，可读、带位置、可被 try/catch 接住）；
#   ② `px run` 给解释器子进程栈 256 MiB（PX_RUN_STACK_KB 可覆盖，0=系统默认）——
#      深递归靠真实栈，8 MiB 默认在 ~2400 帧就打穿；
#   ③ `@tailrec`：词法认注解 / parser 贴 def（FuncDef 第 8 位）/ 解释器 Return 处
#      识别**直接自递归尾调用** ⇒ 返回 tailcall 流，`i_call_function` 换参重跑函数体
#      （trampoline，栈深度恒为 1）。
# 判据（逐条可单独变红）：
#   P1 浅递归 100 正常 · P2 编译轨 --fast 100000 正常（两轨分叉的正控）· P3 累加器 500
#   C1 非尾递归 5000 · C2 20000 · C3 互递归 5000 · C4 try/catch 包住 5000 —— 均不得信号退出
#      （允许 rc=0，或 rc≠0 且输出含 R2003）
#   C5 `@tailrec` 深递归 100000 必须跑出 100000（栈深度恒为 1）
# 前提自证：打印全仓实现里 `R2003` 的出现次数（修前 0 ⇒ 文档承诺没落地）。
# 用法：./examples/m508_recursion/verify.sh
# 退出码：0 = 绿，1 = 红。
# ═══════════════════════════════════════════════════════════════════════
set -uo pipefail
# 门级互斥锁（M276）：本门会调 px build（共享 .rtcache / 编译槽），必须与其它门互斥
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
PX="${PX_BIN:-$ROOT/tools/px}"
REPO="${PX_REPO:-$ROOT}"
T=$(mktemp -d /tmp/m508rec.XXXXXX); PASS=0; FAIL=0
trap 'rm -rf "$T"' EXIT
ok()  { PASS=$((PASS+1)); printf '  PASS  %s\n' "$1"; }
bad() { FAIL=$((FAIL+1)); printf '  FAIL  %s  (%s)\n' "$1" "$2"; }
run() { local f=$1; shift; ( ulimit -v 4000000; ulimit -c 0; timeout 120 "$PX" run "$@" "$f" ) 2>&1; }
noSignal() { # name rc out
  if [ "$2" -ge 128 ]; then bad "$1" "信号退出 rc=$2（契约要求 R2003 或成功）"; return; fi
  if [ "$2" -eq 0 ] || printf '%s' "$3" | grep -q "R2003"; then ok "$1"; else bad "$1" "rc=$2 且无 R2003: $3"; fi; }

printf '  [前提自证] R2003 在全仓实现中的出现次数 = '
printf '%s\n' "$(cd "$REPO" && grep -rn "R2003" --include=*.c --include=*.h --include=*.px runtime/ selfhost/ tools/ 2>/dev/null | wc -l)"

rec() { cat > "$2" <<P
def f(n: int) -> int:
    if n <= 0:
        return 0
    return 1 + f(n - 1)
print(str(f($1)))
P
}

# ---------- 正控 ----------
rec 100 "$T/p1.px"; o=$(run "$T/p1.px"); rc=$?
if [ $rc -eq 0 ] && [ "$(printf '%s' "$o" | head -1)" = "100" ]; then ok "P1 浅递归 100 正常"; else bad "P1 浅递归 100 正常" "rc=$rc $o"; fi
rec 100000 "$T/p2.px"; o=$(run "$T/p2.px" --fast); rc=$?
if [ $rc -eq 0 ] && [ "$(printf '%s' "$o" | tail -1)" = "100000" ]; then ok "P2 编译轨(--fast) 深递归 100000 正常（两轨分叉实证）"; else bad "P2 编译轨(--fast) 深递归 100000" "rc=$rc $(printf '%s' "$o" | tail -1)"; fi
cat > "$T/p3.px" <<'P'
def g(n: int, acc: int) -> int:
    if n <= 0:
        return acc
    return g(n - 1, acc + 1)
print(str(g(500, 0)))
P
o=$(run "$T/p3.px"); rc=$?
if [ $rc -eq 0 ] && [ "$(printf '%s' "$o" | head -1)" = "500" ]; then ok "P3 累加器写法 500 正常"; else bad "P3 累加器写法 500 正常" "rc=$rc $o"; fi

# ---------- 负控（原缺陷必须被判红：深递归不得以信号退出） ----------
rec 5000 "$T/c1.px"; o=$(run "$T/c1.px"); rc=$?
noSignal "C1 非尾递归 5000 不得 SIGSEGV" "$rc" "$(printf '%s' "$o" | tail -2)"
rec 20000 "$T/c2.px"; o=$(run "$T/c2.px"); rc=$?
noSignal "C2 非尾递归 20000 不得 SIGSEGV" "$rc" "$(printf '%s' "$o" | tail -2)"
cat > "$T/c3.px" <<'P'
def a(n: int) -> int:
    if n <= 0:
        return 0
    return 1 + b(n - 1)
def b(n: int) -> int:
    if n <= 0:
        return 0
    return a(n - 1)
print(str(a(5000)))
P
o=$(run "$T/c3.px"); rc=$?
noSignal "C3 互递归（非尾位置）5000 不得 SIGSEGV" "$rc" "$(printf '%s' "$o" | tail -2)"
cat > "$T/c4.px" <<'P'
def f(n: int) -> int:
    if n <= 0:
        return 0
    return 1 + f(n - 1)
try:
    print(str(f(5000)))
catch e:
    print("CAUGHT " + str(e))
print("AFTER")
P
o=$(run "$T/c4.px"); rc=$?
noSignal "C4 try/catch 包住深递归也不得 SIGSEGV" "$rc" "$(printf '%s' "$o" | tail -2)"
cat > "$T/c5.px" <<'P'
@tailrec
def g(n: int, acc: int) -> int:
    if n <= 0:
        return acc
    return g(n - 1, acc + 1)
print(str(g(100000, 0)))
P
o=$(run "$T/c5.px"); rc=$?
if printf '%s' "$o" | grep -q "E1001"; then bad "C5 spec §6.4 的 @tailrec 必须可用（现为词法错误）" "$(printf '%s' "$o" | head -1)";
elif [ $rc -ge 128 ]; then bad "C5 @tailrec 深递归 100000 栈安全" "信号退出 rc=$rc";
elif [ $rc -eq 0 ] && [ "$(printf '%s' "$o" | head -1)" = "100000" ]; then ok "C5 @tailrec 深递归 100000 栈安全";
else bad "C5 @tailrec 深递归 100000 栈安全" "rc=$rc $o"; fi

printf '\n[m508_recursion] PASS=%d FAIL=%d\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
