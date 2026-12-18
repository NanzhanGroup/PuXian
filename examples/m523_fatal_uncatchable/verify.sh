#!/usr/bin/env bash
# ============================================================
# m523_fatal_uncatchable —— 缺陷 1081：R2xxx 被 try 捕获 / VM 栈溢出挂死
# ------------------------------------------------------------
# 病史（修前 0.2.522）：
#   A 面：`try { assert(false) } catch e { ... }` 被捕获、打印 caught、rc=0（文档 ERROR_CODES §2.2 说不可捕获）
#   B 面：无限递归 —— 解释轨 R2003（M508 已修）；VM 轨挂死（8s 超时 rc=124）
# 修法（M523）：
#   A runtime.c px_error 先格式化消息，R2 前缀 ⇒ 跳过 try 帧（打印 + exit(1)）；
#     解释轨 TryCatch 遇 i_err_is_fatal 原样上抛。
#   B runtime/vm.c vm_frame_push 加帧深上限 30000 ⇒ R2003（与解释轨 PX_MAX_CALL_DEPTH 同值）。
# 判据：C1 try assert ⇒ 不被捕获（rc≠0 · R2001 · 无 caught）· C2 try panic 同 ·
#       C3 正控：R1003 仍可捕获（不得误伤）· C4 递归两轨 R2003（VM 不超时）· C5 未捕获 assert 不变。
# 用法：bash examples/m523_fatal_uncatchable/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
TMP=$(mktemp -d /tmp/m523fatal.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }
has() { case "$1" in *"$2"*) return 0;; *) return 1;; esac; }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P0 二进制：$V" ;; *) bad "P0 不可用：$V"; exit 3 ;; esac

cat > "$TMP/ta.px" <<'PXEOF'
def main():
    try:
        assert(false, "a")
    catch e:
        print("caught:" + str(e))
    print("end")
main()
PXEOF
cat > "$TMP/tp.px" <<'PXEOF'
def main():
    try:
        panic("boom")
    catch e:
        print("caught:" + str(e))
    print("end")
main()
PXEOF
cat > "$TMP/tidx.px" <<'PXEOF'
def main():
    try:
        let a = [1]
        print(a[5])
    catch e:
        print("caught idx")
    print("end")
main()
PXEOF
cat > "$TMP/rec.px" <<'PXEOF'
def rec(n: int) -> int:
    return rec(n + 1)
def main():
    print(str(rec(0)))
main()
PXEOF

for t in ta tp; do
    "$PX" run "$TMP/$t.px" > "$TMP/$t.log" 2>&1; r=$?
    if [ "$r" != 0 ] && has "$(cat "$TMP/$t.log")" "R2001" \
       && ! has "$(cat "$TMP/$t.log")" "caught" && ! grep -q '^end$' "$TMP/$t.log"; then
        ok "C interp $t：rc=$r + R2001 且未被 catch 捕获"
    else
        bad "C interp $t 被捕获或未 R2001（rc=$r out=$(head -c 200 "$TMP/$t.log")）"
    fi
done

"$PX" run "$TMP/tidx.px" > "$TMP/tidx.log" 2>&1; r=$?
[ "$r" = 0 ] && has "$(cat "$TMP/tidx.log")" "caught idx" && has "$(cat "$TMP/tidx.log")" "end" \
  && ok "C3 正控：R1003 仍可被 try 捕获（未误伤）" \
  || bad "C3 正控被误伤（rc=$r out=$(head -c 200 "$TMP/tidx.log")）"

# VM 轨（px build 默认 = VM）的两条 fatal 面
rm -rf "$TMP/build"
"$PX" build "$TMP/ta.px" > "$TMP/ta_b.log" 2>&1 && [ -x "$TMP/build/ta" ] || bad "VM build ta 失败：$(head -c 120 "$TMP/ta_b.log")"
if [ -x "$TMP/build/ta" ]; then
    timeout 20 "$TMP/build/ta" > "$TMP/ta_vm.log" 2>&1; r=$?
    if [ "$r" != 0 ] && has "$(cat "$TMP/ta_vm.log")" "R2001" && ! has "$(cat "$TMP/ta_vm.log")" "caught"; then
        ok "C1b VM 轨 try assert：rc=$r + R2001 未被捕获"
    else
        bad "C1b VM 轨 try assert 被捕获（rc=$r out=$(head -c 200 "$TMP/ta_vm.log")）"
    fi
fi

"$PX" run "$TMP/rec.px" > "$TMP/rec_i.log" 2>&1; r=$?
[ "$r" != 0 ] && has "$(cat "$TMP/rec_i.log")" "R2003" \
  && ok "C4a 解释轨递归 ⇒ R2003" \
  || bad "C4a 解释轨递归未 R2003（rc=$r out=$(head -c 160 "$TMP/rec_i.log")）"

rm -rf "$TMP/build"
"$PX" build "$TMP/rec.px" > "$TMP/rec_b.log" 2>&1
if [ -x "$TMP/build/rec" ]; then
    t0=$(date +%s)
    timeout 60 "$TMP/build/rec" > "$TMP/rec_vm.log" 2>&1; r=$?
    t1=$(date +%s); dt=$((t1 - t0))
    if [ "$r" != 124 ] && [ "$r" != 0 ] && has "$(cat "$TMP/rec_vm.log")" "R2003" && [ "$dt" -lt 50 ]; then
        ok "C4b VM 轨递归 ⇒ R2003（rc=$r 耗时 ${dt}s，不挂死）"
    else
        bad "C4b VM 轨递归仍挂死/无 R2003（rc=$r 耗时 ${dt}s out=$(head -c 160 "$TMP/rec_vm.log")）"
    fi
else
    bad "C4b 递归夹具 build 失败：$(head -c 120 "$TMP/rec_b.log")"
fi

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M523-FATAL-UNCATABLE-OK"; exit 0; }
echo "M523-FATAL-UNCATABLE-RED"; exit 1
