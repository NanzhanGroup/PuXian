#!/usr/bin/env bash
# ============================================================
#  audit_pkg.sh —— 发行包「内容审计」（W32）
# ------------------------------------------------------------
#  为什么需要：0.2.0 ~ 0.3.5 的 zip 全部打包成功、wine 里也跑得通，
#  但 lib/ 里装的是 W11 之前的老 runtime —— 因为「测试用的对象」和
#  「打进包的对象」来自不同的 .rtcache 目录，红绿都不作数。
#  本脚本不看「能不能跑」，只看**包里装的是不是当前这份对象**：
#    1) lib/objs.rsp 里列的每个文件都存在
#    2) lib/runtime.o 引用 px_win_mkdir        （W11 路径层进来了）
#    3) lib/win32_compat.o 导出 px_win_path_w  （垫片是宽字符版）
#    4) 给了 --expect-dir 时：该目录下所有 .o 与包里**逐字节相同**
#       （防「新旧混装」，这比单点指纹更能拦住问题）
#    5) bin/pxc.exe、bin/pxi.exe 是 PE32+（真 Windows 可执行）
#    6) verify/ 下 6 个用例 + iocp_probe.c 齐全
#
#  用法：tests/win32/audit_pkg.sh dist/PuXianWin-0.3.6-x86_64 [--expect-dir .rtcache/xxx]
#  退出码：0 = 全部通过；1 = 有不合格项（打印每条 FAIL）
# ============================================================
set -u

PKG="${1:-}"
shift || true
EXPECT=""
while [ $# -gt 0 ]; do
    case "$1" in
        --expect-dir) EXPECT="$2"; shift 2 ;;
        -h|--help) sed -n '2,25p' "$0"; exit 0 ;;
        *) echo "audit_pkg: 未知参数 $1" >&2; exit 2 ;;
    esac
done

if [ -z "$PKG" ] || [ ! -d "$PKG" ]; then
    echo "用法: audit_pkg.sh <包目录> [--expect-dir <rtcache目录>]" >&2
    exit 2
fi

FAILED=0
ok()   { echo "  OK    $1"; }
bad()  { echo "  FAIL  $1"; FAILED=$((FAILED+1)); }
note() { echo "  --    $1"; }

echo "== 包内容审计: $PKG"

# ---- 1. objs.rsp 完整性 ----
RSP="$PKG/lib/objs.rsp"
if [ -f "$RSP" ]; then
    miss=0; tot=0
    while IFS= read -r rel; do
        [ -z "$rel" ] && continue
        tot=$((tot+1))
        [ -f "$PKG/$rel" ] || { miss=$((miss+1)); note "缺文件: $rel"; }
    done < "$RSP"
    if [ "$miss" = 0 ]; then ok "objs.rsp：$tot 项全部存在"; else bad "objs.rsp：$miss/$tot 项缺失"; fi
else
    bad "lib/objs.rsp 不存在"
fi

# ---- 2/3. 路径层指纹 ----
if [ -f "$PKG/lib/runtime.o" ]; then
    if nm -u "$PKG/lib/runtime.o" 2>/dev/null | grep -q 'px_win_mkdir'; then
        ok "lib/runtime.o 引用 px_win_mkdir（W11 路径层在）"
    else
        bad "lib/runtime.o 未引用 px_win_mkdir —— 打进包的是 W11 之前的旧对象"
    fi
else
    bad "lib/runtime.o 不存在"
fi

if [ -f "$PKG/lib/win32_compat.o" ]; then
    if nm "$PKG/lib/win32_compat.o" 2>/dev/null | grep -q 'T px_win_path_w'; then
        ok "lib/win32_compat.o 导出 px_win_path_w"
    else
        bad "lib/win32_compat.o 未导出 px_win_path_w —— 垫片是老的 ANSI 版"
    fi
else
    bad "lib/win32_compat.o 不存在"
fi

# ---- 4. 与期望目录逐字节一致（防新旧混装）----
if [ -n "$EXPECT" ]; then
    if [ ! -d "$EXPECT" ]; then
        bad "--expect-dir $EXPECT 不存在"
    else
        diff_n=0; same_n=0
        for f in "$EXPECT"/*.o; do
            b=$(basename "$f")
            if [ -f "$PKG/lib/$b" ] && cmp -s "$f" "$PKG/lib/$b"; then
                same_n=$((same_n+1))
            else
                diff_n=$((diff_n+1)); note "不一致: $b"
            fi
        done
        if [ "$diff_n" = 0 ]; then
            ok "lib/ 与 $(basename "$EXPECT") 逐字节一致（$same_n 个 .o）"
        else
            bad "lib/ 有 $diff_n 个 .o 与 $(basename "$EXPECT") 不一致（新旧混装）"
        fi
    fi
else
    note "--expect-dir 未给：跳过逐字节比对"
fi

# ---- 5. 可执行是 PE32+ ----
for exe in pxc.exe pxi.exe; do
    p="$PKG/bin/$exe"
    if [ ! -f "$p" ]; then bad "bin/$exe 不存在"; continue; fi
    if [ "$(head -c 2 "$p")" = "MZ" ] && grep -q 'PE' <(head -c 400 "$p"); then
        ok "bin/$exe 是 PE 可执行（$(stat -c %s "$p") 字节）"
    else
        bad "bin/$exe 不是 PE 文件"
    fi
done

# ---- 6. verify/ 齐全 ----
need="hello.px w01_trycatch.px w08_afunix.px paths.px w13_spawn_gc.px net.px bom.px crlf.px iocp_probe.c"
miss=""
for f in $need; do [ -f "$PKG/verify/$f" ] || miss="$miss $f"; done
if [ -z "$miss" ]; then ok "verify/ 用例齐全（8 个 .px + iocp_probe.c）"; else bad "verify/ 缺:$miss"; fi

# ---- 7. bin/ 每个 exe 都必须链**垫片版**（W36）----
#   为什么：0.3.9 的 bin/pxi.exe 与 0.3.10 的 pxfmt/pxlint/pxlsp/pxcheck/pxtest
#   是直接从 bootstrap/win32/ 拷的 **W11 之前的产物**——它们导入 CRT 的 `_mkdir`
#   （ANSI，按 ACP 解释字节），于是真机（ACP=936）上中文路径全部落成乱码
#   而 wine（ACP=65001）永远看不见。判据取导入名：垫片版走 px_win_mkdir →
#   CreateDirectoryW，**任何 bin 下的 exe 都不该出现 CRT 的 `_mkdir` 导入**。
SHIM_BAD=""
SHIM_N=0
for p in "$PKG"/bin/*.exe; do
    [ -f "$p" ] || continue
    SHIM_N=$((SHIM_N+1))
    if strings -a "$p" | grep -qx "_mkdir"; then
        SHIM_BAD="$SHIM_BAD $(basename "$p")"
    fi
done
if [ -n "$SHIM_BAD" ]; then
    bad "bin/ 里有未链垫片的老产物（导入 CRT _mkdir ⇒ 真机中文路径会乱码）:$SHIM_BAD"
else
    ok "bin/ 全部 $SHIM_N 个 exe 已链垫片（无 CRT _mkdir 导入）"
fi

# ---- 汇总 ----
echo
if [ "$FAILED" = 0 ]; then
    echo "AUDIT PASS"
    exit 0
fi
echo "AUDIT FAIL ($FAILED 项)"
exit 1
