#!/usr/bin/env bash
# ============================================================
#  pick_rtdir.sh —— 选出「一份可用的 Windows 全模块 runtime 对象目录」
# ------------------------------------------------------------
#  为什么需要这个脚本（W32，2026-12-01 真机验收暴露的 P0）：
#    此前 make_wintool_pkg.sh / build_pxc_win.sh 的判据是
#        「.o 文件最多的那个 .rtcache 目录」
#    而 .rtcache 里有多个目录**同为 27 个 .o**（不同时期的全量构建），
#    `for d in .rtcache/*/` 按名字字典序展开 + `-gt` 严格大于 ⇒ 永远命中
#    **字典序最靠前的那个**，也就是最旧的那个。
#    实测后果：0.2.0 ~ 0.3.5 每一个发行包的 lib/ 都是 01:10 那次构建的
#    runtime.o + win32_compat.o（W11 路径层之前），而 wine 里的回归测试用的
#    是最新缓存 ⇒「测试绿的」和「发出去的」不是同一份东西。
#    真机（ACP=936）上表现为：中文目录名被按 GBK 解释、嵌套 mkdir 失败。
#
#  现在的判据（全部必须满足，再取 mtime 最新）：
#    1) 有 win32_compat.o（Windows 专属）+ .o 数 ≥ 24（--full 才够链接）
#    2) runtime.o 引用 px_win_mkdir           ← W11 路径层指纹
#    3) win32_compat.o 导出 px_win_path_w     ← 垫片路径层指纹
#    4) runtime.o / win32_compat.o 的 mtime 不早于对应源文件
#       （源改了没重编 ⇒ 缓存过期，宁可报错也不让旧对象出厂）
#
#  用法：
#    D=$(tools/win32/pick_rtdir.sh) || exit 1
#    echo "$D"          # 不带尾斜杠的目录路径
#  选项：
#    --probe DIR       只校验指定目录（打包后自查用），不参与挑选
#    --verbose         把每个候选目录的判定理由打到 stderr
#    --quic            （默认 · M531 翻）候选必须是「Windows + QUIC」构建（含 runtime_quic_msquic.o）
#    --no-quic         候选必须**不含** QUIC 对象（显式裁 QUIC 的包用）
# ============================================================
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PROBE=""
VERBOSE=0
# M531 翻身：默认 quic —— 发行包（Windows）默认带 QUIC/H3（msquic 后端）；
#   要打不含 QUIC 的包用 --no-quic。
NEED="quic"
while [ $# -gt 0 ]; do
    case "$1" in
        --probe)   PROBE="$2"; shift 2 ;;
        --verbose) VERBOSE=1; shift ;;
        --quic)    NEED="quic"; shift ;;
        --no-quic) NEED="no-quic"; shift ;;
        -h|--help) sed -n '2,36p' "$0"; exit 0 ;;
        *) echo "pick_rtdir: 未知参数 $1" >&2; exit 2 ;;
    esac
done

SRC_RT="$ROOT/runtime/runtime.c"
SRC_SH="$ROOT/runtime/win32/shim/win32_compat.c"
SRC_MSQ="$ROOT/runtime/runtime_quic_msquic.c"   # M531：QUIC 后端也纳入内容指纹（吃过一次旧 o 的亏）
MIN_OBJS=24

# 单个目录是否合格；合格打印空，不合格打印理由
why_bad() {
    local d="$1"
    [ -d "$d" ] || { echo "目录不存在"; return; }
    [ -f "$d/win32_compat.o" ] || { echo "缺 win32_compat.o（不是 Windows 构建）"; return; }

    local n; n=$(ls "$d"/*.o 2>/dev/null | wc -l)
    [ "$n" -ge "$MIN_OBJS" ] || { echo "只有 $n 个 .o（--full 才有 24+）"; return; }

    [ -f "$d/runtime.o" ] || { echo "缺 runtime.o"; return; }
    if ! nm -u "$d/runtime.o" 2>/dev/null | grep -q 'px_win_mkdir'; then
        echo "runtime.o 未引用 px_win_mkdir（W11 路径层之前的老对象）"; return
    fi
    if ! nm "$d/win32_compat.o" 2>/dev/null | grep -q 'T px_win_path_w'; then
        echo "win32_compat.o 未导出 px_win_path_w（老垫片）"; return
    fi

    # 判据 4（M519）：**内容指纹优先**，mtime 只在拿不到快照时兜底。
    #   缓存目录里存着构建时那份源的快照（runtime.c / win32_compat.c）。
    #   逐字节一致 ⇒ 这份对象就是当前源码编的（mtime 谁新谁旧无关 ——
    #   cp / 检出会把源 mtime 刷成「现在」，M518 就吃过这个假 stale）；
    #   不一致 ⇒ 真过期（源改了没重编）。
    if [ -f "$d/runtime.c" ] && [ -f "$SRC_RT" ]; then
        cmp -s "$d/runtime.c" "$SRC_RT" || { echo "runtime.c 内容 != 源码（源改了没重编）"; return; }
    elif [ -f "$SRC_RT" ] && [ "$d/runtime.o" -ot "$SRC_RT" ]; then
        echo "runtime.o 早于 runtime/runtime.c（无内容快照，mtime 兜底）"; return
    fi
    if [ -f "$d/win32_compat.c" ] && [ -f "$SRC_SH" ]; then
        cmp -s "$d/win32_compat.c" "$SRC_SH" || { echo "win32_compat.c 内容 != 源码（源改了没重编）"; return; }
    elif [ -f "$SRC_SH" ] && [ "$d/win32_compat.o" -ot "$SRC_SH" ]; then
        echo "win32_compat.o 早于 win32_compat.c（无内容快照，mtime 兜底）"; return
    fi
    # M531：QUIC 后端源快照（QUIC 档才查；no-quic 档没有这件的 .o）
    if [ "$NEED" = quic ] && [ -f "$d/runtime_quic_msquic.o" ]; then
        if [ -f "$d/runtime_quic_msquic.c" ] && [ -f "$SRC_MSQ" ]; then
            cmp -s "$d/runtime_quic_msquic.c" "$SRC_MSQ" || { echo "runtime_quic_msquic.c 内容 != 源码（源改了没重编）"; return; }
        elif [ -f "$SRC_MSQ" ] && [ "$d/runtime_quic_msquic.o" -ot "$SRC_MSQ" ]; then
            echo "runtime_quic_msquic.o 早于源（无内容快照，mtime 兜底）"; return
        fi
    fi

    # 判据 5（M530 S3）：QUIC 档必须与请求一致 —— 默认发行包 no-quic，手动 --with-quic 才 quic。
    #   识别口径：quic 构建必含 runtime_quic_msquic.o（导 px_register_quic）+ runtime_h3.o；
    #   no-quic 构建 rt_src_files 里根本没有这两件（cuts 含 quic）。
    case "$NEED" in
        quic)
            [ -f "$d/runtime_quic_msquic.o" ] || { echo "无 runtime_quic_msquic.o（不是 Windows+QUIC 构建）"; return; }
            nm "$d/runtime_quic_msquic.o" 2>/dev/null | grep -q ' T px_register_quic' || { echo "runtime_quic_msquic.o 无 px_register_quic（QUIC 指纹不符）"; return; }
            [ -f "$d/runtime_h3.o" ] || { echo "缺 runtime_h3.o（QUIC 构建不完整）"; return; }
            ;;
        no-quic)
            [ ! -f "$d/runtime_quic_msquic.o" ] || { echo "含 runtime_quic_msquic.o（QUIC 构建；--no-quic 包不要 QUIC）"; return; }
            [ ! -f "$d/runtime_h3.o" ] || { echo "含 runtime_h3.o（QUIC 构建；--no-quic 包不要 QUIC）"; return; }
            ;;
    esac
}

if [ -n "$PROBE" ]; then
    r=$(why_bad "$PROBE")
    if [ -n "$r" ]; then echo "pick_rtdir: $PROBE 不合格：$r" >&2; exit 1; fi
    echo "$PROBE"
    exit 0
fi

BEST=""; BESTT=0
for d in "$ROOT"/.rtcache/*/; do
    d="${d%/}"
    r=$(why_bad "$d")
    if [ -n "$r" ]; then
        [ "$VERBOSE" = 1 ] && echo "  跳过 $(basename "$d")：$r" >&2
        continue
    fi
    t=$(stat -c %Y "$d/runtime.o")
    [ "$VERBOSE" = 1 ] && echo "  候选 $(basename "$d")：mtime=$t" >&2
    if [ "$t" -gt "$BESTT" ]; then BESTT="$t"; BEST="$d"; fi
done

if [ -z "$BEST" ]; then
    if [ "$NEED" = quic ]; then
        cat >&2 <<'EOF'
错误: 没有合格的「Windows + QUIC」全量 runtime 对象目录（.rtcache）。
  需要先跑一次全量构建（--with-quic --full）：
    ./tools/px build --target x86_64-windows --with-quic --full examples/hello.px
  （判据：同默认档 + 含 runtime_quic_msquic.o（导 px_register_quic）+ runtime_h3.o）
EOF
    else
        cat >&2 <<'EOF'
错误: 没有合格的 Windows 全量 runtime 对象目录（.rtcache · no-quic 档）。
  需要先跑一次全量构建，生成 24+ 个 Windows .o：
    ./tools/px build --target x86_64-windows --full examples/hello.px
  （判据见本脚本头部：含 win32_compat.o、24+ 个 .o、runtime.o 引用
    px_win_mkdir、win32_compat.o 导出 px_win_path_w、不比源码旧、不含 QUIC 对象）
EOF
    fi
    exit 1
fi

echo "$BEST"
exit 0
