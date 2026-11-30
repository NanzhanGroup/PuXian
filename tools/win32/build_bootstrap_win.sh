#!/usr/bin/env bash
# ============================================================
# tools/win32/build_bootstrap_win.sh —— 产出 bootstrap/win32/ 全套 Windows 工具
# ------------------------------------------------------------
# 目标（docs/PORTING_WINDOWS.md 的 B 目标：在 Windows 上写代码）：
#   把这套「在 Linux 上可用」的自举工具链，也变成 **Windows 原生 PE32+**，
#   使 Windows 开发者 `git clone` 后**不需要 Linux** 就能编译/格式化/静态检查/LSP。
#
# 产出（bootstrap/win32/）：
#   pxc.exe     自举编译器（selfhost/golden/compiler.c 交叉链接，不经 .px 现场生成）
#   pxi.exe     解释器（直接跑 .px，改一行立刻看到结果）
#   pxfmt.exe   格式化器（M64a）
#   pxlint.exe  静态检查
#   pxlsp.exe   LSP 服务器（编辑器补全/悬停/诊断）
#   pxcheck.exe 诊断子进程（pxlsp 的深度诊断后端；环境变量 PX_PXCHECK 指向它）
#   pxtest.exe  测试运行器
#
# 前置：zig（提供 x86_64-w64-mingw32-gcc）或任意同名交叉编译器在 PATH；
#       运行时 .rtcache 里要有 Windows 对象（脚本会自动先跑一次 --full）
#
# 用法：
#   tools/win32/build_bootstrap_win.sh              # 全套构建并安装到 bootstrap/win32
#   tools/win32/build_bootstrap_win.sh --check      # 只构建到 /tmp/winboot 并逐个 --version 验证
#   tools/win32/build_bootstrap_win.sh --only pxfmt # 只构建某一个
#
# 已验证（2026-12-01）：7 个产物全部在 wine 下跑通；pxfmt 输出与 Linux
#   版**逐字节一致**，pxlsp 的 initialize 响应与 Linux 版**逐字节一致**。
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
ROOT="$(pwd)"
DEST="$ROOT/bootstrap/win32"
STAGE="/tmp/winboot"
CHECK=0
ONLY=""

while [ $# -gt 0 ]; do
    case "$1" in
        --check) CHECK=1; shift ;;
        --only)  ONLY="${2:-}"; shift 2 ;;
        -h|--help) sed -n '2,32p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1 || {
    echo "缺 x86_64-w64-mingw32-gcc（zig 包装器）。装法见 docs/WIN_CROSS_ENV.md" >&2; exit 2; }

mkdir -p "$STAGE"

say() { printf '%s\n' "$*"; }

# 1) 保证 .rtcache 里有 Windows 运行时对象（pxc/pxi 的链接需要全模块）
if [ ! -d "$ROOT/.rtcache" ] || ! ls "$ROOT"/.rtcache/*/runtime.o >/dev/null 2>&1; then
    say "→ 预热 Windows 运行时对象（px build --full --target x86_64-windows）"
    ./tools/px build --full --target x86_64-windows examples/hello.px >/tmp/winboot_warm.log 2>&1 \
        || { echo "预热失败，见 /tmp/winboot_warm.log" >&2; exit 3; }
fi

# 2) 两个「C 产物直接链接」的（编译器/解释器）
if [ -z "$ONLY" ] || [ "$ONLY" = "pxc" ] || [ "$ONLY" = "pxi" ]; then
    say "→ pxc.exe"
    tools/win32/build_pxc_win.sh >/tmp/winboot_pxc.log 2>&1 \
        || { echo "pxc 构建失败，见 /tmp/winboot_pxc.log" >&2; exit 4; }
    [ -f /tmp/pxc.exe ] && cp -f /tmp/pxc.exe "$STAGE/pxc.exe"
    say "→ pxi.exe"
    tools/win32/build_pxi_win.sh >/tmp/winboot_pxi.log 2>&1 \
        || { echo "pxi 构建失败，见 /tmp/winboot_pxi.log" >&2; exit 5; }
    [ -f /tmp/pxi.exe ] && cp -f /tmp/pxi.exe "$STAGE/pxi.exe"
fi

# 3) 五个 .px 自举工具：直接交叉编译
for t in pxfmt pxlint pxlsp pxcheck pxtest; do
    if [ -n "$ONLY" ] && [ "$ONLY" != "$t" ]; then continue; fi
    say "→ $t.exe"
    ./tools/px build --target x86_64-windows "tools/$t.px" >"/tmp/winboot_$t.log" 2>&1 \
        || { echo "$t 构建失败，见 /tmp/winboot_$t.log" >&2; exit 6; }
    cp -f "tools/build/$t.exe" "$STAGE/$t.exe"
done

# 4) 逐个跑一遍（--version / 空诊断），确认不是在 wine 里「一跑就退」
if [ "${CHECK:-0}" = "1" ] || true; then
    if command -v pxwin >/dev/null 2>&1; then
        say "→ 冒烟验证（pxwin）"
        fail=0
        for f in "$STAGE"/*.exe; do
            b="$(basename "$f" .exe)"
            out="$(timeout 60 pxwin "$f" --version 2>/dev/null | tr -d '\r' | head -1)"
            if [ -n "$out" ]; then say "   ✓ $b: $out"; else say "   ✗ $b: 无版本输出"; fail=$((fail+1)); fi
        done
        [ "$fail" -eq 0 ] || { echo "冒烟验证失败 $fail 项" >&2; exit 7; }
    else
        say "（跳过冒烟：本机没有 pxwin）"
    fi
fi

if [ "$CHECK" = "1" ]; then
    say "构建完成（--check 模式，未安装）：$STAGE"
    exit 0
fi

mkdir -p "$DEST"
for f in "$STAGE"/*.exe; do cp -f "$f" "$DEST/"; done
say "已安装到 bootstrap/win32："
ls -l "$DEST" | sed 's/^/  /'
