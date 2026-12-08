#!/usr/bin/env bash
# ============================================================
# m475_bytes_silent —— bytes 面「静默错答案」两条（D1119 / D1133 · M475）
# ------------------------------------------------------------
# D1119 int_to_bytes 值域越界静默返回 null（0.2.472/0.2.473 实测）
#   int_to_bytes(70000,2) / (256,1) / (-1,1) / (128,1,signed) 全给 null。
#   同文件的反函数 bytes_to_int 早在 M201 就从「静默 null」改成 R1003，注释原文：
#     「null 会流到下游，报的是'无法比较 null 与 int'，**指不到越界点**」
#   ⇒ 同一条理由、同一个文件，只修了反函数那一侧。
#   下游实证（修前）：write_bytes(p, int_to_bytes(70000,2)) 返回 true，文件写 ASCII "null"。
# D1133 bytes_find 把 needle 静默 str() 串化（同族第三入口）
#   bytes_find(bytes("a5c"), 5) => 1（"5" 命中）· (…, null) => 1（凭空搜 "null" 四字节）。
#   域内口径对照：bytes_get(bytes("abc"), "x") ⇒ R1002（索引必须是整数）。
# 判据：
#   C0 前提：px 可执行
#   C1 同族锚点：bytes_to_int 长度越界已是 R1003（证明「越界要响亮」是本仓口径）
#   C2 缺陷面：int_to_bytes(70000,2) 不得静默给 null
#   C3 缺陷面：int_to_bytes(256,1) / (-1,1) / (128,1,signed) 同上
#   C4 正控：合法区四条逐字节不变（ff / fffb / 00 / 00011170）
#   C5 缺陷面：bytes_find(…, null) 不得返回下标
#   C6 缺陷面：bytes_find(…, 5) 不得返回下标
#   C7 正控：bytes_find 的 str/bytes needle 与未命中仍是 1/1/null
#   C8 两轨：编译轨同形（int_to_bytes 越界 + bytes_find 非文本 needle）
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

printf 'try:\n    print(str(bytes_to_int(bytes_zeros(9))))\ncatch e:\n    print("ERR:" + e)\n' > "$T/b0.px"
out=$(run1 "$T/b0.px" | tail -2)
if echo "$out" | grep -q "R1003"; then ok "C1 同族锚点：bytes_to_int 越界 = R1003"
else no "C1 锚点缺失：$out"; fi

printf 'try:\n    print(str(int_to_bytes(70000, 2)))\ncatch e:\n    print("ERR:" + e)\n' > "$T/b2.px"
out=$(run1 "$T/b2.px" | tail -2)
if echo "$out" | grep -q "null"; then no "C2 int_to_bytes(70000,2) 静默给 null"
elif echo "$out" | grep -q "R1003"; then ok "C2 int_to_bytes(70000,2) 响亮 R1003"
else no "C2 未知结局：$out"; fi

cat > "$T/b3.px" <<'PXEOF'
try:
    print(str(int_to_bytes(256, 1)))
catch e:
    print("ERR:" + e)
try:
    print(str(int_to_bytes(0 - 1, 1)))
catch e:
    print("ERR:" + e)
try:
    print(str(int_to_bytes(128, 1, "big", true)))
catch e:
    print("ERR:" + e)
PXEOF
out=$(run1 "$T/b3.px")
n_null=$(echo "$out" | grep -c "^null$")
n_err=$(echo "$out" | grep -c "R1003")
if [ "$n_null" -gt 0 ]; then no "C3 仍有 $n_null 条静默 null（256/1 · -1/1 · 128/1 signed）"
elif [ "$n_err" -eq 3 ]; then ok "C3 三条越界全部 R1003"
else no "C3 期望 3 条 R1003，实得 $n_err（$out）"; fi

cat > "$T/b4.px" <<'PXEOF'
print(bytes_to_hex(int_to_bytes(255, 1)))
print(bytes_to_hex(int_to_bytes(0 - 5, 2, "big", true)))
print(bytes_to_hex(int_to_bytes(0, 1)))
print(bytes_to_hex(int_to_bytes(70000, 4)))
PXEOF
out=$(run1 "$T/b4.px" | tr '\n' ' ')
[ "$out" = "ff fffb 00 00011170 " ] && ok "C4 正控合法区四条逐字节不变" || no "C4 正控被破：$out"

printf 'try:\n    print(str(bytes_find(bytes("anull"), null)))\ncatch e:\n    print("ERR:" + e)\n' > "$T/b5.px"
out=$(run1 "$T/b5.px" | tail -2)
if echo "$out" | grep -qx "1"; then no "C5 bytes_find(…, null) 返回 1（凭空搜 \"null\" 四字节）"
elif echo "$out" | grep -q "R1002"; then ok "C5 bytes_find(…, null) 响亮 R1002"
else no "C5 未知结局：$out"; fi

printf 'try:\n    print(str(bytes_find(bytes("a5c"), 5)))\ncatch e:\n    print("ERR:" + e)\n' > "$T/b6.px"
out=$(run1 "$T/b6.px" | tail -2)
if echo "$out" | grep -qx "1"; then no "C6 bytes_find(…, 5) 返回 1（"5" 被当字节拼进去）"
elif echo "$out" | grep -q "R1002"; then ok "C6 bytes_find 非文本 needle（5）响亮 R1002"
else no "C6 未知结局：$out"; fi

printf 'print(str(bytes_find(bytes("abc"), "b")) + "/" + str(bytes_find(bytes("abc"), bytes("bc"))) + "/" + str(bytes_find(bytes("abc"), "z")))\n' > "$T/b7.px"
out=$(run1 "$T/b7.px" | tail -1)
[ "$out" = "1/1/null" ] && ok "C7 正控 str/bytes needle 与未命中不变" || no "C7 正控被破：$out"

cat > "$T/b8.px" <<'PXEOF'
try:
    print(str(int_to_bytes(70000, 2)))
catch e:
    print("ERR:" + e)
try:
    print(str(bytes_find(bytes("a5c"), 5)))
catch e:
    print("ERR:" + e)
PXEOF
if timeout 180 "$PX" build --c "$T/b8.px" > "$T/build.log" 2>&1; then
  BIN="$T/build/b8"
  [ -x "$BIN" ] || BIN=$(find "$T" -maxdepth 3 -type f -name b8 -perm -u+x | head -1)
  if [ -n "$BIN" ] && [ -x "$BIN" ]; then
    out=$(timeout 30 "$BIN" 2>&1)
    n_err=$(echo "$out" | grep -c "R1003\|R1002")
    if echo "$out" | grep -q "null"; then no "C8 编译轨仍有静默 null：$out"
    elif [ "$n_err" -ge 2 ]; then ok "C8 编译轨同形（两条都响亮）"
    else no "C8 编译轨结局异常：$out"; fi
  else
    no "C8 编译轨产物未生成（见 $T/build.log）"
  fi
else
  no "C8 编译轨构建失败：$(tail -3 "$T/build.log")"
fi

echo "---- m475_bytes_silent: PASS=$pass FAIL=$fail"
[ "$fail" -eq 0 ]
