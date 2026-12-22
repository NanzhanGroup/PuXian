#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w12_lock.sh —— W12：flock 双实例互斥 + 负控
# ------------------------------------------------------------
# 这不是 .px 用例（.px 层没有 flock 原语），而是**垫片级 C 测试**：
# 直接编 win32_compat.c，验证「父进程持锁 → 独立子进程加锁被拒」。
# 负控：PX_WIN_LOCK_NOP=1（flock 恒成功）⇒ 必须变红，否则判据不成立。
# 退出码：0 通过（正常绿 + 负控红）/ 1 不通过
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
OUT="tests/win32/build"
mkdir -p "$OUT"
EXE="$OUT/w12_lock_probe.exe"

command -v pxwin >/dev/null 2>&1 || { echo "缺 pxwin" >&2; exit 2; }
command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1 || { echo "缺 x86_64-w64-mingw32-gcc" >&2; exit 2; }

echo "── 编译 w12_lock_probe.exe ─────────────────────────────"
x86_64-w64-mingw32-gcc -O1 -I runtime/win32/shim \
  tests/win32/w12_lock_probe.c runtime/win32/shim/win32_compat.c \
  -o "$EXE" -lws2_32 -lbcrypt -lshell32 || { echo "编译失败" >&2; exit 2; }

echo "── ① 正常档：子进程必须被拒 ───────────────────────────"
pxwin "$EXE" >"$OUT/w12.lock.out" 2>&1
rc=$?
sed 's/^/   /' "$OUT/w12.lock.out"

echo "── ② 负控：关掉锁（PX_WIN_LOCK_NOP=1）必须变红 ────────"
PX_WIN_LOCK_NOP=1 pxwin "$EXE" >"$OUT/w12.lock.nop.out" 2>&1
rc_nop=$?
sed 's/^/   /' "$OUT/w12.lock.nop.out"

echo "═══════════════════════════════════════════════════════"
if [ "$rc" = 0 ] && [ "$rc_nop" != 0 ]; then
  echo "W12 PASSED（正常 rc=0 / 负控 rc=$rc_nop）"
  exit 0
fi
echo "W12 FAILED（正常 rc=$rc / 负控 rc=$rc_nop）—— 判据不成立"
exit 1
