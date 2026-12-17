#!/usr/bin/env bash
# ============================================================
# M469 · 写盘面对 bytes 的语义（缺陷 1027）
# ------------------------------------------------------------
# 病史（2026-12-06 实测 px 0.2.467/0.2.468）：同一段
#   `if (args[N].type == PX_STR) {…} else { content = px_to_string(args[N]); }`
# 在 runtime.c 里逐字出现 5 次（write_file / write_file_opt / append_file /
# append_file_opt / write_at），PX_BYTES 全部落进 else ⇒ 写进占位符 "<bytes N>"：
#   write_file(p, bytes("XY"))            ⇒ 9 字节 3c627974657320323e（期望 2 字节 5859）
#   write_at(p, 4, bytes("XY"))           ⇒ ret=9、文件 13 字节（期望 ret=2、6 字节）
#   含 NUL 的 3 字节 00 ff 10             ⇒ 9 字节 ASCII，原始字节全丢
# 解释轨与编译轨逐字节一致（同一实现，不是轨间分叉）。
#
# 判据：
#   P1 px 可执行 · P2 fixture 存在
#   C1–C6  五入口 + 含 NUL 的二进制字节（原样写出）
#   C7–C10 控制组：str 原样 · int 文本化 · write_bytes 不变 · append(str) 不变
#   C11    编译轨同口径 + 两轨输出逐字节一致（--no-build 跳过）
#   C12    零误伤前提：仓内 write_*(…, bytes(…)) 调用点 = 0
#   N1     负控（默认跑）：修前件 pxc_vm 上 C1/C5/C6 必须红（判据有牙的前提自证）
#          --neg-skip 跳过（CI 用：修前件不在仓内）
# ============================================================
set -uo pipefail
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败" >&2; exit 2; }
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SELF_DIR/../.." && pwd)
PX=${PX:-$ROOT/tools/px}
NEGBIN=${NEGBIN:-/data/autodrive/20261207-D1088/pxi_prefix_m469.bin}   # 修前件 pxi（旧 runtime 解释器）
DO_BUILD=1; NEG=1
while [ $# -gt 0 ]; do
    case "$1" in
        --neg-skip) NEG=0 ;;
        --no-build) DO_BUILD=0 ;;
        --root) shift; ROOT=$1 ;;
        *) echo "未知参数：$1" >&2; exit 2 ;;
    esac
    shift          # M470 补：缺这一行 ⇒ 传任何开关时 $# 不减 ⇒ 死循环（100% CPU，实测卡死修链 4 分钟）
done
W=$(mktemp -d /tmp/m469io.XXXXXX) || exit 2
trap 'rm -rf "$W"' EXIT
pass=0; fail=0; red=""; nscan=0
ok(){ pass=$((pass+1)); echo "  PASS  $1"; }
no(){ fail=$((fail+1)); red="$red $1"; echo "  FAIL  $1（期望 $2，实际 $3）"; }
chk(){ if [ "$2" = "$3" ]; then ok "$1"; else no "$1" "$2" "$3"; fi; }
kv(){ sed -n "s/^$1= //p" "$2" | head -1; }

echo "── 前提 ──"
V=$("$PX" --version 2>&1 | head -1); nscan=$((nscan+1))
case "$V" in "px "*) ok "P1 px 可执行（$V）" ;; *) no "P1 px 可执行" "px <ver>" "$V" ;; esac
[ -f "$SELF_DIR/fixture.px" ] && { ok "P2 fixture 存在"; nscan=$((nscan+1)); } || { no "P2 fixture 存在" "存在" "缺失"; echo "M469-IO-BYTES-FAIL nscan=$nscan"; exit 1; }
sed "s|\\\$GATE_DIR|$W|g" "$SELF_DIR/fixture.px" > "$W/fixture.px"

run_fixture(){   # tools/px run（内部走 PXI_BIN）
    rm -f "$W"/*.bin
    "$PX" run "$W/fixture.px" > "$1" 2>&1
}
run_prefix(){    # 修前件 pxi：单参数 = 脚本（pxi 约定最后一个参数是脚本）
    rm -f "$W"/*.bin
    "$NEGBIN" "$W/fixture.px" > "$1" 2>&1
}

echo "── C1–C6 五入口 + 二进制 ──"
run_fixture "$W/out.txt"; RC=$?
chk "P3 解释轨 rc" "0" "$RC"
[ "$RC" = "0" ] || { echo "  ---- 输出 ----"; sed -n '1,12p' "$W/out.txt"; echo "M469-IO-BYTES-FAIL nscan=$nscan"; exit 1; }
O=$W/out.txt
for t in C1 C2 C3 C4 C5 C6; do nscan=$((nscan+1)); done
chk "C1 write_file(bytes) 长度"          "2"      "$(kv C1_SIZE "$O")"
chk "C1 write_file(bytes) 原始字节"      "5859"   "$(kv C1_RAW  "$O")"
chk "C2 write_file_opt(bytes) 长度"      "2"      "$(kv C2_SIZE "$O")"
chk "C2 write_file_opt(bytes) 原始字节"  "5859"   "$(kv C2_RAW  "$O")"
chk "C3 append_file(bytes)×2 长度"       "4"      "$(kv C3_SIZE "$O")"
chk "C3 append_file(bytes)×2 原始字节"   "58595859" "$(kv C3_RAW "$O")"
chk "C4 append_file_opt(bytes) 长度"     "2"      "$(kv C4_SIZE "$O")"
chk "C4 append_file_opt(bytes) 原始字节" "5859"   "$(kv C4_RAW  "$O")"
chk "C5 write_at(bytes) 返回值=字节数"   "2"      "$(kv C5_RET  "$O")"
chk "C5 write_at(bytes) 文件长度"        "6"      "$(kv C5_SIZE "$O")"
chk "C5 write_at(bytes) 空洞+原样"       "000000005859" "$(kv C5_RAW "$O")"
chk "C6 含 NUL bytes 长度"               "3"      "$(kv C6_SIZE "$O")"
chk "C6 含 NUL bytes 原始字节"           "00ff10" "$(kv C6_RAW  "$O")"

echo "── C7–C10 控制组（不得因修复而改变） ──"
for t in C7 C8 C9 C10; do nscan=$((nscan+1)); done
chk "C7 write_file(str) 长度"     "5"     "$(kv C7_SIZE "$O")"
chk "C7 write_file(str) 原始字节" "48454c4c4f" "$(kv C7_RAW "$O")"
case "$(kv C8_RC "$O")" in
    *R1002*) ok "C8 write_file(int) 响亮 R1002（M522 缺陷 1120：只收 str|bytes）";;
    *) no "C8 write_file(int) 响亮 R1002" "含 R1002" "$(kv C8_RC "$O")";;
esac
[ ! -f "$W/c8.bin" ] && ok "C8 int 被拒后未落盘" || no "C8 int 被拒后未落盘" "无 c8.bin" "有 c8.bin"
chk "C9 write_bytes 返回值"       "true"  "$(kv C9_OK  "$O")"
chk "C9 write_bytes 长度"         "3"     "$(kv C9_SIZE "$O")"
chk "C9 write_bytes 原始字节"     "00ff10" "$(kv C9_RAW "$O")"
chk "C10 append_file(str)×2 长度" "4"     "$(kv C10_SIZE "$O")"
chk "C10 append_file(str)×2 内容" "41424344" "$(kv C10_RAW "$O")"

if [ "$DO_BUILD" = "1" ]; then
    echo "── C11 编译轨同口径 ──"
    nscan=$((nscan+1))
    ( cd "$W" && PX_PXI="$ROOT/bootstrap/pxi" "$PX" build "$W/fixture.px" > "$W/build.log" 2>&1 )
    if [ -x "$W/build/fixture" ]; then
        rm -f "$W"/*.bin
        "$W/build/fixture" > "$W/out2.txt" 2>&1; RC2=$?
        chk "C11 编译轨 rc" "0" "$RC2"
        chk "C11 编译轨 C1 长度" "2" "$(kv C1_SIZE "$W/out2.txt")"
        chk "C11 编译轨 C1 字节" "5859" "$(kv C1_RAW "$W/out2.txt")"
        chk "C11 编译轨 C5 返回" "2" "$(kv C5_RET "$W/out2.txt")"
        chk "C11 编译轨 C6 字节" "00ff10" "$(kv C6_RAW "$W/out2.txt")"
        if diff "$O" "$W/out2.txt" > /dev/null 2>&1; then ok "C11 两轨输出逐字节一致"
        else no "C11 两轨输出逐字节一致" "一致" "不一致"; fi
    else
        no "C11 编译轨产物存在" "可执行" "$(tail -2 "$W/build.log" 2>/dev/null | tr '\n' ' ')"
    fi
else
    echo "  ⏭  C11 编译轨跳过（--no-build）"
fi

echo "── C12 零误伤前提 ──"
nscan=$((nscan+1))
grep -rn --include=*.px -E '(write_file|append_file|write_at|write_file_opt|append_file_opt)\([^)]*[^_]bytes(_concat|_zeros)?\(' "$ROOT" 2>/dev/null | grep -v 'bytes_to_str' | grep -v '/examples/m522_write_payload/' > "$W/callers.txt"
CNT=$(wc -l < "$W/callers.txt")
chk "C12 仓内 write_*(…, bytes(…)) 调用点" "0" "$CNT"
[ "$CNT" -gt 0 ] && sed -n '1,5p' "$W/callers.txt"

if [ "$NEG" = "1" ]; then
    echo "── N1 负控（修前件必须红 ⇒ 判据有牙） ──"
    if [ -x "$NEGBIN" ]; then
        nscan=$((nscan+1))
        run_prefix "$W/neg.txt"; NRC=$?
        NS1=$(kv C1_SIZE "$W/neg.txt"); NS5=$(kv C5_RET "$W/neg.txt"); NS6=$(kv C6_RAW "$W/neg.txt")
        if [ "$NRC" = "0" ] && [ "$NS1" = "9" ] && [ "$NS5" = "9" ] && [ "$NS6" = "3c627974657320333e" ]; then
            ok "N1 修前件 C1=9 字节 / C5 ret=9 / C6 串化 ⇒ C1–C6 有牙"
        else
            no "N1 修前件未复现旧行为" "C1=9,C5ret=9,C6串化" "rc=$NRC C1=$NS1 C5=$NS5 C6=$NS6"
        fi
    else
        no "N1 负控件缺失" "$NEGBIN" "不存在"
    fi
else
    echo "  ⏭  N1 负控跳过（--neg-skip）"
fi

echo
[ "$nscan" -le 0 ] && { echo "  FAIL 扫描面为 0 ⇒ 判红"; echo "M469-IO-BYTES-FAIL nscan=0"; exit 1; }
echo "  nscan=$nscan · pass=$pass · fails=$fail"
if [ "$fail" = 0 ]; then echo "M469-IO-BYTES-OK nscan=$nscan"; exit 0; fi
echo "M469-IO-BYTES-FAIL nscan=$nscan fails=$fail · 红：$red"; exit 1
