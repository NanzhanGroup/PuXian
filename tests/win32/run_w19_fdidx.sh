#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w19_fdidx.sh —— W19：垫片里「按 fd / 信号号直接索引的定长数组」
# ------------------------------------------------------------
# W18 的教训：垫片凡是用 `arr[fd]` / `arr[SOCKET]` 的定长数组，在 wine 的步长 8 句柄下
#   第 ~505 个并发套接字就越界（静默不登记 / 返 EBADF）。W18 清了 2 处，W19 又清 2 处：
#     · fcntl 的 g_nonblock[4096]（O_NONBLOCK 标志位）
#     · sigaction 的 g_px_sig_handlers[8]（按信号号索引 ⇒ SIGTERM/SIGBREAK 从未登记）
# 判据（垫片级，直接编 win32_compat.c）：
#   ① 正控：600 条 TCP 连接（SOCKET 必然越过 4096）逐个 F_SETFL/F_GETFL ⇒ rc=0
#   ② 负控：PX_NB_LEGACY=1 还原 4096 值域 ⇒ fd ≥ 4096 必须 EBADF ⇒ rc!=0
# 退出码：0 通过 / 1 不通过 / 2 环境错
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
OUT="tests/win32/build"
mkdir -p "$OUT"
EXE="$OUT/w19_fd_index_probe.exe"

command -v pxwin >/dev/null 2>&1 || { echo "缺 pxwin" >&2; exit 2; }
command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1 || { echo "缺 x86_64-w64-mingw32-gcc" >&2; exit 2; }

echo "── 编译 w19_fd_index_probe.exe ────────────────────────"
x86_64-w64-mingw32-gcc -O1 -I runtime/win32/shim \
  tests/win32/w19_fd_index_probe.c runtime/win32/shim/win32_compat.c \
  -o "$EXE" -lws2_32 -lbcrypt -lshell32 2>"$OUT/w19.fdidx.cc.log" || { echo "编译失败（见 $OUT/w19.fdidx.cc.log）" >&2; exit 2; }

echo "── ① 正控：600 条连接（SOCKET 值越过 4096）────────────"
pxwin "$EXE" 600 >"$OUT/w19.fdidx.ok.out" 2>&1
rc=$?
sed 's/^/   /' "$OUT/w19.fdidx.ok.out"

echo "── ② 负控：PX_NB_LEGACY=1（fd ≥ 4096 必须 EBADF）──────"
PX_NB_LEGACY=1 pxwin "$EXE" 600 >"$OUT/w19.fdidx.neg.out" 2>&1
rcN=$?
sed 's/^/   /' "$OUT/w19.fdidx.neg.out"

echo "═══════════════════════════════════════════════════════"
if [ "$rc" = 0 ] && [ "$rcN" != 0 ] && [ "$rcN" != 2 ]; then
  echo "W19-FDIDX PASSED（正控 rc=0 / 负控 rc=$rcN）"
  exit 0
fi
echo "W19-FDIDX FAILED（正控 rc=$rc / 负控 rc=$rcN）—— 判据不成立"
exit 1
