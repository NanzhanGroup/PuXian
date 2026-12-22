#!/usr/bin/env bash
# ============================================================
# tools/win32/write_provenance.sh —— 写 bootstrap/win32/PROVENANCE.tsv
# ------------------------------------------------------------
# 由 build_bootstrap_win.sh 在**安装之后**调用（产物定了才登记指纹）；
# 也可单独跑：tools/win32/write_provenance.sh [--dir bootstrap/win32]
#
# 每行：TOOL \t exe_sha256 \t exe_size \t src_digest \t n_files
#   src_digest 的算法在 check_bin_src.sh --digest-only 里（写/验同源，
#   避免两边各写一遍排序规则导致永远不相等）。
#
# 拒绝登记的情形（fail-closed）：
#   · 九个工具缺任何一个；· 该 exe 导入 CRT `_mkdir`（check_bin_src ①② 先过）
# 本脚本只写文件，不做发布。
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 2
ROOT="$(pwd)"
DIR="$ROOT/bootstrap/win32"
OUT=""

while [ $# -gt 0 ]; do
    case "$1" in
        --dir) DIR="$(cd "${2:-}" 2>/dev/null && pwd)" || { echo "write_provenance: 无效 --dir" >&2; exit 2; }; shift 2 ;;
        --out) OUT="${2:-}"; shift 2 ;;
        -h|--help) sed -n '2,20p' "$0"; exit 0 ;;
        *) echo "write_provenance: 未知参数 $1" >&2; exit 2 ;;
    esac
done
[ -n "$OUT" ] || OUT="$DIR/PROVENANCE.tsv"

TOOLS="pxc pxi pxfmt pxlint pxlsp pxcheck pxtest pxpar pxvm"   # M532：+pxvm
TMP="$OUT.tmp.$$"
{
    printf '# PuXian bootstrap/win32 内容指纹（W42）—— 由 tools/win32/write_provenance.sh 生成，勿手改\n'
    printf '# TOOL\texe_sha256\texe_size\tsrc_digest\tn_files\n'
} > "$TMP"

fail=0
for t in $TOOLS; do
    f="$DIR/$t.exe"
    if [ ! -f "$f" ]; then
        echo "write_provenance FAIL: 缺 $DIR/$t.exe" >&2; fail=$((fail+1)); continue
    fi
    # 先过 ①②（垫片指纹 + mtime ≥ 输入源），再取 digest
    bash "$ROOT/tools/win32/check_bin_src.sh" --root "$ROOT" --bin "$f" --src-set "$t" \
        --no-provenance --quiet || { fail=$((fail+1)); continue; }
    DG=$(bash "$ROOT/tools/win32/check_bin_src.sh" --root "$ROOT" --bin "$f" --src-set "$t" --digest-only) \
        || { echo "write_provenance FAIL: $t 取 src_digest 失败" >&2; fail=$((fail+1)); continue; }
    printf '%s\t%s\t%s\t%s\n' "$t" "$(sha256sum "$f" | cut -d' ' -f1)" "$(stat -c %s "$f")" "$DG" >> "$TMP"
done

if [ "$fail" -gt 0 ]; then
    rm -f "$TMP"
    echo "write_provenance FAIL: $fail 项 —— 未写指纹表（先重建：tools/win32/build_bootstrap_win.sh）" >&2
    exit 1
fi
mv -f "$TMP" "$OUT"
echo "write_provenance OK: $(grep -vc '^#' "$OUT") 个工具 → ${OUT#$ROOT/}"
