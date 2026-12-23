#!/usr/bin/env bash
# ============================================================
# tools/build_darwin_libs.sh —— M535：macOS(Darwin) 三方静态库现编
# ------------------------------------------------------------
# 为什么需要：`px build --target x86_64-macos|arm64-macos` 要三套 darwin 静态库
#   （mbedtls 3.6.2 / zlib 1.3.1 / sqlite3 amalgamation）—— 仓库里只有 Linux/Windows/aarch64
#   的预置件，darwin 版必须用 macOS 的 clang 现编（本机/CI 的 macos-15 runner）。
#   *.a 不入库（架构绑定 + 体积），由 CI 每次 job 现编（脚本对源码包做 sha256 钉死）。
#
# 落点（与 tools/px 的 target_defaults 约定一致）：
#   runtime/mbedtls/lib-darwin/{libmbedtls,libmbedx509,libmbedcrypto}.a
#   runtime/third_party/zlib/lib-darwin/libz.a
#   runtime/third_party/sqlite3/sqlite3-darwin.o
#
# 用法：bash tools/build_darwin_libs.sh [--workdir DIR] [--force]
#   退出码 0 = 三件齐全（末行 DARWIN-LIBS-OK）；非 0 = 失败（打印缺什么）
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
RT="$ROOT/runtime"

MB_VER="3.6.2"
MB_URL="https://github.com/Mbed-TLS/mbedtls/releases/download/mbedtls-${MB_VER}/mbedtls-${MB_VER}.tar.bz2"
MB_SHA="8b54fb9bcf4d5a7078028e0520acddefb7900b3e66fec7f7175bb5b7d85ccdca"
ZL_VER="1.3.1"
ZL_URL="https://github.com/madler/zlib/releases/download/v${ZL_VER}/zlib-${ZL_VER}.tar.gz"
ZL_SHA="9a93b2b7dfdac77ceba5a558a580e74667dd6fede4585b91eefb60f03b72df23"

WORK="${TMPDIR:-/tmp}/px-darwin-libs-src"
FORCE=0
while [ $# -gt 0 ]; do
    case "$1" in
        --workdir) WORK="$2"; shift 2 ;;
        --force) FORCE=1; shift ;;
        -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

if [ "$(uname -s 2>/dev/null)" != "Darwin" ]; then
    echo "错误: 本脚本只能在 macOS 上跑（要 Apple SDK 的 clang；当前 $(uname -s)）" >&2
    exit 1
fi
CC="${CC:-clang}"
command -v "$CC" >/dev/null 2>&1 || { echo "错误: 找不到编译器 ${CC}（装 Xcode Command Line Tools）" >&2; exit 1; }

MB_OUT="$RT/mbedtls/lib-darwin"
ZL_OUT="$RT/third_party/zlib/lib-darwin"
SQ_OUT="$RT/third_party/sqlite3/sqlite3-darwin.o"

if [ "$FORCE" != 1 ] && [ -f "$MB_OUT/libmbedcrypto.a" ] && [ -f "$ZL_OUT/libz.a" ] && [ -f "$SQ_OUT" ]; then
    echo "缓存命中：darwin 三件已存在（--force 可重编）"
    echo "DARWIN-LIBS-OK cached=1 arch=$(uname -m)"
    exit 0
fi

mkdir -p "$WORK" "$MB_OUT" "$ZL_OUT" || exit 1

# ---- 1) 取源码包（sha256 钉死；已在则跳过）----
fetch() {  # $1=url $2=out $3=sha
    if [ -f "$2" ] && [ "$(shasum -a 256 "$2" | awk '{print $1}')" = "$3" ]; then return 0; fi
    curl -fsSL -o "$2" "$1" || { echo "❌ 下载失败: $1" >&2; return 1; }
    local got; got="$(shasum -a 256 "$2" | awk '{print $1}')"
    [ "$got" = "$3" ] || { echo "❌ sha256 不符: $2（got ${got}）" >&2; return 1; }
}
fetch "$MB_URL" "$WORK/mbedtls-$MB_VER.tar.bz2" "$MB_SHA" || exit 1
fetch "$ZL_URL" "$WORK/zlib-$ZL_VER.tar.gz" "$ZL_SHA" || exit 1

rm -rf "$WORK/mbedtls-$MB_VER" "$WORK/zlib-$ZL_VER"
tar -xjf "$WORK/mbedtls-$MB_VER.tar.bz2" -C "$WORK" || exit 1
tar -xzf "$WORK/zlib-$ZL_VER.tar.gz" -C "$WORK" || exit 1

# ---- 2) mbedtls 3.6.2（3 个 .a）----
echo "── mbedtls $MB_VER"
make -C "$WORK/mbedtls-$MB_VER" -j"$(sysctl -n hw.ncpu 2>/dev/null || echo 4)" \
     CC="$CC" CFLAGS="-O2 -fPIC" lib >/dev/null 2>&1 || {
    echo "❌ mbedtls 编译失败" >&2; exit 1; }
for a in libmbedtls.a libmbedx509.a libmbedcrypto.a; do
    cp -f "$WORK/mbedtls-$MB_VER/library/$a" "$MB_OUT/$a" || exit 1
done

# ---- 3) zlib 1.3.1（libz.a）----
echo "── zlib $ZL_VER"
( cd "$WORK/zlib-$ZL_VER" && CC="$CC" CFLAGS="-O2 -fPIC" ./configure --static >/dev/null 2>&1 \
  && make -j"$(sysctl -n hw.ncpu 2>/dev/null || echo 4)" libz.a >/dev/null 2>&1 ) || {
    echo "❌ zlib 编译失败" >&2; exit 1; }
cp -f "$WORK/zlib-$ZL_VER/libz.a" "$ZL_OUT/libz.a" || exit 1

# ---- 4) sqlite3 amalgamation（.o，口径同 Linux 预置件）----
echo "── sqlite3 amalgamation"
$CC -c -O2 -fPIC -DSQLITE_OMIT_LOAD_EXTENSION -DSQLITE_DEFAULT_FOREIGN_KEYS=1 \
    "$RT/third_party/sqlite3/sqlite3.c" -o "$SQ_OUT" 2>/dev/null || {
    echo "❌ sqlite3 编译失败" >&2; exit 1; }

# ---- 5) 判据：三件齐 + 架构与宿主一致（lipo）----
ARCH="$(uname -m)"
fail=0
for f in "$MB_OUT/libmbedtls.a" "$MB_OUT/libmbedx509.a" "$MB_OUT/libmbedcrypto.a" \
         "$ZL_OUT/libz.a" "$SQ_OUT"; do
    [ -f "$f" ] || { echo "❌ 缺 $f" >&2; fail=1; continue; }
    lipo_info="$(lipo -info "$f" 2>/dev/null || true)"
    grep -q "$ARCH" <<< "$lipo_info" || { echo "❌ $f 架构不是 ${ARCH}：$(lipo -info "$f" 2>&1)" >&2; fail=1; }
done
[ "$fail" = 0 ] || exit 1
echo "DARWIN-LIBS-OK cached=0 arch=$ARCH mbedtls=$MB_VER zlib=$ZL_VER"
