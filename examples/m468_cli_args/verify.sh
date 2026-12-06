#!/usr/bin/env bash
# ============================================================
# M468 · 命令行参数面（缺陷 1072：选项写在文件名之后被静默丢弃）
# ------------------------------------------------------------
# 病史（2026-12-06 实测 px 0.2.466）：
#   A `px build app.px --target x86_64-windows` ⇒ 参数解析循环遇到非选项 break，
#     其后的 --target 没人读 ⇒ rc=0、零提示、产出 **Linux ELF**（用户以为拿到 exe）
#     （直接证据：同命令把 --print-plan 放在末位，一行 plan 都不打；放前面则打 8 行）
#   B `px build app.px -o out` ⇒ 静默；C `px run --bogus app.px` ⇒ 把选项当脚本名，
#     拖到运行期报「运行时错误 [main 行328]: io: 读取文件失败 --bogus」（泄漏内部位置）
#   D 文件不存在：build「错误: 无法读取文件」/ run「运行时错误 [main 行328]…」不一致
#   E `px build --cc`（缺值）⇒ stderr = `./tools/px: line 1038: $2: unbound variable`（泄漏脚本行号）
#
# 本门在**桩环境**里判参数解析（不编译、秒级）：
#   bootstrap/* 全部替换成 `echo args; exit 0` 的桩 ⇒ 只有 tools/px 自己的解析逻辑被被测到。
#   为什么不用真编译：缺陷就在解析面；真编译会把判据拖到 gcc/库布局上（M415 教训：环境事实不是判据）。
#
# 判据：
#   P1 前提：被测 tools/px 含修复标记（否则后面测的是旧件）
#   C1 尾随 --target ⇒ rc≠0 ∧ 含「无法识别的参数」 ∧ 不产出产物
#   C2 尾随多参数 ⇒ 消息指名全部（-o out --lto）
#   C3 选项在前 ⇒ 仍被消费（--target x86_64-windows ⇒ 命中目标专属诊断，而非「无法识别的参数」）
#   C4 run 未知选项 ⇒ rc=2 ∧「未知选项」∧ 不含「运行时错误」
#   C5 run 程序参数透传不变（a b 在 file 之前到达解释器）
#   C6 文件不存在：build / run 措辞逐字节一致
#   C7 run -- f.px 与 run --fast f.px 正常（边界不误伤）
#   C9 五个取值选项缺值 ⇒ rc=2 ∧「缺少参数值」∧ 不含 unbound variable
#   C8 负控（--selftest）：把 C1 的守卫打桩回 `*) break ;;` ⇒ C1 必须不再报「无法识别的参数」
# 扫描面：nscan 显式打印，为 0 判红。
# ============================================================
set -uo pipefail
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败" >&2; exit 2; }
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SELF_DIR/../.." && pwd)
SELFTEST=0
while [ $# -gt 0 ]; do
    case "$1" in
        --selftest) SELFTEST=1 ;;
        --root) shift; ROOT=$1 ;;
        *) echo "未知参数：$1" >&2; exit 2 ;;
    esac
    shift
done
PXSRC="$ROOT/tools/px"
fails=0; nscan=0
ok(){ echo "  PASS  $*"; }
bad(){ echo "  FAIL  $*"; fails=$((fails+1)); }
say(){ echo "── $*"; }

[ -f "$PXSRC" ] || { echo "❌ 找不到 $PXSRC" >&2; exit 2; }

# ── 桩环境 ──
mkstub(){
    local d=$1 px=$2
    rm -rf "$d"; mkdir -p "$d/tools" "$d/bootstrap" "$d/runtime" "$d/stdlib"
    cp "$px" "$d/tools/px"; chmod +x "$d/tools/px"
    local b
    for b in pxc pxi pxc_vm pxl pxpar pxfmt pxlint pxdoc pxtest pxbench pxlsp pxcheck pxmcp pxvm; do
        printf '#!/bin/bash\nprintf "[STUB %s] %%s\\n" "$*"\nexit 0\n' "$b" > "$d/bootstrap/$b"
        chmod +x "$d/bootstrap/$b"
    done
    printf 'def main() -> int:\n    print("hi")\n    return 0\n' > "$d/app.px"
}
# run_case <dir> <期望> <args...>：把 rc / out / err 落到全局变量
RC=0; OUT=""; ERR=""
run_case(){ local d=$1; shift; ( cd "$d" && timeout 15 ./tools/px "$@" ) >"$d/.o" 2>"$d/.e"; RC=$?; OUT=$(cat "$d/.o"); ERR=$(cat "$d/.e"); }
tally(){ nscan=$((nscan+1)); }

# ── P1 前提 ──
tally
if grep -q "无法识别的参数（选项必须写在文件名之前）" "$PXSRC" && grep -q "缺少参数值" "$PXSRC"; then
    ok "P1 前提：被测 tools/px 含修复标记"
else
    bad "P1 前提不成立：tools/px 不含修复标记 ⇒ 判据测的是旧件"
    echo "M468-CLI-ARGS-FAIL nscan=$nscan fails=$fails（前提不成立，立即终止）"
    exit 1
fi

T=$(mktemp -d /tmp/m468cli.XXXXXX); trap 'rm -rf "$T"' EXIT
mkstub "$T/good" "$PXSRC"

if [ "$SELFTEST" = 1 ]; then
    say "[自检] C8 负控：把 C1 守卫打桩回旧行为"
    mkstub "$T/stub" "$PXSRC"
    # 把「shift + if [ $# -gt 0 ]」整段还原成静默丢弃
    python3 - "$T/stub/tools/px" <<'PY'
import re,sys
p=sys.argv[1]; s=open(p).read()
s2=re.sub(r"\n    shift\n    if \[ \$# -gt 0 \]; then\n(?:.*\n)*?    fi\n", "\n", s, count=1)
open(p,'w').write(s2)
print("stubbed" if s2!=s else "NOCHANGE")
PY
    run_case "$T/stub" build app.px --target x86_64-windows
    tally
    # 桩环境里任何 build 都会在库检查处失败（rc=1），所以「旧行为」的判据不是 rc=0，
    # 而是**诊断消失**：尾随参数被静默丢弃 ⇒ 既不报「无法识别的参数」，也不进入目标折叠。
    if ! printf '%s' "$ERR" | grep -q "无法识别的参数" \
       && ! printf '%s' "$ERR" | grep -q "缺目标架构静态库"; then
        ok "C8 负控：桩掉守卫后尾随 --target 又被静默丢弃（诊断消失）⇒ C1 有牙"
    else
        bad "C8 负控失败：桩掉守卫后仍见到参数生效痕迹 ⇒ C1 测的不是这个守卫（err=$(printf '%s' "$ERR" | head -1)）"
    fi
    echo
    if [ "$fails" = 0 ]; then echo "M468-CLI-ARGS-SELFTEST-OK nscan=$nscan"; exit 0; fi
    echo "M468-CLI-ARGS-SELFTEST-FAIL nscan=$nscan fails=$fails"; exit 1
fi

say "[1] C1 尾随 --target（缺陷主体）"
run_case "$T/good" build app.px --target x86_64-windows; tally
if [ "$RC" != 0 ] && printf '%s' "$ERR" | grep -q "无法识别的参数" && printf '%s' "$ERR" | grep -q -- "--target x86_64-windows" \
   && [ ! -e "$T/good/build/app" ]; then
    ok "C1 rc=$RC · 指名 --target x86_64-windows · 无产物"
else
    bad "C1 rc=$RC（应≠0）· err=$(printf '%s' "$ERR" | head -1) · 产物=$([ -e "$T/good/build/app" ] && echo 有 || echo 无)"
fi

say "[2] C2 尾随多参数"
run_case "$T/good" build app.px -o out --lto; tally
if [ "$RC" != 0 ] && printf '%s' "$ERR" | grep -q -- "-o out --lto"; then
    ok "C2 消息含全部尾随参数"
else
    bad "C2 rc=$RC · err=$(printf '%s' "$ERR" | head -1)"
fi

say "[3] C3 选项在前不误伤"
run_case "$T/good" build --target x86_64-windows app.px; tally
if ! printf '%s' "$ERR" | grep -q "无法识别的参数" && printf '%s' "$ERR" | grep -qE "缺目标架构静态库|--target x86_64-windows"; then
    ok "C3 选项被消费（命中目标面诊断，未被当成尾随参数）"
else
    bad "C3 选项在前却被当尾随参数 / 未进入目标折叠：$(printf '%s' "$ERR" | head -1)"
fi

say "[4] C4 run 未知选项"
run_case "$T/good" run --bogus app.px; tally
if [ "$RC" = 2 ] && printf '%s' "$ERR" | grep -q "未知选项" && ! printf '%s' "$ERR" | grep -q "运行时错误"; then
    ok "C4 rc=2 · 未知选项 · 不泄漏内部位置"
else
    bad "C4 rc=$RC（应 2）· err=$(printf '%s' "$ERR" | head -1)"
fi

say "[5] C5 run 程序参数透传"
run_case "$T/good" run app.px a b; tally
if printf '%s' "$OUT" | grep -q "a b app.px"; then
    ok "C5 程序参数 a b 透传、file 仍在末位"
else
    bad "C5 透传形状变了：out=$(printf '%s' "$OUT" | head -1)"
fi

say "[6] C6 文件不存在措辞一致"
run_case "$T/good" run nope.px; R1=$RC; E1="$ERR"; tally
run_case "$T/good" build nope.px; R2=$RC; E2="$ERR"; tally
if [ "$R1" = 1 ] && [ "$R2" = 1 ] && [ "$E1" = "$E2" ] && printf '%s' "$E1" | grep -q "^错误: 无法读取文件 nope.px$"; then
    ok "C6 build / run 逐字节一致：$E1"
else
    bad "C6 不一致：run(rc=$R1)='$E1' vs build(rc=$R2)='$E2'"
fi

say "[7] C7 边界：-- 与 --fast"
run_case "$T/good" run -- app.px; tally
if [ "$RC" = 0 ] && printf '%s' "$OUT" | grep -q "app.px"; then ok "C7a run -- f.px 正常"; else bad "C7a run -- f.px rc=$RC"; fi
run_case "$T/good" run --fast app.px; tally
if printf '%s%s' "$OUT" "$ERR" | grep -q "px run --fast"; then ok "C7b run --fast 仍走 fast 轨"; else bad "C7b --fast 未被识别（out+err 均无 fast 轨迹）"; fi

say "[8] C9 取值选项缺值"
for opt in --cc --target --mbedtls-lib --sqlite-obj --zlib-lib; do
    run_case "$T/good" build "$opt"; tally
    if [ "$RC" = 2 ] && printf '%s' "$ERR" | grep -q "缺少参数值" && ! printf '%s' "$ERR" | grep -q "unbound variable"; then
        ok "C9 $opt ⇒ rc=2「缺少参数值」"
    else
        bad "C9 $opt ⇒ rc=$RC err=$(printf '%s' "$ERR" | head -1)"
    fi
done

echo
say "[9] 扫描面"
if [ "$nscan" -le 0 ]; then
    echo "  FAIL 扫描面为 0 ⇒ 判红（「没东西可扫」不等于「没问题」）"
    echo "M468-CLI-ARGS-FAIL nscan=0 fails=$((fails+1))"; exit 1
fi
echo "  nscan=$nscan（断言数）· fails=$fails"
if [ "$fails" = 0 ]; then echo "M468-CLI-ARGS-OK nscan=$nscan"; exit 0; fi
echo "M468-CLI-ARGS-FAIL nscan=$nscan fails=$fails"; exit 1
