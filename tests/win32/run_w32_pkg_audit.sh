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
#    · pick_rtdir.sh 选出「合格的最新对象目录」（内容指纹优先，M519）
#    · audit_pkg.sh 校验包结构与逐字节一致性
#  判据无需 wine：静态可比对，所以本机可判（不是 rc=2）。
#
#  M519 改了三件事（此前这门在链里必红，只能记在 EXCLUDED 台账）：
#   1) **门内自给**：dist/ 是 untracked（.gitignore），发布链的分片 worktree 里
#      没有它 ⇒ 旧版一进门就「没有 dist 包」rc=1。现在门自己调
#      make_wintool_pkg.sh --out <临时目录> 打一份当前 rtdir 的包来审。
#   2) **负控常跑**：旧版找不到「老 runtime.o」就静默跳过（= 假绿）；
#      现在自造一个不含 px_win_mkdir 的 runtime.o 塞进副本，审计必须变红。
#   3) **判据自证**：pick_rtdir 的「源内容」判据两向各证一次
#      （只刷 mtime 不得判 stale；内容改 1 字节必须判 stale）。
#    dist/ 里若有包只打印信息（产出物不是判据对象；要严格审设 W32_AUDIT_DIST=1）。
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 2
ROOT=$(pwd)
# 版本口径（M519 · 用户令 12-17）：缺省不传 --ver，由 make_wintool_pkg.sh 从
#   tools/px SELFHOST_VER 派生（与 Linux 主版本同一口径）；门再断言包版本 == 主版本。
MAIN_VER=$(sed -n 's/^SELFHOST_VER="\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)".*/\1/p' "$ROOT/tools/px" | head -1)
[ -n "$MAIN_VER" ] || { echo "run_w32: 取不到 tools/px SELFHOST_VER（判据失效）"; exit 2; }
VER="${W32_PKG_VER:-$MAIN_VER}"

# 1) 先定位「合格的最新对象目录」——包必须与它一致
BEST=$(bash "$ROOT/tools/win32/pick_rtdir.sh" 2>/dev/null) || {
    echo "run_w32: 没有合格的 rtdir（本机没有 Windows 全量 .rtcache 或全都过期）⇒ 本机不可判"
    exit 2
}
echo "run_w32: 当前合格目录 $(basename "$BEST")"

TMP=$(mktemp -d /tmp/w32_pkg.XXXXXX) || exit 2
trap 'rm -rf "$TMP"' EXIT

# 2) 门内自给：用当前 rtdir 打一份临时包（--skip-build 拷 bootstrap/win32 七件，不重编译）
#    缺省走「派生版本」路径（不传 --ver）；只有显式 W32_PKG_VER 才覆盖（负控/试验用）
MKARGS=(--skip-build --out "$TMP")
[ -n "${W32_PKG_VER:-}" ] && MKARGS=(--ver "$W32_PKG_VER" "${MKARGS[@]}")
if ! bash "$ROOT/tools/win32/make_wintool_pkg.sh" "${MKARGS[@]}" \
        > "$TMP/mk.log" 2>&1; then
    echo "run_w32: 临时包构建失败（make_wintool_pkg.sh --out $TMP）"
    tail -20 "$TMP/mk.log"
    exit 1
fi
PKG="$TMP/puxian-$VER-windows-x86_64"
[ -d "$PKG" ] || { echo "run_w32: make_wintool_pkg.sh 没产出 $PKG"; exit 1; }
echo "run_w32: 审定临时包 $PKG"

RC=0

# 2b) 版本口径（M519）：包版本必须 == 主版本 SELFHOST_VER（缺省派生路径）
if [ "$VER" = "$MAIN_VER" ]; then
    echo "run_w32: 版本口径 OK（puxian-$VER-windows-x86_64 == tools/px SELFHOST_VER）"
else
    echo "run_w32: ⚠ 包版本 $VER != 主版本 $MAIN_VER（W32_PKG_VER 显式覆盖 ⇒ 仅信息）"
fi

# 3) 正控：包内容审计（逐字节 == 当前 rtdir）
bash "$ROOT/tests/win32/audit_pkg.sh" "$PKG" --expect-dir "$BEST" || RC=1

# 3b) D1236（M525）cmd 编码：源件 *.cmd 纯 ASCII；包内 *.cmd 纯 ASCII + CRLF。
#     病史：baseline.cmd 头部 UTF-8 中文在 CP936 真机把行尾 CR 吃掉 ⇒ 乱码碎片当命令执行；
#     wine 不走 GBK 双字节解码 ⇒ 容器门测不出，只能静态判。负控常跑（塞中文 / 去 CR ⇒ 必须红）。
ENC="$ROOT/tests/win32/check_cmd_encoding.py"
python3 "$ENC" --src "$ROOT/tools/win32" || RC=1
python3 "$ENC" --pkg "$PKG" || RC=1
NEG_ENC="$TMP/neg_enc"; cp -r "$PKG" "$NEG_ENC"
printf 'rem \xe6\x99\xae\xe8\xb4\xa4\n' >> "$NEG_ENC/px.cmd"
if python3 "$ENC" --pkg "$NEG_ENC" > "$TMP/neg_enc.log" 2>&1; then
    echo "run_w32: 负控失败 —— 包内 px.cmd 塞 UTF-8 中文后编码门仍 PASS（判据没在测）"
    RC=1
else
    echo "run_w32: 负控 OK（包内 .cmd 含非 ASCII 字节 ⇒ 编码门判红）"
fi
NEG_LF="$TMP/neg_lf"; cp -r "$PKG" "$NEG_LF"
sed -i 's/\r$//' "$NEG_LF/baseline.cmd"
if python3 "$ENC" --pkg "$NEG_LF" > "$TMP/neg_lf.log" 2>&1; then
    echo "run_w32: 负控失败 —— 包内 baseline.cmd 去掉 CR（只剩 LF）后编码门仍 PASS"
    RC=1
else
    echo "run_w32: 负控 OK（包内 .cmd 只有 LF ⇒ 编码门判红）"
fi

# 4) 负控（常跑，不跳）：自造「缺 px_win_mkdir 的 runtime.o」塞进副本 ⇒ 审计必须红
#    这里故意**不给 --expect-dir**：只让「路径层指纹」这一条判据承压，证明它自己在测东西。
NEG="$TMP/neg"
cp -r "$PKG" "$NEG"
if command -v cc >/dev/null 2>&1; then
    printf 'int w32_neg_stub;\n' > "$TMP/stub.c"
    cc -c "$TMP/stub.c" -o "$NEG/lib/runtime.o" 2>/dev/null
else
    # 没有 C 编译器：拿包内另一个不含该引用的对象顶替（同样能证判据）
    cp -f "$NEG/lib/vm.o" "$NEG/lib/runtime.o"
fi
if nm -u "$NEG/lib/runtime.o" 2>/dev/null | grep -q px_win_mkdir; then
    echo "run_w32: 负控前提不成立 —— 换进去的 runtime.o 竟然还引用 px_win_mkdir"
    RC=1
elif bash "$ROOT/tests/win32/audit_pkg.sh" "$NEG" > "$TMP/neg.log" 2>&1; then
    echo "run_w32: 负控失败 —— 塞进缺 px_win_mkdir 的 runtime.o 后审计仍 PASS（判据没在测）"
    RC=1
elif grep -q '未引用 px_win_mkdir' "$TMP/neg.log"; then
    echo "run_w32: 负控 OK（缺 px_win_mkdir 的 runtime.o ⇒ 审计按指纹判红）"
else
    echo "run_w32: 负控红在别处（不是指纹判据），看日志："
    tail -8 "$TMP/neg.log"
    RC=1
fi

# 5) 判据自证（pick_rtdir 内容判据）：
#    a) 内容没变、只把 mtime 刷成现在 ⇒ 必须仍合格（M518 的假 stale 不得复现）
#    b) 源内容改 1 字节 ⇒ 必须判不合格
P_TMP="$TMP/p"; mkdir -p "$P_TMP"
cp -r "$BEST" "$P_TMP/same"
touch "$P_TMP/same/runtime.c" "$P_TMP/same/runtime.o" "$P_TMP/same/win32_compat.c" "$P_TMP/same/win32_compat.o"
if bash "$ROOT/tools/win32/pick_rtdir.sh" --probe "$P_TMP/same" >/dev/null 2>&1; then
    echo "run_w32: 判据自证 a OK（内容没变、只刷 mtime ⇒ 仍合格）"
else
    echo "run_w32: 判据自证 a 失败 —— 内容没变、只刷 mtime 就判 stale（假 stale 复现）"
    RC=1
fi
cp -r "$BEST" "$P_TMP/mut"
printf '\n/* w32-neg-1byte */\n' >> "$P_TMP/mut/runtime.c"
if bash "$ROOT/tools/win32/pick_rtdir.sh" --probe "$P_TMP/mut" >/dev/null 2>&1; then
    echo "run_w32: 判据自证 b 失败 —— 源内容改 1 字节后仍判合格（内容判据没在测）"
    RC=1
else
    echo "run_w32: 判据自证 b OK（源改 1 字节 ⇒ 判不合格）"
fi

# 6) dist/ 里的包：只打印（产出物不是判据对象）。要严格审设 W32_AUDIT_DIST=1
DISDN=$(ls -d "$ROOT"/dist/puxian-*-windows-x86_64 2>/dev/null | wc -l)
if [ "$DISDN" -gt 0 ]; then
    DLAST=$(ls -dt "$ROOT"/dist/puxian-*-windows-x86_64 2>/dev/null | head -1)
    if bash "$ROOT/tests/win32/audit_pkg.sh" "$DLAST" --expect-dir "$BEST" > "$TMP/dist.log" 2>&1; then
        echo "run_w32: dist 最新包 $(basename "$DLAST") 与当前 rtdir 一致（信息）"
    else
        echo "run_w32: ⚠ dist 最新包 $(basename "$DLAST") 与当前 rtdir 不一致（信息；重打包用 make_wintool_pkg.sh）"
        [ "${W32_AUDIT_DIST:-0}" = 1 ] && { echo "run_w32: W32_AUDIT_DIST=1 ⇒ 判红"; RC=1; }
    fi
else
    echo "run_w32: dist/ 无包（链的分片 worktree 常见）—— 不影响判定（临时包已实审）"
fi

if [ "$RC" = 0 ]; then echo "W32 PKG-AUDIT: PASS"; else echo "W32 PKG-AUDIT: FAIL"; fi
exit "$RC"
