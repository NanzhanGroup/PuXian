#!/usr/bin/env bash
# ============================================================
# tools/win32/check_bin_src.sh —— 校验一个 Windows 产物「来源正确」
# ------------------------------------------------------------
# 为什么需要（W41）：
#   W36 抓到「发行包装着 W11 之前的老 exe」（内容错）；
#   W37 抓到 `/tmp/pxi.exe`（内容对但**来源**错 —— 拷的是陈年遗留物）；
#   而 `make_wintool_pkg.sh --skip-build` 一直在**无条件信任**
#   `bootstrap/win32/` 里 exe 的年龄（W36 文档 §145 明写「仍危险」）。
#   判据纪律第 3 次被验证后的推论：
#     构建产物类改动，门必须比对**产物与源码来源**，不能只看「能跑」。
#
# 两条判据（都 fail-closed）：
#   ① 导入表不得有 CRT `_mkdir`（未链垫片 ⇒ 真机 ACP=936 中文路径乱码）
#   ② 产物 mtime 不早于任何「输入源」的 mtime
#      （源改了没重编 = 来源过期。宁可报错重建，也不让旧货出厂）
#
# 用法：
#   tools/win32/check_bin_src.sh --bin bootstrap/win32/pxi.exe --src selfhost --src runtime
#   tools/win32/check_bin_src.sh --bin "$PKG/bin/pxc.exe" --src-set pxc
# 选项：
#   --src PATH     加入一个输入源（文件或目录；目录递归）
#   --src-set NAME 用内置源集合：pxc / pxi / pxfmt / pxlint / pxlsp / pxcheck / pxtest
#                  内置集合 = runtime 源 + runtime/win32/shim + selfhost/*.px + 该工具源
#   --quiet        通过时不打印
#   --allow-missing-bin  产物缺失时也返回 0（只用于探路，不用于门）
# 退出码：0 通过 / 1 不通过 / 2 用法错误
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 2
ROOT="$(pwd)"

BIN=""
QUIET=0
ALLOW_MISSING=0
SRCS=()

add_src() { [ -e "$1" ] && SRCS+=("$1"); }

add_common_src() {
    add_src "$ROOT/runtime/win32/shim"
    for f in "$ROOT"/runtime/*.c "$ROOT"/runtime/*.h; do add_src "$f"; done
    for f in "$ROOT"/selfhost/*.px; do add_src "$f"; done
}

while [ $# -gt 0 ]; do
    case "$1" in
        --bin) BIN="${2:-}"; shift 2 ;;
        --root) ROOT="$(cd "${2:-}" 2>/dev/null && pwd)" || { echo "check_bin_src: 无效 --root" >&2; exit 2; }; shift 2 ;;
        --src) add_src "${2:-}"; shift 2 ;;
        --src-set)
            t="${2:-}"; shift 2
            add_common_src
            case "$t" in
                pxc) add_src "$ROOT/selfhost/golden/compiler.c" ;;
                pxi) add_src "$ROOT/selfhost/interp.px" ;;
                pxfmt|pxlint|pxlsp|pxcheck|pxtest) add_src "$ROOT/tools/$t.px" ;;
                *) echo "check_bin_src: 未知 --src-set $t" >&2; exit 2 ;;
            esac
            ;;
        --quiet) QUIET=1; shift ;;
        --allow-missing-bin) ALLOW_MISSING=1; shift ;;
        -h|--help) sed -n '2,30p' "$0"; exit 0 ;;
        *) echo "check_bin_src: 未知参数 $1" >&2; exit 2 ;;
    esac
done

[ -n "$BIN" ] || { echo "check_bin_src: 缺 --bin" >&2; exit 2; }
[ "${#SRCS[@]}" -gt 0 ] || { echo "check_bin_src: 缺 --src/--src-set" >&2; exit 2; }

if [ ! -f "$BIN" ]; then
    if [ "$ALLOW_MISSING" = 1 ]; then exit 0; fi
    echo "check_bin_src: 产物不存在: $BIN" >&2
    exit 1
fi

say() { [ "$QUIET" = 1 ] || printf '%s\n' "$*"; }

# ① 垫片指纹：PE 导入表里出现 CRT `_mkdir` ⇒ 未链 runtime/win32/shim
if strings -a "$BIN" | grep -qx "_mkdir"; then
    echo "check_bin_src FAIL: $BIN 导入 CRT _mkdir（未链垫片，ACP=936 下中文路径会乱码）" >&2
    exit 1
fi

# ② 来源新鲜度：产物不得早于任何输入源
NEWEST=""
NEWEST_T=0
check_path() {
    local p="$1" f t
    if [ -d "$p" ]; then
        while IFS= read -r f; do
            t=$(stat -c %Y "$f")
            if [ "$t" -gt "$NEWEST_T" ]; then NEWEST_T=$t; NEWEST="$f"; fi
        done < <(find "$p" -type f)
    elif [ -f "$p" ]; then
        t=$(stat -c %Y "$p")
        if [ "$t" -gt "$NEWEST_T" ]; then NEWEST_T=$t; NEWEST="$p"; fi
    fi
}
for s in "${SRCS[@]}"; do check_path "$s"; done

BIN_T=$(stat -c %Y "$BIN")
if [ "$BIN_T" -lt "$NEWEST_T" ]; then
    echo "check_bin_src FAIL: $BIN 早于输入源（产物 $(date -d "@$BIN_T" '+%F %T') < $NEWEST $(date -d "@$NEWEST_T" '+%F %T')）——源改了没重编" >&2
    exit 1
fi

say "check_bin_src OK: $(basename "$BIN")（产物 $(date -d "@$BIN_T" '+%F %T') ≥ 最新源 $(date -d "@$NEWEST_T" '+%F %T') ${NEWEST#$ROOT/}）"
exit 0
