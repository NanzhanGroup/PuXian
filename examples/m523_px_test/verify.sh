#!/usr/bin/env bash
# ============================================================
# m523_px_test —— 缺陷 1075：px test 返回值被丢 / 单测无超时
# ------------------------------------------------------------
# 病史（修前 0.2.522）：`def test_x() -> int: return 2` ⇒ [PASS] rc=0（返回值被丢弃）；
#   死循环用例把 px test 永久挂住（无诊断）。
# 修法（M523）：tools/pxtest.px
#   A 返回值传播：有返回类型（-> T）或体内有 `return <expr>` ⇒ 生成 exit(name())；
#   B 超时：runtime 新增 os_wait_timeout(pid, ms)（超时 SIGKILL → 返回 -9）；
#     pxtest 默认 300000 ms，PXTEST_TIMEOUT_MS 覆盖 → [TIMEOUT] 且计入失败。
# 判据：C1 ret2 ⇒ FAIL rc=1 · C2 ret0/void ⇒ PASS · C3 assert 失败仍 FAIL ·
#       C4 死循环 ⇒ [TIMEOUT] + rc=1 + 总耗时 < 12s · C5 混合三用例汇总 1/3 ·
#       C6 void 测试不误伤 · S1 静态守卫（生成行 exit( / [TIMEOUT] 在位）。
# 用法：bash examples/m523_px_test/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
TMP=$(mktemp -d /tmp/m523pxtest.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }
has() { case "$1" in *"$2"*) return 0;; *) return 1;; esac; }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P0 二进制：$V" ;; *) bad "P0 不可用：$V"; exit 3 ;; esac

cat > "$TMP/suite.px" <<'PXEOF'
def test_ret2() -> int:
    return 2
def test_ret0() -> int:
    return 0
def test_void():
    assert(1 + 1 == 2, "ok")
def test_boom() -> int:
    let a = [1]
    print(a[9])
    return 0
PXEOF
cat > "$TMP/hang.px" <<'PXEOF'
def test_hang() -> int:
    var i = 0
    while true:
        i = i + 1
    return 0
PXEOF
cat > "$TMP/mix.px" <<'PXEOF'
def test_ok():
    assert(true, "ok")
def test_ret2() -> int:
    return 2
def test_hang():
    var i = 0
    while true:
        i = i + 1
PXEOF

"$PX" test "$TMP/suite.px" > "$TMP/s.log" 2>&1; r=$?
[ "$r" = 1 ] && has "$(cat "$TMP/s.log")" "[FAIL] test_ret2" \
  && ok "C1 return 2 ⇒ [FAIL] test_ret2 + rc=1" \
  || bad "C1 return 2 仍被 PASS（rc=$r out=$(head -c 200 "$TMP/s.log")）"
has "$(cat "$TMP/s.log")" "[PASS] test_ret0" && ok "C2 return 0 ⇒ [PASS]" || bad "C2 return 0 未 PASS"
has "$(cat "$TMP/s.log")" "[PASS] test_void" && ok "C6 无返回值测试仍 PASS（不误伤）" || bad "C6 void 测试被误伤"
has "$(cat "$TMP/s.log")" "[FAIL] test_boom" && ok "C3 assert/运行时错误仍 FAIL" || bad "C3 test_boom 未 FAIL"

t0=$(date +%s%N)
PXTEST_TIMEOUT_MS=1200 "$PX" test "$TMP/hang.px" > "$TMP/h.log" 2>&1; r=$?
t1=$(date +%s%N); ms=$(( (t1 - t0) / 1000000 ))
if [ "$r" != 0 ] && has "$(cat "$TMP/h.log")" "[TIMEOUT] test_hang" && [ "$ms" -lt 12000 ]; then
    ok "C4 死循环 ⇒ [TIMEOUT] rc=$r 总耗时 ${ms}ms < 12000"
else
    bad "C4 超时判据失败（rc=$r 耗时 ${ms}ms out=$(head -c 160 "$TMP/h.log")）"
fi

PXTEST_TIMEOUT_MS=1200 "$PX" test "$TMP/mix.px" > "$TMP/m.log" 2>&1; r=$?
if [ "$r" != 0 ] && has "$(cat "$TMP/m.log")" "1/3 通过" \
   && has "$(cat "$TMP/m.log")" "test_ok" && has "$(cat "$TMP/m.log")" "test_ret2" \
   && has "$(cat "$TMP/m.log")" "test_hang"; then
    ok "C5 混合三用例：汇总 1/3 通过且三条都在输出里"
else
    bad "C5 混合用例汇总不符（rc=$r out=$(head -c 240 "$TMP/m.log")）"
fi

echo "── 静态守卫 ──"
grep -q 'exit(" + name + "())' "$ROOT/tools/pxtest.px" \
  && ok "S1 pxtest.px 生成 exit(...) 在位" || bad "S1 pxtest 无 exit 传播"
grep -q 'TIMEOUT' "$ROOT/tools/pxtest.px" >/dev/null 2>&1 \
  && ok "S2 pxtest.px [TIMEOUT] 在位" || bad "S2 pxtest 无 TIMEOUT 诊断"
grep -q 'os_wait_timeout' "$ROOT/runtime/runtime.c" >/dev/null 2>&1 \
  && ok "S3 runtime.c os_wait_timeout 在位" || bad "S3 runtime 无 os_wait_timeout"

# C7 · M523 补2：os_wait_timeout 的 .px 冒烟（native 覆盖面台账 m250 要求存在 .px 语料）
"$PX" run "$ROOT/examples/m523_px_test/surface_os_wait_timeout.px" > "$TMP/owt.log" 2>&1; r=$?
if [ "$r" = 0 ] && grep -q 'wait_timeout=-9' "$TMP/owt.log"; then
    ok "C7 os_wait_timeout 冒烟：200ms 超时 ⇒ SIGKILL 返回 -9"
else
    bad "C7 os_wait_timeout 冒烟失败（rc=$r out=$(head -c 160 "$TMP/owt.log")）"
fi

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M523-PX-TEST-OK"; exit 0; }
echo "M523-PX-TEST-RED"; exit 1
