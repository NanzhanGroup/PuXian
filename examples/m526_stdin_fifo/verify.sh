#!/usr/bin/env bash
# ============================================================
# m526_stdin_fifo —— 缺陷 1249：read_file / read_file_opt / read_bytes 把 /dev/stdin（管道）拒了
# ------------------------------------------------------------
# 病史（0.2.525 实测）：stdin 为管道时 `read_file("/dev/stdin")` ⇒
#   运行时错误：io: 不是普通文件（/dev/stdin）: 管道（FIFO）  ⇒ CGI 形态全灭。
# 根因：M520（缺陷 1088）px_read_nonreg_reason 对 S_ISFIFO 一概拒；
#   /dev/stdin 是 /proc/self/fd/0 的软链 —— stdin 是管道时 stat 就是 FIFO ⇒ 被误杀。
# 修法：px_read_nonreg_reason(st, path) 加 path：S_ISFIFO 且 path 是 fd 别名
#   （/dev/stdin · /dev/fd/<N> · /proc/self/fd/<N>，px_is_fd_alias_path）⇒ 放行；
#   其余 FIFO（命名管道）照拒（M520 原意不动：命名 FIFO 不许挂死）。read_bytes 改走
#   px_read_all（修前 fseek/ftell 在不可 seek 的管道上 sz<0 ⇒ 静默返回空 bytes）。
#
# 判据（三轨：interp = px run · vm = px build 默认 · c = px build --c）：
#   P2 空管道 /dev/stdin ⇒ RESULT|0|
#   P3 'abc' 管道 ⇒ RESULT|3|abc
#   P4 /dev/null ⇒ RESULT|0|
#   P5 /proc/sys/kernel/hostname ⇒ 非空（m117 ①c 同口径，伪文件仍可读）
#   P6 read_bytes('/dev/stdin') 管道 ⇒ RESULT|3|abc（修前静默 RESULT|0|）
#   P7 /dev/fd/0 ⇒ RESULT|2|xy · P8 /proc/self/fd/0 ⇒ RESULT|3|xyz
#   C1/C2 命名 FIFO（read_file / read_bytes）⇒ 5s 内 rc!=0、非 124，含「不是普通文件」+FIFO
#   C3/C4 目录（read_file / read_bytes）仍拒
#   S1-S3 静态守卫（px_is_fd_alias_path 在位 · 三处调用点都带 path · read_bytes 走 px_read_all）
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m526_stdin_fifo
RT="$ROOT/runtime/runtime.c"
TMP=$(mktemp -d /tmp/m526_stdin.XXXXXX)
trap 'rm -rf "$TMP"; rm -rf "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

mkfifo "$TMP/f1"
mkdir -p "$TMP/adir"
[ -p "$TMP/f1" ] && ok "P1 夹具：命名 FIFO（test -p 自证）" || bad "P1 夹具：FIFO 未建成"
[ -d "$TMP/adir" ] && ok "P1 夹具：目录" || bad "P1 夹具：目录缺失"

echo "── 编译两轨 ──"
rm -rf "$ROOT/$D/build"
if ( cd "$ROOT" && "$PX" build "$D/probe.px" ) > "$TMP/build_vm.log" 2>&1 && [ -x "$ROOT/$D/build/probe" ]; then
    cp "$ROOT/$D/build/probe" "$TMP/probe_vm"; ok "B1 VM 轨编译"
else
    bad "B1 VM 轨编译失败：$(tail -2 "$TMP/build_vm.log" | tr '\n' ' ')"
fi
rm -rf "$ROOT/$D/build"
if ( cd "$ROOT" && "$PX" build --c "$D/probe.px" ) > "$TMP/build_c.log" 2>&1 && [ -x "$ROOT/$D/build/probe" ]; then
    cp "$ROOT/$D/build/probe" "$TMP/probe_c"; ok "B2 C 轨编译"
else
    bad "B2 C 轨编译失败：$(tail -2 "$TMP/build_c.log" | tr '\n' ' ')"
fi

battery() {
    local tr=$1
    local -a CMD
    case "$tr" in
        interp) CMD=("$PX" run "$D/probe.px") ;;
        vm)     CMD=("$TMP/probe_vm") ;;
        c)      CMD=("$TMP/probe_c") ;;
    esac
    echo "── 轨 $tr ──"

    local OUT RC L
    OUT=$(printf '' | M526_OP=file M526_PATH=/dev/stdin timeout 10 "${CMD[@]}" 2>&1); RC=$?; L=$(printf '%s\n' "$OUT" | tail -1)
    if [ "$RC" = 0 ] && [ "$L" = "RESULT|0|" ]; then ok "$tr P2 空管道 /dev/stdin ⇒ RESULT|0|"; else bad "$tr P2 实得 rc=$RC last=[$L]"; fi

    OUT=$(printf 'abc' | M526_OP=file M526_PATH=/dev/stdin timeout 10 "${CMD[@]}" 2>&1); RC=$?; L=$(printf '%s\n' "$OUT" | tail -1)
    if [ "$RC" = 0 ] && [ "$L" = "RESULT|3|abc" ]; then ok "$tr P3 'abc' 管道 /dev/stdin ⇒ RESULT|3|abc"; else bad "$tr P3 实得 rc=$RC last=[$L]"; fi

    OUT=$(M526_OP=file M526_PATH=/dev/stdin timeout 10 "${CMD[@]}" < /dev/null 2>&1); RC=$?; L=$(printf '%s\n' "$OUT" | tail -1)
    if [ "$RC" = 0 ] && [ "$L" = "RESULT|0|" ]; then ok "$tr P4 /dev/null ⇒ RESULT|0|"; else bad "$tr P4 实得 rc=$RC last=[$L]"; fi

    OUT=$(M526_OP=file M526_PATH=/proc/sys/kernel/hostname timeout 10 "${CMD[@]}" < /dev/null 2>&1); RC=$?; L=$(printf '%s\n' "$OUT" | tail -1)
    case "$L" in
        "RESULT|0|") bad "$tr P5 /proc 伪文件读出空串 [$L]" ;;
        RESULT\|*) ok "$tr P5 /proc/sys/kernel/hostname 非空" ;;
        *) bad "$tr P5 实得 rc=$RC last=[$L]" ;;
    esac

    OUT=$(printf 'abc' | M526_OP=bytes M526_PATH=/dev/stdin timeout 10 "${CMD[@]}" 2>&1); RC=$?; L=$(printf '%s\n' "$OUT" | tail -1)
    if [ "$RC" = 0 ] && [ "$L" = "RESULT|3|abc" ]; then ok "$tr P6 read_bytes('/dev/stdin') 管道 ⇒ RESULT|3|abc"; else bad "$tr P6 实得 rc=$RC last=[$L]"; fi

    OUT=$(printf 'xy' | M526_OP=file M526_PATH=/dev/fd/0 timeout 10 "${CMD[@]}" 2>&1); RC=$?; L=$(printf '%s\n' "$OUT" | tail -1)
    if [ "$RC" = 0 ] && [ "$L" = "RESULT|2|xy" ]; then ok "$tr P7 /dev/fd/0 ⇒ RESULT|2|xy"; else bad "$tr P7 实得 rc=$RC last=[$L]"; fi

    OUT=$(printf 'xyz' | M526_OP=file M526_PATH=/proc/self/fd/0 timeout 10 "${CMD[@]}" 2>&1); RC=$?; L=$(printf '%s\n' "$OUT" | tail -1)
    if [ "$RC" = 0 ] && [ "$L" = "RESULT|3|xyz" ]; then ok "$tr P8 /proc/self/fd/0 ⇒ RESULT|3|xyz"; else bad "$tr P8 实得 rc=$RC last=[$L]"; fi

    OUT=$(M526_OP=file M526_PATH="$TMP/f1" timeout 5 "${CMD[@]}" < /dev/null 2>&1); RC=$?; L=$(printf '%s\n' "$OUT" | tail -1)
    if [ "$RC" != 0 ] && [ "$RC" != 124 ] && grep -q '不是普通文件' <<< "$OUT" && grep -q 'FIFO' <<< "$OUT"; then
        ok "$tr C1 命名 FIFO read_file 5s 内 rc=$RC 含「不是普通文件」+FIFO"
    else bad "$tr C1 命名 FIFO read_file rc=$RC last=[$L]"; fi

    OUT=$(M526_OP=bytes M526_PATH="$TMP/f1" timeout 5 "${CMD[@]}" < /dev/null 2>&1); RC=$?; L=$(printf '%s\n' "$OUT" | tail -1)
    if [ "$RC" != 0 ] && [ "$RC" != 124 ] && grep -q '不是普通文件' <<< "$OUT" && grep -q 'FIFO' <<< "$OUT"; then
        ok "$tr C2 命名 FIFO read_bytes 5s 内 rc=$RC 含「不是普通文件」+FIFO"
    else bad "$tr C2 命名 FIFO read_bytes rc=$RC last=[$L]"; fi

    OUT=$(M526_OP=file M526_PATH="$TMP/adir" timeout 5 "${CMD[@]}" < /dev/null 2>&1); RC=$?; L=$(printf '%s\n' "$OUT" | tail -1)
    if [ "$RC" != 0 ] && grep -q '不是普通文件' <<< "$OUT" && grep -q '目录' <<< "$OUT"; then
        ok "$tr C3 目录 read_file 仍拒"
    else bad "$tr C3 目录 read_file rc=$RC last=[$L]"; fi

    OUT=$(M526_OP=bytes M526_PATH="$TMP/adir" timeout 5 "${CMD[@]}" < /dev/null 2>&1); RC=$?; L=$(printf '%s\n' "$OUT" | tail -1)
    if [ "$RC" != 0 ] && grep -q '不是普通文件' <<< "$OUT" && grep -q '目录' <<< "$OUT"; then
        ok "$tr C4 目录 read_bytes 仍拒"
    else bad "$tr C4 目录 read_bytes rc=$RC last=[$L]"; fi
}

battery interp
[ -x "$TMP/probe_vm" ] && battery vm || bad "跳过 vm 轨（编译失败）"
[ -x "$TMP/probe_c" ] && battery c || bad "跳过 c 轨（编译失败）"

echo "── 静态守卫 ──"
grep -q 'px_is_fd_alias_path' "$RT" && ok "S1 runtime.c px_is_fd_alias_path 在位" || bad "S1 缺 px_is_fd_alias_path"
grep -q 'px_read_nonreg_reason(&st_rd, path)' "$RT" && grep -q 'px_read_nonreg_reason(&st, path)' "$RT" && grep -q 'px_read_nonreg_reason(&st_rd, p)' "$RT" \
    && ok "S2 三处调用点都传 path" || bad "S2 调用点缺 path 实参"
grep -q 'R1006: read_bytes 大小超过上限' "$RT" && ok "S3 read_bytes 走 px_read_all" || bad "S3 read_bytes 未改走 px_read_all"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M526-STDIN-FIFO-OK"; exit 0; }
echo "M526-STDIN-FIFO-RED"; exit 1
