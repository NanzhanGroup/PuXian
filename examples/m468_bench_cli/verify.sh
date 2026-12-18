#!/usr/bin/env bash
# ============================================================
# M468 · px bench 参数面（缺陷 1076）
# ------------------------------------------------------------
# 病史（2026-12-06 实测 px 0.2.466，rc 逐条单独取、不经管道）：
#   A `px bench --version` ⇒ rc=1 打用法（用法行自己写着 [--version]）；而
#     `px bench f.px g --version` 能工作，test/doc 的 --version 也都 rc=0
#     ⇒ 只有 bench 不一致。根因：tools/px 的 `bench) shift; [ $# -ge 2 ]` 守卫
#     卡在转发之前，1 参的 --version 永远到不了 pxbench.main()
#   B `--count 0`   ⇒ rc=0，输出「平均 inf ms/次」×3 轮 + 汇总 inf（**静默错值**）
#   B' `--count -3` ⇒ rc=0，「平均 -5.65 ms/次 (-176.87 次/s)」
#   C `--repeat 0`  ⇒ rc=1「运行时错误 [pb_run 行117]: R1003: 索引越界: 0 (len=0)」内部行号外泄
#   D `--count abc` ⇒ rc=1「运行时错误 [main 行154]: R1002: 无法将 'abc' 转为 int」
#   E 带参函数 ⇒ rc=1「运行时错误 [add 行8]: R1005: 调用 add 缺少参数 'a'」（指到用户代码行）
#
# 判据：
#   P1 前提（被测 tools/px 含修复标记）
#   C1 --version ⇒ rc=0 stdout 含 pxbench、stderr 空
#   C2 --help ⇒ rc=0 含「用法:」
#   C3 --count 0 ⇒ rc=2「必须 ≥ 1」且无 inf
#   C4 --count -3 ⇒ rc=2 且无负 ms/次
#   C5 --repeat 0 ⇒ rc=2 且无 R1003
#   C6 --count abc ⇒ rc=2「需要数值」且无「运行时错误」/内部行号
#   C7 带参函数 ⇒ rc=2「只支持 0 参」且无 R1005 / [add 行
#   C8 正控：0 参函数正常 3 轮且无 inf/nan；不存在的函数仍 rc=1
#   N1 负控（文本级，默认跑）：把 tools/px 的 bench 守卫桩回旧行为 ⇒ C1 必须红
#   N2 负控（编译级，约 5s，--neg-skip 跳过）：从当前 pxbench.px 桩回旧行为现场重编
#      ⇒ C3 必须回到 rc=0+inf、C7 必须回到 R1005（判据有牙的前提自证）
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"  # 缺陷 1100（M524）：门判据自足，不依赖运行器/CI 顶层 env
set -uo pipefail
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败" >&2; exit 2; }
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SELF_DIR/../.." && pwd)
NEG=1
while [ $# -gt 0 ]; do
    case "$1" in
        --neg-skip) NEG=0 ;;
        --root) shift; ROOT=$1 ;;
        *) echo "未知参数：$1" >&2; exit 2 ;;
    esac
    shift
done
PX="$ROOT/tools/px"
pass=0; fail=0; nscan=0; red=()
ok(){ pass=$((pass+1)); nscan=$((nscan+1)); echo "  PASS  $*"; }
no(){ fail=$((fail+1)); nscan=$((nscan+1)); red+=("$1"); echo "  FAIL  $1 — ${2:-}"; }
say(){ echo "── $*"; }

[ -x "$PX" ] || { echo "❌ 找不到可执行 $PX" >&2; exit 3; }
W=$(mktemp -d /tmp/m468bench.XXXXXX); trap 'rm -rf "$W"' EXIT

cat > "$W/b2.px" <<'PXEOF'
def zero() -> int:
    return 42
def add(a: int, b: int) -> int:
    return a + b
PXEOF

# runb <args...>：rc 落 RC，输出落 $W/o.txt / $W/e.txt（不经管道取 rc）
RC=0
runb(){ "$PX" bench "$@" > "$W/o.txt" 2> "$W/e.txt"; RC=$?; }

say "[P1] 前提"
nscan=$((nscan+1))
if grep -q "缺陷 1076-A" "$PX" && grep -q "只支持 0 参" "$ROOT/tools/pxbench.px"; then
    pass=$((pass+1)); echo "  PASS  P1 前提：tools/px 与 pxbench.px 均含修复标记"
else
    fail=$((fail+1)); red+=("P1"); echo "  FAIL  P1 前提不成立（被测为旧件）⇒ 判据不生效，按红处理"
    echo "M468-BENCH-CLI-FAIL nscan=$nscan fails=$fail（前提不成立）"; exit 1
fi

say "[C1] px bench --version"
runb --version
if [ "$RC" = 0 ] && grep -q 'pxbench' "$W/o.txt" && [ ! -s "$W/e.txt" ]; then
    ok "C1 rc=0 · stdout 含 pxbench · stderr 空"
else
    no "C1 px bench --version" "rc=$RC out=$(head -1 "$W/o.txt") err=$(head -1 "$W/e.txt")"
fi

say "[C2] px bench --help"
runb --help
if [ "$RC" = 0 ] && grep -q '用法:' "$W/o.txt"; then ok "C2 rc=0 · 含用法"; else no "C2 --help" "rc=$RC"; fi

say "[C3] --count 0"
runb "$W/b2.px" zero --count 0
if [ "$RC" = 2 ] && grep -q '必须 ≥ 1' "$W/e.txt" && ! grep -q 'inf' "$W/o.txt"; then
    ok "C3 rc=2 · 「必须 ≥ 1」· 无 inf"
else
    no "C3 --count 0" "rc=$RC · inf 行=$(grep -c inf "$W/o.txt")"
fi

say "[C4] --count -3"
runb "$W/b2.px" zero --count -3
if [ "$RC" = 2 ] && ! grep -qE '平均 -' "$W/o.txt"; then ok "C4 rc=2 · 无负 ms/次"; else no "C4 --count -3" "rc=$RC"; fi

say "[C5] --repeat 0"
runb "$W/b2.px" zero --count 5 --repeat 0
if [ "$RC" = 2 ] && ! grep -q 'R1003' "$W/o.txt" "$W/e.txt"; then ok "C5 rc=2 · 无 R1003"; else no "C5 --repeat 0" "rc=$RC"; fi

say "[C6] --count abc"
runb "$W/b2.px" zero --count abc
if [ "$RC" = 2 ] && grep -q '需要数值' "$W/e.txt" && ! grep -q '运行时错误' "$W/e.txt" && ! grep -q '\[main 行' "$W/e.txt"; then
    ok "C6 rc=2 ·「需要数值」· 无内部行号"
else
    no "C6 --count abc" "rc=$RC err=$(head -1 "$W/e.txt")"
fi

say "[C7] 带参函数"
runb "$W/b2.px" add --count 5
if [ "$RC" = 2 ] && grep -q '只支持 0 参' "$W/e.txt" && ! grep -q 'R1005' "$W/e.txt" && ! grep -q '\[add 行' "$W/e.txt"; then
    ok "C7 rc=2 ·「只支持 0 参」· 不报用户行 R1005"
else
    no "C7 带参函数" "rc=$RC err=$(head -1 "$W/e.txt")"
fi

say "[C8] 正控（不误伤）"
runb "$W/b2.px" zero --count 5
p1=0
[ "$RC" = 0 ] && grep -q '第 3 轮' "$W/o.txt" && ! grep -qE 'inf|nan' "$W/o.txt" && p1=1
runb "$W/b2.px" nope
p2=0
[ "$RC" = 1 ] && grep -q '未找到函数' "$W/e.txt" && p2=1
if [ "$p1" = 1 ] && [ "$p2" = 1 ]; then
    ok "C8 0 参正常出 3 轮无 inf/nan；不存在的函数仍 rc=1"
else
    no "C8 正控" "zero_ok=$p1 nope_rc=$RC"
fi

# ---------- N1 文本级负控：把 bench 守卫桩回旧行为 ----------
say "[N1] 负控（守卫桩回旧行为 ⇒ C1 必须红）"
mkdir -p "$W/stub/tools" "$W/stub/bootstrap"
cp "$PX" "$W/stub/tools/px"; sed -i 's/^SELFHOST_VER=.*/SELFHOST_VER="0.0.0"/' "$W/stub/tools/px" 2>/dev/null || true
python3 - "$W/stub/tools/px" <<'PY'
import re,sys
p=sys.argv[1]; s=open(p).read()
new = '    bench) shift; [ $# -ge 2 ] || { echo "用法" >&2; exit 1; }; cmd_bench "$@" ;;\n'
s2 = re.sub(r'    bench\) shift; case "\$\{1:-\}" in\n(?:.*\n)*?           esac ;;\n', new, s, count=1)
open(p,'w').write(s2)
print("STUBBED" if s2!=s else "NOCHANGE")
PY
chmod +x "$W/stub/tools/px"
( cd "$W/stub" && ./tools/px bench --version > "$W/s_o.txt" 2> "$W/s_e.txt" ); SRC=$?
nscan=$((nscan+1))
if [ "$SRC" != 0 ] && ! grep -q 'pxbench' "$W/s_o.txt"; then
    pass=$((pass+1)); echo "  PASS  N1 桩掉守卫后 --version 又回到 rc=$SRC 打用法 ⇒ C1 有牙"
else
    fail=$((fail+1)); red+=("N1"); echo "  FAIL  N1 桩掉守卫后仍 rc=0 ⇒ C1 测的不是这个守卫"
fi

# ---------- N2 编译级负控：现场重编「修前 pxbench」 ----------
if [ "$NEG" = 1 ]; then
    say "[N2] 负控（pxbench 桩回旧行为 ⇒ C3/C7 必须红；约 5s）"
    mkdir -p "$W/neg"
    cp "$ROOT/tools/pxbench.px" "$ROOT/tools/pxslice.px" "$W/neg/"
    python3 - "$W/neg/pxbench.px" <<'PY'
import re,sys
p=sys.argv[1]; s=open(p).read()
s2=re.sub(r'    if count < 1:\n(?:.*\n)*?        exit\(2\)\n    if repeat < 1:\n(?:.*\n)*?        exit\(2\)\n', '', s, count=1)
s3=re.sub(r'    if trim\(fparams\) != "":\n(?:.*\n)*?        return 2\n', '', s2, count=1)
open(p,'w').write(s3)
print("STUBBED range=%s params=%s" % (s2!=s, s3!=s2))
PY
    ( cd "$W/neg" && "$PX" build --c pxbench.px > "$W/neg_build.log" 2>&1 ); BRC=$?
    NEGBIN="$W/neg/build/pxbench"
    nscan=$((nscan+1))
    if [ "$BRC" = 0 ] && [ -x "$NEGBIN" ]; then
        pass=$((pass+1)); echo "  PASS  N2 前提：修前件现场重编成功（$NEGBIN）"
    else
        fail=$((fail+1)); red+=("N2-premise"); echo "  FAIL  N2 前提不成立：重编 rc=$BRC（$(tail -1 "$W/neg_build.log")）"
    fi
    if [ -x "$NEGBIN" ]; then
        PX_PXI="$ROOT/bootstrap/pxi" "$NEGBIN" "$W/b2.px" zero --count 0 > "$W/n_o.txt" 2>&1; NRC=$?
        nscan=$((nscan+1))
        if [ "$NRC" = 0 ] && grep -q 'inf' "$W/n_o.txt"; then
            pass=$((pass+1)); echo "  PASS  N2a 修前件 --count 0 ⇒ rc=0 + inf ⇒ C3 有牙"
        else
            fail=$((fail+1)); red+=("N2a"); echo "  FAIL  N2a 修前件没有红（rc=$NRC）⇒ C3 判据无牙"
        fi
        PX_PXI="$ROOT/bootstrap/pxi" "$NEGBIN" "$W/b2.px" add > "$W/n_p.txt" 2>&1; NRC2=$?
        nscan=$((nscan+1))
        if grep -q 'R1005' "$W/n_p.txt"; then
            pass=$((pass+1)); echo "  PASS  N2b 修前件带参函数 ⇒ R1005 ⇒ C7 有牙"
        else
            fail=$((fail+1)); red+=("N2b"); echo "  FAIL  N2b 修前件带参没有 R1005（rc=$NRC2）⇒ C7 判据无牙"
        fi
    fi
else
    echo "  ⏭  N2 负控跳过（--neg-skip）"
fi

echo
[ "$nscan" -le 0 ] && { echo "  FAIL 扫描面为 0 ⇒ 判红"; echo "M468-BENCH-CLI-FAIL nscan=0"; exit 1; }
echo "  nscan=$nscan · pass=$pass · fails=$fail"
if [ "$fail" = 0 ]; then echo "M468-BENCH-CLI-OK nscan=$nscan"; exit 0; fi
echo "M468-BENCH-CLI-FAIL nscan=$nscan fails=$fail · 红：${red[*]}"; exit 1
