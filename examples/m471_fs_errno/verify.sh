#!/usr/bin/env bash
# ============================================================
# M471 · D1107：fs: 族抛异常吞掉 errno（不同失败原因消息逐字相同）
# ------------------------------------------------------------
# 病灶（修前 px 0.2.470，逐例实测）：
#   remove("…/gone")   ⇒ fs: 删除失败 <path>        （ENOENT）
#   remove("…/ne")     ⇒ fs: 删除失败 <path>        （ENOTEMPTY）   ← 与上一条逐字相同
#   list_dir("…/gone") ⇒ fs: 读取目录失败 <path>    （ENOENT）
#   list_dir("…/f")    ⇒ fs: 读取目录失败 <path>    （ENOTDIR）    ← 与上一条逐字相同
#   同域 _opt 变体（list_dir_opt）与 io: 族（read_file/truncate_file/file_size）**都带** strerror
#   ⇒ 诊断质量缺陷：失败不可分辨（docs/ERROR_CODES.md:77 只要求「不带 R 码、带域前缀」，
#      从未允许丢 strerror）。
# 修法：runtime.c 一处 helper fs_raise_errno(动作, 路径) ⇒
#   px_error("fs: %s失败 %s: %s (os error %d)", action, path, strerror(errno), errno)
#   用于 bi_list_dir / bi_remove 两处；只增诊断文本，不改返回值（仓内 15 处调用无一解析消息）。
#
# 判据：C1..C4 两种原因必须**不同文**；C5..C7 每条必须带 errno 文本（英文 locale 固定）；
#       正控 C8 remove(普通文件)=null · C9 list_dir(正常)=1 项（不许把成功变错）；
#       C10 静态守卫（helper 在位 + 两处调用已替换 —— 修前件必红）。
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
TMP=$(mktemp -d /tmp/m471_fserrno.XXXXXX); trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C   # strerror 文本固定为英文（判据要按字面匹配）
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

mkdir -p "$TMP/ne"; echo x > "$TMP/ne/child"
echo x > "$TMP/f"
mkdir -p "$TMP/ok"; echo x > "$TMP/ok/a"

runpx() { printf '%s\n' "$1" > "$TMP/t.px"; "$PX" run "$TMP/t.px" 2>&1 | tail -1; }
# 归一化路径：便于判断「除路径外是否还有信息」
msg() { runpx "$1" | sed -e "s#$TMP/[A-Za-z0-9_./-]*#<PATH>#g"; }

echo "── 前提 ──"
V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

M_GONE_RM="$(msg "print(remove(\"$TMP/gone\"))")"
M_NE_RM="$(msg "print(remove(\"$TMP/ne\"))")"
M_GONE_LS="$(msg "print(list_dir(\"$TMP/gone\"))")"
M_FILE_LS="$(msg "print(list_dir(\"$TMP/f\"))")"

echo "── 缺陷面（修前件必须红）──"
[ "$M_GONE_RM" != "$M_NE_RM" ] && ok "C1 remove ENOENT ⇄ ENOTEMPTY 消息不同" \
  || bad "C1 remove 两种原因逐字相同：[$M_GONE_RM]"
[ "$M_GONE_LS" != "$M_FILE_LS" ] && ok "C2 list_dir ENOENT ⇄ ENOTDIR 消息不同" \
  || bad "C2 list_dir 两种原因逐字相同：[$M_GONE_LS]"
chk_reason() { local name="$1" m="$2"
  case "$m" in *"No such file"*|*"not empty"*|*"Not a directory"*|*"os error"*) ok "$name（含 errno 文本）" ;;
    *) bad "$name：无 errno 文本：[$m]" ;; esac; }
chk_reason "C3 remove(ENOENT) 带原因" "$M_GONE_RM"
chk_reason "C4 remove(ENOTEMPTY) 带原因" "$M_NE_RM"
chk_reason "C5 list_dir(ENOENT) 带原因" "$M_GONE_LS"
chk_reason "C6 list_dir(ENOTDIR) 带原因" "$M_FILE_LS"

echo "── 正控（不许把成功变错）──"
r="$(runpx "print(remove(\"$TMP/f\"))")"
[ "$r" = "null" ] && ok "C7 remove(普通文件)=null" || bad "C7 remove(普通文件) 实得 [$r]"
r="$(runpx "print(len(list_dir(\"$TMP/ok\")))")"
[ "$r" = "1" ] && ok "C8 list_dir(正常)=1 项" || bad "C8 list_dir(正常) 实得 [$r]"

echo "── 静态守卫（修法在位）──"
grep -q 'static void fs_raise_errno' "$ROOT/runtime/runtime.c" \
  && ok "C9 helper fs_raise_errno 在位" || bad "C9 helper 缺失"
n="$(grep -c 'fs_raise_errno("读取目录"\|fs_raise_errno("删除"' "$ROOT/runtime/runtime.c")"
[ "${n:-0}" -ge 2 ] && ok "C10 两处调用已替换（$n）" || bad "C10 调用替换不足（$n）"
grep -q 'px_error("fs: 删除失败 %s", path)' "$ROOT/runtime/runtime.c" \
  && bad "C11 旧的无 errno 文案仍在" || ok "C11 旧文案已清除"

echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M471-FS-ERRNO-OK"; exit 0; }
echo "M471-FS-ERRNO-RED"; exit 1
