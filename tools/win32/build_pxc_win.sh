#!/usr/bin/env bash
# ============================================================
# tools/win32/build_pxc_win.sh —— 产出 **Windows 原生编译器** bootstrap/pxc.exe
# ------------------------------------------------------------
# 目标（docs/PORTING_WINDOWS.md 的 B 目标：在 Windows 上写代码）：
#   让 `pxc`（普贤自举编译器）本身成为 PE32+ 可执行文件，
#   从而在 Windows 上**编译 .px 源码**（--emit-c），而不是只能跑已编好的产物。
#
# 原理：编译器不是用 gcc 从 .px 现场生成的，仓库里已有它的 **C 产物基准**
#       `selfhost/golden/compiler.c`（1.3 MB，与 bootstrap/pxc 同源）。
#       ⇒ 把它与「同一套 Windows runtime .o」一起交叉链接即可。
#
# 前置：1) zig（或任意 x86_64-w64-mingw32-gcc）在 PATH
#       2) 先用 tools/px 跑一次 `--full` 的 Windows 构建，让 .rtcache 里有
#          26+ 个 Windows 运行时对象（脚本会自动检查并提示命令）
#
# 用法：
#   tools/win32/build_pxc_win.sh                 # 产出 /tmp/pxc.exe
#   tools/win32/build_pxc_win.sh --out DIR       # 指定输出目录
#   CC=x86_64-w64-mingw32-gcc tools/win32/build_pxc_win.sh
#
# 已验证（2026-11-30）：产物 4,356,096 B PE32+，
#   wine 下 `pxc --version` → `pxc 0.2.454 (普贤 PuXian · selfhosted M-B9a)`
#   wine 下 `pxc --emit-c hello.px` 与 Linux 宿主产出的 C **逐字节一致**
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT="$(pwd)"
RT="$ROOT/runtime"
OUTDIR="/tmp"
CC="${CC:-x86_64-w64-mingw32-gcc}"

while [ $# -gt 0 ]; do
    case "$1" in
        --out) OUTDIR="$2"; shift 2 ;;
        -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 1 ;;
    esac
done

command -v "$CC" >/dev/null 2>&1 || {
    echo "错误: 找不到交叉编译器 $CC（zig cc 可包成同名 wrapper，见 docs/WIN_CROSS_ENV.md）" >&2
    exit 1
}
[ -f "$ROOT/selfhost/golden/compiler.c" ] || {
    echo "错误: 缺 selfhost/golden/compiler.c（编译器 C 产物基准）" >&2
    exit 1
}

# ---- 找一份「Windows + 全模块」的 runtime 对象目录 -------------------------
# 判据：含 win32_compat.o（Windows 专属）且对象数 ≥ 24（--full 才够；
#      自动裁剪后的最小集只有 ~15 个，链编译器会缺符号）。
BEST=""; BESTN=0
for d in "$ROOT"/.rtcache/*/; do
    [ -f "$d/win32_compat.o" ] || continue
    n=$(ls "$d"/*.o 2>/dev/null | wc -l)
    if [ "$n" -gt "$BESTN" ]; then BESTN="$n"; BEST="$d"; fi
done

if [ -z "$BEST" ] || [ "$BESTN" -lt 24 ]; then
    echo "错误: 没有可用的 Windows 全量 runtime 对象（当前最多 ${BESTN} 个）" >&2
    echo "  先跑一次全量构建，生成 26+ 个 Windows .o：" >&2
    echo "      ./tools/px build --target x86_64-windows --full <任意>.px" >&2
    exit 1
fi
echo "runtime 对象目录: $BEST（$BESTN 个 .o）"

mkdir -p "$OUTDIR"
OUT="$OUTDIR/pxc.exe"
echo "链接: $ROOT/selfhost/golden/compiler.c → $OUT"

"$CC" -O2 -pthread \
    -I "$RT/win32/shim" -I "$RT" -I "$RT/third_party/miniz" \
    -I "$RT/mbedtls/include" -I "$RT/third_party/sqlite3" -I "$RT/third_party/zlib/include" \
    -o "$OUT" \
    "$ROOT/selfhost/golden/compiler.c" \
    "$BEST"/*.o \
    "$RT/third_party/sqlite3/sqlite3-windows.o" \
    "$RT/mbedtls/lib-windows/libmbedtls.a" \
    "$RT/mbedtls/lib-windows/libmbedx509.a" \
    "$RT/mbedtls/lib-windows/libmbedcrypto.a" \
    "$RT/third_party/zlib/lib-windows/libz.a" \
    -lws2_32 -lbcrypt || { echo "错误: 链接失败" >&2; exit 1; }

echo "编译成功: $OUT （$(stat -c %s "$OUT" 2>/dev/null || echo '?') 字节）"
command -v file >/dev/null && file "$OUT"
echo
echo "验证（服务器上装了 wine 回归环境）："
echo "    pxwin $OUT --version"
echo "    pxwin $OUT --emit-c your.px"
