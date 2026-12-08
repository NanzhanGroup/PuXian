#!/usr/bin/env bash
# ============================================================
# m475_num_silent —— 数值面「静默错答案」两条（D1117 / D1118 · M475）
# ------------------------------------------------------------
# D1117 bit_length(负数) 恒 0（0.2.472/0.2.473 实测）
#   病根 runtime.c bi_bit_length：`if (n <= 0) return px_int(0)`。
#   ⇒ bit_length(-1) 与 bit_length(0) 同为 0（0 与「值就是 0」不可区分）。
#   契约锚点：**同一按位域**的 bit_count(-1) 一直是 64，而且
#     examples/m22_bitwise_data.px:34 自己断言了 `bit_count(-1) == 64`
#     ⇒ 同域两条口径打架；Go 的 bits.Len64(uint64(-1)) 也是 64。
# D1118 abs(INT64_MIN) 返回负数（0.2.472/0.2.473 实测）
#   病根 runtime.c bi_abs：`a.as.i < 0 ? -a.as.i : a.as.i`（-INT64_MIN 不可表示，UB）。
#   ⇒ **绝对值函数给出负值**，是最坏形状的静默错答案。
#   同族口径：int(1e19) ⇒ R1003（超出可表示范围就响亮）。
# 判据：
#   C0 前提：px 可执行
#   C1 同域锚点：bit_count(-1)=64（证明「负数按 uint64 位模式」是本仓已写下的口径）
#   C2 缺陷面：bit_length(-1) 不得与 bit_length(0) 同值
#   C3 缺陷面：bit_length(-256)=64（高位为 1）
#   C4 正控：bit_length(0/1/1024) = 0/1/11（m22 已断言，不许误伤）
#   C5 缺陷面：abs(INT64_MIN) 不得返回负数
#   C6 正控：abs(-100)=100 · abs(INT64_MAX) 原样
#   C7 编译轨同形（px build --c）：C2/C5 两条在编译轨同样成立
# ============================================================
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
. "$ROOT/selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
# PX_OVERRIDE 只用于**负控**：把门指向上一版发布件（如 /usr/bin/px 0.2.473）验证门会红。
#   门在链里跑时不设该变量 ⇒ 永远用仓内 tools/px。
PX="${PX_OVERRIDE:-$ROOT/tools/px}"
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
pass=0; fail=0
ok(){ echo "PASS $*"; pass=$((pass+1)); }
no(){ echo "FAIL $*"; fail=$((fail+1)); }
run1(){ timeout 30 "$PX" run "$1" 2>&1; }

"$PX" --version >/dev/null 2>&1 && ok "C0 px 可执行" || no "C0 px 不可执行"

printf 'print(bit_count(-1))\n' > "$T/a1.px"
out=$(run1 "$T/a1.px" | tail -1)
[ "$out" = "64" ] && ok "C1 同域锚点 bit_count(-1)=64" || no "C1 锚点缺失：$out"

printf 'print(str(bit_length(-1)) + "/" + str(bit_length(0)))\n' > "$T/a2.px"
out=$(run1 "$T/a2.px" | tail -1)
if [ "$out" = "64/0" ]; then ok "C2 bit_length(-1)=64 且 bit_length(0)=0（可区分）"
elif [ "$out" = "0/0" ]; then no "C2 bit_length(-1) 与 bit_length(0) 同为 0（静默错答案）"
else no "C2 未知结局：$out"; fi

printf 'print(bit_length(-256))\n' > "$T/a3.px"
out=$(run1 "$T/a3.px" | tail -1)
[ "$out" = "64" ] && ok "C3 bit_length(-256)=64" || no "C3 bit_length(-256) ⇒ $out"

printf 'print(str(bit_length(0)) + "/" + str(bit_length(1)) + "/" + str(bit_length(1024)))\n' > "$T/a4.px"
out=$(run1 "$T/a4.px" | tail -1)
[ "$out" = "0/1/11" ] && ok "C4 正控 0/1/11 不变" || no "C4 正控被破：$out"

printf 'try:\n    print(str(abs(0 - 9223372036854775807 - 1)))\ncatch e:\n    print("ERR:" + e)\n' > "$T/a5.px"
out=$(run1 "$T/a5.px" | tail -2)
if echo "$out" | grep -q "^-9223372036854775808"; then no "C5 abs(INT64_MIN) 返回负数（静默回绕）"
elif echo "$out" | grep -q "R1003"; then ok "C5 abs(INT64_MIN) 响亮 R1003"
else no "C5 未知结局：$out"; fi

printf 'print(str(abs(0 - 100)) + "/" + str(abs(9223372036854775807)))\n' > "$T/a6.px"
out=$(run1 "$T/a6.px" | tail -1)
[ "$out" = "100/9223372036854775807" ] && ok "C6 正控 abs 常规路径不变" || no "C6 正控被破：$out"

# C7 编译轨（C 轨）：同一份源同时验 C2 + C5
cat > "$T/c1.px" <<'PXEOF'
print(str(bit_length(-1)) + "/" + str(bit_length(0)))
try:
    print(str(abs(0 - 9223372036854775807 - 1)))
catch e:
    print("ERR:" + e)
PXEOF
if timeout 180 "$PX" build --c "$T/c1.px" > "$T/build.log" 2>&1; then
  BIN="$T/build/c1"
  [ -x "$BIN" ] || BIN=$(find "$T" -maxdepth 3 -type f -name c1 -perm -u+x | head -1)
  if [ -n "$BIN" ] && [ -x "$BIN" ]; then
    out=$(timeout 30 "$BIN" 2>&1)
    l1=$(echo "$out" | head -1); l2=$(echo "$out" | tail -1)
    if [ "$l1" = "64/0" ] && ! echo "$l2" | grep -q "^-9223372036854775808"; then
      ok "C7 编译轨同形（bit_length 64/0 · abs 不回绕）"
    else
      no "C7 编译轨分叉：$l1 / $l2"
    fi
  else
    no "C7 编译轨产物未生成（见 $T/build.log）"
  fi
else
  no "C7 编译轨构建失败：$(tail -3 "$T/build.log")"
fi

echo "---- m475_num_silent: PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ]
