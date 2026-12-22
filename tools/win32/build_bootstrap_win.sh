#!/usr/bin/env bash
# ============================================================
# tools/win32/build_bootstrap_win.sh —— 产出 bootstrap/win32/ 全套 Windows 工具
# ------------------------------------------------------------
# 目标（docs/PORTING_WINDOWS.md 的 B 目标：在 Windows 上写代码）：
#   把这套「在 Linux 上可用」的自举工具链，也变成 **Windows 原生 PE32+**，
#   使 Windows 开发者 `git clone` 后**不需要 Linux** 就能编译/格式化/静态检查/LSP。
#
# 产出（bootstrap/win32/）：
#   pxc.exe     自举编译器（selfhost/golden/compiler.c 交叉链接，不经 .px 现场生成）
#   pxi.exe     解释器（直接跑 .px，改一行立刻看到结果）
#   pxfmt.exe   格式化器（M64a）
#   pxlint.exe  静态检查
#   pxlsp.exe   LSP 服务器（编辑器补全/悬停/诊断）
#   pxcheck.exe 诊断子进程（pxlsp 的深度诊断后端；环境变量 PX_PXCHECK 指向它）
#   pxtest.exe  测试运行器
#   pxpar.exe   语法预检器（M525 · selfhost/parser.px；pxfmt 的语法闸后端）
#   pxvm.exe    .pxe 宿主（M532 · runtime/pxe.c + runtime/pxvm.c 交叉链接；链同一份 runtime 对象）
#
# 前置：zig（提供 x86_64-w64-mingw32-gcc）或任意同名交叉编译器在 PATH；
#       运行时 .rtcache 里要有 Windows 对象（脚本会自动先跑一次 --full）
#
# 用法：
#   tools/win32/build_bootstrap_win.sh              # 全套构建并安装到 bootstrap/win32
#   tools/win32/build_bootstrap_win.sh --check      # 只构建到 /tmp/winboot 并逐个 --version 验证
#   tools/win32/build_bootstrap_win.sh --only pxfmt # 只构建某一个
#
# 已验证（2026-12-01）：7 个产物全部在 wine 下跑通；pxfmt 输出与 Linux
#   版**逐字节一致**，pxlsp 的 initialize 响应与 Linux 版**逐字节一致**。
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
ROOT="$(pwd)"
DEST="$ROOT/bootstrap/win32"
STAGE="/tmp/winboot"
CHECK=0
ONLY=""

while [ $# -gt 0 ]; do
    case "$1" in
        --check) CHECK=1; shift ;;
        --only)  ONLY="${2:-}"; shift 2 ;;
        -h|--help) sed -n '2,32p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1 || {
    echo "缺 x86_64-w64-mingw32-gcc（zig 包装器）。装法见 docs/WIN_CROSS_ENV.md" >&2; exit 2; }

# ── 缺陷 1061（M465 发布段 rc=2 的真因）：运行环境自给缓存目录，不吃调用者的 HOME ──
#   复现：`env -u HOME -u XDG_CACHE_HOME ./tools/px build --full --target x86_64-windows examples/hello.px`
#         ⇒ `error: unable to resolve zig cache directory: AppDataDirUnavailable`
#   场景：systemd 瞬态单元（m465-r2-release 重烘段）不带 HOME ⇒ zig 取不到全局缓存目录。
#   同族：M320（缺陷 555）已在 selfhost/run_gates.sh 为 go/zig 兜底；win32 构建入口漏了。
if [ -z "${HOME:-}" ]; then
    HOME="$(getent passwd "$(id -u)" 2>/dev/null | cut -d: -f6)"
    [ -n "$HOME" ] || HOME=/root
    export HOME
fi
export XDG_CACHE_HOME="${XDG_CACHE_HOME:-$HOME/.cache}"
mkdir -p "$XDG_CACHE_HOME" 2>/dev/null || true

mkdir -p "$STAGE"

say() { printf '%s\n' "$*"; }

# 1) 保证 .rtcache 里有 Windows 运行时对象（pxc/pxi 的链接需要全模块）
if [ ! -d "$ROOT/.rtcache" ] || ! ls "$ROOT"/.rtcache/*/runtime.o >/dev/null 2>&1; then
    say "→ 预热 Windows 运行时对象（px build --full --target x86_64-windows）"
    ./tools/px build --full --target x86_64-windows examples/hello.px >/tmp/winboot_warm.log 2>&1 \
        || { echo "预热失败，见 /tmp/winboot_warm.log" >&2; exit 3; }
fi

# 2) 两个「C 产物直接链接」的（编译器/解释器）
if [ -z "$ONLY" ] || [ "$ONLY" = "pxc" ] || [ "$ONLY" = "pxi" ]; then
    say "→ pxc.exe"
    tools/win32/build_pxc_win.sh >/tmp/winboot_pxc.log 2>&1 \
        || { echo "pxc 构建失败，见 /tmp/winboot_pxc.log" >&2; exit 4; }
    [ -f /tmp/pxc.exe ] && cp -f /tmp/pxc.exe "$STAGE/pxc.exe"
    say "→ pxi.exe"
    tools/win32/build_pxi_win.sh --no-install >/tmp/winboot_pxi.log 2>&1 \
        || { echo "pxi 构建失败，见 /tmp/winboot_pxi.log" >&2; exit 5; }
    # W37：这里原本拷 /tmp/pxi.exe —— 而 **build_pxi_win.sh 从来不写 /tmp/pxi.exe**
    #   （它写 selfhost/build/interp.exe）。于是本脚本一直在拷 /tmp 里某个**陈旧**
    #   遗留物：真机验收实测 bootstrap/win32/pxi.exe = 00:40 的老货（sha256
    #   1a7bf95e…，导入 CRT `_mkdir`），正是 W36 查出的那个「W11 之前的 pxi」——
    #   包里的 bin/pxi.exe 因此又变回老货，中文路径在 ACP=936 下全部乱码。
    #   判据：取**刚构建出来的那一份**，且必须是 selfhost/build/interp.exe。
    [ -f "$ROOT/selfhost/build/interp.exe" ] \
        || { echo "错误: 缺 $ROOT/selfhost/build/interp.exe（pxi 未产出）" >&2; exit 5; }
    cp -f "$ROOT/selfhost/build/interp.exe" "$STAGE/pxi.exe"
fi

# 3) 五个 .px 自举工具：直接交叉编译
for t in pxfmt pxlint pxlsp pxcheck pxtest; do
    if [ -n "$ONLY" ] && [ "$ONLY" != "$t" ]; then continue; fi
    say "→ $t.exe"
    ./tools/px build --target x86_64-windows "tools/$t.px" >"/tmp/winboot_$t.log" 2>&1 \
        || { echo "$t 构建失败，见 /tmp/winboot_$t.log" >&2; exit 6; }
    cp -f "tools/build/$t.exe" "$STAGE/$t.exe"
done

# 3a) M525：pxpar.exe —— 语法预检器（与 Linux bootstrap/pxpar 同源 selfhost/parser.px）
#   pxfmt.exe 的语法闸（D1079）在同目录找 pxpar(.exe)；缺它 ⇒ Windows 上 px fmt 恒 exit 2。
if [ -z "$ONLY" ] || [ "$ONLY" = "pxpar" ]; then
    say "→ pxpar.exe"
    ./tools/px build --target x86_64-windows selfhost/parser.px >/tmp/winboot_pxpar.log 2>&1 \
        || { echo "pxpar 构建失败，见 /tmp/winboot_pxpar.log" >&2; exit 6; }
    [ -f "$ROOT/selfhost/build/parser.exe" ] \
        || { echo "错误: 缺 $ROOT/selfhost/build/parser.exe（pxpar 未产出）" >&2; exit 6; }
    cp -f "$ROOT/selfhost/build/parser.exe" "$STAGE/pxpar.exe"
fi

# 3a2) M532：pxvm.exe —— .pxe 宿主（与 pxc/静态产物链**同一份** Windows runtime 对象）
if [ -z "$ONLY" ] || [ "$ONLY" = "pxvm" ]; then
    say "→ pxvm.exe"
    tools/win32/build_pxvm_win.sh --out "$STAGE" >/tmp/winboot_pxvm.log 2>&1 \
        || { echo "pxvm 构建失败，见 /tmp/winboot_pxvm.log" >&2; exit 6; }
    [ -f "$STAGE/pxvm.exe" ] \
        || { echo "错误: 缺 $STAGE/pxvm.exe（pxvm 未产出）" >&2; exit 6; }
fi

# 4) 逐个跑一遍（--version / 空诊断），确认不是在 wine 里「一跑就退」
if [ "${CHECK:-0}" = "1" ] || true; then
    if command -v pxwin >/dev/null 2>&1; then
        say "→ 冒烟验证（pxwin）"
        fail=0
        for f in "$STAGE"/*.exe; do
            b="$(basename "$f" .exe)"
            if [ "$b" = "pxpar" ]; then
                # pxpar 无 --version（与 Linux 同源 CLI 只有 --check <file>）⇒ 双档冒烟：
                # 好文件 rc=0 · 坏文件 rc≠0（只测「一跑就退」不算，得证明闸真的在判）
                printf 'let x = 1\n' > "$STAGE/wboot_good.px"
                printf 'let x = = 1\n' > "$STAGE/wboot_bad.px"
                timeout 60 pxwin "$f" --check wboot_good.px >/dev/null 2>&1; g=$?
                timeout 60 pxwin "$f" --check wboot_bad.px >/dev/null 2>&1; bd=$?
                rm -f "$STAGE/wboot_good.px" "$STAGE/wboot_bad.px"
                if [ "$g" -eq 0 ] && [ "$bd" -ne 0 ]; then
                    say "   ✓ pxpar: --check 好 rc=0 / 坏 rc=$bd"
                else
                    say "   ✗ pxpar: --check 好=$g 坏=$bd（应为 0 / ≠0）"; fail=$((fail+1))
                fi
                continue
            fi
            out="$(timeout 60 pxwin "$f" --version 2>/dev/null | tr -d '\r' | head -1)"
            if [ -n "$out" ]; then say "   ✓ $b: $out"; else say "   ✗ $b: 无版本输出"; fail=$((fail+1)); fi
        done
        [ "$fail" -eq 0 ] || { echo "冒烟验证失败 $fail 项" >&2; exit 7; }
    else
        say "（跳过冒烟：本机没有 pxwin）"
    fi
fi

if [ "$CHECK" = "1" ]; then
    say "构建完成（--check 模式，未安装）：$STAGE"
    exit 0
fi

# 3b) W37：装车前先验「链没链垫片」—— 同一个坑（发行件里塞了 CRT _mkdir 的
#   老货）在 W36 出现过一次，本轮又通过 `/tmp/pxi.exe` 复现了一次。
#   判据：bin/*.exe 任何一个导入 CRT `_mkdir`（ANSI，按 ACP 解释路径）就拒绝安装。
#   真机 ACP=936 下这类产物会把中文路径全部写成乱码，而 wine（ACP=65001）看不出来。
say "→ 垫片自检（bin/*.exe 不得导入 CRT _mkdir）"
bad_shim=0
for f in "$STAGE"/*.exe; do
    # M465（P3 禁形 · 缺陷 487 同形）：`strings | grep -q` 在 pipefail 下可恒假 —— 先落变量再判。
    _imp=$(strings -a "$f" 2>/dev/null || true)
    if grep -qx "_mkdir" <<< "$_imp"; then
        say "   ✗ $(basename "$f")：导入 CRT _mkdir（未链垫片）"
        bad_shim=$((bad_shim + 1))
    else
        say "   ✓ $(basename "$f")"
    fi
done
[ "$bad_shim" -eq 0 ] || { echo "垫片自检失败 $bad_shim 项 —— 拒绝安装（会是真机乱码的老货）" >&2; exit 8; }

mkdir -p "$DEST"
for f in "$STAGE"/*.exe; do cp -f "$f" "$DEST/"; done
# 4b) W42：装完立刻登记内容指纹（exe sha256 + 输入源 digest）。
#   没有它，干净克隆上 mtime 全相同 ⇒ 来源校验恒真（W41 的残留缺口）。
say "→ 写内容指纹 bootstrap/win32/PROVENANCE.tsv"
bash "$ROOT/tools/win32/write_provenance.sh" --dir "$DEST" \
    || { echo "写内容指纹失败 —— 拒绝继续（来源不可判）" >&2; exit 9; }
say "已安装到 bootstrap/win32："
ls -l "$DEST" | sed 's/^/  /'
