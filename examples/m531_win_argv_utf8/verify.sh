#!/usr/bin/env bash
# ============================================================
# m531_win_argv_utf8 —— Windows argv → UTF-8（M531 · 清歌 12-22 13:53 真机报）
# ------------------------------------------------------------
# 病史：Windows CRT 的 argv 来自 GetCommandLineA（CP_ACP）；真机 84RM-UR2N ACP=936
#   ⇒ 命令行实参是 GBK 字节；px 内部（args() / runtime 字符串）按 UTF-8 解读 ⇒ 中文乱码。
#   核过：runtime/pxvm.c main → px_args_init；bc_emit 生成的静态 C main 同路；
#   此前仓内无 GetCommandLineW / CommandLineToArgvW 调用（M525 D1237/D1238 只改控制台输出 CP）。
# 修法（M531）：
#   · runtime/win32/shim/win32_compat.c：px_win_argv_utf8 —— GetCommandLineW →
#     CommandLineToArgvW → WideCharToMultiByte(CP_UTF8)；尾对齐 off = wargc - argc
#     （兼容 pxvm 的 argv+ai）；宽字符路失败 ⇒ 回落 CP_ACP→UTF-8 逐项转
#   · runtime/runtime.c px_args_init：_WIN32 走 px_win_argv_utf8（POSIX 路径零改动）
#   · Windows 链接加 -lshell32（CommandLineToArgvW）
# 判据：
#   S1 静态：shim 有 GetCommandLineW / CommandLineToArgvW / WideCharToMultiByte(CP_UTF8) + pxcompat.h 声明
#   S2 静态：runtime.c px_args_init 的 _WIN32 分支调 px_win_argv_utf8
#   S3 静态：Windows 链接处带 -lshell32（tools/px · tools/win32/build_pxc_win.sh）
#   L1 Linux 正控：中文实参 → args()[1] 的 hex == UTF-8 字节（POSIX 不受影响）
#   W1 Windows(wine) 正控：同上（wine ACP=1252 ⇒ 修前 argv[1] 是 3f3f3f3f）
#   W2 Windows(wine) 负控（PX_WIN_ARGV_ANSI=1 强制走 CP_ACP 回落）：hex 必须 ≠ UTF-8（判据有牙）
#   W3 前提自证：Windows 产物里能 grep 到 CommandLineToArgvW 导入
# 用法：bash examples/m531_win_argv_utf8/verify.sh
# 退出码：0 = 绿 · 1 = 红 · 2 = 前置不成立（无 pxwin/wine = ENV）
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m531_win_argv_utf8
RT="$ROOT/runtime/runtime.c"
SH="$ROOT/runtime/win32/shim/win32_compat.c"
SHH="$ROOT/runtime/win32/shim/pxcompat.h"
TMP=$(mktemp -d /tmp/m531_win_argv_utf8.XXXXXX)
trap 'rm -rf "$TMP" "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

ARG1='你好世界'
ARG2='a中b'
WANT1=$(printf '%s' "$ARG1" | xxd -p | tr -d '\n')
WANT2=$(printf '%s' "$ARG2" | xxd -p | tr -d '\n')

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

echo "── 静态守卫 ──"
if grep -q 'GetCommandLineW' "$SH" && grep -q 'CommandLineToArgvW' "$SH" \
   && grep -q 'WideCharToMultiByte(CP_UTF8' "$SH" && grep -q 'px_win_argv_utf8' "$SHH"; then
    ok "S1 shim：px_win_argv_utf8 实现（GetCommandLineW→CommandLineToArgvW→CP_UTF8）+ 声明在位"
else
    bad "S1 shim：缺 px_win_argv_utf8 实现或声明"
fi
if grep -q 'px_win_argv_utf8' "$RT" && grep -q '#ifdef _WIN32' "$RT"; then
    ok "S2 runtime.c px_args_init 走 px_win_argv_utf8（_WIN32）"
else
    bad "S2 runtime.c px_args_init 没接 px_win_argv_utf8"
fi
if grep -q 'lshell32' "$ROOT/tools/px" && grep -q 'lshell32' "$ROOT/tools/win32/build_pxc_win.sh"; then
    ok "S3 Windows 链接带 -lshell32（tools/px · build_pxc_win.sh）"
else
    bad "S3 Windows 链接缺 -lshell32（CommandLineToArgvW 链接期会 undefined reference）"
fi

echo "── Linux 正控 ──"
if ( cd "$ROOT" && "$PX" build "$D/probe.px" ) > "$TMP/b_lx.log" 2>&1 && [ -x "$ROOT/$D/build/probe" ]; then
    ok "B1 Linux 编译"
    cp "$ROOT/$D/build/probe" "$TMP/probe_lx"
else
    bad "B1 Linux 编译失败：$(tail -2 "$TMP/b_lx.log" | tr '\n' ' ')"
fi
if [ -x "$TMP/probe_lx" ]; then
    out=$("$TMP/probe_lx" "$ARG1" "$ARG2" 2>&1); rc=$?
    got1=$(printf '%s\n' "$out" | sed -n 's/^ARG1HEX|//p' | head -1)
    got2=$(printf '%s\n' "$out" | sed -n 's/^ARG2HEX|//p' | head -1)
    if [ "$rc" = 0 ] && [ "$got1" = "$WANT1" ] && [ "$got2" = "$WANT2" ]; then
        ok "L1 Linux 正控：ARG1HEX=$got1 · ARG2HEX=$got2"
    else
        bad "L1 Linux 正控：rc=$rc ARG1HEX=$got1(期望 $WANT1) ARG2HEX=$got2(期望 $WANT2)"
    fi
fi

echo "── Windows（wine）正控 / 负控 ──"
command -v pxwin >/dev/null 2>&1 || { echo "❌ 本机无 pxwin（wine 台架不可用）⇒ ENV-UNJUDGED" >&2; exit 2; }
rm -rf "$ROOT/$D/build"
if ( cd "$ROOT" && "$PX" build --target x86_64-windows "$D/probe.px" ) > "$TMP/b_win.log" 2>&1 \
   && [ -f "$ROOT/$D/build/probe.exe" ]; then
    ok "B2 Windows 编译（x86_64-windows）"
    cp "$ROOT/$D/build/probe.exe" "$TMP/probe.exe"
else
    bad "B2 Windows 编译失败：$(tail -3 "$TMP/b_win.log" | tr '\n' ' ')"
fi
if [ -f "$TMP/probe.exe" ]; then
    out=$(timeout 180 pxwin "$TMP/probe.exe" "$ARG1" "$ARG2" 2>&1); rc=$?
    got1=$(printf '%s\n' "$out" | sed -n 's/^ARG1HEX|//p' | head -1)
    got2=$(printf '%s\n' "$out" | sed -n 's/^ARG2HEX|//p' | head -1)
    if [ "$rc" = 0 ] && [ "$got1" = "$WANT1" ] && [ "$got2" = "$WANT2" ]; then
        ok "W1 Windows(wine) 正控：ARG1HEX=$got1 · ARG2HEX=$got2（= UTF-8 字节）"
    else
        bad "W1 Windows(wine) 正控失败：rc=$rc ARG1HEX=$got1(期望 $WANT1) ARG2HEX=$got2(期望 $WANT2)"
    fi
    out=$(PX_WIN_ARGV_ANSI=1 timeout 180 pxwin "$TMP/probe.exe" "$ARG1" 2>&1); rc=$?
    got1=$(printf '%s\n' "$out" | sed -n 's/^ARG1HEX|//p' | head -1)
    if [ -n "$got1" ] && [ "$got1" != "$WANT1" ]; then
        ok "W2 Windows(wine) 负控（PX_WIN_ARGV_ANSI=1 ⇒ CP_ACP 口径）：ARG1HEX=$got1 ≠ UTF-8 ⇒ 判据有牙"
    else
        bad "W2 负控失效：强制 ANSI 口径后 ARG1HEX 仍 = $got1（判据区分不了口径）"
    fi
    if grep -aq 'CommandLineToArgvW' "$TMP/probe.exe"; then
        ok "W3 前提自证：Windows 产物含 CommandLineToArgvW 导入（新 shim 真链进去了）"
    else
        bad "W3 前提不成立：产物里搜不到 CommandLineToArgvW ⇒ 测的不是修后件"
    fi
fi

echo "m531_win_argv_utf8：pass=$pass fail=$fail"
if [ "$fail" = 0 ]; then echo "M531-WIN-ARGV-UTF8-PASS"; exit 0; fi
echo "M531-WIN-ARGV-UTF8-FAIL"; exit 1
