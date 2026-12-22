#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w62_console_cp.sh —— W62（M525）：控制台编码 / 启动噪声两件（D1237 · D1238）
# ------------------------------------------------------------
# D1237（用户真机回执 2026-12-18 20:24）：Windows 控制台 ACP=936 下 `pxc --version`
#   中文全乱码 —— runtime / 垫片从不调 SetConsoleOutputCP，printf/write(2) 直出裸
#   UTF-8 字节，控制台按 CP936 解。
#   修法：win32_compat.c 的 px_win_ctor 里 tty 时 SetConsoleOutputCP(65001)，
#         atexit 还原原 CP（控制台是共享资源）。
#   判据（wine 的控制台是 UTF-8 ⇒ 「显示对不对」wine 测不出，只能真机复核）：
#     ① 静态：px_win_ctor 函数体内含 GetConsoleOutputCP() / SetConsoleOutputCP(65001)
#         / atexit(px_win_console_cp_restore)
#     ② 导入表：bootstrap/win32/*.exe 每一个都导入 SetConsoleOutputCP（链了垫片）
#     负控：① 源码剥掉 SetConsoleOutputCP 行 ⇒ 静态判据必红
#           ② 编一个不调该 API 的 stub.exe ⇒ 导入判据必红
#
# D1238：runtime.c `[PuXian/gc] 本平台无 SIG_GC_STOP 投递通道…` 每次启动都打
#   （Windows 上 gc_stop_channel_ok() 恒 0）⇒ 改 PX_GC_DEBUG=1 才打。
#   判据（wine 跑 pxc.exe --version）：
#     ③ 不设 env ⇒ stderr 不含 "[PuXian/gc]"
#     ④ 正控 PX_GC_DEBUG=1 ⇒ stderr 含 "[PuXian/gc]"（诊断还在，没被删掉）
#
# 退出码：0 全绿 / 1 有断言红 / 2 缺前置（podman / wine 镜像 / bootstrap 产物不在）
# 用法：tests/win32/run_w62_console_cp.sh
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
SHIM="$ROOT/runtime/win32/shim/win32_compat.c"
RT="$ROOT/runtime/runtime.c"
BIN="$ROOT/bootstrap/win32"
IMG="${PXWIN_IMAGE:-localhost/wine-px:8.0}"

PASS=0; FAIL=0
ok()  { echo "  ✅ $*"; PASS=$((PASS + 1)); }
bad() { echo "  ❌ $*"; FAIL=$((FAIL + 1)); }

# ── 前置 ──────────────────────────────────────────────────────
[ -f "$SHIM" ] || { echo "缺 $SHIM（环境错）" >&2; exit 2; }
[ -d "$BIN" ]  || { echo "缺 $BIN（环境错）" >&2; exit 2; }
command -v objdump >/dev/null 2>&1 || { echo "缺 objdump（环境错）" >&2; exit 2; }
command -v podman >/dev/null 2>&1 || { echo "缺 podman（环境错）" >&2; exit 2; }
podman image exists "$IMG" || { echo "缺镜像 $IMG（环境错）" >&2; exit 2; }
for t in pxc pxi pxfmt pxlint pxlsp pxcheck pxtest pxpar pxvm; do
    [ -f "$BIN/$t.exe" ] || { echo "缺 $BIN/$t.exe（环境错）" >&2; exit 2; }
done

# ── 判据 ① 静态源码（含负控）───────────────────────────────
ctor_tokens() {   # $1 = win32_compat.c ⇒ 打印 px_win_ctor 函数体里命中的判据件数
    awk '/static void px_win_ctor\(void\)/{f=1} f{print} f&&/^\}/{exit}' "$1" \
      | grep -cE 'GetConsoleOutputCP\(\)|SetConsoleOutputCP\(65001\)|atexit\(px_win_console_cp_restore\)'
}
echo "── ① D1237 静态判据：px_win_ctor 必须设控制台 CP=65001 且退出还原"
n=$(ctor_tokens "$SHIM")
if [ "$n" -ge 3 ]; then ok "px_win_ctor 含 3 条判据件（GetConsoleOutputCP / SetConsoleOutputCP(65001) / atexit 还原）"
else bad "px_win_ctor 只命中 $n/3 条（D1237 修复缺失）"; fi
T=$(mktemp -d /tmp/w62.XXXXXX) || exit 2
trap 'rm -rf "$T"' EXIT
sed 's/^[[:space:]]*SetConsoleOutputCP(65001);[[:space:]]*$//' "$SHIM" > "$T/shim_neg.c"
n=$(ctor_tokens "$T/shim_neg.c")
if [ "$n" -lt 3 ]; then ok "负控：剥掉 SetConsoleOutputCP(65001) 行 ⇒ 判据红（命中 $n/3）"
else bad "负控不红：剥掉该行后仍命中 $n/3"; fi

# ── 判据 ② 导入表（含负控）─────────────────────────────────
echo "── ② D1237 导入表：bootstrap/win32/*.exe（9 件）都须导入 SetConsoleOutputCP"
badimp=0
# 注意（pipefail + grep -q）：`objdump | grep -q` 会因 grep 早退令 objdump 吃 SIGPIPE ⇒ 管道非零；
# 必须先落变量再判（同 M465 缺陷 487 的禁形）。
has_imp_console_cp() {
    local imp
    imp=$(objdump -p "$1" 2>/dev/null || true)
    case "$imp" in *SetConsoleOutputCP*) return 0 ;; *) return 1 ;; esac
}
for t in pxc pxi pxfmt pxlint pxlsp pxcheck pxtest pxpar pxvm; do
    if has_imp_console_cp "$BIN/$t.exe"; then
        ok "$t.exe 导入表含 SetConsoleOutputCP"
    else
        bad "$t.exe 导入表缺 SetConsoleOutputCP（未链新垫片）"; badimp=$((badimp + 1))
    fi
done
if command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1; then
    printf 'int main(void){return 0;}\n' > "$T/stub.c"
    x86_64-w64-mingw32-gcc -o "$T/stub.exe" "$T/stub.c" >/dev/null 2>&1
    if [ -f "$T/stub.exe" ]; then
        if has_imp_console_cp "$T/stub.exe"; then
            bad "负控不红：stub.exe（不调该 API）竟被查到导入"
        else
            ok "负控：stub.exe（不调该 API）导入判据判红"
        fi
    else
        echo "  （跳过导入负控：stub 编译失败）"
    fi
else
    echo "  （跳过导入负控：无 x86_64-w64-mingw32-gcc）"
fi

# ── 判据 ③④ D1238：wine 跑 pxc.exe，默认静默 / PX_GC_DEBUG=1 出声 ──
echo "── ③④ D1238：wine 下 pxc.exe --version 的 [PuXian/gc] 噪声开关"
mkdir -p "$T/out"
timeout 180 podman run --rm --entrypoint "" --network none --security-opt label=disable \
    --env WINEDEBUG=-all --env WINEPREFIX=/root/.wine \
    --env LANG=C.UTF-8 --env LC_ALL=C.UTF-8 \
    -v "$BIN":/work:ro -v "$T/out":/out --workdir /work "$IMG" bash -c '
        wine pxc.exe --version >/out/o1 2>/out/e1; echo $? >/out/rc1
        PX_GC_DEBUG=1 wine pxc.exe --version >/out/o2 2>/out/e2; echo $? >/out/rc2
      ' >"$T/podman.log" 2>&1
prc=$?
if [ "$prc" != 0 ] || [ ! -f "$T/out/e1" ] || [ ! -f "$T/out/e2" ]; then
    echo "  ⚠ wine 运行失败（rc=$prc），见下：" >&2
    tail -5 "$T/podman.log" >&2
    echo "run_w62_console_cp: 环境错（wine 跑不起来）" >&2
    exit 2
fi
rc1=$(cat "$T/out/rc1" 2>/dev/null || echo x)
rc2=$(cat "$T/out/rc2" 2>/dev/null || echo x)
[ "$rc1" = 0 ] || bad "pxc.exe --version（默认档）rc=$rc1（应 0）"
[ "$rc2" = 0 ] || bad "pxc.exe --version（PX_GC_DEBUG=1）rc=$rc2（应 0）"
if grep -q 'pxc ' "$T/out/o1" 2>/dev/null; then ok "默认档有版本行（$({ head -1 "$T/out/o1" | tr -d '\r'; } 2>/dev/null | cut -c1-40)…）"
else bad "默认档 stdout 无版本行"; fi
if grep -q 'PuXian/gc' "$T/out/e1"; then
    bad "默认档 stderr 仍打 [PuXian/gc]（D1238 未门住）"
else
    ok "默认档 stderr 无 [PuXian/gc]（静默）"
fi
if grep -q 'PuXian/gc' "$T/out/e2"; then
    ok "正控：PX_GC_DEBUG=1 时 stderr 有 [PuXian/gc]（诊断未被删）"
else
    bad "正控不亮：PX_GC_DEBUG=1 时 stderr 无 [PuXian/gc]（诊断被删了）"
fi
# 源码级兜底：runtime.c 里该诊断必须在 if (g_gc_debug) 门内
_hit=$(awk '/\[PuXian\/gc\] 本平台无 SIG_GC_STOP/{print NR": "$0}' "$RT" || true)
if [ -n "$_hit" ]; then
    _gated=$(awk '/if \(g_gc_debug\)/{d=1} d&&/\[PuXian\/gc\] 本平台无 SIG_GC_STOP/{print "gated"; exit} /^\}/{d=0}' "$RT" || true)
    if [ -n "$_gated" ]; then
        ok "静态：runtime.c 该诊断在 if (g_gc_debug) 门内"
    else
        bad "静态：runtime.c 该诊断不在 if (g_gc_debug) 门内"
    fi
else
    bad "静态：runtime.c 找不到该诊断字符串"
fi

echo "── W62 小计：通过 $PASS · 失败 $FAIL ──"
if [ "$FAIL" = 0 ]; then echo "W62 CONSOLE-CP: PASS"; exit 0; fi
echo "W62 CONSOLE-CP: FAIL"; exit 1
