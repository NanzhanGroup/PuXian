#!/usr/bin/env bash
# ============================================================
# m530_win_spawn —— 缺陷 1254：Windows posix_spawnp CreateProcessA GetLastError=87（D1254 · M530）
# ------------------------------------------------------------
# 病史（晨曦 12-20 23:54 · 清歌 12-21 00:38 补证 · 真机 84RM-UR2N Win10 19045 · px 0.2.527）：
#   os_capture / os_spawn_capture / os_popen / os_spawn 一律 null；PX_WIN_SHIM_DEBUG=1 报
#   CreateProcessA GetLastError=87（ERROR_INVALID_PARAMETER）。
# 根因（D1254）：PROC_THREAD_ATTRIBUTE_HANDLE_LIST 的 lpValue 只存指针不拷贝（MSDN），
#   修前 inh[] 声明在内层 if 块里，块结束即出作用域、栈槽被后面局部量复用 ⇒ CreateProcessA
#   读到被踩的句柄清单 ⇒ 87。修法：inh[] 提到函数作用域（活到 CreateProcessA + DeleteProcThreadAttributeList）。
# 同批（M530）：os_popen 走 posix_spawnp + file_actions（Windows 无 fork）；
#   Windows 起不来时按 POSIX fork 路径语义响亮失败（os_capture rc=127 + stderr 诊断；os_spawn null + stderr）。
#
# 判据：
#   S1 静态：win32_compat.c posix_spawnp 里 inh[] 声明在函数作用域（不在 if 块内）、且有 D1254 注释
#   S2 静态：runtime.c bi_os_popen 有 _WIN32 分支走 posix_spawnp
#   S3 静态：runtime.c px_spawn_run_capture 有 _WIN32 -2 分支（rc=127 + 诊断）
#   L1 Linux 正控：SPAWN-OK（os_capture / os_spawn_capture / os_spawn / os_popen / os_random_hex）
#   L2 Linux 负控：坏命令 os_capture rc=127 · os_spawn wait=127
#   W1 Windows(wine) 正控：SPAWN-OK（修前必红：四原语 null）
#   W2 Windows(wine) 负控：坏命令 os_capture rc=127（不是 null）· os_spawn null + stderr 有诊断行
#   W3 前提自证：Windows 产物里含新诊断串「os_spawn 失败：」（证测的是修后件）
# 真机验收（Win10 19045 84RM-UR2N · 非 wine）由派单记录留档（/data/autodrive/M530-*）：
#   probe.exe 上机 → SPAWN-OK + 诊断行（12-21 实测）。
# 用法：bash examples/m530_win_spawn/verify.sh
# 退出码：0 = 绿 · 1 = 红 · 2 = 前置不成立（无 wine/pxwin = ENV）
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m530_win_spawn
RT="$ROOT/runtime/runtime.c"
SH="$ROOT/runtime/win32/shim/win32_compat.c"
TMP=$(mktemp -d /tmp/m530_win_spawn.XXXXXX)
trap 'rm -rf "$TMP" "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

echo "── 静态守卫 ──"
# S1：inh[] 在 posix_spawnp 函数作用域（声明行在 UpdateProcThreadAttribute 之前且缩进 4 空格），不在 if 块里
if grep -q 'D1254（M530' "$SH" && awk '/^int posix_spawnp\(/{f=1} f&&/^    HANDLE inh\[3\];/{c++; exit} /^}/{f=0} END{exit !(c==1)}' "$SH"; then
    ok "S1 shim：posix_spawnp 的 inh[] 提到函数作用域（D1254 注释在位）"
else
    bad "S1 shim：inh[] 不在函数作用域（D1254 回退？）或缺 D1254 注释"
fi
if awk '/^static LXValue bi_os_popen\(/{f=1} f&&/#ifdef _WIN32/{c++; exit} /^}/{f=0} END{exit !(c==1)}' "$RT" \
   && grep -q 'os_popen' "$RT" && grep -q 'D1254（M530）：Windows 无 fork ⇒ os_popen' "$RT"; then
    ok "S2 runtime.c：bi_os_popen 有 _WIN32 分支（posix_spawnp + file_actions）"
else
    bad "S2 runtime.c：bi_os_popen 缺 _WIN32 分支"
fi
if grep -q 'spr == -2' "$RT" && grep -q 'os_spawn 失败：%s' "$RT"; then
    ok "S3 runtime.c：Windows 起不来 → rc=127 + 诊断（spr==-2 分支 + os_spawn 响亮）"
else
    bad "S3 runtime.c：缺 _WIN32 响亮失败分支"
fi

cp "$ROOT/$D/probe.px" "$TMP/probe.px"

echo "── Linux C 轨（正控 / 负控） ──"
rm -rf "$ROOT/$D/build"
if ( cd "$ROOT" && "$PX" build "$D/probe.px" ) > "$TMP/b_lx.log" 2>&1 && [ -x "$ROOT/$D/build/probe" ]; then
    ok "B1 Linux 编译"
    cp "$ROOT/$D/build/probe" "$TMP/probe_lx"
else
    bad "B1 Linux 编译失败：$(tail -2 "$TMP/b_lx.log" | tr '\n' ' ')"
fi
if [ -x "$TMP/probe_lx" ]; then
    out=$("$TMP/probe_lx" 2>"$TMP/lx.err"); rc=$?
    if [ "$rc" = 0 ] && [ "$out" = "SPAWN-OK" ]; then ok "L1 Linux 正控：SPAWN-OK"
    else bad "L1 Linux 正控：rc=$rc out=[$(echo "$out" | tr '\n' ' ')] err=[$(tail -2 "$TMP/lx.err" | tr '\n' ' ')]"; fi
    if grep -q 'exec 失败(no_such_cmd_xyz_zz)' "$TMP/lx.err"; then
        ok "L2 Linux 负控：坏命令走 fork 路径 rc=127 + 诊断（probe 内断言）"
    else
        bad "L2 Linux 负控：stderr 缺 exec 失败诊断：$(tail -2 "$TMP/lx.err" | tr '\n' ' ')"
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
    out=$(timeout 180 pxwin "$TMP/probe.exe" 2>"$TMP/w.err"); rc=$?
    if echo "$out" | grep -q '^SPAWN-OK$'; then ok "W1 Windows(wine) 正控：SPAWN-OK（四原语 + 负控）"
    else bad "W1 Windows(wine) 正控失败：rc=$rc out=[$(echo "$out" | tail -3 | tr '\n' ' ')] err=[$(tail -2 "$TMP/w.err" | tr '\n' ' ')]"; fi
    if grep -q 'os_spawn 失败：no_such_cmd_xyz_zz' "$TMP/w.err"; then
        ok "W2 Windows(wine) 负控：os_spawn 坏命令 null + stderr 诊断（不是静默 null）"
    else
        bad "W2 Windows(wine) 负控：stderr 缺「os_spawn 失败：no_such_cmd_xyz_zz」：$(tail -2 "$TMP/w.err" | tr '\n' ' ')"
    fi
    if grep -aq 'os_spawn 失败' "$TMP/probe.exe"; then
        ok "W3 前提自证：Windows 产物里含修后诊断串（新 runtime 真的链进去了）"
    else
        bad "W3 前提不成立：产物里搜不到「os_spawn 失败」⇒ 测的不是修后件"
    fi
fi

echo "m530_win_spawn：pass=$pass fail=$fail"
if [ "$fail" = 0 ]; then echo "M530-WIN-SPAWN-PASS"; exit 0; fi
echo "M530-WIN-SPAWN-FAIL"; exit 1
