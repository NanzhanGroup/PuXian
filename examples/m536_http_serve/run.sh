#!/usr/bin/env bash
# ============================================================
# examples/m536_http_serve/run.sh —— M536：macOS 服务面冒烟（http_serve + kqueue）
# ------------------------------------------------------------
# 前置（CI 里由上几步完成）：
#   ① tools/build_darwin_libs.sh  → lib-darwin 三件 + sqlite3-darwin.o
#   ② selfhost/native_bootstrap.sh → bootstrap/pxc（原生）
#   ③ selfhost/build_native_tools.sh → 12 件 + pxvm
# 判据（全部要过）：
#   M536 HTTP_SERVE SMOKE PASSED    服务面 A keep-alive / B 8 连接并发 / C 64KB 大响应
# 退出码：0 绿 / 1 红 / 2 用法或环境错
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT="$(pwd)"
TMPD="${TMPDIR:-/tmp}/m536-http.$$"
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

echo "── serve_smoke: px build --target $TGT"
if ! PX_BUILD_ENGINE=c tools/px build --target "$TGT" examples/m536_http_serve/serve_smoke.px > "$TMPD/serve.build.log" 2>&1; then
    tail -20 "$TMPD/serve.build.log" >&2; echo "❌ serve_smoke 构建失败" >&2; exit 1
fi
./examples/m536_http_serve/build/serve_smoke > "$TMPD/serve.out" 2>&1
rc=$?
cat "$TMPD/serve.out"
if [ "$rc" != 0 ]; then
    echo "❌ serve_smoke 退出码 $rc" >&2
    exit 1
fi
grep -q "M536 HTTP_SERVE SMOKE PASSED" "$TMPD/serve.out" || { echo "❌ 服务面冒烟未过" >&2; exit 1; }

rm -rf "$TMPD"
echo "HTTP-SERVE-OK target=$TGT"
