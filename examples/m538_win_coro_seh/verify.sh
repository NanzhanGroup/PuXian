#!/usr/bin/env bash
# ============================================================
# m538_win_coro_seh —— Windows 协程错误隔离改走 Win32 SEH（M538 · 缺陷 1069 / W55-A）
# ------------------------------------------------------------
# 病：Windows 真机上 spawn 协程内运行时错误打死整进程（0xC0000028 STATUS_BAD_STACK）：
#   Linux → [px-coro] 协程运行时错误已隔离 → HOST-ALIVE-1/2 → MAIN-END（退出码 1）
#   Windows → 进程在出错那一刻消失，HOST-ALIVE-1 与 [px-coro] 都没有。
# 修（按 /data/autodrive/20261206-D1069-SEH 设计稿）：
#   · runtime.c px_error / px_alloc_fail：_WIN32 且 px_coro_active() ⇒ RaiseException(PX_CORO_EXC)
#   · runtime/coro.c worker：_WIN32 的协程体包 __try/__except（过滤器只接 PX_CORO_EXC）
#     → 捕获后调 px_coro_isolate_after_exception()（与 Linux longjmp 落点同一份收尾）
#   · runtime.h 导出 PX_CORO_EXC + px_coro_isolate_after_exception
#   · tools/px：Windows 交叉的 runtime 编译加 -fms-extensions（__try 需要）
# ⚠️ 判定权在**真 Windows 真机**（wine 不复现该缺陷）；本门只做：
#   S1-S4 静态 · C1 编译面（SEH 真编进去了 + 去 -fms-extensions 必编译失败）·
#   C2 Windows 交叉产物 .pdata/导入 · W1 wine 不回归（**不是修复判据**）
# 判据：
#   S1 静态：coro.c 有 coro_seh_filter + __try/__except + px_coro_isolate_after_exception 调用
#   S2 静态：runtime.c px_error/px_alloc_fail 的 _WIN32 分支 RaiseException(PX_CORO_EXC)；
#            px_coro_isolate_after_exception 定义存在且走 px_coro_err_note("px-coro")
#   S3 静态：runtime.h 定义 PX_CORO_EXC 并声明 px_coro_isolate_after_exception
#   S4 静态：tools/px  Windows 分支带 -fms-extensions
#   C1 编译面：x86_64-w64-mingw32-gcc 编 runtime/coro.c
#      带 -fms-extensions → 成功且目标含 .pdata+.xdata（SEH 编进去了）
#      去掉 -fms-extensions → **必须失败**（负控：这个开关真在起作用）
#   C2 Windows 交叉：px build --target x86_64-windows repro → PE32+ 且 .pdata 段 + RaiseException 导入
#   W1 wine（只防回归）：repro 输出 [px-coro] 已隔离 + HOST-ALIVE-1/2 + MAIN-END（无 pxwin ⇒ 不算红，明示 SKIP）
# 用法：bash examples/m538_win_coro_seh/verify.sh
# 退出码：0 = 绿 · 1 = 红
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m538_win_coro_seh
RT="$ROOT/runtime/runtime.c"
CORO="$ROOT/runtime/coro.c"
RH="$ROOT/runtime/runtime.h"
TMP=$(mktemp -d /tmp/m538_win_coro_seh.XXXXXX)
trap 'rm -rf "$TMP" "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

echo "── 静态守卫 S1-S4 ──"
if grep -q 'coro_seh_filter' "$CORO" && grep -q '__try' "$CORO" && grep -q '__except (coro_seh_filter(GetExceptionCode()))' "$CORO" \
   && grep -q 'px_coro_isolate_after_exception()' "$CORO"; then
    ok "S1 coro.c：__try/__except（只接 PX_CORO_EXC）+ 同款收尾调用"
else
    bad "S1 coro.c 缺 SEH 捕获（__try/__except/coro_seh_filter/收尾调用）"
fi
if [ "$(grep -c 'RaiseException(PX_CORO_EXC' "$RT")" -ge 2 ] \
   && grep -q 'px_coro_isolate_after_exception' "$RT" && grep -q 'px_coro_err_note("px-coro")' "$RT"; then
    ok "S2 runtime.c：px_error + px_alloc_fail 的 RaiseException(PX_CORO_EXC) 在位；收尾调 px_coro_err_note(\"px-coro\")"
else
    bad "S2 runtime.c：RaiseException 出口或 SEH 收尾定义缺失"
fi
if grep -q '#define PX_CORO_EXC 0xE0000001u' "$RH" && grep -q 'void px_coro_isolate_after_exception(void)' "$RH"; then
    ok "S3 runtime.h：PX_CORO_EXC + px_coro_isolate_after_exception 声明"
else
    bad "S3 runtime.h 缺 PX_CORO_EXC / 收尾声明（单一真相）"
fi
if grep -q 'fms-extensions' "$PX" && grep -q 'PX_SPAWN_HAVE_CHDIR=1 -fms-extensions' "$PX"; then
    ok "S4 tools/px：Windows runtime 编译带 -fms-extensions"
else
    bad "S4 tools/px Windows 编译缺 -fms-extensions"
fi

echo "── C1 编译面（SEH 真编进去了 / 去开关必失败）──"
CC=x86_64-w64-mingw32-gcc
HAVE_CC=0
command -v "$CC" >/dev/null 2>&1 && HAVE_CC=1
if [ "$HAVE_CC" != 1 ]; then
    echo "  ⏭  C1 SKIP：无 $CC（Windows 交叉工具链不在本机）"
else
    ( cd "$ROOT/runtime" && timeout 120 "$CC" -c -O2 -pthread -DSQLITE_OMIT_LOAD_EXTENSION \
        -DSQLITE_DEFAULT_FOREIGN_KEYS=1 -Iwin32/shim -D_WIN32_WINNT=0x0601 \
        -DPX_SPAWN_HAVE_CHDIR=1 -fms-extensions -o "$TMP/with_fms.o" coro.c ) > "$TMP/c1.log" 2>&1
    rc1=$?
    objdump -h "$TMP/with_fms.o" > "$TMP/c1o.txt" 2>/dev/null || true
    if [ "$rc1" = 0 ] && grep -q '\.pdata' "$TMP/c1o.txt" && grep -q '\.xdata' "$TMP/c1o.txt"; then
        ok "C1a 带 -fms-extensions：编译成功且目标含 .pdata + .xdata（SEH 展开表）"
    else
        bad "C1a 带 -fms-extensions 编译失败或无 .pdata/.xdata（rc=$rc1）：$(tail -2 "$TMP/c1.log" | tr '\n' ' ')"
    fi
    ( cd "$ROOT/runtime" && timeout 120 "$CC" -c -O2 -pthread -DSQLITE_OMIT_LOAD_EXTENSION \
        -DSQLITE_DEFAULT_FOREIGN_KEYS=1 -Iwin32/shim -D_WIN32_WINNT=0x0601 \
        -DPX_SPAWN_HAVE_CHDIR=1 -o "$TMP/no_fms.o" coro.c ) > "$TMP/c1b.log" 2>&1
    rc2=$?
    if [ "$rc2" != 0 ]; then
        ok "C1b 负控：去掉 -fms-extensions ⇒ 编译失败（__try 不识 ⇒ 开关真在起作用）"
    else
        bad "C1b 负控失效：没有 -fms-extensions 也编过了（那这个开关就没意义）"
    fi
fi

echo "── C2 Windows 交叉产物 ──"
if [ "$HAVE_CC" != 1 ]; then
    echo "  ⏭  C2 SKIP：无 $CC（Windows 交叉工具链不在本机 ⇒ C1/C2 同条件跳过）"
else
rm -rf "$ROOT/$D/build"
if ( cd "$ROOT" && timeout 300 "$PX" build --target x86_64-windows "$D/repro-coro-spawn.px" ) > "$TMP/b_win.log" 2>&1 \
   && [ -f "$ROOT/$D/build/repro-coro-spawn.exe" ]; then
    ok "C2a Windows 交叉编译成功"
    EXE="$ROOT/$D/build/repro-coro-spawn.exe"
    objdump -h "$EXE" > "$TMP/exe_h.txt" 2>/dev/null || true
    objdump -p "$EXE" > "$TMP/exe_p.txt" 2>/dev/null || true   # 先落文件再 grep（pipefail 下 objdump|grep -q 会 SIGPIPE 假否定）
    if grep -qE '\.pdata|Exception Directory' "$TMP/exe_h.txt"; then
        ok "C2b 产物 .pdata 段在场（SEH 展开表进了 PE）"
    else
        bad "C2b 产物缺 .pdata"
    fi
    if grep -q 'RaiseException' "$TMP/exe_p.txt"; then
        ok "C2c 产物导入 RaiseException（SEH 抛出口真链进去了）"
    else
        bad "C2c 产物里搜不到 RaiseException 导入"
    fi
    if LC_ALL=C grep -ac '已隔离' "$EXE" >/dev/null 2>&1; then
        ok "C2d 产物含同款隔离文案（[px-coro] 已隔离）"
    else
        bad "C2d 产物缺 [px-coro] 已隔离 文案"
    fi
else
    bad "C2a Windows 交叉编译失败：$(tail -3 "$TMP/b_win.log" | tr '\n' ' ')"
fi
fi

echo "── W1 wine 不回归（不是修复判据 · 真机才是）──"
PXWIN=""
if command -v pxwin >/dev/null 2>&1; then PXWIN="pxwin"
elif [ -x "$ROOT/tools/win32/pxwin" ]; then PXWIN="$ROOT/tools/win32/pxwin"; fi
if [ -f "$ROOT/$D/build/repro-coro-spawn.exe" ] && [ -n "$PXWIN" ]; then
    # 2026-12-25 用户令（/data/autodrive/20261225-m538-w1-policy.md）：
    #   W1 wine 只防回归（真机已验：修前 -1073741784 / 修后隔离+存活+MAIN-END）；
    #   podman/crun 瞬时错（`crun: sd-bus call: Process with ID ... does not exist`）不是判据。
    #   ⇒ 最多 3 次尝试（间隔 3s），每次都留 rc/尾行；3 次全失败才判红。
    w1_ok=0; last_rc=0; last_out=""; prev_note=""
    for att in 1 2 3; do
        out=$(PXWIN_NET=none timeout 240 "$PXWIN" "$ROOT/$D/build/repro-coro-spawn.exe" 2>&1); rc=$?
        if grep -q '已隔离' <<< "$out" \
           && grep -q 'HOST-ALIVE-1' <<< "$out" \
           && grep -q 'HOST-ALIVE-2' <<< "$out" \
           && grep -q 'MAIN-END' <<< "$out"; then
            w1_ok=1
            [ "$att" = 1 ] || echo "  ℹ W1 第 $att 次尝试通过（前 $((att-1)) 次失败：$prev_note）"
            break
        fi
        last_rc=$rc; last_out="$out"
        prev_note="$prev_note [第${att}次 rc=$rc $(printf '%s' "$out" | tail -1 | tr -d '\n')]"
        if [ "$att" != 3 ]; then
            echo "  ℹ W1 第 $att 次失败（rc=$rc）：$(printf '%s' "$out" | tail -1 | tr -d '\n') ⇒ 3s 后重试"
            sleep 3
        fi
    done
    if [ "$w1_ok" = 1 ]; then
        ok "W1 wine：输出同 Linux（隔离 + HOST-ALIVE-1/2 + MAIN-END）—— 只证不回归"
    else
        bad "W1 wine 输出不符（3 次尝试均失败 · rc=$last_rc）：$(printf '%s' "$last_out" | tail -2 | tr '\n' ' ')"
    fi
else
    echo "  ⏭  W1 SKIP：无 pxwin/wine（wine 只防回归；修复判据在真 Windows 真机）"
fi

echo
echo "m538_win_coro_seh：pass=$pass fail=$fail"
if [ "$fail" = 0 ]; then echo "M538-WIN-CORO-SEH-PASS"; exit 0; fi
echo "M538-WIN-CORO-SEH-FAIL"; exit 1
