#!/usr/bin/env bash
# ============================================================
# m522_exec_errno —— 缺陷 1114：exec 家族把 errno 丢掉，只留 rc=127
# ------------------------------------------------------------
# 病史（修前 0.2.521，两轨一致）：os_capture("/nope/nope") ⇒ {rc:127, stderr:"", stdout:""}；
#   不可执行文件、cwd 不存在 同样「127 + 空 stderr」—— 三种完全不同的失败压成同一个形状。
# 修法：子进程 fork 路径的所有 `_exit(127)` 前写一行诊断到 fd 2
#   （px: <what> 失败(<detail>): <strerror>(errno)），退出码口径不变（仍 127）；
#   覆盖 os_spawn / os_spawn_capture / os_popen 三处子进程路径。
# 判据：C1 命令不存在 · C2 不可执行 · C3 cwd 不存在 必须带 errno 文本 · C4 三例 rc 仍 127 ·
#       C5/C6/C7 正控（正常命令干净 / 自写 stderr 原样 / 合并输出）· C8 os_spawn 缺命令 wait 127 ·
#       N1 前提自证 · 两轨（解释 / C）。
# 用法：bash examples/m522_exec_errno/verify.sh
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"  # 缺陷 1100（M524）：门判据自足，不依赖运行器/CI 顶层 env
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m522_exec_errno
TMP=$(mktemp -d /tmp/m522_execerr.XXXXXX)
trap 'rm -rf "$TMP"; rm -rf "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

printf '#!/bin/sh\necho hi\n' > "$TMP/noexec"; chmod 644 "$TMP/noexec"

cat > "$TMP/probe.px" <<PXEOF
def show(label, d):
    print(label + " rc=" + str(d["rc"]) + " err=[" + d["stderr"] + "] out=[" + d["stdout"] + "]")
show("c1_missing", os_capture("$TMP/nope_cmd", []))
show("c2_noexec", os_capture("$TMP/noexec", []))
show("c3_cwd", os_capture("/bin/echo", ["x"], {"cwd": "$TMP/nope_dir"}))
show("c5_ok", os_capture("/bin/echo", ["hi"]))
show("c6_self_err", os_capture("/bin/sh", ["-c", "echo boom 1>&2"]))
let sc = os_spawn_capture("/bin/sh", ["-c", "echo merged; echo e 1>&2"])
print("c7_spawn_capture rc=" + str(sc[0]) + " out=[" + sc[1] + "]")
let p = os_spawn("$TMP/nope_cmd2", [])
print("c8_spawn_wait =" + str(os_wait(p)))
PXEOF

( cd "$TMP" && "$PX" run "$TMP/probe.px" ) > "$TMP/interp.out" 2>&1; IRC=$?
if ( cd "$ROOT" && "$PX" build "$TMP/probe.px" ) > "$TMP/build.log" 2>&1; then
    BIN="$(ls -t "$TMP"/build/probe 2>/dev/null | head -1)"
else
    BIN=""
fi
if [ -n "$BIN" ] && [ -x "$BIN" ]; then
    ( cd "$TMP" && "$BIN" ) > "$TMP/c.out" 2>&1; CRC=$?
else
    CRC=99; : > "$TMP/c.out"; tail -3 "$TMP/build.log" | sed 's/^/     /'
fi
sed 's/^/   interp /' "$TMP/interp.out" | head -12
sed 's/^/   c      /' "$TMP/c.out" | head -12

for tr in interp c; do
    f="$TMP/$tr.out"
    [ "$tr" = interp ] && rc=$IRC || rc=$CRC
    [ "$rc" = 0 ] || { bad "$tr 轨 rc=$rc"; continue; }
    echo "── $tr 轨 ──"
    l=$(grep -m1 '^c1_missing ' "$f")
    [[ "$l" == *"No such file or directory"* ]] && ok "$tr C1 命令不存在带 errno" || bad "$tr C1 无诊断（$l）"
    l=$(grep -m1 '^c2_noexec ' "$f")
    [[ "$l" == *"Permission denied"* ]] && ok "$tr C2 不可执行带 errno" || bad "$tr C2 无诊断（$l）"
    l=$(grep -m1 '^c3_cwd ' "$f")
    [[ "$l" == *"No such file or directory"* ]] && ok "$tr C3 cwd 不存在带 errno" || bad "$tr C3 无诊断（$l）"
    for k in c1_missing c2_noexec c3_cwd; do
        l=$(grep -m1 "^$k " "$f")
        [[ "$l" == *" rc=127 "* ]] && ok "$tr C4 $k 仍 rc=127" || bad "$tr C4 $k 退出码变了（$l）"
    done
    l=$(grep -m1 '^c5_ok ' "$f")
    [[ "$l" == *"rc=0 err=[] out=[hi"* ]] && ok "$tr C5 正常命令干净" || bad "$tr C5 被污染（$l）"
    l=$(grep -m1 '^c6_self_err ' "$f")
    [[ "$l" == *"err=[boom"* ]] && ok "$tr C6 命令自写 stderr 原样" || bad "$tr C6 stderr 未原样（$l）"
    l=$(grep -m1 '^c7_spawn_capture ' "$f")
    [[ "$l" == *"rc=0 out=[merged"* ]] && ok "$tr C7 os_spawn_capture 合并输出" || bad "$tr C7 回归（$l）"
    l=$(grep -m1 '^c8_spawn_wait ' "$f")
    [[ "$l" == *"c8_spawn_wait =127"* ]] && ok "$tr C8 os_spawn 缺命令 wait 仍 127" || bad "$tr C8 退出码变了（$l）"
done

echo "── 静态守卫 ──"
grep -q 'px_child_exec_fail' "$ROOT/runtime/runtime.c" \
    && ok "S1 runtime.c 子进程失败诊断 helper 在位" || bad "S1 缺 px_child_exec_fail"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M522-EXEC-ERRNO-OK"; exit 0; }
echo "M522-EXEC-ERRNO-RED"; exit 1
