#!/usr/bin/env bash
# ============================================================
# m532_win_pxvm —— M532：Windows 发布包补 pxvm.exe（.pxe 在 Windows 上可运行）
# ------------------------------------------------------------
# 立项（2026-12-22 用户令）：「Windows 发布包里增加 pxvm.exe，让 .pxe 可以在 Windows 上运行」
#   缺口：Windows 侧 pxc.exe 早已能发射 .pxe、VM 引擎（vm.o）也在 Windows runtime 对象里，
#         但**没有宿主件**（bootstrap/win32 只有 8 件，无 pxvm.exe）⇒ .pxe 轻轨在 Windows 上断头。
# 本批：
#   · tools/win32/build_pxvm_win.sh（runtime/pxe.c + runtime/pxvm.c 链 pick_rtdir 选出的
#     同一份 Windows runtime 对象；-DPXVM_VER + PXRT/PXVMFP 指纹）
#   · bootstrap/win32 8 → 9 件（pxvm.exe）· PROVENANCE.tsv 9 行
#   · px.cmd 接线：`px build x.px --pxe`（pxc --emit-pxe）· `px run x.pxe` → pxvm.exe（不走 pxi）
#   · 清单 8→9：check_pkg_bins · write_provenance · make_wintool_pkg · build_bootstrap_win · check_bin_src
# 判据：
#   S1 静态：bootstrap/win32 9 件齐（含 pxvm.exe）且 pxvm.exe 是 PE（MZ）
#   S2 静态：PROVENANCE.tsv 9 行含 pxvm + check_bin_src --src-set pxvm 通过（垫片指纹 + 来源新鲜度）
#   S3 静态：px.cmd 有 .pxe 路由（在 pxi 之前）· --pxe 发射 · pxvm 调用 · doctor/version 行
#   S4 静态：打包/清单四处含 pxvm（check_pkg_bins · write_provenance · make_wintool_pkg · build_bootstrap_win）
#   S5 静态：build_pxvm_win.sh 在位（pick_rtdir + PXVM_VER + PXRT/PXVMFP + -lws2_32）
#   S6 静态：文档提到 pxvm（PKG_README · PORTING_WINDOWS）
#   W1 wine 正控：pxvm.exe --version 可答（发布自检 ⑥）
#   W2 wine 三轨等价 × 3 样例（hello / 带参数 / 非零退出）：
#        pxc --emit-pxe → pxvm ／ pxi 解释 ／ 静态 exe（px build --target x86_64-windows）
#        stdout 逐字节一致 + rc 一致 + 等于期望
#   W3 跨平台：Windows pxc 发的 .pxe → Linux bootstrap/pxvm 同样输出（.pxe 平台无关）
#   W4 wine：px.cmd build hello.px --pxe 产出 .pxe · px.cmd run x.pxe 输出正确
#   W5 wine 负控：坏校验和 rc=6 · 缺文件 rc=7 · .pxe 送 pxi 必红（rc≠0）
#   W6 wine 负控（.pxe 不落 pxi）：拿掉 pxi.exe 后 px.cmd run x.pxe 仍通；同环境 run x.px 报 missing bin\pxi.exe
# 退出码：0 = 绿 · 1 = 红 · 2 = 前置不成立（无 pxwin ⇒ ENV，CI 记 ENV 不判红）
# 用法：bash examples/m532_win_pxvm/verify.sh
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m532_win_pxvm
BIN="$ROOT/bootstrap/win32"
TMP=$(mktemp -d /tmp/m532_win_pxvm.XXXXXX) || exit 2
trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

echo "── 静态守卫 ──"
# S1：9 件齐 + pxvm 是 PE
miss=""
for t in pxc pxi pxfmt pxlint pxlsp pxcheck pxtest pxpar pxvm; do
    [ -f "$BIN/$t.exe" ] || miss="$miss $t"
done
if [ -z "$miss" ]; then ok "S1 bootstrap/win32 9 件齐（含 pxvm.exe）"
else bad "S1 bootstrap/win32 缺件：$miss"; fi
if [ -f "$BIN/pxvm.exe" ] && head -c2 "$BIN/pxvm.exe" | grep -q '^MZ$'; then
    ok "S1b pxvm.exe 是 PE（$(stat -c %s "$BIN/pxvm.exe") 字节）"
else
    bad "S1b pxvm.exe 不在位或不是 PE"
fi
# S2：PROVENANCE 9 行含 pxvm + check_bin_src
np=$(grep -vc '^#' "$BIN/PROVENANCE.tsv" 2>/dev/null || echo 0)
if [ "$np" = 9 ] && grep -q '^pxvm	' "$BIN/PROVENANCE.tsv"; then
    ok "S2 PROVENANCE.tsv 9 行且含 pxvm"
else
    bad "S2 PROVENANCE.tsv 行数=$np（应 9）或没有 pxvm 行"
fi
if bash "$ROOT/tools/win32/check_bin_src.sh" --bin "$BIN/pxvm.exe" --src-set pxvm --quiet; then
    ok "S2b check_bin_src --src-set pxvm 通过（垫片指纹 + 来源新鲜度 + 内容指纹）"
else
    bad "S2b check_bin_src 对 pxvm.exe 不通过"
fi
# S3：px.cmd 路由
C="$ROOT/tools/win32/px.cmd"
l_pxe=$(grep -n 'goto run_pxe' "$C" | grep -v 'run_pxe_args\|run_pxe_go' | head -1 | cut -d: -f1)
l_pxi=$(grep -n 'pxi.exe" !REST! "%SRC%"' "$C" | head -1 | cut -d: -f1)
if [ -n "$l_pxe" ] && [ -n "$l_pxi" ] && [ "$l_pxe" -lt "$l_pxi" ] \
   && grep -q ':run_pxe' "$C" && grep -q 'pxvm.exe" "%SRC%" !REST!' "$C"; then
    ok "S3 px.cmd .pxe 路由在位且在 pxi 之前（L$l_pxe < L$l_pxi），pxvm 调用是模块在前的形式"
else
    bad "S3 px.cmd 缺 .pxe 路由或顺序不对（run_pxe=$l_pxe pxi=$l_pxi）"
fi
if grep -q -- '--pxe' "$C" && grep -q -- '--emit-pxe --out' "$C" && grep -q ':build_pxe_go' "$C"; then
    ok "S3b px.cmd build --pxe → pxc --emit-pxe"
else
    bad "S3b px.cmd 缺 build --pxe 通道"
fi
if grep -q 'pxe host  : bin\\pxvm.exe' "$C" && grep -q 'PXBIN%\\pxvm.exe" --version' "$C"; then
    ok "S3c px.cmd doctor / version 含 pxvm 行"
else
    bad "S3c px.cmd doctor/version 未列 pxvm"
fi
# S4：四处清单含 pxvm
miss=""
for f in tools/win32/check_pkg_bins.sh tools/win32/write_provenance.sh tools/win32/make_wintool_pkg.sh tools/win32/build_bootstrap_win.sh; do
    grep -q 'pxvm' "$ROOT/$f" || miss="$miss $f"
done
[ -z "$miss" ] && ok "S4 打包/清单四处均含 pxvm" || bad "S4 清单缺 pxvm：$miss"
grep -q 'pxvm)' "$ROOT/tools/win32/check_bin_src.sh" \
    && ok "S4b check_bin_src 有 pxvm 源集" || bad "S4b check_bin_src 无 pxvm 源集（--src-set pxvm 会报未知）"
# S5：构建脚本
BW="$ROOT/tools/win32/build_pxvm_win.sh"
if [ -f "$BW" ] && grep -q 'pick_rtdir.sh' "$BW" && grep -q 'PXVM_VER' "$BW" \
   && grep -q 'PXRT-' "$BW" && grep -q 'PXVMFP-' "$BW" && grep -q 'lws2_32' "$BW"; then
    ok "S5 build_pxvm_win.sh：pick_rtdir + PXVM_VER + 指纹 + -lws2_32"
else
    bad "S5 build_pxvm_win.sh 缺位或缺要素"
fi
# S6：文档
if grep -q 'pxvm' "$ROOT/tools/win32/PKG_README.txt" && grep -q 'pxvm.exe' "$ROOT/docs/PORTING_WINDOWS.md"; then
    ok "S6 文档已提 pxvm（PKG_README · PORTING_WINDOWS）"
else
    bad "S6 文档未提 pxvm"
fi

echo "── 前置：wine 台架 ──"
command -v pxwin >/dev/null 2>&1 || { echo "❌ 本机无 pxwin（wine 台架不可用）⇒ ENV-UNJUDGED" >&2; exit 2; }

# 把被测件拷到 $TMP（pxwin 挂载 exe 所在目录到 /work ⇒ cwd 即该目录）
cp -f "$BIN/pxc.exe" "$BIN/pxi.exe" "$BIN/pxvm.exe" "$TMP/" 2>/dev/null
cp -f "$D"/hello.px "$D"/argprobe.px "$D"/exit7.px "$TMP/" 2>/dev/null
winrun() {   # winrun <outfile> <cwd> <exe> [args...]  -> stdout 到 outfile，rc 打到 stdout
    local outf="$1" cwd="$2"; shift 2
    ( cd "$cwd" && timeout 120 pxwin "$@" >"$outf" 2>"$outf.err" )
    echo $?
}
cmdruncmd() {   # cmdruncmd <outfile> <pkgdir> [args...]  -> 在包目录里跑 px.cmd（stdout+stderr 合流）
    local outf="$1" cwd="$2"; shift 2
    ( cd "$cwd" && timeout 120 pxwin --cmd "$cwd/px.cmd" "$@" >"$outf" 2>&1 )
    echo $?
}

echo "── W1：pxvm.exe --version ──"
rc=$(winrun "$TMP/v.out" "$TMP" "$TMP/pxvm.exe" --version)
if [ "$rc" = 0 ] && grep -q '^pxvm ' "$TMP/v.out" && grep -q 'PuXian' "$TMP/v.out"; then
    ok "W1 pxvm --version → $(head -1 "$TMP/v.out" | tr -d '\r')"
else
    bad "W1 pxvm --version rc=$rc out=$(head -1 "$TMP/v.out" 2>/dev/null | tr -d '\r')"
fi

echo "── W2：三轨等价 × 3 样例（pxvm ／ pxi ／ 静态 exe）──"
# 样例 → 期望 stdout（\n 分隔）与期望退出码
exp_out() {
    case "$1" in
        hello)    printf 'HELLO-M532' ;;
        argprobe) printf 'ARGC|3\nARG1|aa\nARG2|bb' ;;
        exit7)    printf 'BYE-M532' ;;
    esac
}
exp_rc() {
    case "$1" in
        hello) echo 0 ;; argprobe) echo 0 ;; exit7) echo 7 ;;
    esac
}
# 静态 exe（Windows 目标编译，宿主机交叉编）
for s in hello argprobe exit7; do
    if "$PX" build --target x86_64-windows "$TMP/$s.px" >"$TMP/b_$s.log" 2>&1 && [ -f "$TMP/build/$s.exe" ]; then
        cp -f "$TMP/build/$s.exe" "$TMP/$s.exe"
    else
        bad "W2 [$s] Windows 静态编译失败：$(tail -2 "$TMP/b_$s.log" | tr '\n' ' ')"
    fi
done
for s in hello argprobe exit7; do
    args=""
    [ "$s" = argprobe ] && args="aa bb"
    # ① pxc.exe --emit-pxe
    rc=$(winrun "$TMP/emit_$s.out" "$TMP" "$TMP/pxc.exe" --emit-pxe --out "$s.pxe" "$s.px")
    if [ "$rc" != 0 ] || [ ! -f "$TMP/$s.pxe" ]; then
        bad "W2 [$s] pxc --emit-pxe 失败 rc=$rc"; continue
    fi
    # ② pxvm.exe 跑 .pxe
    rc_v=$(winrun "$TMP/o_$s.pxvm" "$TMP" "$TMP/pxvm.exe" "$s.pxe" $args)
    # ③ pxi.exe 解释（脚本在最后）
    rc_i=$(winrun "$TMP/o_$s.pxi" "$TMP" "$TMP/pxi.exe" $args "$s.px")
    # ④ 静态 exe
    rc_s=$(winrun "$TMP/o_$s.stat" "$TMP" "$TMP/$s.exe" $args)
    exp_o="$(exp_out "$s")"; exp_r="$(exp_rc "$s")"
    tr -d '\r' < "$TMP/o_$s.pxvm" > "$TMP/n_$s.pxvm"
    tr -d '\r' < "$TMP/o_$s.pxi"  > "$TMP/n_$s.pxi"
    tr -d '\r' < "$TMP/o_$s.stat" > "$TMP/n_$s.stat"
    if [ "$rc_v" = "$exp_r" ] && [ "$rc_i" = "$exp_r" ] && [ "$rc_s" = "$exp_r" ] \
       && [ "$(cat "$TMP/n_$s.pxvm")" = "$exp_o" ] \
       && cmp -s "$TMP/n_$s.pxvm" "$TMP/n_$s.pxi" && cmp -s "$TMP/n_$s.pxvm" "$TMP/n_$s.stat"; then
        ok "W2 [$s] 三轨一致（rc=$exp_r · stdout 逐字节等）"
    else
        bad "W2 [$s] 三轨不等：rc pxvm=$rc_v pxi=$rc_i static=$rc_s（期望 $exp_r）· out=$(head -2 "$TMP/n_$s.pxvm" | tr '\n' ' ')"
    fi
done

echo "── W3：.pxe 跨平台（Windows pxc 发的 → Linux bootstrap/pxvm）──"
if [ -x "$ROOT/bootstrap/pxvm" ] && [ -f "$TMP/hello.pxe" ]; then
    lo="$("$ROOT/bootstrap/pxvm" "$TMP/hello.pxe" 2>&1 | tr -d '\r' | head -1)"
    [ "$lo" = "HELLO-M532" ] && ok "W3 Linux bootstrap/pxvm 跑 Windows 产 .pxe → $lo" \
        || bad "W3 Linux pxvm 输出不对：$lo"
else
    bad "W3 缺 bootstrap/pxvm 或 hello.pxe"
fi

echo "── W4：px.cmd 接线（build --pxe · run x.pxe）──"
PKG="$TMP/pkg"
mkdir -p "$PKG/bin"
sed -e 's/\r$//' -e 's/@PXVER@/m532test/g' -e 's/$/\r/' "$ROOT/tools/win32/px.cmd" > "$PKG/px.cmd"
cp -f "$BIN/pxc.exe" "$BIN/pxi.exe" "$BIN/pxvm.exe" "$PKG/bin/"
cp -f "$D/hello.px" "$PKG/hello.px"
rcb=$(cmdruncmd "$TMP/w4a.out" "$PKG" build hello.px --pxe)
cmdout=$(tr -d '\r' < "$TMP/w4a.out")
if [ "$rcb" = 0 ] && [ -f "$PKG/build/hello.pxe" ] && printf '%s' "$cmdout" | grep -q 'build OK'; then
    ok "W4a px.cmd build hello.px --pxe → build\\hello.pxe（$(stat -c %s "$PKG/build/hello.pxe") 字节）"
else
    bad "W4a px.cmd build --pxe 失败 rc=$rcb：$(printf '%s' "$cmdout" | tail -2 | tr '\n' ' ')"
fi
rcr=$(cmdruncmd "$TMP/w4b.out" "$PKG" run build/hello.pxe)
cmdout=$(tr -d '\r' < "$TMP/w4b.out")
if [ "$rcr" = 0 ] && printf '%s' "$cmdout" | grep -q 'HELLO-M532'; then
    ok "W4b px.cmd run build/hello.pxe → HELLO-M532（rc=0）"
else
    bad "W4b px.cmd run x.pxe 失败 rc=$rcr：$(printf '%s' "$cmdout" | tail -2 | tr '\n' ' ')"
fi

echo "── W5：负控（坏校验和 · 缺文件 · .pxe 送 pxi）──"
cp -f "$TMP/hello.pxe" "$TMP/bad.pxe"
printf '\xff' | dd of="$TMP/bad.pxe" bs=1 seek=200 conv=notrunc 2>/dev/null
cmp -s "$TMP/hello.pxe" "$TMP/bad.pxe" \
    && bad "W5 前提不成立：bad.pxe 与 hello.pxe 逐字节相同（扰动没发生）" \
    || ok "W5 前提：bad.pxe 已与原件不同（1 字节被改）"
( cd "$TMP" && timeout 120 pxwin "$TMP/pxvm.exe" bad.pxe >/dev/null 2>"$TMP/e_bad.txt" ); rc=$?
[ "$rc" = 6 ] && ok "W5a 坏校验和 → rc=6（PXE_ECHECK）" \
    || bad "W5a 坏校验和 rc=$rc（应 6）：$(tail -1 "$TMP/e_bad.txt" | tr -d '\r')"
( cd "$TMP" && timeout 120 pxwin "$TMP/pxvm.exe" no_such_m532.pxe >/dev/null 2>"$TMP/e_ns.txt" ); rc=$?
[ "$rc" = 7 ] && ok "W5b 缺文件 → rc=7（PXE_EIO）" \
    || bad "W5b 缺文件 rc=$rc（应 7）：$(tail -1 "$TMP/e_ns.txt" | tr -d '\r')"
( cd "$TMP" && timeout 120 pxwin "$TMP/pxi.exe" hello.pxe >/dev/null 2>"$TMP/e_pxipxe.txt" ); rc=$?
[ "$rc" != 0 ] && ok "W5c .pxe 送 pxi 必红（rc=$rc）—— pxi 不是合法宿主" \
    || bad "W5c pxi 竟然能跑 .pxe（路由判据失去意义）"

echo "── W6：负控（.pxe 不落 pxi 轨）──"
PKG2="$TMP/pkg2"
cp -r "$PKG" "$PKG2"
rm -f "$PKG2/bin/pxi.exe"
rcr=$(cmdruncmd "$TMP/w6a.out" "$PKG2" run build/hello.pxe)
cmdout=$(tr -d '\r' < "$TMP/w6a.out")
if [ "$rcr" = 0 ] && printf '%s' "$cmdout" | grep -q 'HELLO-M532'; then
    ok "W6a 拿掉 pxi.exe 后 px.cmd run x.pxe 仍通（证明 .pxe 不走 pxi）"
else
    bad "W6a 无 pxi 时 run x.pxe 失败 rc=$rcr：$(printf '%s' "$cmdout" | tail -2 | tr '\n' ' ')"
fi
rcr=$(cmdruncmd "$TMP/w6b.out" "$PKG2" run hello.px)
cmdout=$(tr -d '\r' < "$TMP/w6b.out")
if [ "$rcr" = 4 ] && printf '%s' "$cmdout" | grep -q 'missing bin\\pxi.exe'; then
    ok "W6b 前提自证：同环境 run x.px 报 missing bin\\pxi.exe（rc=4）"
else
    bad "W6b 前提不成立：run x.px 的 rc=$rcr 输出=$(printf '%s' "$cmdout" | tail -1)"
fi

echo
echo "M532 WIN PXVM: pass=$pass fail=$fail"
[ "$fail" -eq 0 ] || exit 1
exit 0
