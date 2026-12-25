#!/usr/bin/env bash
# ============================================================
# tools/make_release_macos.sh —— M536：macOS 发行包（M540 起 x86_64 + arm64 两架构）
# ------------------------------------------------------------
# 为什么有它：M535 只做到「CI 上能编能跑」；给 Mac 用户的**可下载产物**是 M536 验收判据 5。
#   本脚本在 macOS runner 上把已现编好的东西打成一个 tar.gz：
#     puxian-<ver>-macos-<arch>.tar.gz   （arch = uname -m：x86_64 | arm64）
#   内容：tools/（入口 px 等）· bootstrap/（Darwin 原生 12 件 + pxvm）·
#         runtime/（含 lib-darwin 三方静态库）· stdlib/ · registry/ · LICENSE
#         + VERSION + README-macOS.md（未签名包：首次运行要 xattr -d com.apple.quarantine）
#   不含 selfhost/（编译器源码）· docs/ · examples/ · .git
#
# 前置（CI macos job 里由上几步完成）：
#   ① tools/build_darwin_libs.sh      → runtime/*/lib-darwin + sqlite3-darwin.o
#   ② selfhost/native_bootstrap.sh    → bootstrap/pxc（原生）
#   ③ selfhost/build_native_tools.sh  → bootstrap 12 件 + pxvm
#
# 用法：tools/make_release_macos.sh [--ver <ver>] [--out <tar.gz>] [--no-check]
# 退出码：0 = 成包（并回验解包自检）· 1 = 失败 · 2 = 用法/环境错
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"

VER=""; OUT=""; CHECK=1
while [ $# -gt 0 ]; do
    case "$1" in
        --ver) VER="$2"; shift 2 ;;
        --out) OUT="$2"; shift 2 ;;
        --no-check) CHECK=0; shift ;;
        -h|--help) sed -n '2,24p' "$0"; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done

[ "$(uname -s 2>/dev/null)" = "Darwin" ] || { echo "错误: 本脚本只在 macOS 上跑（要 Apple SDK 的 clang）" >&2; exit 2; }
HOST_ARCH="$(uname -m 2>/dev/null || echo unknown)"
# M540：两架构都打包（x86_64 = macos-15-intel · arm64 = macos-15）；其它架构响亮拒绝
case "$HOST_ARCH" in
    x86_64|arm64) : ;;
    *) echo "错误: 不支持的 macOS 架构（当前 ${HOST_ARCH}；只认 x86_64 / arm64）" >&2; exit 2 ;;
esac

if [ -z "$VER" ]; then
    if [ -f VERSION ]; then
        VER="$(cat VERSION)"
    else
        TAG="$(git describe --tags --abbrev=0 2>/dev/null || true)"
        VER="${TAG#v}"
    fi
fi
[ -n "$VER" ] || { echo "错误: 取不到版本（--ver / VERSION / git tag 都没有）" >&2; exit 2; }

NAME="puxian-${VER}-macos-${HOST_ARCH}"
STAGE="${TMPDIR:-/tmp}/${NAME}.stage"
PKG="${OUT:-${TMPDIR:-/tmp}/${NAME}.tar.gz}"

# ── 0 前置自证：12 件 + pxvm + lib-darwin 三件必须在位（缺就明说缺什么）──
miss=""
for f in bootstrap/pxc bootstrap/pxi bootstrap/pxl bootstrap/pxpar bootstrap/pxfmt bootstrap/pxbench \
         bootstrap/pxcheck bootstrap/pxdoc bootstrap/pxlint bootstrap/pxlsp bootstrap/pxmcp bootstrap/pxtest bootstrap/pxvm; do
    [ -x "$f" ] || miss="$miss $f"
done
for f in runtime/mbedtls/lib-darwin/libmbedtls.a runtime/mbedtls/lib-darwin/libmbedx509.a \
         runtime/mbedtls/lib-darwin/libmbedcrypto.a runtime/third_party/zlib/lib-darwin/libz.a \
         runtime/third_party/sqlite3/sqlite3-darwin.o; do
    [ -f "$f" ] || miss="$miss $f"
done
[ -z "$miss" ] || { echo "错误: 前置缺件:${miss}（先跑 build_darwin_libs.sh / native_bootstrap.sh / build_native_tools.sh）" >&2; exit 1; }   # macOS bash 3.2：$VAR 紧跟多字节字符会被并入变量名 ⇒ ${VAR}

echo "== macOS 发行包: ${NAME} =="

# ── 1 staging：git 索引白名单（同 make_release.sh：白名单复制 ⇒ 不含 tools/build 等构建产物）──
rm -rf "$STAGE"; mkdir -p "$STAGE/$NAME"
copy_tracked() {
    local d="$1" rec meta mode path dst
    git ls-files -s -z -- "$d" | while IFS= read -r -d '' rec; do
        meta="${rec%%$'\t'*}"
        path="${rec#*$'\t'}"
        mode="${meta%% *}"
        dst="$STAGE/$NAME/$path"
        mkdir -p "$(dirname "$dst")"
        cp -Pp -- "$path" "$dst"
        case "$mode" in
            100755) chmod 755 "$dst" ;;
            100644) chmod 644 "$dst" ;;
            120000) : ;;
            *) echo "   ⚠ 非常规 git mode $mode: $path" ;;
        esac
    done
}
for _d in tools stdlib registry runtime LICENSE; do copy_tracked "$_d"; done
rm -f "$STAGE/$NAME/tools/make_release.sh" "$STAGE/$NAME/tools/make_release_macos.sh" "$STAGE/$NAME/tools/install.sh"

# bootstrap：**worktree 现状**（现编的 Darwin 原生件），不能用 git 索引（那是 Linux x86_64 入库件）
mkdir -p "$STAGE/$NAME/bootstrap"
cp -R bootstrap/. "$STAGE/$NAME/bootstrap/"

# darwin 三方静态库（未入库，必须自带 —— 否则用户拿不到 lib-darwin）
mkdir -p "$STAGE/$NAME/runtime/mbedtls/lib-darwin" "$STAGE/$NAME/runtime/third_party/zlib/lib-darwin" "$STAGE/$NAME/runtime/third_party/sqlite3"
cp -p runtime/mbedtls/lib-darwin/*.a "$STAGE/$NAME/runtime/mbedtls/lib-darwin/"
cp -p runtime/third_party/zlib/lib-darwin/*.a "$STAGE/$NAME/runtime/third_party/zlib/lib-darwin/"
cp -p runtime/third_party/sqlite3/sqlite3-darwin.o "$STAGE/$NAME/runtime/third_party/sqlite3/"

# 组装自检：构建产物不该进包（同 make_release.sh Issue 56）
[ ! -e "$STAGE/$NAME/tools/build" ] || { echo "❌ 发布包夹带 tools/build/（白名单复制被绕过）" >&2; exit 1; }

echo "${VER}" > "$STAGE/$NAME/VERSION"

cat > "$STAGE/$NAME/README-macOS.md" <<EOF
# PuXian ${VER} · macOS ${HOST_ARCH} 发行包（未签名）

> **未签名 / 未公证**：首次运行 macOS Gatekeeper 会拦（「无法验证开发者」）。
> 在解压目录里执行一次即可放行（或右键 → 打开）：
>
> \`\`\`bash
> xattr -dr com.apple.quarantine ${NAME}
> \`\`\`

## 内容
| 路径 | 说明 |
|---|---|
| tools/px | 工具链入口（build / run / fmt / lint / …） |
| bootstrap/ | **Darwin 原生** 12 件 + pxvm（.pxe 宿主） |
| runtime/ | runtime 源码 + darwin 静态库（mbedtls 3.6.2 / zlib 1.3.1 / sqlite3） |
| stdlib/ · registry/ | 标准库 / 包库 |
| VERSION / LICENSE | 版本号 / Apache-2.0 |

## 快速开始
\`\`\`bash
tar xzf ${NAME}.tar.gz && cd ${NAME}
xattr -dr com.apple.quarantine .
./tools/px --version
printf 'print("hello from puxian")\\n' > hello.px
./tools/px run hello.px
./tools/px build hello.px && ./build/hello
\`\`\`

## 边界（M536 实况）
- 本包架构 = **${HOST_ARCH}**（GitHub runner 现编：x86_64 = macos-15-intel · arm64 = macos-15；M540 起两架构各出一包）。
- **无 QUIC/H3**（macOS 无 ngtcp2/openssl-quictls 静态库；px 自动 --no-quic）。
- 事件循环走 epoll→kqueue 垫片（runtime/darwin/shim）。
- 是否覆盖 Linux 上的全部能力：以 Linux 包与全量门为准。
EOF

# ── 2 打包 ──
rm -f "$PKG"
tar -czf "$PKG" -C "$STAGE" "$NAME" || { echo "❌ tar 失败" >&2; exit 1; }
echo "   包: $PKG ($(stat -f %z "$PKG") B)"

# ── 3 解包自检（包内自验）──
if [ "$CHECK" = 1 ]; then
    W="$(mktemp -d "${TMPDIR:-/tmp}/pxmacchk.XXXXXX")" || exit 1
    trap 'rm -rf "$W"' EXIT
    tar -xzf "$PKG" -C "$W" || { echo "❌ 解包失败" >&2; exit 1; }
    cd "$W/$NAME" || exit 1
    # M536：不用「生产 | grep -q」（pipefail 下 SIGPIPE 假红）—— here-string 形态（check_pipe_grep 不检出）
    grep -q "$VER" <<< "$(./tools/px --version)" || { echo "❌ px --version 不含 $VER" >&2; exit 1; }
    printf 'print("macos-pkg-ok")\n' > hello.px
    grep -q "macos-pkg-ok" <<< "$(./tools/px run hello.px)" || { echo "❌ 解释运行失败" >&2; exit 1; }
    ./tools/px build hello.px > "$W/build.log" 2>&1 || { tail -10 "$W/build.log" >&2; echo "❌ 包内 build 失败" >&2; exit 1; }
    # M536 修正：产物落 <hello.px 所在目录>/build/<base>（tools/px cmd_build: build_dir="$parent/build"）
    #   ⇒ 这里是 ./build/hello，不是 ./hello/build/hello（v0.2.536 发布 run 51431182472 就栽在这条路径上）
    [ -x build/hello ] || { echo "❌ 包内编译产物缺失: build/hello（build/ 里现有: $(ls build 2>/dev/null | tr '\n' ' ')）" >&2; exit 1; }
    grep -q "macos-pkg-ok" <<< "$(./build/hello)" || { echo "❌ 包内编译产物运行失败" >&2; exit 1; }
    echo "   解包自检 OK（px --version / run / build）"
fi

echo "MACOS-PKG-OK $PKG"
