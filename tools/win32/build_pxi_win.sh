#!/usr/bin/env bash
# ============================================================
# tools/win32/build_pxi_win.sh —— 产出 **Windows 原生解释器** bootstrap/pxi.exe
# ------------------------------------------------------------
# 目标（docs/PORTING_WINDOWS.md 的 B 目标：在 Windows 上写代码）：
#   `pxi` 是 `px run` 的执行体（tree-walking 解释轨）。它能在 Windows 上跑，
#   「改一行脚本立刻看结果」这条快反馈链才在 Windows 上成立 —— 不然每次都要
#   走 编译 → 链接（秒级到十秒级）。
#
# 与 tools/win32/build_pxc_win.sh 的区别：
#   · pxc.exe 直接链 **C 产物基准** selfhost/golden/compiler.c（仓库自带，最快）
#   · pxi.exe 必须**现编** —— 解释器是泛化分派（native 名运行期查表），
#     自动裁剪看不见这些名字，会把 zlib/sqlite/xml/aes/rsa/ed25519/zip/ws 整族裁掉
#     （selfhost/build_native_tools.sh 里 M201 缺陷 241 的教训）⇒ 必须 `--full`。
#
# 前置：zig（或任意 x86_64-w64-mingw32-gcc）在 PATH。
#
# 用法：
#   tools/win32/build_pxi_win.sh               # 产物 selfhost/build/interp.exe → 拷到 bootstrap/pxi.exe
#   tools/win32/build_pxi_win.sh --no-install  # 只编，不拷
#
# 已验证（2026-12-01）：
#   4,240,896 B PE32+；wine 下 `pxi.exe --version` → pxi 0.2.454
#   wine 下 `pxi.exe hello.px` → HELLO, 普贤（与 Linux 侧逐字节一致，行尾 CRLF）
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT="$(pwd)"
INSTALL=1

while [ $# -gt 0 ]; do
    case "$1" in
        --no-install) INSTALL=0; shift ;;
        -h|--help) sed -n '2,28p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1 || {
    echo "错误: 找不到 x86_64-w64-mingw32-gcc（zig cc 可包成同名 wrapper，见 docs/WIN_CROSS_ENV.md）" >&2
    exit 1
}

echo "现编解释器（--full，泛化分派件必须全模块）：selfhost/interp.px → Windows"
LOG="/tmp/pxi_win_build.log"
if ! PX_BUILD_ENGINE=c ./tools/px build --target x86_64-windows --full selfhost/interp.px >"$LOG" 2>&1; then
    echo "错误: 构建失败（日志 $LOG）" >&2
    tail -20 "$LOG" >&2
    exit 1
fi

OUT="$(pwd)/selfhost/build/interp.exe"
[ -x "$OUT" ] || { echo "错误: 缺产物 $OUT（日志 $LOG）" >&2; exit 1; }

echo "编译成功: $OUT （$(stat -c %s "$OUT" 2>/dev/null || echo '?') 字节）"
command -v file >/dev/null && file "$OUT"

if [ "$INSTALL" = 1 ]; then
    cp -f "$OUT" "$ROOT/bootstrap/pxi.exe"
    echo "已安装: $ROOT/bootstrap/pxi.exe"
fi

echo
echo "验证（服务器上装了 wine 回归环境）："
echo "    pxwin $ROOT/bootstrap/pxi.exe --version"
echo "    pxwin $ROOT/bootstrap/pxi.exe hello.px"
