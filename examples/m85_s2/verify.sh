#!/bin/bash
# M85-S2 (qg-issue 24) --min profile + 裁剪组合 + target 折叠路径验证
#   --min = 聚合 --no-quic + sqlite/ws/zip/xml/aes/rsa/ed25519/route/zlib/h2/onnx 全裁（~2.9M）
#     ⚠️ 缺陷 925（M441）：M441 把 onnx 加进了 --min profile，本门的「手写全裁」清单
#        没同步 ⇒ [2/5] 拿 --min(2973816) 去比全裁(3087272) 必红（差 113456 B = onnx 面）。
#        口径：--min 的定义变了，「手写全裁」必须与它逐项对齐，否则判据比的是两件不同的事。
#   验证：--min 体积断言 / 与手写全裁组合等价 / --target x86_64 + 裁剪叠加 /
#         --min 态缺 native R1001 / 核心 HTTP native 保留
#   aarch64/armv7/riscv64 真机交叉组合由 CI 覆盖（本机无 musl 交叉工具链）
# 用法：bash verify.sh
export PX_DEFCHK="${PX_DEFCHK:-warn}"  # 缺陷 1100（M524）：门判据自足，不依赖运行器/CI 顶层 env
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -u
cd "$(dirname "$0")"
PX=../../tools/pxc
rm -rf build; mkdir -p build
PASS=0; FAIL=0
ok()  { echo "  PASS $1"; PASS=$((PASS+1)); }
bad() { echo "  FAIL $1"; FAIL=$((FAIL+1)); }
# 952 副作用二次复发（M452 加 font）：手写全裁清单会与 --min profile 漂移 ⇒
# 改为从 tools/px 的 --min 行派生（判据仍只断言「--min 与逐项全裁同体积」，
# 模块清单跟着 profile 走，新增模块不再假红）。空清单 ⇒ 零载体判红。
MIN_MODS=$(sed -n 's/.*--min).*mods="\$mods \([a-z0-9_ ]*\)".*/\1/p' "$PX" | head -1 | tr -s ' ' | sed 's/^ //; s/ $//')
if [ -z "$MIN_MODS" ]; then echo "  FAIL 取不到 --min 模块清单（零载体）"; exit 1; fi
ALL="--no-quic"
for _m in $MIN_MODS; do ALL="$ALL --no-$_m"; done
echo "  派生全裁清单（$(echo $MIN_MODS | wc -w) 项）：$ALL"

echo "== [1/5] --min profile 体积断言（基线 2713472）=="
$PX build --min hello.px >/dev/null 2>&1 && SZ=$(stat -c %s build/hello) || SZ=0
if [ "$SZ" -ge 2500000 ] && [ "$SZ" -le 4500000 ]; then ok "--min $SZ [2.5M, 4.5M]"; else bad "--min $SZ 越界 [2500000, 4500000]"; fi
./build/hello >/dev/null 2>&1 && ok "--min 产物运行" || bad "--min 产物运行"

echo "== [2/5] --min == 手写全裁组合（同体积）=="
$PX build $ALL hello.px >/dev/null 2>&1 && SZ2=$(stat -c %s build/hello) || SZ2=0
[ "$SZ" = "$SZ2" ] && ok "--min($SZ) == 全裁($SZ2)" || bad "--min($SZ) != 全裁($SZ2)"

echo "== [3/5] --full --target x86_64 折叠 + 裁剪叠加（quic 开 + 去 sqlite，实测 7968768 < 全能力 9010184；M86-S2 适配 --full 前缀）=="
$PX build --full --target x86_64 --no-sqlite hello.px >/dev/null 2>&1 && SZ3=$(stat -c %s build/hello) || SZ3=0
if [ "$SZ3" -ge 7400000 ] && [ "$SZ3" -le 12000000 ] && [ "$SZ3" -gt "$SZ" ]; then ok "--target x86_64 --no-sqlite $SZ3（> --min $SZ 且 <12M，裁剪生效）"; else bad "--target x86_64 --no-sqlite $SZ3 越界 [7400000, 12000000] 或未 > --min $SZ"; fi
./build/hello >/dev/null 2>&1 && ok "target+裁剪产物运行" || bad "target+裁剪产物运行"

echo "== [4/5] --min 态缺 native → R1001（未定义，非崩溃）=="
$PX build --min sqlite_dep.px >/dev/null 2>&1
if ./build/sqlite_dep 2>&1 | grep -qE "未定义变量: '?sqlite_open" ; then ok "--min 缺 sqlite_open → R1001"; else bad "--min 缺 sqlite_open 语义"; fi
$PX build --min ws_dep.px >/dev/null 2>&1
if ./build/ws_dep 2>&1 | grep -qE "未定义变量: '?ws_connect" ; then ok "--min 缺 ws_connect → R1001"; else bad "--min 缺 ws_connect 语义"; fi

echo "== [5/5] --min 核心 HTTP native 保留 =="
$PX build --min http_dep.px >/dev/null 2>&1
if ./build/http_dep 2>&1 | grep -q "Err(net:"; then ok "--min http_get 核心保留"; else bad "--min http_get 核心保留"; fi

echo
echo "M85-S2 verify: PASS=$PASS FAIL=$FAIL"
[ "$FAIL" = 0 ] || exit 1
