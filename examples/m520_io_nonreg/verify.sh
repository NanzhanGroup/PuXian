#!/usr/bin/env bash
# ============================================================
# m520_io_nonreg —— read_file / read_bytes 对「存在但不是普通文件」必须响亮拒绝（缺陷 1088 · M520）
# ------------------------------------------------------------
# 病史（修前 px 0.2.519，逐例实测）：
#   read_bytes(目录)        ⇒ rc=0 · len=0（静默假成功，fopen 目录成功、fread 读不到）
#   read_bytes/read_file(FIFO) ⇒ 挂死（无写者时 open(O_RDONLY) 永不返回）→ timeout 124
#   read_file(目录)         ⇒ 已报 EISDIR（M509）；read_bytes 没有 ⇒ 两函数形态不一致
# 修法：runtime.c px_read_nonreg_reason（stat + S_ISDIR / S_ISFIFO）——
#   在 open 之前判（FIFO 不能先 open 再 fstat）；read_file / read_file_opt / read_bytes 共用，
#   文案统一 `io: 不是普通文件（<path>）: 目录（directory）| 管道（FIFO）`。
#   只拒目录 / FIFO：字符设备（/dev/null）与 /proc 伪文件保持可读（对齐 Go；CI 门 m117 ①c 依赖）。
#
# 判据：P1 前提（夹具）· C1/C2 目录两函数必须 rc≠0 且「不是普通文件」·
#       C3/C4 FIFO 两函数 5s 内必须 rc≠0（不得 124）· C5/C6/C7 正控（空文件 / 含 NUL 5 字节 /
#       /dev/null 仍可读）· C8 不存在文件两函数同文 · C9 编译轨（VM）同形 ·
#       C10 静态守卫（helper 在位 + 调用点 ≥3 —— 修前件必红）。
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
TMP=$(mktemp -d /tmp/m520_iononreg.XXXXXX); trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

mkdir -p "$TMP/adir"
mkfifo "$TMP/f1"
: > "$TMP/empty.bin"
printf 'A\0BDE' > "$TMP/bin5"

# runpx <名字> <源码>  → 置 RC / OUT（stderr+stdout 最后一行）
runpx() {
  printf '%s\n' "$2" > "$TMP/$1.px"
  OUT=$(timeout 5 "$PX" run "$TMP/$1.px" 2>&1); RC=$?
  OUT1=$(printf '%s\n' "$OUT" | tail -1)
}

echo "── 前提 ──"
V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac
[ -d "$TMP/adir" ] && ok "P1 夹具：目录" || bad "P1 夹具：目录缺失"
[ -p "$TMP/f1" ] && ok "P1 夹具：FIFO（test -p 自证）" || bad "P1 夹具：FIFO 未建成"

echo "── 缺陷面：目录 / FIFO 必须响亮（修前件必红）──"
runpx c1 'print(bytes_len(read_bytes("'"$TMP"'/adir")))'
if [ "$RC" != 0 ] && printf '%s' "$OUT" | grep -q '不是普通文件' && printf '%s' "$OUT" | grep -q "$TMP/adir"; then
  ok "C1 read_bytes(目录) rc=$RC 且含「不是普通文件」+路径"
else bad "C1 read_bytes(目录) rc=$RC out=[$OUT1]"; fi

runpx c2 'print(len(read_file("'"$TMP"'/adir")))'
if [ "$RC" != 0 ] && printf '%s' "$OUT" | grep -q '不是普通文件' && printf '%s' "$OUT" | grep -q "$TMP/adir"; then
  ok "C2 read_file(目录) rc=$RC 且含「不是普通文件」+路径"
else bad "C2 read_file(目录) rc=$RC out=[$OUT1]"; fi

runpx c3 'print(bytes_len(read_bytes("'"$TMP"'/f1")))'
if [ "$RC" != 124 ] && [ "$RC" != 0 ] && printf '%s' "$OUT" | grep -q '不是普通文件' && printf '%s' "$OUT" | grep -q 'FIFO'; then
  ok "C3 read_bytes(FIFO) 5s 内 rc=$RC（非 124）且含「不是普通文件」+FIFO"
else bad "C3 read_bytes(FIFO) rc=$RC out=[$OUT1]"; fi

runpx c4 'print(len(read_file("'"$TMP"'/f1")))'
if [ "$RC" != 124 ] && [ "$RC" != 0 ] && printf '%s' "$OUT" | grep -q '不是普通文件' && printf '%s' "$OUT" | grep -q 'FIFO'; then
  ok "C4 read_file(FIFO) 5s 内 rc=$RC（非 124）且含「不是普通文件」+FIFO"
else bad "C4 read_file(FIFO) rc=$RC out=[$OUT1]"; fi

echo "── 正控（不许把合法读变错）──"
runpx c5 'print(bytes_len(read_bytes("'"$TMP"'/empty.bin")))'
{ [ "$RC" = 0 ] && [ "$OUT1" = 0 ]; } && ok "C5 0 字节普通文件 ⇒ rc=0 len=0" || bad "C5 实得 rc=$RC out=[$OUT1]"

runpx c6 'print(bytes_len(read_bytes("'"$TMP"'/bin5")))'
{ [ "$RC" = 0 ] && [ "$OUT1" = 5 ]; } && ok "C6 含 NUL 5 字节 ⇒ rc=0 len=5" || bad "C6 实得 rc=$RC out=[$OUT1]"

runpx c7 'print(len(read_file("/dev/null")))'
{ [ "$RC" = 0 ] && [ "$OUT1" = 0 ]; } && ok "C7 /dev/null（字符设备）仍可读 ⇒ rc=0 len=0（m117 ①c 口径）" || bad "C7 实得 rc=$RC out=[$OUT1]"

echo "── 不存在文件：两函数同文 ──"
runpx c8a 'print(bytes_len(read_bytes("'"$TMP"'/nope.txt")))'; M_RB="$OUT1"
runpx c8b 'print(len(read_file("'"$TMP"'/nope.txt")))'; M_RF="$OUT1"
[ -n "$M_RB" ] && [ "$M_RB" = "$M_RF" ] && ok "C8 read_bytes / read_file 不存在文件同文（$M_RB）" \
  || bad "C8 不同文：rb=[$M_RB] rf=[$M_RF]"

echo "── 编译轨（VM）同形 ──"
mkdir -p "$TMP/b"
printf 'print(bytes_len(read_bytes("%s/adir")))\n' "$TMP" > "$TMP/b/p.px"
if "$PX" build "$TMP/b/p.px" > "$TMP/b/build.log" 2>&1 && [ -x "$TMP/b/build/p" ]; then
  OUT=$(timeout 5 "$TMP/b/build/p" 2>&1); RC=$?
  if [ "$RC" != 0 ] && printf '%s' "$OUT" | grep -q '不是普通文件'; then
    ok "C9 VM 编译轨 read_bytes(目录) rc=$RC 含「不是普通文件」"
  else bad "C9 VM 轨 rc=$RC out=[$OUT]"; fi
else
  bad "C9 VM 轨探针编译失败：$(tail -1 "$TMP/b/build.log")"
fi

echo "── 静态守卫（修法在位 —— 修前件必红）──"
grep -q 'px_read_nonreg_reason' "$ROOT/runtime/runtime.c" \
  && ok "C10a helper px_read_nonreg_reason 在位" || bad "C10a helper 缺失"
n="$(grep -c 'px_read_nonreg_reason(' "$ROOT/runtime/runtime.c" || true)"
[ "${n:-0}" -ge 4 ] && ok "C10b helper 调用点 ≥3（含定义共 $n）" || bad "C10b 调用点不足（$n）"

echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M520-IO-NONREG-OK"; exit 0; }
echo "M520-IO-NONREG-RED"; exit 1
