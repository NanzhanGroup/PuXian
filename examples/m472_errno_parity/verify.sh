#!/usr/bin/env bash
# ============================================================
# m472_errno_parity —— 缺陷 D1109：解释轨 read_file 的 exists() 前置
#   把一切失败硬编码成 ENOENT（"No such file or directory (os error 2)"）
# ------------------------------------------------------------
# 契约（为什么这是缺陷，不是「宽容」）：
#   · 同一操作的两个入口在同一份源码里自相矛盾（px 0.2.470 实测）：
#       read_file(ENOTDIR 路径)     → interp "os error 2"（伪造）
#       read_file_opt(同一路径)     → "Not a directory (os error 20)"（真因）
#   · 真因是内核给的：ENOTDIR=20 / ENAMETOOLONG=36 / ENOENT=2（Go os.Open 实测对拍）
#   · M471（D1107/D1108）刚给 native 补了 errno，而解释轨这层前置把它绕过了
#     ⇒ 不修就会「C 轨报 20、解释轨报 2」，且默认轨是错的那条
# 判据：
#   C1 前置自证：夹具形态正确（ENOTDIR 路径的父是普通文件；超长路径 >4096）
#   C2 真 ENOENT 仍然正确（正控，别把缺陷修成「吞掉」）
#   C3 ENOTDIR 时解释轨不得出现 ENOENT 特征，且必须给真因（not a directory / os error 20）
#   C4 ENAMETOOLONG 同上（超长路径报文会被截断在 ~500B ⇒ 用「无 ENOENT 特征 + 两轨逐字」判）
#   C5 两轨同码同文（归一 R 码前缀 —— 那是已登记缺陷 811；本门不容忍的是 errno 伪造）
#   C6 read_file_opt 两轨同文（回归护栏：它本来就是对的）
#   C7 正常文件两轨都返回内容（回归护栏）
# 用法：bash verify.sh
# 退出码：0=绿 1=红 2=门自身前置失败
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"  # 缺陷 1100（M524）：门判据自足，不依赖运行器/CI 顶层 env
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败" >&2; exit 2; }
set -u
HERE="$(cd "$(dirname "$0")" && pwd)"
ROOT="${PX_ROOT:-$(cd "$HERE/../.." && pwd)}"
cd "$ROOT" || { echo "❌ 找不到仓库 $ROOT" >&2; exit 2; }
export LC_ALL=C LANG=C

W=/tmp/m472_errno; rm -rf "$W"; mkdir -p "$W/fix"
A="$W/fix/afile"; printf 'hello' > "$A"
LONG="$W/fix/$(python3 -c 'print("x"*5000)')/f.px"

pass=0; fail=0
chk(){ if eval "$2" >/dev/null 2>&1; then echo "  PASS $1"; pass=$((pass+1)); else echo "  FAIL $1"; fail=$((fail+1)); fi; }

cat > "$W/probe.px" <<EOF
try:
    print("missing => " + str(read_file("$W/fix/nope")))
catch e:
    print("missing => ERR " + str(e))
try:
    print("notdir => " + str(read_file("$A/child")))
catch e:
    print("notdir => ERR " + str(e))
try:
    print("long => " + str(read_file("$LONG")))
catch e:
    print("long => ERR " + str(e))
try:
    print("opt_notdir => " + str(read_file_opt("$A/child")))
catch e:
    print("opt_notdir => ERR " + str(e))
try:
    print("ok => " + str(read_file("$A")))
catch e:
    print("ok => ERR " + str(e))
EOF

echo "=== [0] 前置自证 ==="
chk "C1a 父是普通文件（ENOTDIR 夹具成立）" '[ -f "$A" ] && [ ! -d "$A" ]'
chk "C1b 超长路径 >4096 字节" '[ "$(printf %s "$LONG" | wc -c)" -gt 4096 ]'

"$ROOT/tools/px" run "$W/probe.px" > "$W/interp.txt" 2>&1; rc_i=$?
# 只有**首次运行**才有一行 "[px run --fast] 首次运行…" 提示；命中缓存时没有。
# （自查：无条件 `sed 1d` 会吃掉第一行结果 —— 修前件上恰好是 missing 行，曾假红）
"$ROOT/tools/px" run --fast "$W/probe.px" > "$W/fast.raw" 2>&1; rc_f=$?
sed -E '1{/^\[px run --fast\]/d}' "$W/fast.raw" > "$W/fast.txt"
echo "  解释轨 rc=$rc_i · 编译轨 rc=$rc_f"

I_NOTDIR="$(grep '^notdir =>' "$W/interp.txt")"
I_LONG="$(grep '^long =>' "$W/interp.txt")"
I_MISS="$(grep '^missing =>' "$W/interp.txt")"
F_NOTDIR="$(grep '^notdir =>' "$W/fast.txt")"
F_LONG="$(grep '^long =>' "$W/fast.txt")"
F_MISS="$(grep '^missing =>' "$W/fast.txt")"

# R 码前缀两轨不同是**已登记**的（docs/ERROR_CODES.md:63 · 缺陷 811 族）
norm(){ printf '%s' "$1" | sed -E 's/=> ERR (R[0-9]+: )?/=> ERR /'; }

echo "=== [1] 正控：真 ENOENT 必须仍带真因 ==="
chk "C2 解释轨 missing 含 No such file or directory" 'case "$I_MISS" in *"No such file or directory"*) true;; *) false;; esac'
chk "C2b 两轨 missing 同文" '[ "$(norm "$I_MISS")" = "$(norm "$F_MISS")" ]'

echo "=== [2] 缺陷面：非 ENOENT 失败不得伪造 ENOENT ==="
chk "C3 解释轨 notdir 无 ENOENT 特征" 'case "$I_NOTDIR" in *"No such file or directory"*) false;; *) true;; esac'
chk "C3b 解释轨 notdir 给真因（not a directory / os error 20）" 'case "$I_NOTDIR" in *"ot a directory"*|*"os error 20"*) true;; *) false;; esac'
chk "C4 解释轨 long 无 ENOENT 特征" 'case "$I_LONG" in *"No such file or directory"*) false;; *) true;; esac'
chk "C4b 解释轨 long 与 C 轨逐字相同（截断位置也相同）" '[ "$I_LONG" = "$F_LONG" ]'
chk "C5 notdir 两轨同文（去 R 码前缀）" '[ "$(norm "$I_NOTDIR")" = "$(norm "$F_NOTDIR")" ]'
chk "C5b long 两轨同文（去 R 码前缀）" '[ "$(norm "$I_LONG")" = "$(norm "$F_LONG")" ]'

echo "=== [3] 回归护栏 ==="
chk "C6 read_file_opt 两轨同文" '[ "$(norm "$(grep "^opt_notdir =>" "$W/interp.txt")")" = "$(norm "$(grep "^opt_notdir =>" "$W/fast.txt")")" ]'
chk "C7 正常文件两轨都拿到内容" 'grep -q "^ok => hello$" "$W/interp.txt" && grep -q "^ok => hello$" "$W/fast.txt"'

echo "════ m472_errno_parity: PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] || exit 1
exit 0
