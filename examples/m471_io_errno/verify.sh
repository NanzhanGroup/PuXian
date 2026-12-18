#!/usr/bin/env bash
# ============================================================
# M471 · D1108：io: 族**写侧**抛异常吞掉 errno（同族于 D1107）
# ------------------------------------------------------------
# 病灶（修前 px 0.2.470，LC_ALL=C 实测）：
#   write_file("…/nodir/x", "a")   ⇒ io: 写入文件失败 <path>            （丢 ENOENT）
#   append_file("…/nodir/x", "a")  ⇒ io: 追加写入失败 <path>            （丢 ENOENT）
#   write_bytes("…/nodir/x", …)    ⇒ io: 写入文件失败 <path>            （丢 ENOENT）
#   read_bytes("…/nope")           ⇒ io: 读取文件失败 <path>            （丢 ENOENT）
#   而同族对照（全部带原因）：read_file / write_at / truncate_file / file_size / read_at，
#   以及 _opt 变体（write_file_opt / append_file_opt）—— 同一 io: 域内部不一致。
# 修法：runtime.c 通用 helper io_raise_errno(动作, 路径)（与 fs_raise_errno 并列），
#   用于 bi_read_file / bi_write_file（open + 写出错）/ bi_append_file（open + 写出错）/
#   bi_read_bytes / bi_write_bytes 共 7 处。只增诊断文本、不改返回值。
#
# 判据：C1..C4 四条失败消息必须带 errno 文本 · C5 不同动作消息不同 ·
#       C6/C7 正控（写通/追加成功）· C8/C9 静态守卫（helper 在位 / 旧文案清除 —— 修前件必红）。
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"  # 缺陷 1100（M524）：门判据自足，不依赖运行器/CI 顶层 env
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
TMP=$(mktemp -d /tmp/m471_ioerrno.XXXXXX); trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

runpx() { printf '%s\n' "$1" > "$TMP/t.px"; "$PX" run "$TMP/t.px" 2>&1 | tail -1; }
msg() { runpx "$1" | sed -e "s#$TMP/[A-Za-z0-9_./-]*#<PATH>#g"; }

echo "── 前提 ──"
V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

M_W="$(msg "print(write_file(\"$TMP/nodir/x\", \"a\"))")"
M_A="$(msg "print(append_file(\"$TMP/nodir/x\", \"a\"))")"
M_WB="$(msg "print(write_bytes(\"$TMP/nodir/x\", bytes(\"a\")))")"
M_RB="$(msg "print(bytes_len(read_bytes(\"$TMP/nope\")))")"

echo "── 缺陷面（修前件必须红）──"
chk(){ local n="$1" m="$2"
  case "$m" in *"No such file"*|*"os error"*) ok "$n（含 errno 文本）" ;;
    *) bad "$n：无 errno 文本：[$m]" ;; esac; }
chk "C1 write_file(无目录) 带原因" "$M_W"
chk "C2 append_file(无目录) 带原因" "$M_A"
chk "C3 write_bytes(无目录) 带原因" "$M_WB"
chk "C4 read_bytes(不存在) 带原因" "$M_RB"
[ "$M_W" != "$M_A" ] && ok "C5 写入与追加消息不同（动作名保留）" \
  || bad "C5 写入与追加消息逐字相同：[$M_W]"

echo "── 正控（不许把成功变错）──"
r="$(runpx "write_file(\"$TMP/ok.txt\", \"hello\")
print(read_file(\"$TMP/ok.txt\"))")"
[ "$r" = "hello" ] && ok "C6 写通读回 = hello" || bad "C6 写通读回 实得 [$r]"
r="$(runpx "write_file(\"$TMP/ap.txt\", \"a\")
append_file(\"$TMP/ap.txt\", \"b\")
print(read_file(\"$TMP/ap.txt\"))")"
[ "$r" = "ab" ] && ok "C7 追加 = ab" || bad "C7 追加 实得 [$r]"

echo "── 静态守卫（修法在位）──"
grep -q 'static void io_raise_errno' "$ROOT/runtime/runtime.c" \
  && ok "C8 io_raise_errno 在位" || bad "C8 helper 缺失"
n="$(grep -c 'io_raise_errno("写入文件"\|io_raise_errno("追加写入"\|io_raise_errno("读取文件"' "$ROOT/runtime/runtime.c")"
[ "${n:-0}" -ge 7 ] && ok "C9 七处调用已替换（$n）" || bad "C9 调用替换不足（$n < 7）"

echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M471-IO-ERRNO-OK"; exit 0; }
echo "M471-IO-ERRNO-RED"; exit 1
