#!/usr/bin/env bash
# ============================================================
# examples/m535_kqueue/run.sh —— M535：macOS（Darwin）kqueue 后端 + hello 逐字节对拍
# ------------------------------------------------------------
# 前置（CI 里由上一步完成）：
#   ① tools/build_darwin_libs.sh   → runtime/*/lib-darwin 三件 + sqlite3-darwin.o
#   ② selfhost/native_bootstrap.sh --outdir <dir> 且 bootstrap/pxc 换成原生件
# 判据（全部要过）：
#   HELLO-BYTEEQ-OK           hello.px 的 build 产物输出 == Linux 参考（逐字节）
#   M535 KQUEUE SMOKE PASSED  同连接 keep-alive 两轮（事件循环 = epoll→kqueue 后端）
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT="$(pwd)"
TMPD="${TMPDIR:-/tmp}/m535-kqueue.$$"
mkdir -p "$TMPD"

ARCH="${1:-$(uname -m)}"
ARCH="${ARCH%-macos}"   # 也接受 --target 名（arm64-macos / x86_64-macos；CI matrix.arch 就是它）
case "$ARCH" in
    arm64|aarch64) TGT=arm64-macos ;;
    x86_64|amd64)  TGT=x86_64-macos ;;
    *) echo "错误: 未知 arch $ARCH" >&2; exit 2 ;;
esac
if [ "$(uname -s 2>/dev/null)" != "Darwin" ]; then
    echo "错误: 本脚本是 macOS 轨（--target $TGT 只能在 macOS 宿主上构）" >&2
    exit 2
fi

# ① hello 逐字节对拍
echo "── ① hello: px build --target $TGT"
if ! PX_BUILD_ENGINE=c tools/px build --target "$TGT" examples/hello.px > "$TMPD/hello.build.log" 2>&1; then
    tail -20 "$TMPD/hello.build.log" >&2; echo "❌ hello 构建失败" >&2; exit 1
fi
./examples/build/hello > "$TMPD/hello.out" 2>&1
if cmp -s "$TMPD/hello.out" examples/m535_kqueue/hello.linux.expected; then
    echo "HELLO-BYTEEQ-OK"
else
    echo "❌ hello 输出与 Linux 参考不一致：" >&2
    od -c "$TMPD/hello.out" | head -3 >&2
    od -c examples/m535_kqueue/hello.linux.expected | head -3 >&2
    exit 1
fi

# ② kqueue 事件循环冒烟（keep-alive：同一连接连发两轮）
echo "── ② kqueue 冒烟（keep-alive 事件循环）"
if ! PX_BUILD_ENGINE=c tools/px build --target "$TGT" examples/m535_kqueue/kq_smoke.px > "$TMPD/kq.build.log" 2>&1; then
    tail -20 "$TMPD/kq.build.log" >&2; echo "❌ kq_smoke 构建失败" >&2; exit 1
fi
# 产物落 <源目录>/build/<name>（tools/px build_dir=$parent/build）⇒ kq_smoke 在 examples/m535_kqueue/build/
./examples/m535_kqueue/build/kq_smoke > "$TMPD/kq.out" 2>&1
cat "$TMPD/kq.out"
grep -q "M535 KQUEUE SMOKE PASSED" "$TMPD/kq.out" || { echo "❌ kqueue 冒烟未过" >&2; exit 1; }

rm -rf "$TMPD"
echo "KQUEUE-BACKEND-OK target=$TGT"
