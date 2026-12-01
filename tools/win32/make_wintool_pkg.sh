#!/usr/bin/env bash
# ============================================================
# tools/win32/make_wintool_pkg.sh —— 打「Windows 开发工具包」
# ------------------------------------------------------------
# 产物：dist/PuXianWin-<ver>-x86_64.zip
#   PuXianWin/
#     px.cmd                 一条命令开发（build / run / doctor）
#     bin/pxc.exe            编译器（selfhost/golden/compiler.c 链出）
#     bin/pxi.exe            解释器（selfhost/interp.px --full 现编）
#     include/               runtime.h / vm.h / arch*.h / shim/ / 第三方头
#     lib/*.o + *.a          运行时对象与静态库
#     lib/objs.rsp           链接清单（相对 PXROOT，px.cmd pushd 后使用）
#     README.txt             用户向导
#
# 设计取舍（为什么把 .o 打进包里）：
#   Windows 侧没有 gcc 时 `px build` 就断了。把运行时对象**预编**进包，
#   用户只需要「能编自己的 .c」的那一个编译器（mingw 或 zig），
#   不必在本机重编 8.5 MB 运行时（首次要 1-2 分钟）。
#
# 前置：zig（x86_64-w64-mingw32-gcc）在 PATH；已有一次 Windows 全量构建
#       （tools/px build --target x86_64-windows --full <任意>.px）。
# 用法：tools/win32/make_wintool_pkg.sh [--ver 0.1.0] [--skip-build]
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT="$(pwd)"
RT="$ROOT/runtime"
VER="0.1.0"
SKIP_BUILD=0

while [ $# -gt 0 ]; do
    case "$1" in
        --ver) VER="$2"; shift 2 ;;
        --skip-build) SKIP_BUILD=1; shift ;;
        -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

# ---- 找 Windows 全量运行时对象目录（与 build_pxc_win.sh 同判据）----
BEST=""; BESTN=0
for d in "$ROOT"/.rtcache/*/; do
    [ -f "$d/win32_compat.o" ] || continue
    n=$(ls "$d"/*.o 2>/dev/null | wc -l)
    if [ "$n" -gt "$BESTN" ]; then BESTN="$n"; BEST="$d"; fi
done
if [ -z "$BEST" ] || [ "$BESTN" -lt 24 ]; then
    echo "错误: 没有 Windows 全量运行时对象（最多 ${BESTN} 个）" >&2
    echo "  先跑: ./tools/px build --target x86_64-windows --full examples/hello.px" >&2
    exit 1
fi
echo "运行时对象: $BEST（$BESTN 个 .o）"

NAME="PuXianWin-$VER-x86_64"
DIST="$ROOT/dist"
PKG="$DIST/$NAME"
ZIP="$DIST/$NAME.zip"
rm -rf "$PKG"; mkdir -p "$PKG/bin" "$PKG/include" "$PKG/lib"
mkdir -p "$DIST"

# ---- 1. 两个 exe ----
if [ "$SKIP_BUILD" = 0 ]; then
    echo "── 构建 pxc.exe"
    tools/win32/build_pxc_win.sh --out "$PKG/bin" >/tmp/mkwin_pxc.log 2>&1 || {
        echo "错误: pxc.exe 构建失败（/tmp/mkwin_pxc.log）" >&2; tail -20 /tmp/mkwin_pxc.log >&2; exit 1; }
    echo "── 构建 pxi.exe"
    tools/win32/build_pxi_win.sh --no-install >/tmp/mkwin_pxi.log 2>&1 || {
        echo "错误: pxi.exe 构建失败（/tmp/mkwin_pxi.log）" >&2; tail -20 /tmp/mkwin_pxi.log >&2; exit 1; }
    cp -f selfhost/build/interp.exe "$PKG/bin/pxi.exe"
else
    echo "跳过 exe 构建（--skip-build）"
    # ⚠ 只从 bootstrap/win32 取 PE32+；bootstrap/pxc 是 **Linux** 二进制，绝不能进包
    for t in pxc pxi; do
        if [ -f "bootstrap/win32/$t.exe" ]; then
            cp -f "bootstrap/win32/$t.exe" "$PKG/bin/$t.exe"
        else
            echo "错误: 缺 bootstrap/win32/$t.exe（先跑 tools/win32/build_bootstrap_win.sh）" >&2
            exit 1
        fi
    done
fi

# ---- 1b. 编辑侧工具（W10）：格式化 / 静态检查 / LSP / 诊断 / 测试 ----
#      这五个都是 .px 自举工具，直接交叉编译；bootstrap/win32 里已有现成的
#      （由 tools/win32/build_bootstrap_win.sh 统一产出），这里复制过去即可。
if [ -d bootstrap/win32 ]; then
    for t in pxfmt pxlint pxlsp pxcheck pxtest; do
        [ -f "bootstrap/win32/$t.exe" ] && cp -f "bootstrap/win32/$t.exe" "$PKG/bin/"
    done
fi

# ---- 2. 头文件 ----
cp -f "$BEST"/runtime.h "$BEST"/vm.h "$BEST"/arch*.h "$BEST"/miniz*.h \
      "$BEST"/stb_*.h "$BEST"/sqlite3.h "$BEST"/onnx*.h "$BEST"/tweetnacl.h \
      "$PKG/include/" 2>/dev/null
cp -r "$RT/win32/shim" "$PKG/include/shim"
# 生成 C 里可能直接 include 的第三方头：给一份在 include 根（-I 只有两层）
cp -f "$RT/third_party/miniz/miniz.h" "$PKG/include/" 2>/dev/null

# ---- 3. 运行时对象与库 ----
cp -f "$BEST"/*.o "$PKG/lib/"
cp -f "$RT/third_party/sqlite3/sqlite3-windows.o" "$PKG/lib/"
cp -f "$RT/mbedtls/lib-windows/libmbedtls.a" \
      "$RT/mbedtls/lib-windows/libmbedx509.a" \
      "$RT/mbedtls/lib-windows/libmbedcrypto.a" "$PKG/lib/"
cp -f "$RT/third_party/zlib/lib-windows/libz.a" "$PKG/lib/"
# 头文件不进 lib（避免和 include 重复占地方）
find "$PKG/lib" -name '*.h' -delete

# ---- 4. 链接清单（相对路径，px.cmd 会 pushd 到 PXROOT）----
: > "$PKG/lib/objs.rsp"
for o in "$PKG"/lib/*.o; do echo "lib/$(basename "$o")" >> "$PKG/lib/objs.rsp"; done
for a in libmbedtls.a libmbedx509.a libmbedcrypto.a libz.a; do echo "lib/$a" >> "$PKG/lib/objs.rsp"; done

# ---- 5. 驱动脚本与说明 ----
sed -e 's/\r$//' -e "s/@PXVER@/$VER/g" -e 's/$/\r/' tools/win32/px.cmd > "$PKG/px.cmd"   # 统一 CRLF：cmd.exe 对 LF 不稳；版本号随包注入（W22）
sed -e 's/$/\r/' tools/win32/PKG_README.txt > "$PKG/README.txt"
# 加 UTF-8 BOM：老版记事本（Win10 1903 之前）没有 BOM 会按 GBK 解，中文全乱
printf '\xef\xbb\xbf' | cat - "$PKG/README.txt" > "$PKG/README.tmp" && mv -f "$PKG/README.tmp" "$PKG/README.txt"

# ---- 5b. 自检套件 verify/（W26）----
#   为什么打进包里：Linux 服务器只能用 wine 验（wineserver 单线程，时延不可判，
#   见 docs/W25_GATE_AUDIT.md），**能力是否真的可用必须真机验**。
#   用户解压后跑 `verify.cmd` 一次，就知道哪项能跑、哪项不能 —— 不用读文档。
mkdir -p "$PKG/verify"
cp -f examples/hello.px "$PKG/verify/hello.px"
for f in w01_trycatch.px w08_afunix.px paths.px w13_spawn_gc.px net.px; do
  cp -f "tests/win32/$f" "$PKG/verify/$f"
done
# W28：IOCP 完成端口探针（纯 C，selfcheck 里以 :probe_iocp 诊断段跑，不计 PASS/FAIL）
#   真机与 wine 的唯一可判读差异就在这台探针上：AcceptEx 是否投完成包。
cp -f tests/win32/iocp_probe.c "$PKG/verify/iocp_probe.c"
sed -e 's/\r$//' -e "s/@PXVER@/$VER/g" -e 's/$/\r/' tools/win32/selfcheck.cmd > "$PKG/selfcheck.cmd"

# ---- 6. 打包 ----
( cd "$DIST" && rm -f "$ZIP" && zip -qr "$(basename "$ZIP")" "$NAME" )
echo
echo "打包完成: $ZIP （$(stat -c %s "$ZIP" 2>/dev/null || echo '?') 字节）"
du -sh "$PKG"
echo
echo "验证（在服务器侧 wine 里跑一遍）："
echo "    pxwin --cmd $PKG/px.cmd doctor"
echo "    pxwin --cmd $PKG/px.cmd run hello.px"
