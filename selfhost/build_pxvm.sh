#!/usr/bin/env bash
# ============================================================
# selfhost/build_pxvm.sh —— 构建 .pxe 宿主 pxvm（M442-S2 建 · M442 补3 支持 aarch64）
# ------------------------------------------------------------
# 为什么要这个脚本：pxvm 必须与静态产物**链同一份 runtime.o**（否则「三轨等价」
#   就变成「两个不同的 runtime 碰巧输出一样」，判据会假绿）。
#   ⇒ 先让 px build 把 runtime 对象烘到 .rtcache/<semkey>/，再拿那些 .o 链接 pxvm。
#
# 为什么必须能编 aarch64（M442 补3 · 缺陷 930）：
#   bootstrap/pxvm 是**入库件**（与其余 12 件工具同级）。入库件是 x86_64 的，
#   而 CI「原生 aarch64 自举自证」与 release「aarch64 自举件」都要求
#   bootstrap/* 每一件都是 **aarch64 全静态**（M168 可移植性门）。
#   若 aarch64 侧不同批现编 pxvm ⇒ 该门判「架构不符」，真发出去就是 Exec format error。
#   ⇒ 本脚本按宿主架构选库（x86_64 用默认布局 + 保留 QUIC；aarch64 用 -aarch64 预置库
#     + -DPX_NO_QUIC，与 selfhost/native_bootstrap.sh 同口径）。
#
# 用法：build_pxvm.sh <输出路径>
#       build_pxvm.sh --self-test        # 在 x86_64 上用「强制无 QUIC 档」验缺陷 976（含负控）
# 环境：PXVM_NOQUIC=1   在 x86_64 上强制无 QUIC 档（自测/复现用）
# 退出码：0 成功 / 2 用法 / 3 环境不成立（缺库 / 不支持的宿主 / 对象缺失）
# ============================================================
set -u
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PX="$ROOT/tools/px"
RT="$ROOT/runtime"
OUT="${1:-}"
[ -n "$OUT" ] || { echo "用法: build_pxvm.sh <输出路径>" >&2; exit 2; }
[ -f "$PX" ] || { echo "缺 $PX" >&2; exit 3; }

# ---- M454（缺陷 976）自测：在 x86_64 上用「强制无 QUIC 档」跑通，不依赖 arm 机器 ----
#   为什么能在 x86_64 上验 aarch64 的缺陷：aarch64 的**直接**失败是「QUIC 对象 + 没有 QUIC 库」，
#   而「无 QUIC 档到底剔没剔干净」与架构无关。判据三条：
#     S1 前提：全量档目录里确有 runtime_quic.o（说明过滤不是无的放矢）
#     S2 前提：cuts=quic 的目录里没有 QUIC 对象
#     S3 强制无 QUIC 档能**链接成功**且产物无 QUIC 符号
#     N1 负控：复现旧路径（默认档预热 + 空 cuts 取档 + 不剔除 QUIC 对象 + 不给 QUIC 库）
#              ⇒ 必须**链接失败**（证明这套「裁 + 剔 + 断言」确实是救命的，不是装饰）
#     N2 前提自证：N1 的失败发生在链接阶段（日志含 链接失败 / undefined reference）
if [ "${1:-}" = "--self-test" ]; then
    SELF="$(cd "$(dirname "$0")" && pwd)/$(basename "$0")"
    W="$(mktemp -d "${TMPDIR:-/tmp}/pxvm-st.XXXXXX")" || exit 3
    trap 'rm -rf "$W"' EXIT
    p=0; f=0
    ok()  { p=$((p+1)); echo "  ✅ $*"; }
    bad() { f=$((f+1)); echo "  ❌ $*"; }

    FULL="$( "$PX" rtcache 2>/dev/null | tail -1 )"
    QC="$( "$PX" rtcache quic 2>/dev/null | tail -1 )"
    if [ -n "$FULL" ] && [ -f "$FULL/runtime_quic.o" ]; then ok "S1 前提：全量档含 runtime_quic.o（$FULL）"
    else bad "S1 前提不成立：全量档没有 runtime_quic.o（判据需重定，不许跳过）"; fi
    if [ -n "$QC" ] && ! ls "$QC"/runtime_quic.o >/dev/null 2>&1; then ok "S2 前提：cuts=quic 档不含 QUIC 对象（$QC）"
    else bad "S2 前提不成立：cuts=quic 档里仍有 runtime_quic.o"; fi

    if PXVM_NOQUIC=1 bash "$SELF" "$W/nq" >"$W/nq.log" 2>&1; then
        ok "S3 强制无 QUIC 档链接成功（$(stat -c %s "$W/nq" 2>/dev/null || echo 0) B）"
    else
        bad "S3 强制无 QUIC 档构建失败：$(tail -3 "$W/nq.log" | tr '\n' ' ')"
    fi
    if [ -x "$W/nq" ]; then
        syms="$(nm "$W/nq" 2>/dev/null | grep -E ' (ngtcp2_|nghttp3_|SSL_)' | head -2 | tr '\n' ' ')"
        [ -z "$syms" ] && ok "S4 产物无 QUIC 符号" || bad "S4 产物仍带 QUIC 符号：$syms"
    else
        bad "S4 无产物可扫符号（S3 失败）"
    fi

    if PXVM_NOQUIC=1 PXVM_REPRO_OLD=1 bash "$SELF" "$W/nf" >"$W/nf.log" 2>&1; then
        bad "N1 负控失效：复现旧路径竟然链接成功（过滤不是救命的？判据作废）"
    else
        ok "N1 负控：复现旧路径（默认档预热 + 空 cuts 取档 + 不过滤）⇒ 构建失败（正确）"
        if grep -qE '链接失败|undefined reference' "$W/nf.log"; then ok "N2 前提自证：N1 确实红在链接阶段"
        else bad "N2 前提不成立：N1 失败但不在链接阶段（$(tail -2 "$W/nf.log" | tr '\n' ' ')）"; fi
    fi

    echo "PXVM-SELFTEST pass=$p fail=$f"
    [ "$f" = 0 ] && exit 0 || exit 1
fi

ARCH="$(uname -m)"
# M536：Darwin（macOS）分支 —— cc=clang、无 -static、三方库 lib-darwin、一律无 QUIC
#   （同 selfhost/native_bootstrap.sh 的 M535 口径：macOS 没有 ngtcp2/openssl-quictls 静态库）
IS_DARWIN=0
[ "$(uname -s 2>/dev/null)" = "Darwin" ] && IS_DARWIN=1
case "$ARCH" in
    x86_64)        TA=x86_64 ;  NQ="" ;            NQ_MODE=0 ;;
    aarch64|arm64) TA=aarch64 ; NQ="-DPX_NO_QUIC" ; NQ_MODE=1 ;;
    *) echo "build_pxvm: 不支持的宿主架构 $ARCH（已知 x86_64 / aarch64）" >&2; exit 3 ;;
esac
if [ "$IS_DARWIN" = 1 ]; then
    NQ="-DPX_NO_QUIC"; NQ_MODE=1
fi
# M454（缺陷 976）：PXVM_NOQUIC=1 在 x86_64 上强制「无 QUIC」档 —— 这是**回归判据**用的开关：
#   aarch64 的失败在 x86_64 上复现不出来（x86 有 QUIC 库，链接不会报未定义引用），
#   而「无 QUIC 档是否真的把 QUIC 对象剔除干净」这个判据本身与架构无关，
#   所以自测在 x86_64 上跑强制档即可（--self-test 就是这么做的）。
if [ "${PXVM_NOQUIC:-0}" = 1 ] && [ "$NQ_MODE" = 0 ]; then
    NQ_MODE=1; NQ="-DPX_NO_QUIC"
    echo "build_pxvm: PXVM_NOQUIC=1 ⇒ 强制无 QUIC 档（自测用；库布局仍按 $TA）" >&2
fi
# M454（缺陷 976）负控开关：**故意复现旧行为**（预热吃默认档 + 取档吃空 cuts + 不过滤对象 +
#   不给 QUIC 库）⇒ 必须链接失败。只给 --self-test 用；它是「过滤到底救没救到命」的反证。
NEG_OLD="${PXVM_REPRO_OLD:-0}"
[ "$NEG_OLD" = 1 ] && echo "build_pxvm: [负控] 复现旧路径（默认档预热 + 空 cuts 取档 + 不过滤对象）" >&2

if [ "$IS_DARWIN" = 1 ]; then CC="${PX_CC:-clang}"; else CC="${PX_CC:-gcc}"; fi
# 目标架构静态库：x86_64 用仓库默认布局；aarch64 用 -aarch64 预置（同 native_bootstrap.sh）
# M536：macOS 用 tools/build_darwin_libs.sh 现编的 lib-darwin 三件 + sqlite3-darwin.o
if [ "$IS_DARWIN" = 1 ]; then
    MB="$RT/mbedtls/lib-darwin"
    ZL="$RT/third_party/zlib/lib-darwin"
    SQLITE_O="$RT/third_party/sqlite3/sqlite3-darwin.o"
elif [ "$TA" = x86_64 ]; then
    MB="$RT/mbedtls/lib"
    ZL="$RT/third_party/zlib/lib"
    SQLITE_O="$RT/third_party/sqlite3/sqlite3.o"
else
    MB="$RT/mbedtls/lib-$TA"
    ZL="$RT/third_party/zlib/lib-$TA"
    SQLITE_O="$RT/third_party/sqlite3/sqlite3-$TA.o"
fi
# QUIC 四库只在「不裁 QUIC」的档里给。★ 这里的条件是 **NQ_MODE**，不是 TA：
#   旧写法按 TA 判断，而取档（px rtcache）与预热（px build）之间口径不一致时，
#   对象里会有 runtime_quic.o 却没库 ⇒ aarch64 必链接失败（缺陷 976 的根因）。
if [ "$NQ_MODE" = 0 ]; then
    QUIC_LIBS="$RT/third_party/ngtcp2/lib/libngtcp2.a $RT/third_party/ngtcp2/lib/libngtcp2_crypto_quictls.a $RT/third_party/openssl/lib/libssl.a $RT/third_party/openssl/lib/libcrypto.a"
else
    QUIC_LIBS=""
fi
for f in "$MB/libmbedtls.a" "$MB/libmbedx509.a" "$MB/libmbedcrypto.a" "$ZL/libz.a" "$SQLITE_O"; do
    [ -f "$f" ] || { echo "build_pxvm: 缺静态库 $f" >&2; exit 3; }
done

WORK="$(mktemp -d "${TMPDIR:-/tmp}/pxvm.XXXXXX")" || exit 3
trap 'rm -rf "$WORK"' EXIT

# 1) 用平凡程序驱动 px build ⇒ runtime 对象进入 .rtcache/<semkey>/
#    （非 x86_64 宿主上 tools/px 会自动落 C 轨 + no_quic —— M159 自适应，CI 有断言）
#    ★ 必须 --full（缺陷 935 · 2026-11-25 清歌报）：pxvm 是 **.pxe 宿主**，输入是用户程序，
#      与 pxi（解释器）同属「泛化分派件」⇒ 口径见 selfhost/build_native_tools.sh 抬头：
#      泛化分派件必须 --full，否则 runtime.o 按**本预热程序的引用集**裁剪 ⇒ 链接出的 pxvm
#      缺 119 个 native（sqlite_/aes_/rsa_/ed25519_/ws_/xml_/zip_/zlib_/img_/quic_/h3_ 整族）。
#      后果不是「报缺模块」而是 `R1001 未定义变量: sqlite_open` —— 看着像脚本写错，极难定位。
#      实测（本机 x86_64）：--min 4.2MB / 279 native ⇄ --full 9.7MB / 394 native。
printf 'def main():\n    return 0\n' > "$WORK/tiny.px"
# ★ M454（缺陷 976）：无 QUIC 档必须**显式** --no-quic 预热 ——
#   否则 tools/px 会给出一份「含 runtime_quic.c」的缓存目录，而下面取档用的是另一组 cuts ⇒
#   两个口径不一致（旧代码正是这样：预热吃默认档、取档吃空 cuts）。
BOOT_FLAGS=""
[ "$NQ_MODE" = 1 ] && [ "$NEG_OLD" != 1 ] && BOOT_FLAGS="--no-quic"
if ! "$PX" build --full $BOOT_FLAGS "$WORK/tiny.px" >/dev/null 2>"$WORK/boot.log"; then
    echo "build_pxvm: px build 预热失败 —— $(tail -3 "$WORK/boot.log" | tr '\n' ' ')" >&2
    exit 3
fi

# 2) 定位 sem 目录：**按 key 取，不按 mtime 猜**（缺陷 936 · 与 M152 缺陷 144 同型）
#   为什么（2026-11-25 实测）：rt_ensure 命中缓存时**不刷新 mtime** ⇒ 「mtime 最新」恒为
#   上一次现编的那个**裁剪档**目录。本机实测：全量档 945d49d1b0a388b3（runtime.o 1065112B ·
#   346/436 native）mtime=11-24 01:24，而 mtime 最新的是 774c09d801a0463d（296 native）
#   ⇒ 链接进来的 runtime 少 50+ native（pxvm 侧只剩 279），全量/裁剪两档在产物上看不出来。
#   `px rtcache`（无参 = cuts 空 = 全量档）取的就是当前源码 rt_key 对应的**权威**目录。
SEM=""
if [ "$NQ_MODE" = 1 ] && [ "$NEG_OLD" != 1 ]; then
    # 无 QUIC 档：cuts 必须带 quic，才能取到**剔除了 runtime_quic/h3 四件**的那份对象目录。
    #   （`px rtcache` 无参 = cuts 空 = 全量档 —— 那份目录里**有** runtime_quic.o，
    #     在 aarch64 上没有任何 QUIC 库可链 ⇒ undefined reference。缺陷 976 复现路径。）
    SEM="$("$PX" rtcache quic "$CC" 2>/dev/null | tail -1)"
else
    SEM="$("$PX" rtcache 2>/dev/null | tail -1)"
fi
[ -n "$SEM" ] && [ -d "$SEM" ] || { echo "build_pxvm: px rtcache 取不到全量 runtime 目录（先跑 ./tools/px build --full examples/hello.px）" >&2; exit 3; }
[ -f "$SEM/runtime.o" ] || { echo "build_pxvm: $SEM 里没有 runtime.o" >&2; exit 3; }
# 自证：链接前先确认这份对象里真的带关键模块（否则又链出一个残缺 pxvm，而门要靠 strings 才看出来）
strings -n3 "$SEM"/*.o > "$WORK/objs.strings" 2>/dev/null
# M536：macOS 的 strings 不读 Mach-O 符号表（nlist 字符串表不在任何 section 里）⇒ 用 nm 补上
#   （CI 实测 run 51364453912 x86_64：加了 _ 前缀匹配后仍全缺 ⇒ 是 strings 根本没吐符号名）
if [ "$IS_DARWIN" = 1 ]; then
    nm "$SEM"/*.o 2>/dev/null | awk 'NF {print $NF}' >> "$WORK/objs.strings"
fi
miss=""
for k in sqlite_open aes_encrypt rsa_gen_key ed25519_keygen zlib_compress xml_parse ws_serve zip_pack img_decode; do
    # M536：Darwin（Mach-O）符号带前导下划线（_sqlite_open）—— 两种写法都认
    if grep -qx -- "$k" "$WORK/objs.strings" || { [ "$IS_DARWIN" = 1 ] && grep -qx -- "_$k" "$WORK/objs.strings"; }; then
        :
    else
        miss="$miss $k"
    fi
done
[ -z "$miss" ] || { echo "build_pxvm: runtime 对象缺 $miss（选中 $SEM 不是全量档 ⇒ 检查 --full 预热是否生效）" >&2; exit 3; }
# 自证 2（M454 · 缺陷 976）：无 QUIC 档取到的目录里**不许**有 QUIC 对象。
#   判据放在「取档之后、链接之前」：这样失败信息直接指向「取档口径错」，而不是一条 ngtcp2 未定义引用。
if [ "$NQ_MODE" = 1 ] && [ "$NEG_OLD" != 1 ]; then
    qleft="$(ls "$SEM" 2>/dev/null | grep -E '^runtime_(quic|h3)(_qpack)?(_dyn)?\.o$' | tr '\n' ' ')"
    [ -z "$qleft" ] || {
        echo "build_pxvm: 无 QUIC 档却取到 QUIC 对象($qleft) —— 取档 cuts 与预热口径不一致（缺陷 976）" >&2
        exit 3
    }
fi

# 3) 编译 pxvm 侧两件（pxe.c loader + pxvm.c 宿主）
INC="-I$SEM -I$RT/mbedtls/include -I$RT/third_party/miniz -I$RT/third_party/sqlite3 \
     -I$RT/third_party/zlib -I$RT/third_party/ngtcp2/include -I$RT/third_party/openssl/include -I$RT"
# M536：macOS —— epoll→kqueue 垫片 + runtime.h 的 "darwin/shim/darwin_port.h"（同 tools/px 口径）
[ "$IS_DARWIN" = 1 ] && INC="-I$RT/darwin/shim -I$RT $INC"
# M442-S3：版本号由 tools/px 注入（发布自检 ⑥ 用 `pxvm --version` 判「件是否可执行」）
PXVM_VER="$("$PX" --version 2>/dev/null | awk '{print $2}')"
[ -n "$PXVM_VER" ] || PXVM_VER="0.0.0-dev"
CF="-O2 -pthread -DSQLITE_OMIT_LOAD_EXTENSION -DSQLITE_DEFAULT_FOREIGN_KEYS=1 -DPXVM_VER=\"$PXVM_VER\" $NQ"
# M536：macOS 无 -static（libSystem 只提供动态版）、无 libdl
LINK_STATIC="-static"; LINK_LIBS="-lm -ldl"
if [ "$IS_DARWIN" = 1 ]; then LINK_STATIC=""; LINK_LIBS="-lm"; else CF="$CF -static"; fi
for src in pxe pxvm; do
    if ! $CC -c $CF $INC -o "$WORK/$src.o" "$RT/$src.c" 2>"$WORK/$src.log"; then
        echo "build_pxvm: 编译 $src.c 失败 —— $(tail -5 "$WORK/$src.log" | tr '\n' ' ')" >&2
        exit 3
    fi
done

# 4) 指纹对象（M442-S3）：入库件必须能回答「我是哪份源码/哪份 runtime 烘的」
#   PXRT-<rtkey>  = 链进产物的 runtime 源语义指纹（与 bootstrap 14 件同一口径）
#   PXVMFP-<sem>  = .pxe 宿主自身源码（pxe.c/pxe.h/pxvm.c）的语义指纹（注释不计入）
RTKEY="$("$PX" rtkey 2>/dev/null | tail -1)"
[ -n "$RTKEY" ] || { echo "build_pxvm: 取不到 rt_key（tools/px rtkey 返回空）" >&2; exit 3; }
VFP=""
if VFP="$("$PX" norm --join "$RT/pxe.c" "$RT/pxe.h" "$RT/pxvm.c" 2>/dev/null)" && [ -n "$VFP" ]; then
    :
else
    # M536：macOS 无 sha256sum（有 shasum）—— 回落路径同口径
    VFP="$(cat "$RT/pxe.c" "$RT/pxe.h" "$RT/pxvm.c" | { command -v sha256sum >/dev/null 2>&1 && sha256sum || shasum -a 256; } | cut -c1-16)"
fi
cat > "$WORK/fp.c" <<EOF
/* M442-S3：入库 pxvm 的来源指纹（host-only 常量，不进任何语义） */
const char px_pxvm_rtfp[]  = "PXRT-${RTKEY}";
const char px_pxvm_srcfp[] = "PXVMFP-${VFP}";
EOF
$CC -c -O2 -o "$WORK/fp.o" "$WORK/fp.c" 2>"$WORK/fp.log" || {
    echo "build_pxvm: 指纹对象编译失败 —— $(tail -3 "$WORK/fp.log" | tr '\n' ' ')" >&2
    exit 3
}

# 5) 链接：sem 目录里全部 .o（与静态产物同一份）+ sqlite/mbedtls/zlib（+ 不裁 QUIC 时的四库）
OBJS="$(ls "$SEM"/*.o 2>/dev/null | grep -v '/prog\.o$')"
if [ "$NQ_MODE" = 1 ] && [ "$NEG_OLD" != 1 ]; then
    # 双保险（缺陷 976）：即使将来取档口径又漂了，对象集里也不许出现 QUIC 四件。
    OBJS="$(printf '%s\n' $OBJS | grep -vE '/(runtime_quic|runtime_h3|runtime_h3_qpack|runtime_h3_qpack_dyn)\.o$')"
fi
$CC $LINK_STATIC -pthread -o "$OUT" "$WORK/pxvm.o" "$WORK/pxe.o" "$WORK/fp.o" $OBJS "$SQLITE_O" \
    "$MB/libmbedtls.a" "$MB/libmbedx509.a" "$MB/libmbedcrypto.a" \
    $QUIC_LIBS "$ZL/libz.a" $LINK_LIBS 2>"$WORK/link.log" || {
    echo "build_pxvm: 链接失败 —— $(tail -5 "$WORK/link.log" | tr '\n' ' ')" >&2
    exit 3
}
[ -x "$OUT" ] || { echo "build_pxvm: 产物不可执行 $OUT" >&2; exit 3; }
# 自证 3（M454 · 缺陷 976）：无 QUIC 档的产物里**不许**有 QUIC 符号。
#   这一条与「链接成功」互补：链接成功只证明「缺的库没被引用」，符号扫描证明「QUIC 真的不在里面」。
if [ "$NQ_MODE" = 1 ]; then
    qs="$(nm "$OUT" 2>/dev/null | grep -E ' _?(ngtcp2_|nghttp3_|SSL_)' | head -3 | awk '{print $3}' | tr '\n' ' ')"
    [ -z "$qs" ] || { echo "build_pxvm: 无 QUIC 档的产物仍带 QUIC 符号（$qs）—— 对象过滤没生效" >&2; exit 3; }
fi
# 自证：指纹真的链进去了（否则 --check 会判「无内嵌指纹」）
grep -aq "PXRT-${RTKEY}" "$OUT" 2>/dev/null || { echo "build_pxvm: 产物内缺 PXRT 指纹（链接被丢？）" >&2; exit 3; }
grep -aq "PXVMFP-${VFP}" "$OUT" 2>/dev/null || { echo "build_pxvm: 产物内缺 PXVMFP 指纹" >&2; exit 3; }
echo "pxvm OK: $OUT （$(stat -c %s "$OUT" 2>/dev/null || stat -f %z "$OUT") B · $TA · PXRT-${RTKEY} · PXVMFP-${VFP}）"
