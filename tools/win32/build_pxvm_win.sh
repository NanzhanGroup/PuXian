#!/usr/bin/env bash
# ============================================================
# tools/win32/build_pxvm_win.sh —— 产出 **Windows 原生 .pxe 宿主** pxvm.exe（M532）
# ------------------------------------------------------------
# 为什么（2026-12-22 用户令 · M532）：
#   Windows 侧 pxc.exe 早已能发射 .pxe（--emit-pxe），VM 引擎（vm.o）也在
#   Windows runtime 对象里，**缺的只是宿主件**：没有 pxvm.exe 就没人加载 .pxe。
#   ⇒ 发行包补上 bin/pxvm.exe，`.pxe` 轻轨在 Windows 上可跑。
#
# 与 Linux selfhost/build_pxvm.sh 同口径：
#   · 链的就是「当前 Windows 全量 runtime 对象」（pick_rtdir.sh 选出的那份），
#     与 pxc.exe / 静态产物同一份 runtime —— 三轨等价才不是碰巧输出一样。
#   · -DPXVM_VER="$ver"（tools/px --version），`pxvm --version` 可答（发布自检 ⑥）。
#   · 指纹常量 PXRT-<rtkey> / PXVMFP-<vfp>（与 bootstrap 件同一口径）。
#
# 前置：x86_64-w64-mingw32-gcc（zig 包装器）在 PATH；
#       已有一份合格的 Windows 全量 runtime 对象目录（pick_rtdir.sh 自动找；
#       缺失时先跑：./tools/px build --full --target x86_64-windows examples/hello.px）。
#
# 用法：
#   tools/win32/build_pxvm_win.sh                # 产出 /tmp/pxvm.exe
#   tools/win32/build_pxvm_win.sh --out DIR      # 指定输出目录（<DIR>/pxvm.exe）
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 2
ROOT="$(pwd)"
RT="$ROOT/runtime"
OUTDIR="/tmp"
CC="${CC:-x86_64-w64-mingw32-gcc}"

while [ $# -gt 0 ]; do
    case "$1" in
        --out) OUTDIR="$2"; shift 2 ;;
        -h|--help) sed -n '2,28p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

command -v "$CC" >/dev/null 2>&1 || {
    echo "错误: 找不到交叉编译器 $CC（zig cc 可包成同名 wrapper，见 docs/WIN_CROSS_ENV.md）" >&2
    exit 1
}

# ---- Windows 全量 runtime 对象目录（与 pxc/pxi 同一判据、同一份）----------
BEST=$(bash "$ROOT/tools/win32/pick_rtdir.sh") || exit 1
BESTN=$(ls "$BEST"/*.o 2>/dev/null | wc -l)
echo "runtime 对象目录: $BEST（$BESTN 个 .o）"

VER=$(./tools/px --version 2>/dev/null | awk '{print $2}')
[ -n "$VER" ] || VER="0.0.0-dev"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/pxvmwin.XXXXXX")" || exit 1
trap 'rm -rf "$WORK"' EXIT

CF="-O2 -pthread -DSQLITE_OMIT_LOAD_EXTENSION -DSQLITE_DEFAULT_FOREIGN_KEYS=1 -DPXVM_VER=\"$VER\""
INC="-I$BEST -I$RT/win32/shim -I$RT -I$RT/third_party/miniz -I$RT/mbedtls/include \
     -I$RT/third_party/sqlite3 -I$RT/third_party/zlib/include"

for src in pxe pxvm; do
    if ! $CC -c $CF $INC -o "$WORK/$src.o" "$RT/$src.c" 2>"$WORK/$src.log"; then
        echo "build_pxvm_win: 编译 $src.c 失败 —— $(tail -5 "$WORK/$src.log" | tr '\n' ' ')" >&2
        exit 1
    fi
done

# ---- 指纹对象（M442-S3 同口径）--------------------------------------------
RTKEY=$(./tools/px rtkey 2>/dev/null | tail -1)
[ -n "$RTKEY" ] || { echo "build_pxvm_win: 取不到 rt_key" >&2; exit 1; }
VFP=$(./tools/px norm --join "$RT/pxe.c" "$RT/pxe.h" "$RT/pxvm.c" 2>/dev/null)
[ -n "$VFP" ] || VFP=$(cat "$RT/pxe.c" "$RT/pxe.h" "$RT/pxvm.c" | sha256sum | cut -c1-16)
cat > "$WORK/fp.c" <<EOF
/* M442-S3：入库 pxvm 的来源指纹（host-only 常量，不进任何语义） */
const char px_pxvm_rtfp[]  = "PXRT-${RTKEY}";
const char px_pxvm_srcfp[] = "PXVMFP-${VFP}";
EOF
$CC -c -O2 -o "$WORK/fp.o" "$WORK/fp.c" 2>"$WORK/fp.log" || {
    echo "build_pxvm_win: 指纹对象编译失败 —— $(tail -3 "$WORK/fp.log" | tr '\n' ' ')" >&2
    exit 1
}

# ---- 链接：与 pxc.exe 同一套 Windows runtime 对象 + 库 ---------------------
mkdir -p "$OUTDIR"
OUT="$OUTDIR/pxvm.exe"
echo "链接: runtime/pxe.c + runtime/pxvm.c + runtime 对象 → $OUT"
$CC -O2 -pthread -o "$OUT" \
    "$WORK/pxvm.o" "$WORK/pxe.o" "$WORK/fp.o" \
    "$BEST"/*.o \
    "$RT/third_party/sqlite3/sqlite3-windows.o" \
    "$RT/mbedtls/lib-windows/libmbedtls.a" \
    "$RT/mbedtls/lib-windows/libmbedx509.a" \
    "$RT/mbedtls/lib-windows/libmbedcrypto.a" \
    "$RT/third_party/zlib/lib-windows/libz.a" \
    -lws2_32 -lbcrypt -lshell32 2>"$WORK/link.log" || {
    echo "build_pxvm_win: 链接失败 —— $(tail -8 "$WORK/link.log" | tr '\n' ' ')" >&2
    exit 1
}
[ -f "$OUT" ] || { echo "build_pxvm_win: 缺产物 $OUT" >&2; exit 1; }

echo "编译成功: $OUT （$(stat -c %s "$OUT") 字节 · PXRT-${RTKEY} · PXVMFP-${VFP}）"
command -v file >/dev/null && file "$OUT"
echo
echo "验证（服务器上装了 wine 回归环境）："
echo "    pxwin $OUT --version"
echo "    pxwin $OUT hello.pxe"
