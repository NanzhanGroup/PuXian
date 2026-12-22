#!/usr/bin/env bash
# ============================================================
# tools/win32/make_wintool_pkg.sh —— 打「Windows 开发工具包」
# ------------------------------------------------------------
# 产物：dist/puxian-<ver>-windows-x86_64.zip
#   puxian-<ver>-windows-x86_64/
#     px.cmd                 一条命令开发（build / run / doctor）
#     bin/pxc.exe            编译器（selfhost/golden/compiler.c 链出）
#     bin/pxi.exe            解释器（selfhost/interp.px --full 现编）
#     bin/pxvm.exe           .pxe 宿主（M532 · runtime/pxe.c + pxvm.c，链同一份 Windows runtime 对象）
#     include/               runtime.h / vm.h / arch*.h / shim/ / 第三方头
#     lib/*.o + *.a          运行时对象与静态库
#     lib/objs.rsp           链接清单（相对 PXROOT，px.cmd pushd 后使用）
#     README.txt             用户向导
#
# 设计取舍（为什么把 .o 打进包里）：
#   Windows 侧没有 gcc 时 `px build` 就断了。把运行时对象**预编**进包，
#   用户只需要「能编自己的 .c」的那一个编译器（mingw 或 zig），
#   不必在本机重编 8.5 MB 运行时（首次要 1-2 分钟）。
#
# 前置：zig（x86_64-w64-mingw32-gcc）在 PATH；已有一次 Windows 全量构建
#       （tools/px build --target x86_64-windows --full <任意>.px）。
# 用法：tools/win32/make_wintool_pkg.sh [--ver 0.2.519] [--skip-build] [--out DIR]
#   --ver VER  包版本；**缺省 = tools/px 的 SELFHOST_VER**（M519 · 用户令 12-17：
#              Win 发行包与主版本同一口径，不再手工打 0.3.x 分叉号）
#   --out DIR  产物根目录（默认 <仓库>/dist）。M519：门自己往临时目录出包，不依赖 untracked dist。
#   --no-quic（M531 翻转后·手动）：打「不带 QUIC/H3」的 Windows 开发工具包
#              （产物 puxian-<ver>-windows-x86_64-noquic.zip；lib/ 取 pick_rtdir.sh --no-quic）。
#              **默认（不传）= 带 QUIC/H3**：发行资产 puxian-<ver>-windows-x86_64.zip 链 msquic
#              （lib/msquic.lib · bin/msquic.dll · include/msquic/）。--with-quic 保留（M530 旧 flag）。
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT="$(pwd)"
RT="$ROOT/runtime"

# ── 缺陷 1246（M524 发布段 WIN-ASSET rc=3 的真因）：自给 HOME/XDG_CACHE_HOME，不吃调用者的 env ──
#   复现：`env -u HOME -u XDG_CACHE_HOME x86_64-w64-mingw32-gcc --version`
#         ⇒ `error: unable to resolve zig cache directory: AppDataDirUnavailable`
#   场景：publish_on_green 跑在 systemd 瞬态单元里（不带 HOME）⇒ 本脚本 5d/5e 段
#   的 mingw 交叉编译（win_loadgen.exe / pxkill.exe）当场失败 ⇒ WIN-ASSET rc=3、
#   Windows 发行包没挂上 Release。同族修法见 build_bootstrap_win.sh（缺陷 1061）。
if [ -z "${HOME:-}" ]; then
    HOME="$(getent passwd "$(id -u)" 2>/dev/null | cut -d: -f6)"
    [ -n "$HOME" ] || HOME=/root
    export HOME
fi
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
mkdir -p "$XDG_CACHE_HOME" 2>/dev/null || true
VER=""
SKIP_BUILD=0
WITH_QUIC=1   # M531 翻转：默认带 QUIC/H3（msquic 后端）
OUT="$ROOT/dist"

while [ $# -gt 0 ]; do
    case "$1" in
        --ver) VER="$2"; shift 2 ;;
        --skip-build) SKIP_BUILD=1; shift ;;
        --with-quic) WITH_QUIC=1; shift ;;   # M530 旧 flag（保留兼容；M531 起=默认）
        --no-quic)   WITH_QUIC=0; shift ;;
        --out) OUT="$2"; shift 2 ;;
        -h|--help) sed -n '2,32p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

# ---- 版本口径（M519）----
# 缺省从 tools/px 的 SELFHOST_VER 派生（与 Linux 发布/版本链同一来源）；
# 取不到就响亮失败，绝不退回一个猜的号。
if [ -z "$VER" ]; then
    VER=$(sed -n 's/^SELFHOST_VER="\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)".*/\1/p' "$ROOT/tools/px" | head -1)
fi
if [ -z "$VER" ]; then
    echo "错误: 取不到主版本（tools/px SELFHOST_VER）—— 请显式 --ver 或先修 tools/px" >&2
    exit 2
fi

# ---- 找 Windows 全量运行时对象目录 ----------------------------------------
# W32（2026-12-01）：判据从「.o 最多的目录」改成「最新的**合格**目录」。
#   旧判据在「多个目录同为 27 个 .o」时按字典序命中**最旧**的一个 ⇒ 0.2.0~0.3.5
#   的发行包 lib/ 全是 W11 之前的老对象（真机中文路径直接失败）。
#   合格判据统一在 tools/win32/pick_rtdir.sh 里，本脚本只取结果。
if [ "$WITH_QUIC" = 1 ]; then
    BEST=$(bash "$ROOT/tools/win32/pick_rtdir.sh" --quic) || exit 1   # M531：默认档 = QUIC
else
    BEST=$(bash "$ROOT/tools/win32/pick_rtdir.sh" --no-quic) || exit 1
fi
BESTN=$(ls "$BEST"/*.o 2>/dev/null | wc -l)
echo "运行时对象: $BEST（$BESTN 个 .o，$(stat -c %y "$BEST/runtime.o" | cut -d. -f1)）"

NAME="puxian-$VER-windows-x86_64"   # M532 统一命名 puxian-<ver>-<os>-<arch>
[ "$WITH_QUIC" = 0 ] && NAME="$NAME-noquic"   # M531 翻转：默认包带 QUIC；--no-quic 包单独名字（不占发行资产名）
case "$OUT" in /*) ;; *) OUT="$ROOT/$OUT" ;; esac   # --out 相对路径按仓库根解析
DIST="$OUT"
PKG="$DIST/$NAME"
ZIP="$DIST/$NAME.zip"
mkdir -p "$DIST"
rm -rf "$PKG"; mkdir -p "$PKG/bin" "$PKG/include" "$PKG/lib"

# ---- 1. 两个 exe ----
if [ "$SKIP_BUILD" = 0 ]; then
    echo "── 构建 pxc.exe"
    tools/win32/build_pxc_win.sh --out "$PKG/bin" >/tmp/mkwin_pxc.log 2>&1 || {
        echo "错误: pxc.exe 构建失败（/tmp/mkwin_pxc.log）" >&2; tail -20 /tmp/mkwin_pxc.log >&2; exit 1; }
    echo "── 构建 pxi.exe"
    tools/win32/build_pxi_win.sh --no-install >/tmp/mkwin_pxi.log 2>&1 || {
        echo "错误: pxi.exe 构建失败（/tmp/mkwin_pxi.log）" >&2; tail -20 /tmp/mkwin_pxi.log >&2; exit 1; }
    cp -f selfhost/build/interp.exe "$PKG/bin/pxi.exe"
else
    echo "跳过 exe 构建（--skip-build）"
    # ⚠ 只从 bootstrap/win32 取 PE32+；bootstrap/pxc 是 **Linux** 二进制，绝不能进包
    for t in pxc pxi; do
        if [ -f "bootstrap/win32/$t.exe" ]; then
            # W41：必须 `cp -p` 保留 mtime —— 否则拷贝动作把产物时间刷成"现在"，
            #   步骤 1c 的来源新鲜度判据恒真（门第一次跑就抓到了这个假通过）。
            cp -p "bootstrap/win32/$t.exe" "$PKG/bin/$t.exe"
            # W36/W41：--skip-build 不能拷「W11 之前的老产物」（导入 CRT `_mkdir`，
            #   真机 ACP=936 下中文路径全乱；wine 看不见），也不能拷「来源过期」的
            #   产物（源改了没重编 —— W37 的 /tmp/pxi.exe 就是这个形状）。
            #   判据统一在 tools/win32/check_bin_src.sh（下面 1c 步骤对全部 bin/*.exe 跑）。
        else
            echo "错误: 缺 bootstrap/win32/$t.exe（先跑 tools/win32/build_bootstrap_win.sh）" >&2
            exit 1
        fi
    done
fi

# ---- 1b. 编辑侧工具（W10）：格式化 / 静态检查 / LSP / 诊断 / 测试 ----
#      这五个都是 .px 自举工具，直接交叉编译；bootstrap/win32 里已有现成的
#      （由 tools/win32/build_bootstrap_win.sh 统一产出），这里复制过去即可。
if [ -d bootstrap/win32 ]; then
    # M532：pxvm 也在这里取（与其余七个同源：build_bootstrap_win.sh 已装入）；
    #   缺件不静默 —— 下面 1c 的 check_pkg_bins.sh 会报「缺 bin/pxvm.exe」。
    for t in pxfmt pxlint pxlsp pxcheck pxtest pxpar pxvm; do
        [ -f "bootstrap/win32/$t.exe" ] && cp -f "bootstrap/win32/$t.exe" "$PKG/bin/"
    done
fi

# ---- 1c. 产物来源校验（W41）--------------------------------------------
#   判据纪律：构建产物类改动必须比对「产物 ↔ 源码来源」，不能只看「能跑」。
#   ① 导入表无 CRT `_mkdir`；② 产物 mtime 不早于输入源（runtime 源 + 垫片 +
#   selfhost/*.px + 该工具源）。--skip-build 这一条最需要它：此前它无条件信任
#   bootstrap/win32 里 exe 的年龄（W36 文档 §145 留的口子）。
#   win_loadgen.exe 是本次刚用 mingw 编的 C 压测器，不在自举工具链里，跳过。
bash "$ROOT/tools/win32/check_pkg_bins.sh" "$PKG" \
    || { echo "错误: 包内 bin/*.exe 来源校验未通过 —— 先跑 tools/win32/build_bootstrap_win.sh（或去掉 --skip-build）" >&2; exit 1; }

# ---- 2. 头文件 ----
cp -f "$BEST"/runtime.h "$BEST"/vm.h "$BEST"/arch*.h "$BEST"/miniz*.h \
      "$BEST"/stb_*.h "$BEST"/sqlite3.h "$BEST"/onnx*.h "$BEST"/tweetnacl.h \
      "$PKG/include/" 2>/dev/null
cp -r "$RT/win32/shim" "$PKG/include/shim"
# 生成 C 里可能直接 include 的第三方头：给一份在 include 根（-I 只有两层）
cp -f "$RT/third_party/miniz/miniz.h" "$PKG/include/" 2>/dev/null

# ---- 3. 运行时对象与库 ----
cp -f "$BEST"/*.o "$PKG/lib/"
cp -f "$RT/third_party/sqlite3/sqlite3-windows.o" "$PKG/lib/"
cp -f "$RT/mbedtls/lib-windows/libmbedtls.a" \
      "$RT/mbedtls/lib-windows/libmbedx509.a" \
      "$RT/mbedtls/lib-windows/libmbedcrypto.a" "$PKG/lib/"
cp -f "$RT/third_party/zlib/lib-windows/libz.a" "$PKG/lib/"
# M530 S3：--with-quic 包多带 msquic（导入库 + dll + 头文件）—— 默认包一件都不带
if [ "$WITH_QUIC" = 1 ]; then
    cp -f "$RT/third_party/msquic/lib/msquic.lib" "$PKG/lib/" || { echo "错误: 缺 msquic.lib" >&2; exit 1; }
    cp -f "$RT/third_party/msquic/dll/msquic.dll" "$PKG/bin/" || { echo "错误: 缺 msquic.dll" >&2; exit 1; }
    mkdir -p "$PKG/include/msquic"
    cp -f "$RT/third_party/msquic/include/msquic.h" "$RT/third_party/msquic/include/msquicp.h" \
          "$RT/third_party/msquic/include/msquic_winuser.h" "$RT/third_party/msquic/include/sal_compat.h" \
          "$PKG/include/msquic/" 2>/dev/null || { echo "错误: 拷 msquic 头失败" >&2; exit 1; }
fi
# 头文件不进 lib（避免和 include 重复占地方）
find "$PKG/lib" -name '*.h' -delete

# ---- 4. 链接清单（相对路径，px.cmd 会 pushd 到 PXROOT）----
: > "$PKG/lib/objs.rsp"
for o in "$PKG"/lib/*.o; do echo "lib/$(basename "$o")" >> "$PKG/lib/objs.rsp"; done
for a in libmbedtls.a libmbedx509.a libmbedcrypto.a libz.a; do echo "lib/$a" >> "$PKG/lib/objs.rsp"; done
# M531：msquic.dll 运行期动态加载 ⇒ objs.rsp 不加 lib/msquic.lib（加了就有硬 DLL 依赖）
#   包内仍带 lib/msquic.lib 与 bin/msquic.dll（自备 C 链接 / 运行期加载用）

# ---- 5. 驱动脚本与说明 ----
sed -e 's/\r$//' -e "s/@PXVER@/$VER/g" -e 's/$/\r/' tools/win32/px.cmd > "$PKG/px.cmd"   # 统一 CRLF：cmd.exe 对 LF 不稳；版本号随包注入（W22）
sed -e 's/$/\r/' tools/win32/PKG_README.txt > "$PKG/README.txt"
# 加 UTF-8 BOM：老版记事本（Win10 1903 之前）没有 BOM 会按 GBK 解，中文全乱
printf '\xef\xbb\xbf' | cat - "$PKG/README.txt" > "$PKG/README.tmp" && mv -f "$PKG/README.tmp" "$PKG/README.txt"

# ---- 5b. 自检套件 verify/（W26）----
#   为什么打进包里：Linux 服务器只能用 wine 验（wineserver 单线程，时延不可判，
#   见 docs/W25_GATE_AUDIT.md），**能力是否真的可用必须真机验**。
#   用户解压后跑 `verify.cmd` 一次，就知道哪项能跑、哪项不能 —— 不用读文档。
mkdir -p "$PKG/verify"
cp -f examples/hello.px "$PKG/verify/hello.px"
for f in w01_trycatch.px w08_afunix.px paths.px w13_spawn_gc.px net.px bom.px crlf.px; do
  cp -f "tests/win32/$f" "$PKG/verify/$f"
done
# W28：IOCP 完成端口探针（纯 C，selfcheck 里以 :probe_iocp 诊断段跑，不计 PASS/FAIL）
#   真机与 wine 的唯一可判读差异就在这台探针上：AcceptEx 是否投完成包。
cp -f tests/win32/iocp_probe.c "$PKG/verify/iocp_probe.c"
sed -e 's/\r$//' -e "s/@PXVER@/$VER/g" -e 's/$/\r/' tools/win32/selfcheck.cmd > "$PKG/selfcheck.cmd"

# ---- 5d. 真机时延基线（W33）----
#   为什么进包：绝对时延判据**只能在真机取** —— wine 的 wineserver 是单线程
#   分派器，700/2000 并发的绝对时延结构性不可判（docs/W25_GATE_AUDIT.md §2.7）。
#   压测器是 C 写的原生 PE（真机不一定有 python3），服务端用 px_serve 标准形态。
mkdir -p "$PKG/baseline/site" "$PKG/baseline/base"
cp -f tests/win32/probe/pxbase_server.px "$PKG/baseline/server.px"
cp -f tests/win32/probe/pxbase_site/index.html "$PKG/baseline/site/index.html"
# 交叉编译原生压测器（-lws2_32 必须显式给：lld/zig 不认 #pragma comment(lib)）
x86_64-w64-mingw32-gcc -O2 -static -o "$PKG/bin/win_loadgen.exe" \
    tests/win32/probe/win_loadgen.c -lws2_32 || {
    echo "错误: win_loadgen.exe 构建失败" >&2; exit 1; }
sed -e 's/\r$//' -e "s/@PXVER@/$VER/g" -e 's/$/\r/' tools/win32/baseline.cmd > "$PKG/baseline.cmd"

# ---- 5e. 真机风暴取证（W43）----
# W39 §7-1 / W40 §6 的「风暴后粘住」只能在真机判：进程在、端口占着、不再服务。
# 这个脚本一次跑完三轮风暴 + 风暴后探活 + 日志落盘 A/B，并自带负控
# （-neg-probe 先杀服务，探活必须判红），否则「探活通过」是一条永远绿的假判据。
# W43（M519）：负控的杀进程改走 pxkill.exe（Toolhelp32 枚举+TerminateProcess）——
#   wine 8.0 的 taskkill /im 枚举不到进程、tasklist 是空桩（见 m519-w43-diag.md）。
x86_64-w64-mingw32-gcc -O2 -static -o "$PKG/bin/pxkill.exe" \
    tests/win32/probe/pxkill.c || {
    echo "错误: pxkill.exe 构建失败" >&2; exit 1; }
sed -e 's/\r$//' -e "s/@PXVER@/$VER/g" -e 's/$/\r/' tools/win32/storm.cmd > "$PKG/storm.cmd"

# ---- 5c. 包内容审计（W32）：不许把旧对象打进包 ----
#   0.2.0~0.3.5 的教训：wine 里跑的是最新对象，包里装的是最旧对象，
#   两边都「绿」，真机一跑就露。审计只看包里装的是不是刚选出来的那份。
bash "$ROOT/tests/win32/audit_pkg.sh" "$PKG" --expect-dir "$BEST" || {
    echo "错误: 包内容审计未通过，拒绝打包" >&2; exit 1; }

# ---- 6. 打包 ----
( cd "$DIST" && rm -f "$ZIP" && zip -qr "$(basename "$ZIP")" "$NAME" )
echo
echo "打包完成: $ZIP （$(stat -c %s "$ZIP" 2>/dev/null || echo '?') 字节）"
du -sh "$PKG"
echo
echo "验证（在服务器侧 wine 里跑一遍）："
echo "    pxwin --cmd $PKG/px.cmd doctor"
echo "    pxwin --cmd $PKG/px.cmd run hello.px"
