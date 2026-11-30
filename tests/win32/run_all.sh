#!/usr/bin/env bash
# ============================================================
# tests/win32/run_all.sh —— Windows 移植回归总入口
# ------------------------------------------------------------
#   ① run_win32_tests.sh   .px 用例：Linux 跑 + Windows 跑 → 逐字节对拍
#   ② run_w12_lock.sh      垫片级 C 用例：flock 双实例互斥 + 负控
# 退出码：0 全绿 / 1 有失败
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1

rc=0
echo "########## ① .px 用例（Linux ↔ Windows 对拍）##########"
tests/win32/run_win32_tests.sh || rc=1

echo
echo "########## ② 垫片级 C 用例 ##########"
tests/win32/run_w12_lock.sh || rc=1

echo
if [ "$rc" = 0 ]; then echo "run_all: ALL PASS"; else echo "run_all: FAILED"; fi
exit "$rc"
