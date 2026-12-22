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
# W42（本文件第二版）：加**内容指纹**，补掉 mtime 判据的残留缺口。
#   缺口：干净克隆上 executor 把「源码」与「exe」的 mtime 一律刷成 checkout
#   时间 ⇒ `BIN_T < NEWEST_T` 恒假 ⇒ 门放行（exe 与源根本不是同一次构建）。
#   改法：bootstrap/win32/PROVENANCE.tsv 记录每个工具
#       TOOL \t exe_sha256 \t exe_size \t src_digest \t n_files
#   src_digest = sha256( 按路径排序的 "sha256(file)  relpath" 文本 )
#   ⇒ 与 mtime 完全无关：exe 被篡改 / 源内容变了没重编，都会红。
#
# 三条判据（都 fail-closed）：
#   ① 导入表不得有 CRT `_mkdir`（未链垫片 ⇒ 真机 ACP=936 中文路径乱码）
#   ② 产物 mtime 不早于任何「输入源」的 mtime
#   ③ 若存在 PROVENANCE.tsv 且有该工具行：exe sha256 + size + src_digest 全等
#
# 用法：
#   tools/win32/check_bin_src.sh --bin bootstrap/win32/pxi.exe --src selfhost --src runtime
#   tools/win32/check_bin_src.sh --bin "$PKG/bin/pxc.exe" --src-set pxc
#   tools/win32/check_bin_src.sh --bin bootstrap/win32/pxc.exe --src-set pxc --digest-only
# 选项：
#   --src PATH     加入一个输入源（文件或目录；目录递归）
#   --src-set NAME 用内置源集合：pxc / pxi / pxfmt / pxlint / pxlsp / pxcheck / pxtest / pxpar / pxvm
#                  内置集合 = runtime 源 + runtime/win32/shim + selfhost/*.px + 该工具源
#   --provenance PATH  指定指纹表（默认 $ROOT/bootstrap/win32/PROVENANCE.tsv，存在即用）
#   --no-provenance    不校验内容指纹（只做 ①②；仅供诊断，不用于门）
#   --digest-only      只打印 "<src_digest>\t<n_files>" 供 write_provenance.sh 用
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
DIGEST_ONLY=0
USE_PROV=1
PROV=""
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
                pxpar) add_src "$ROOT/selfhost/parser.px" ;;
                pxvm) : ;;   # M532：源 = runtime/pxe.c + runtime/pxvm.c（已在 add_common_src 的 runtime/*.c 里）
                *) echo "check_bin_src: 未知 --src-set $t" >&2; exit 2 ;;
            esac
            ;;
        --provenance) PROV="${2:-}"; shift 2 ;;
        --no-provenance) USE_PROV=0; shift ;;
        --digest-only) DIGEST_ONLY=1; shift ;;
        --quiet) QUIET=1; shift ;;
        --allow-missing-bin) ALLOW_MISSING=1; shift ;;
        -h|--help) sed -n '2,45p' "$0"; exit 0 ;;
        *) echo "check_bin_src: 未知参数 $1" >&2; exit 2 ;;
    esac
done

[ -n "$BIN" ] || { echo "check_bin_src: 缺 --bin" >&2; exit 2; }
[ "${#SRCS[@]}" -gt 0 ] || { echo "check_bin_src: 缺 --src/--src-set" >&2; exit 2; }

# ---- 展开输入源为文件清单（目录递归；去重；按路径排序）-------------------
FILES=()
for s in "${SRCS[@]}"; do
    if [ -d "$s" ]; then
        while IFS= read -r f; do FILES+=("$f"); done < <(find "$s" -type f)
    elif [ -f "$s" ]; then
        FILES+=("$s")
    fi
done
[ "${#FILES[@]}" -gt 0 ] || { echo "check_bin_src: 输入源为空" >&2; exit 2; }

# 排序（相对路径，稳定）—— 写/验两端必须用同一序
ORDERED=$(printf '%s\n' "${FILES[@]}" | while IFS= read -r f; do
    printf '%s\t%s\n' "${f#$ROOT/}" "$f"
done | LC_ALL=C sort | cut -f2)

src_digest() {
    printf '%s\n' "$ORDERED" | while IFS= read -r f; do
        printf '%s  %s\n' "$(sha256sum "$f" | cut -d' ' -f1)" "${f#$ROOT/}"
    done | sha256sum | cut -d' ' -f1
}

NFILES=$(printf '%s\n' "$ORDERED" | grep -c .)
if [ "$DIGEST_ONLY" = 1 ]; then
    printf '%s\t%s\n' "$(src_digest)" "$NFILES"
    exit 0
fi

if [ ! -f "$BIN" ]; then
    if [ "$ALLOW_MISSING" = 1 ]; then exit 0; fi
    echo "check_bin_src: 产物不存在: $BIN" >&2
    exit 1
fi

say() { [ "$QUIET" = 1 ] || printf '%s\n' "$*"; }

# ① 垫片指纹：PE 导入表里出现 CRT `_mkdir` ⇒ 未链 runtime/win32/shim
#   M465（P3 禁形 · 缺陷 487 同形）：先落变量再判，`strings | grep -q` 在 pipefail 下可恒假。
_imp=$(strings -a "$BIN" 2>/dev/null || true)
if grep -qx "_mkdir" <<< "$_imp"; then
    echo "check_bin_src FAIL: $BIN 导入 CRT _mkdir（未链垫片，ACP=936 下中文路径会乱码）" >&2
    exit 1
fi

BIN_T=$(stat -c %Y "$BIN")

# ③ 内容指纹（W42）：与 mtime 无关，专治「干净克隆 mtime 全相同 ⇒ 门放行」
#   M518 补（缺陷：全量门 wt1 里 m376 负控用 `cp -f` 复原 runtime.c 把 mtime 刷成
#   「现在」⇒ 同 worktree 随后跑 W41 real-repo 判红，但源内容逐字节未变）。
#   口径：**内容指纹可用且全等 ⇒ 判绿，mtime 只作无指纹时的兜底**；
#   mtime 判据只抓「源改了没重编」，而内容变了 src_digest 必不等（更强且不受复原手法影响）。
PROV_OK=0
if [ "$USE_PROV" = 1 ]; then
    [ -n "$PROV" ] || PROV="$ROOT/bootstrap/win32/PROVENANCE.tsv"
    if [ ! -f "$PROV" ]; then
        say "   （无内容指纹表 $PROV，只做 ①②；发版前应先跑 write_provenance.sh）"
    else
        TOOL="$(basename "$BIN" .exe)"
        ROW=$(awk -F'\t' -v t="$TOOL" '$1==t {print; exit}' "$PROV")
        if [ -z "$ROW" ]; then
            echo "check_bin_src FAIL: $PROV 里没有工具 $TOOL 的指纹行（新增工具忘了登记）" >&2
            exit 1
        fi
        P_SHA=$(printf '%s' "$ROW" | cut -f2)
        P_SIZE=$(printf '%s' "$ROW" | cut -f3)
        P_DIG=$(printf '%s' "$ROW" | cut -f4)
        B_SHA=$(sha256sum "$BIN" | cut -d' ' -f1)
        B_SIZE=$(stat -c %s "$BIN")
        if [ "$B_SHA" != "$P_SHA" ] || [ "$B_SIZE" != "$P_SIZE" ]; then
            echo "check_bin_src FAIL: $BIN 内容与指纹表不符（产物被换过/篡改）：sha256 ${B_SHA:0:16}… ≠ ${P_SHA:0:16}…，size $B_SIZE ≠ $P_SIZE" >&2
            exit 1
        fi
        CUR_DIG=$(src_digest)
        if [ "$CUR_DIG" != "$P_DIG" ]; then
            echo "check_bin_src FAIL: $TOOL 的输入源内容已变（源改了没重编）：src_digest ${CUR_DIG:0:16}… ≠ ${P_DIG:0:16}…（mtime 判据看不见这种情况）" >&2
            exit 1
        fi
        PROV_OK=1
        say "   内容指纹 OK: $TOOL sha256 ${B_SHA:0:16}… / src_digest ${CUR_DIG:0:16}…（$NFILES 个输入源）"
        if [ "$BIN_T" -lt "$(printf '%s\n' "$ORDERED" | while IFS= read -r f; do stat -c %Y "$f"; done | sort -n | tail -1)" ]; then
            say "   注：mtime 晚于产物（源被门侧复原刷过 mtime，内容指纹已确认一致 ⇒ 不判红）"
        fi
    fi
fi

# ② 来源新鲜度（仅无内容指纹兜底时生效）：产物不得早于任何输入源
if [ "$PROV_OK" = 0 ]; then
    NEWEST=""
    NEWEST_T=0
    while IFS= read -r f; do
        t=$(stat -c %Y "$f")
        if [ "$t" -gt "$NEWEST_T" ]; then NEWEST_T=$t; NEWEST="$f"; fi
    done <<< "$ORDERED"

    if [ "$BIN_T" -lt "$NEWEST_T" ]; then
        echo "check_bin_src FAIL: $BIN 早于输入源（产物 $(date -d "@$BIN_T" '+%F %T') < $NEWEST $(date -d "@$NEWEST_T" '+%F %T')）——源改了没重编" >&2
        exit 1
    fi
    say "check_bin_src OK: $(basename "$BIN")（产物 $(date -d "@$BIN_T" '+%F %T') ≥ 最新源 $(date -d "@$NEWEST_T" '+%F %T') ${NEWEST#$ROOT/}）"
fi
exit 0
