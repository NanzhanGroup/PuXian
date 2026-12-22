#!/usr/bin/env bash
# ============================================================
# tools/win32/check_pkg_bins.sh —— 校验包里 bin/*.exe 的「来源正确」
# ------------------------------------------------------------
# 由 make_wintool_pkg.sh 在打包中途调用（步骤 1c），也可单独跑：
#   tools/win32/check_pkg_bins.sh dist/PuXianWin-0.3.13-x86_64
# 判据（全部 fail-closed，任一不通过 rc=1）：
#   ① 每个自举工具 exe 都过 tools/win32/check_bin_src.sh ——
#      导入表无 CRT `_mkdir`（链了垫片）+ 产物 mtime 不早于输入源
#      + （W42）与 bootstrap/win32/PROVENANCE.tsv 的内容指纹一致
#        （exe sha256/size + 输入源 src_digest）—— mtime 被刷平也拦得住
#   ② 九个工具一个都不能少（缺了说明打包链路断了；M532 起含 pxvm）
# 环境：PX_SRC_ROOT 可覆盖源码根（门做小型夹具时用）
# ============================================================
set -uo pipefail
ROOT="${PX_SRC_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
PKG="${1:-}"
[ -n "$PKG" ] || { echo "用法: check_pkg_bins.sh <包目录>" >&2; exit 2; }
[ -d "$PKG/bin" ] || { echo "check_pkg_bins: 缺 $PKG/bin" >&2; exit 1; }

TOOLS="pxc pxi pxfmt pxlint pxlsp pxcheck pxtest pxpar pxvm"   # M532：+pxvm（.pxe 宿主）
fail=0
for t in $TOOLS; do
    f="$PKG/bin/$t.exe"
    if [ ! -f "$f" ]; then
        echo "check_pkg_bins FAIL: 缺 bin/$t.exe" >&2
        fail=$((fail + 1)); continue
    fi
    bash "$ROOT/tools/win32/check_bin_src.sh" --root "$ROOT" --bin "$f" --src-set "$t" \
        || fail=$((fail + 1))
done

[ "$fail" -eq 0 ] || { echo "check_pkg_bins FAIL: $fail 项（包内产物与源码来源不一致）" >&2; exit 1; }
echo "check_pkg_bins OK: 9 个自举工具（垫片指纹 + 来源新鲜度）"
exit 0
