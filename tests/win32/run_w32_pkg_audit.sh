#!/usr/bin/env bash
# ============================================================
#  run_w32_pkg_audit.sh —— 门⑮：发行包内容审计（防「旧对象出厂」）
# ------------------------------------------------------------
#  背景（2026-12-01 真机验收发现，P0）：
#    make_wintool_pkg.sh / build_pxc_win.sh 选 .rtcache 目录的判据是
#    「.o 最多的那个」，而并列时 `-gt` 严格大于 + 字典序展开 ⇒ 永远取到
#    **最旧**的一份。后果：0.2.0~0.3.5 每个发行包的 lib/ 都是 01:10 那次
#    构建的 runtime.o / win32_compat.o（W11 路径层之前）。
#    wine 里回归跑的是最新缓存 ⇒ 测试绿；真机（ACP=936）跑包里那份 ⇒ 中文
#    目录名被按 GBK 解释、嵌套 mkdir 直接失败。两边都「绿」，只有真机露。
#
#  这个门只看一件事：**包里装的对象是不是当前源码编出来的**。
#    · pick_rtdir.sh --probe 校验包内对象目录（指纹 + 不比源码旧）
#    · audit_pkg.sh 校验包结构与逐字节一致性
#  判据无需 wine：静态可比对，所以本机可判（不是 rc=2）。
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 2
ROOT=$(pwd)

PKG=$(ls -d "$ROOT"/dist/PuXianWin-*-x86_64 2>/dev/null | sort -V | tail -1)
if [ -z "$PKG" ]; then
    echo "run_w32: 没有 dist/PuXianWin-* 包（先跑 make_wintool_pkg.sh）" >&2
    exit 1
fi
echo "run_w32: 审计 $(basename "$PKG")"

RC=0

# 1) 先定位「合格的最新对象目录」——包必须与它一致
BEST=$(bash "$ROOT/tools/win32/pick_rtdir.sh") || { echo "run_w32: 没有合格的对象目录"; exit 1; }
echo "run_w32: 当前合格目录 $(basename "$BEST")"

# 2) 包内容审计
bash "$ROOT/tests/win32/audit_pkg.sh" "$PKG" --expect-dir "$BEST" || RC=1

# 3) 负控：故意把包里的 runtime.o 换成一个不合格的（若手边有老对象），
#    审计必须变红 —— 证明「判据真在测东西」。没有老对象时跳过并说明。
OLD=""
for d in "$ROOT"/.rtcache/*/; do
    d="${d%/}"
    [ -f "$d/runtime.o" ] || continue
    if ! nm -u "$d/runtime.o" 2>/dev/null | grep -q px_win_mkdir; then OLD="$d"; break; fi
done
if [ -n "$OLD" ]; then
    TMP=$(mktemp -d)
    cp -r "$PKG" "$TMP/pkg"
    cp -f "$OLD/runtime.o" "$TMP/pkg/lib/runtime.o"
    if bash "$ROOT/tests/win32/audit_pkg.sh" "$TMP/pkg" --expect-dir "$BEST" >/tmp/w32_neg.log 2>&1; then
        echo "run_w32: 负控失败 —— 塞进老 runtime.o 后审计仍然 PASS（判据没在测）"
        RC=1
    else
        echo "run_w32: 负控 OK（塞入 $(basename "$OLD") 的老 runtime.o ⇒ 审计变红）"
    fi
    rm -rf "$TMP"
else
    echo "run_w32: 负控跳过（本机找不到「未引用 px_win_mkdir」的老对象）"
fi

exit "$RC"
