#!/usr/bin/env bash
# ============================================================
# m520_read_at —— read_at 偏移越过文件末尾必须响亮（缺陷 1102 · M520）
# ------------------------------------------------------------
# 病史（修前 px 0.2.519 实测，夹具 5 字节 ABCDE）：
#   read_at(p, 1000, 10) ⇒ rc=0 · ""（静默空串 —— remain 被夹成 0 ⇒ want=0）
#   read_at(p, 5, 10)    ⇒ rc=0 · ""（正好 EOF）
# 口径（D1102 PROPOSAL §4 · 按 ERROR_CODES:77 环境族：不带 R 码、带域前缀）：
#   ① offset > file_size        ⇒ 响亮 `io: 读取越界 <path>: 偏移 <n> 超出文件末尾 <size>`
#   ② offset == file_size / 部分越界 ⇒ 照旧截断返回（顺序读循环的合法形态，不改）
#   ③ 负偏移 / 负长度 / 文件不存在 ⇒ 照旧（io: 前缀 / R1006 / io: 打开文件失败）
#
# 判据：P1 夹具 5 字节 · C1 远越界必须 rc≠0 + 「读取越界」+ 偏移/末尾数字 ·
#       C2 恰好 EOF ⇒ "" rc=0（正控：不改顺序读）· C3 部分越界 ⇒ DE ·
#       C4 正常读 ABCDE · C5 len=0 ⇒ "" · C6 负偏移 ⇒ io: 前缀 · C7 负长度 ⇒ R1006 ·
#       C8 文件不存在 ⇒ 响亮 · C9 VM 编译轨同形（越界响亮 + 恰好 EOF 仍空串）·
#       C10 静态守卫（越界判据在位 —— 修前件必红）。
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"  # 缺陷 1100（M524）：门判据自足，不依赖运行器/CI 顶层 env
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
TMP=$(mktemp -d /tmp/m520_readat.XXXXXX); trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

printf 'ABCDE' > "$TMP/a.txt"

runpx() {  # <名字> <源码> → RC / OUT / OUT1
  printf '%s\n' "$2" > "$TMP/$1.px"
  OUT=$(timeout 10 "$PX" run "$TMP/$1.px" 2>&1); RC=$?
  OUT1=$(printf '%s\n' "$OUT" | tail -1)
}

echo "── 前提 ──"
V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac
sz=$(stat -c%s "$TMP/a.txt")
[ "$sz" = 5 ] && ok "P1 夹具 ABCDE = 5 字节" || bad "P1 夹具大小 $sz"

echo "── 缺陷面：偏移越过文件末尾必须响亮（修前件必红）──"
runpx c1 'print(len(read_at("'"$TMP"'/a.txt", 1000, 10)))'
if [ "$RC" != 0 ] && grep -q '读取越界' <<< "$OUT" && grep -q '1000' <<< "$OUT" && grep -q '5' <<< "$OUT"; then
  ok "C1 远越界(off=1000) rc=$RC · 含「读取越界」+ 偏移 + 文件末尾大小"
else bad "C1 rc=$RC out=[$OUT1]"; fi

echo "── 正控（合法边界读不许误伤）──"
runpx c2 'print("[" + read_at("'"$TMP"'/a.txt", 5, 10) + "]")'
{ [ "$RC" = 0 ] && [ "$OUT1" = "[]" ]; } && ok "C2 恰好 EOF(off=5) ⇒ \"\" rc=0（顺序读合法形态）" || bad "C2 rc=$RC out=[$OUT1]"
runpx c3 'print(read_at("'"$TMP"'/a.txt", 3, 10))'
{ [ "$RC" = 0 ] && [ "$OUT1" = "DE" ]; } && ok "C3 部分越界(off=3,len=10) ⇒ 截断 DE" || bad "C3 rc=$RC out=[$OUT1]"
runpx c4 'print(read_at("'"$TMP"'/a.txt", 0, 5))'
{ [ "$RC" = 0 ] && [ "$OUT1" = "ABCDE" ]; } && ok "C4 正常读 = ABCDE" || bad "C4 rc=$RC out=[$OUT1]"
runpx c5 'print(len(read_at("'"$TMP"'/a.txt", 0, 0)))'
{ [ "$RC" = 0 ] && [ "$OUT1" = "0" ]; } && ok "C5 len=0 ⇒ 空串 rc=0" || bad "C5 rc=$RC out=[$OUT1]"

echo "── 既有边界不许回归 ──"
runpx c6 'print(len(read_at("'"$TMP"'/a.txt", -1, 3)))'
{ [ "$RC" != 0 ] && grep -q 'io: ' <<< "$OUT"; } && ok "C6 负偏移 ⇒ rc=$RC + io: 前缀（环境族）" || bad "C6 rc=$RC out=[$OUT1]"
runpx c7 'print(len(read_at("'"$TMP"'/a.txt", 0, -1)))'
{ [ "$RC" != 0 ] && grep -q 'R1006' <<< "$OUT"; } && ok "C7 负长度 ⇒ R1006" || bad "C7 rc=$RC out=[$OUT1]"
runpx c8 'print(len(read_at("'"$TMP"'/nope.txt", 0, 3)))'
[ "$RC" != 0 ] && ok "C8 文件不存在 ⇒ rc=$RC 响亮" || bad "C8 rc=$RC out=[$OUT1]"

echo "── VM 编译轨同形 ──"
mkdir -p "$TMP/b"
printf 'print(len(read_at("%s/a.txt", 1000, 10)))\n' "$TMP" > "$TMP/b/p1.px"
printf 'print("[" + read_at("%s/a.txt", 5, 10) + "]")\n' "$TMP" > "$TMP/b/p2.px"
if "$PX" build "$TMP/b/p1.px" > "$TMP/b/b1.log" 2>&1 && "$PX" build "$TMP/b/p2.px" > "$TMP/b/b2.log" 2>&1; then
  OUT=$("$TMP/b/build/p1" 2>&1); RC1=$?
  if [ "$RC1" != 0 ] && grep -q '读取越界' <<< "$OUT"; then
    ok "C9a VM 轨越界 rc=$RC1 含「读取越界」"
  else bad "C9a VM 轨 rc=$RC1 out=[$(printf '%s' "$OUT" | tail -1)]"; fi
  OUT=$("$TMP/b/build/p2" 2>&1); RC2=$?
  { [ "$RC2" = 0 ] && [ "$OUT" = "[]" ]; } && ok "C9b VM 轨恰好 EOF ⇒ [] rc=0" || bad "C9b VM 轨 rc=$RC2 out=[$OUT]"
else
  bad "C9 VM 轨探针编译失败：$(tail -1 "$TMP/b/b1.log")"
fi

echo "── 静态守卫（修法在位 —— 修前件必红）──"
grep -q 'io: 读取越界' "$ROOT/runtime/runtime.c" && ok "C10a runtime.c 越界文案在位" || bad "C10a 缺 读取越界"
grep -q 'offset > (int64_t)st.st_size' "$ROOT/runtime/runtime.c" && ok "C10b 越界判据 offset > size 在位" || bad "C10b 判据缺失"

echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M520-READAT-OK"; exit 0; }
echo "M520-READAT-RED"; exit 1
