#!/usr/bin/env bash
# ============================================================
# m520_import_nonreg —— import 目标「存在但不是普通文件」必须响亮失败（缺陷 1074 · M520）
# ------------------------------------------------------------
# 病史（修前 px 0.2.519，逐例实测）：
#   import "./adir"（目录）  ⇒ 已随 M509 的 read_file 守卫报 EISDIR（rc=1）
#   import "./f1"  （FIFO）  ⇒ 两轨（px run / px build）**挂死**（timeout 124，无诊断）——
#       根因同 D1088：cg_load_module 的 read_file 走了无写者 FIFO 的阻塞 open。
# 修法：与 D1088 共用 runtime px_read_nonreg_reason（M520）：read_file 在 open 前拒
#   目录 / FIFO ⇒ 同一函数 cg_load_module 服务两轨，两轨文本天然一致（E 诊断面）：
#   `io: 不是普通文件（<path>）: 目录（directory）| 管道（FIFO）`。
#
# 判据：P1 夹具（目录 / FIFO / 正常模块 / 空模块）· C1/C2 目录导入两轨 rc=1 ·
#       C3/C4 FIFO 导入两轨 15s 内 rc=1（不得 124 / 不得 0）· C5 正常模块两轨照旧 rc=0 ·
#       C6 0 字节模块照旧 rc=0 · C7 不存在模块照旧 E3005 · C8 静态守卫（cg_load_module
#       仍走 read_file，未被改成静默吞错）· NC 负控：修前件（0.2.519）C3/C4 必为 124（记录）。
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
TMP=$(mktemp -d /tmp/m520_impnonreg.XXXXXX); trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

mkdir -p "$TMP/adir"
mkfifo "$TMP/f1"
printf 'def hello():\n    return 41 + 1\n' > "$TMP/lib.px"
: > "$TMP/empty.px"

mkprog() {  # <目标 import 串> <文件名>
  printf 'import "%s"\ndef main():\n    print("ran")\n' "$1" > "$TMP/$2.px"
}
mkprog "./adir" imp_dir
mkprog "./f1" imp_fifo
mkprog "./lib.px" imp_lib
mkprog "./empty.px" imp_empty
mkprog "./nosuch.px" imp_missing

echo "── 前提 ──"
V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac
[ -d "$TMP/adir" ] && ok "P1 夹具：目录" || bad "P1 夹具：目录缺失"
[ -p "$TMP/f1" ] && ok "P1 夹具：FIFO（test -p 自证）" || bad "P1 夹具：FIFO 未建成"
[ -f "$TMP/lib.px" ] && [ -f "$TMP/empty.px" ] && ok "P1 夹具：正常模块 + 0 字节模块" || bad "P1 夹具：模块缺失"

echo "── 缺陷面：目录导入（两轨必须 rc=1）──"
OUT=$(timeout 15 "$PX" run "$TMP/imp_dir.px" 2>&1); RC=$?
if [ "$RC" != 0 ] && [ "$RC" != 124 ] && printf '%s' "$OUT" | grep -q '不是普通文件' && ! printf '%s' "$OUT" | grep -q '^ran'; then
  ok "C1 px run  import 目录 ⇒ rc=$RC 且「不是普通文件」"
else bad "C1 run 目录 rc=$RC out=[$(printf '%s' "$OUT" | tail -1)]"; fi
OUT=$(timeout 30 "$PX" build "$TMP/imp_dir.px" 2>&1); RC=$?
if [ "$RC" != 0 ] && [ "$RC" != 124 ] && printf '%s' "$OUT" | grep -q '不是普通文件' && [ ! -e "$TMP/build/imp_dir" ]; then
  ok "C2 px build import 目录 ⇒ rc=$RC 且「不是普通文件」·不产出产物"
else bad "C2 build 目录 rc=$RC out=[$(printf '%s' "$OUT" | tail -1)]"; fi

echo "── 缺陷面：FIFO 导入（两轨 15s 内必须 rc=1，不得挂死）──"
OUT=$(timeout 15 "$PX" run "$TMP/imp_fifo.px" 2>&1); RC=$?
if [ "$RC" != 124 ] && [ "$RC" != 0 ] && printf '%s' "$OUT" | grep -q '不是普通文件'; then
  ok "C3 px run  import FIFO ⇒ 15s 内 rc=$RC 且「不是普通文件」"
else bad "C3 run FIFO rc=$RC out=[$(printf '%s' "$OUT" | tail -1)]"; fi
OUT=$(timeout 30 "$PX" build "$TMP/imp_fifo.px" 2>&1); RC=$?
if [ "$RC" != 124 ] && [ "$RC" != 0 ] && printf '%s' "$OUT" | grep -q '不是普通文件' && [ ! -e "$TMP/build/imp_fifo" ]; then
  ok "C4 px build import FIFO ⇒ rc=$RC 且「不是普通文件」·不产出产物"
else bad "C4 build FIFO rc=$RC out=[$(printf '%s' "$OUT" | tail -1)]"; fi

echo "── 正控（合法导入不许误伤）──"
OUT=$(timeout 15 "$PX" run "$TMP/imp_lib.px" 2>&1); RC=$?
{ [ "$RC" = 0 ] && printf '%s' "$OUT" | grep -q '^ran'; } && ok "C5a px run 正常模块 rc=0 跑出 ran" || bad "C5a rc=$RC out=[$(printf '%s' "$OUT" | tail -1)]"
OUT=$(timeout 30 "$PX" build "$TMP/imp_lib.px" 2>&1); RC=$?
if [ "$RC" = 0 ] && [ -x "$TMP/build/imp_lib" ] && "$TMP/build/imp_lib" 2>&1 | grep -q '^ran'; then
  ok "C5b px build 正常模块 rc=0 + 产物可跑"
else bad "C5b build rc=$RC out=[$(printf '%s' "$OUT" | tail -1)]"; fi
OUT=$(timeout 15 "$PX" run "$TMP/imp_empty.px" 2>&1); RC=$?
{ [ "$RC" = 0 ] && printf '%s' "$OUT" | grep -q '^ran'; } && ok "C6 0 字节模块导入照旧 rc=0" || bad "C6 rc=$RC out=[$(printf '%s' "$OUT" | tail -1)]"
OUT=$(timeout 15 "$PX" run "$TMP/imp_missing.px" 2>&1); RC=$?
{ [ "$RC" != 0 ] && printf '%s' "$OUT" | grep -q 'E3005'; } && ok "C7 不存在模块照旧 E3005" || bad "C7 rc=$RC out=[$(printf '%s' "$OUT" | tail -1)]"

echo "── 静态守卫 ──"
grep -q 'let src = read_file(path)' "$ROOT/selfhost/cg_module.px" \
  && ok "C8 cg_load_module 仍走 read_file（同一函数服务两轨）" || bad "C8 cg_module.px 形状变了（请复核）"

echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M520-IMPORT-NONREG-OK"; exit 0; }
echo "M520-IMPORT-NONREG-RED"; exit 1
