#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w18_epcap.sh —— W18：epoll/套接字登记表的容量边界
# ------------------------------------------------------------
# 背���：W17 遗留「700 突发 576 ok / 124 timeout」，怀疑 PX_EP_MAX_ITEM=256。
# 自证结论（docs/W18_EP_SCALE.md）：
#   · WSAPoll 在 wine 下 1024 个 fd 正常（probe/w18_pollcap.c）⇒ fd 数不是瓶颈；
#   · 真缺陷是套接字登记表按 SOCKET 值直接索引（值域 4096），而 wine 的
#     SOCKET 是步长 8 的真句柄 ⇒ 第 505 个套接字起不登记 ⇒ 被当成文件。
# 判据（垫片级，直接编 win32_compat.c）：
#   ① 正控：默认档 N=700 全登记 + 最后一条能被唤醒 ⇒ rc=0
#   ② 负控 A：PX_EP_ITEMS=256     → 第 257 个 ADD 必须 ENOSPC ⇒ rc!=0
#   ③ 负控 B：PX_SOCK_LEGACY=1    → 第 505 个起登记失败，事件唤不醒 ⇒ rc!=0
# 退出码：0 通过 / 1 不通过 / 2 环境错
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
OUT="tests/win32/build"
mkdir -p "$OUT"
EXE="$OUT/w18_ep_cap_probe.exe"

command -v pxwin >/dev/null 2>&1 || { echo "缺 pxwin" >&2; exit 2; }
command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1 || { echo "缺 x86_64-w64-mingw32-gcc" >&2; exit 2; }

echo "── 编译 w18_ep_cap_probe.exe ──────────────────────────"
x86_64-w64-mingw32-gcc -O1 -I runtime/win32/shim \
  tests/win32/w18_ep_cap_probe.c runtime/win32/shim/win32_compat.c \
  -o "$EXE" -lws2_32 -lbcrypt -lshell32 2>/dev/null || { echo "编译失败" >&2; exit 2; }

echo "── ① 正控：默认档 N=700 ───────────────────────────────"
pxwin "$EXE" 700 >"$OUT/w18.epcap.ok.out" 2>&1
rc=$?
sed 's/^/   /' "$OUT/w18.epcap.ok.out"

echo "── ② 负控 A：PX_EP_ITEMS=256（第 257 个必须 ENOSPC）────"
PX_EP_ITEMS=256 pxwin "$EXE" 700 >"$OUT/w18.epcap.negA.out" 2>&1
rcA=$?
sed 's/^/   /' "$OUT/w18.epcap.negA.out"

echo "── ③ 负控 B：PX_SOCK_LEGACY=1（第 505 个起不登记）──────"
PX_SOCK_LEGACY=1 pxwin "$EXE" 700 >"$OUT/w18.epcap.negB.out" 2>&1
rcB=$?
sed 's/^/   /' "$OUT/w18.epcap.negB.out"

echo "═══════════════════════════════════════════════════════"
if [ "$rc" = 0 ] && [ "$rcA" != 0 ] && [ "$rcB" != 0 ]; then
  echo "W18 PASSED（正控 rc=0 / 负控A rc=$rcA / 负控B rc=$rcB）"
  exit 0
fi
echo "W18 FAILED（正控 rc=$rc / 负控A rc=$rcA / 负控B rc=$rcB）—— 判据不成立"
exit 1
