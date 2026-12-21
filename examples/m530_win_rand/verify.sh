#!/usr/bin/env bash
# ============================================================
# m530_win_rand —— 缺陷 1255：Windows os_random_hex 恒 null（D1255 · M530）
# ------------------------------------------------------------
# 病史（晨曦 12-21 03:40 · 真机 84RM-UR2N Win10 19045 · px 0.2.527）：
#   cipher.exe --gen-key .ws.key ⇒ R1002 write_file 的内容是 null；
#   手工放 key 后 --encrypt ⇒ hex_to_bytes(os_random_hex(12)) 报「非法 hex 字符 'n'」。
# 根因：runtime.c bi_os_random_hex 写死 fopen("/dev/urandom","rb")（Windows 无此路径 ⇒ null）；
#   同族 px_new_session_id 同用 /dev/urandom ⇒ Windows 退回 time+pid 可预测兜底。
# 修法（M530）：px_os_rand_bytes —— Windows 走 shim 的 px_win_entropy（BCryptGenRandom，
#   bcrypt.dll 已随 tools/px 的 -lbcrypt 链接），POSIX 仍 /dev/urandom；
#   失败响亮报错（R1002 熵源不可用），不再静默 null；px_new_session_id 同路 + 兜底必出声。
#   负控钩子 PX_RAND_FAIL=1 ⇒ px_os_rand_bytes 恒失败（门用，只影响随机源）。
#
# 判据：
#   S1 静态：runtime.c 无 fopen("/dev/urandom") 直连（只剩 px_os_rand_bytes 一处，且 _WIN32 分支走 px_win_entropy）
#   S2 静态：shim 有 BCryptGenRandom（win32_compat.c）+ px_win_entropy 声明（pxcompat.h）
#   S3 静态：负控钩子 PX_RAND_FAIL 在位
#   L1 Linux C 轨正控：RAND-OK（32 位 hex / 字符集 / 两次不同 / 128 位）
#   L2 Linux 负控（PX_RAND_FAIL=1）：rc≠0 ∧ stderr 含「R1002: os_random_hex 熵源不可用」（响亮的错，不是 null）
#   W1 Windows（wine）正控：RAND-OK（修前此条必红：null ⇒ type 不是 str）
#   W2 Windows（wine）负控（PX_RAND_FAIL=1）：rc≠0 ∧ stderr 含「熵源不可用（BCryptGenRandom）」
#   W3 前提自证：W1 用的 Windows 产物确实带了新 shim（产物里能 grep 到 px_win_entropy/BCryptGenRandom 痕迹）
# 用法：bash examples/m530_win_rand/verify.sh
# 退出码：0 = 绿 · 1 = 红 · 2 = 前置不成立（无 wine/podman = ENV）
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m530_win_rand
RT="$ROOT/runtime/runtime.c"
SH="$ROOT/runtime/win32/shim/win32_compat.c"
SHH="$ROOT/runtime/win32/shim/pxcompat.h"
TMP=$(mktemp -d /tmp/m530_win_rand.XXXXXX)
trap 'rm -rf "$TMP" "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

echo "── 静态守卫 ──"
# S1：/dev/urandom 只许留在 px_os_rand_bytes 的 #else 分支里（不再有第二处直连）
n_ur=$(grep -n 'fopen("/dev/urandom"' "$RT" | grep -vE '^[0-9]+:[[:space:]]*//' | wc -l | tr -d ' ')
if [ "$n_ur" = 1 ] && grep -q 'px_os_rand_bytes' "$RT" && grep -q 'px_win_entropy' "$RT"; then
    ok "S1 runtime.c：/dev/urandom 直连只剩 1 处（px_os_rand_bytes），_WIN32 走 px_win_entropy"
else
    bad "S1 runtime.c：/dev/urandom 直连 $n_ur 处（应 1）；或 px_os_rand_bytes / px_win_entropy 缺件"
fi
if grep -q 'BCryptGenRandom' "$SH" && grep -q 'px_win_entropy' "$SH" && grep -q 'px_win_entropy' "$SHH"; then
    ok "S2 shim：win32_compat.c 有 BCryptGenRandom 实现 + pxcompat.h 有声明"
else
    bad "S2 shim：缺 BCryptGenRandom 实现或 px_win_entropy 声明"
fi
if grep -q 'PX_RAND_FAIL' "$RT"; then ok "S3 负控钩子 PX_RAND_FAIL 在位"; else bad "S3 缺 PX_RAND_FAIL 负控钩子"; fi

echo "── Linux C 轨（正控 / 负控） ──"
if ( cd "$ROOT" && "$PX" build "$D/probe.px" ) > "$TMP/b_lx.log" 2>&1 && [ -x "$ROOT/$D/build/probe" ]; then
    ok "B1 Linux 编译"
    cp "$ROOT/$D/build/probe" "$TMP/probe_lx"
else
    bad "B1 Linux 编译失败：$(tail -2 "$TMP/b_lx.log" | tr '\n' ' ')"
fi
if [ -x "$TMP/probe_lx" ]; then
    out=$("$TMP/probe_lx" 2>&1); rc=$?
    if [ "$rc" = 0 ] && [ "$out" = "RAND-OK" ]; then ok "L1 Linux 正控：$out"
    else bad "L1 Linux 正控：rc=$rc out=[$(echo "$out" | tr '\n' ' ')]"; fi
    out=$(PX_RAND_FAIL=1 "$TMP/probe_lx" 2>&1); rc=$?
    if [ "$rc" != 0 ] && echo "$out" | grep -q 'R1002: os_random_hex 熵源不可用'; then
        ok "L2 Linux 负控（PX_RAND_FAIL=1）：rc=$rc 响亮报错"
    else
        bad "L2 Linux 负控：rc=$rc 输出不含「R1002: os_random_hex 熵源不可用」：$(echo "$out" | tr '\n' ' ')"
    fi
fi

echo "── Windows（wine）正控 / 负控 ──"
command -v pxwin >/dev/null 2>&1 || { echo "❌ 本机无 pxwin（wine 台架不可用）⇒ ENV-UNJUDGED" >&2; exit 2; }
rm -rf "$ROOT/$D/build"
if ( cd "$ROOT" && "$PX" build --target x86_64-windows "$D/probe.px" ) > "$TMP/b_win.log" 2>&1 && [ -f "$ROOT/$D/build/probe.exe" ]; then
    ok "B2 Windows 编译（x86_64-windows）"
    cp "$ROOT/$D/build/probe.exe" "$TMP/probe.exe"
else
    bad "B2 Windows 编译失败：$(tail -3 "$TMP/b_win.log" | tr '\n' ' ')"
fi
if [ -f "$TMP/probe.exe" ]; then
    out=$(timeout 180 pxwin "$TMP/probe.exe" 2>&1); rc=$?
    if echo "$out" | grep -q '^RAND-OK$'; then ok "W1 Windows(wine) 正控：RAND-OK"
    else bad "W1 Windows(wine) 正控失败：rc=$rc out=[$(echo "$out" | tail -3 | tr '\n' ' ')]"; fi
    out=$(PX_RAND_FAIL=1 timeout 180 pxwin "$TMP/probe.exe" 2>&1); rc=$?
    if echo "$out" | grep -q 'entropy\|熵源不可用（BCryptGenRandom）' && ! echo "$out" | grep -q '^RAND-OK$'; then
        ok "W2 Windows(wine) 负控：熵源不可用响亮失败"
    else
        bad "W2 Windows(wine) 负控：输出里没有「熵源不可用（BCryptGenRandom）」：$(echo "$out" | tail -3 | tr '\n' ' ')"
    fi
    if grep -aq 'BCryptGenRandom' "$TMP/probe.exe"; then
        ok "W3 前提自证：Windows 产物里含 BCryptGenRandom 导入（新 shim 真的链进去了）"
    else
        bad "W3 前提不成立：Windows 产物里搜不到 BCryptGenRandom ⇒ 测的不是修后件"
    fi
fi

echo "m530_win_rand：pass=$pass fail=$fail"
if [ "$fail" = 0 ]; then echo "M530-WIN-RAND-PASS"; exit 0; fi
echo "M530-WIN-RAND-FAIL"; exit 1
