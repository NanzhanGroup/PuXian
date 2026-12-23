#!/usr/bin/env bash
# ============================================================
# selfhost/check_m535_kqueue.sh —— M535：darwin epoll→kqueue 垫片的门（Linux 宿主可跑）
# ------------------------------------------------------------
# 为什么能在 Linux 上守 macOS 的代码：把 <sys/event.h> 换成 tests/darwin/mock_include
#   + tests/darwin/kq_mock.c（poll 驱动的 kqueue mock），被测源码与 macOS 产品构建**同一份**
#   （runtime/darwin/shim/darwin_compat.c）。macOS 真机那档在 ci.yml 的 macos job。
#
# 判据：
#   P1 正控：单测 tests/darwin/test_epoll_shim.c 全绿（32 断言，含读/写/DEL/MOD/EOF/合并/ET）
#   N1 负控：漏 EV_DELETE（EPOLL_CTL_DEL 不摘滤器）        ⇒ T4-del 必红
#   N2 负控：EV_EOF 不映射 EPOLLRDHUP                    ⇒ T5-rdhup 必红
#   N3 负控：同 fd 读+写不合并（两条事件）                ⇒ T7-merge 必红
#   N4 负控：EPOLLET 不映射 EV_CLEAR                      ⇒ T8-et 必红
#   前提自证：被测源码/测试/mock 三件在场；变异点 regex 必须命中（命中 0 ⇒ rc=3 前提不成立）
# 退出码：0 全过 / 1 有违例 / 3 前提不成立
# ============================================================
set -uo pipefail
cd "$(cd "$(dirname "$0")/.." && pwd)" || exit 3
ROOT=$PWD
# M276：门级互斥锁（本门在 mktemp 副本上跑，不就地改仓库；但 GATE-LOCK-GUARD J1 要求每门都 source）
. "$ROOT/selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
SHIM="$ROOT/runtime/darwin/shim/darwin_compat.c"
HDR="$ROOT/runtime/darwin/shim/sys/epoll.h"
TEST="$ROOT/tests/darwin/test_epoll_shim.c"
MOCK="$ROOT/tests/darwin/kq_mock.c"
MOCKINC="$ROOT/tests/darwin/mock_include"
CC="${CC:-gcc}"

PASS=0; FAIL=0
ok()  { echo "  ✅ $*"; PASS=$((PASS+1)); }
bad() { echo "  ❌ $*"; FAIL=$((FAIL+1)); }

for f in "$SHIM" "$HDR" "$TEST" "$MOCK"; do
    [ -f "$f" ] || { echo "❌ 前提不成立：缺 $f" >&2; exit 3; }
done
[ -d "$MOCKINC/sys" ] || { echo "❌ 前提不成立：缺 $MOCKINC/sys/event.h" >&2; exit 3; }
command -v "$CC" >/dev/null 2>&1 || { echo "❌ 前提不成立：缺编译器 $CC" >&2; exit 3; }

TMP="$(mktemp -d "${TMPDIR:-/tmp}/m535_kqueue.XXXXXX")" || exit 3
trap 'rm -rf "$TMP"' EXIT

build_run() {   # $1=shim 源 $2=输出前缀 → 写出 $2.out；返回单测 rc
    "$CC" -O1 -g -Wall -Wextra -static -I "$MOCKINC" -I "$ROOT/runtime/darwin/shim" \
        -o "$2.bin" "$TEST" "$MOCK" "$1" >"$2.cc.log" 2>&1 || { echo "BUILD-FAIL"; return 99; }
    "$2.bin" > "$2.out" 2>&1
    return $?
}

# ── P1 正控 ──
build_run "$SHIM" "$TMP/p1"; rc=$?
if [ "$rc" = 0 ] && grep -q "M535-EPOLL-SHIM-TESTS pass=32 fail=0" "$TMP/p1.out"; then
    ok "P1 正控：单测 32/32 通过（pass=32 fail=0）"
else
    bad "P1 正控不过：rc=$rc $([ "$rc" = 99 ] && echo BUILD-FAIL)"; tail -5 "$TMP/p1.out" 2>/dev/null
    tail -5 "$TMP/p1.cc.log" 2>/dev/null; echo "════ m535_kqueue: 通过 $PASS · 失败 $FAIL ════"; exit 1
fi

# ── 负控：对 darwin_compat.c 的临时副本做变异，逐条断言「必红且红在预期用例」──
# 用法：mutate_case <名> <python 替换 (old, new)> <期望红的用例标记>
mutate_case() {
    local name="$1" old="$2" new="$3" expect="$4"
    cp -f "$SHIM" "$TMP/mut.c"
    if ! python3 - "$TMP/mut.c" "$old" "$new" <<'PY'
import sys
p, old, new = sys.argv[1], sys.argv[2], sys.argv[3]
s = open(p, encoding='utf-8').read()
if s.count(old) != 1:
    sys.exit(3)
open(p, 'w', encoding='utf-8').write(s.replace(old, new))
PY
    then
        bad "$name 前提不成立：变异点未唯一命中（源码改动了？）"
        return
    fi
    build_run "$TMP/mut.c" "$TMP/mut"; local rc=$?
    if [ "$rc" = 99 ]; then
        bad "$name 变异后编不过（负控无效：应红在断言，不是编译）"; tail -3 "$TMP/mut.cc.log"; return
    fi
    if [ "$rc" != 0 ] && grep -q "FAIL $expect" "$TMP/mut.out"; then
        ok "$name 负控成立：rc=${rc}，红在 $expect"
    elif [ "$rc" != 0 ]; then
        bad "$name 负控红因不对：rc=$rc 但没有 FAIL $expect"; grep 'FAIL' "$TMP/mut.out" | head -3
    else
        bad "$name 负控失败：变异后单测仍全绿（判据没牙）"
    fi
}

mutate_case "N1 漏 EV_DELETE" \
    '(void)dkq_apply(in->kq, fd, 0);' \
    '/* MUT: 漏 EPOLL_CTL_DEL */' \
    "T4-del"

mutate_case "N2 EV_EOF 不映射 EPOLLRDHUP" \
    'm |= EPOLLRDHUP;                 /* 对端 FIN：Linux epoll 的 EPOLLRDHUP 语义 */' \
    '/* MUT: 漏 RDHUP */' \
    "T5-rdhup"

mutate_case "N3 同 fd 不合并" \
    'if (outfds[j] == fd) { evs[j].events |= m; merged = 1; break; }' \
    'if (0) { (void)j; }' \
    "T7-merge"

mutate_case "N4 EPOLLET 不映射 EV_CLEAR" \
    'if (events & EPOLLET) fl |= EV_CLEAR;' \
    '/* MUT: 漏 EV_CLEAR */' \
    "T8-et"

echo
echo "════ m535_kqueue: 通过 $PASS · 失败 $FAIL ════"
[ "$FAIL" -eq 0 ] || exit 1
echo "M535-KQUEUE-OK"
exit 0
