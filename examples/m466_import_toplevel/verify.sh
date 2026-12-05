#!/usr/bin/env bash
# ============================================================
# m466_import_toplevel（M466 · 缺陷 1061）· import 静默丢弃模块顶层语句
# ------------------------------------------------------------
# 病史（观音分支台账 W55-35 → 东月主线实测复现）：
#   import 只合并定义类语句（设计，AST 合并模型），但**丢弃时零提示**：
#     A `M.set("k","v")` / `print(...)` 在模块顶层不执行 —— 变量在、内容空（最难排查）；
#     B `type X const (...)` 不在定义白名单 ⇒ 整条丢弃 ⇒ `Color.Red` 运行期 R1001，
#       **编译轨连警告都没有、产物照出**（「能编译成功、跑到才炸」缺陷 932 同族）；
#     C 模块 `def main()` 设计性不导出（M-B6 防 fn_main 冲突），但同样零提示。
#   修法=只杀静默（不改语义）：丢弃时记账 {语句种类, 行号}，加载完一次性告警；
#   `PX_STRICT_MODULE=1` 升 E4004（非声明语句）/ E4005（模块 main）。
#
# 判据（9 条）：
#   P1 前提：入库件确实是**修复后**的（告警出现），且语料确实被 import（stdout 有值）
#   C1 面 A：告警含 模块名 + 条数 + 语句种类@行号；rc=0；**运行结果与修前一致**（42/{}）
#   C2 面 A 严格：PX_STRICT_MODULE=1 ⇒ rc≠0 + E4004
#   C3 不误报：纯声明模块 ⇒ stderr 零警告，且程序正常输出
#   C3b 位置判据：同样的语句写在**函数体内** ⇒ 零警告（防"扫全文件"式假实现）
#   C4 两轨同口径：解释轨与编译轨的告警行**逐字节一致**
#   C5 负控（有牙）：把告警调用打桩 ⇒ C1 断言必红（重建解释器 + 还原 sha256 对拍）
#   C6 面 B：TypeConst 两轨导出（Color.Red=1 / name_of(2)=c2）
#   C7 选择性导入：`from tmod import Color` 成功；未导入名**使用时必须 R1001**（不静默给错值）
#   C8 面 C：模块 main 告警含「不会导出 main」且**不含**「非声明语句」；行号 > 0
#
# 用法：bash examples/m466_import_toplevel/verify.sh [--neg-skip]
#   --neg-skip 跳过 C5（CI 用；C5 要重建解释器，约 50s）
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
PX="$ROOT/tools/px"
SRC="$ROOT/selfhost/cg_module.px"
W="$(mktemp -d /tmp/m466_toplevel.XXXXXX)"
NEG=1
[ "${1:-}" = "--neg-skip" ] && NEG=0
SHA0="$(sha256sum "$SRC" | awk '{print $1}')"
restore() {
    if [ -f "$W/cg_module.px.bak" ]; then cp -p "$W/cg_module.px.bak" "$SRC"; fi
}
trap 'restore; rm -rf "$W"' EXIT
PASS=0; FAIL=0
ok(){ echo "  ✅ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ❌ $1"; FAIL=$((FAIL+1)); }
run_i(){ ( cd "$W" && "$PX" run "$1" ) ; }            # 解释轨（stdout+stderr 合并由调用方决定）
build_b(){ ( cd "$W" && "$PX" build "$1" ) ; }

echo "══ m466_import_toplevel · import 静默丢弃顶层语句（缺陷 1061）══"

# ── 语料 ──
cat > "$W/mod.px" <<'EOF'
var M = {}
M.set("k", "v")
print("[mod] top-level executed")
var SCALAR = 42
EOF
cat > "$W/main.px" <<'EOF'
import "mod.px"
print(SCALAR)
print(M)
EOF
cat > "$W/tmod.px" <<'EOF'
type Color const (Red = 1, Green = 2)
def name_of(c):
    return "c" + str(c)
EOF
cat > "$W/tmain.px" <<'EOF'
import "tmod.px"
print(Color.Red)
print(name_of(2))
EOF
cat > "$W/mmod.px" <<'EOF'
def main():
    return 1
def helper():
    return 7
EOF
cat > "$W/mmain.px" <<'EOF'
import "mmod.px"
print(helper())
EOF
cat > "$W/puremod.px" <<'EOF'
def add1(x):
    return x + 1
enum E:
    A
    B
EOF
cat > "$W/puremain.px" <<'EOF'
import "puremod.px"
print(add1(1))
EOF
cat > "$W/inmod.px" <<'EOF'
def helper():
    var M2 = {}
    M2.set("k", "v")
    print("inside")
    return 1
EOF
cat > "$W/inmain.px" <<'EOF'
import "inmod.px"
print(helper())
EOF
cat > "$W/c7a.px" <<'EOF'
from tmod import Color
print(Color.Red)
EOF
cat > "$W/c7c.px" <<'EOF'
from tmod import Nope
print(Nope)
EOF

run_i main.px > "$W/a.out" 2> "$W/a.err"; rcA=$?
run_i puremain.px > "$W/pure.out" 2> "$W/pure.err"; rcP=$?
run_i inmain.px > "$W/in.out" 2> "$W/in.err"; rcI=$?
run_i tmain.px > "$W/t.out" 2> "$W/t.err"; rcT=$?
run_i mmain.px > "$W/m.out" 2> "$W/m.err"; rcM=$?
run_i c7a.px > "$W/c7a.out" 2> "$W/c7a.err"; rc7a=$?
run_i c7c.px > "$W/c7c.out" 2> "$W/c7c.err"; rc7c=$?
( cd "$W" && PX_STRICT_MODULE=1 "$PX" run main.px ) > "$W/strict.out" 2> "$W/strict.err"; rcS=$?

# ── P1 前提：入库件是修复后的 + 语料真被 import ──
if grep -q '非声明语句被跳过' "$W/a.err" && grep -qx '42' "$W/a.out"; then
    ok "P1 前提：入库件含 M466 告警 且 import 生效（stdout=42）"
else
    bad "P1 前提不成立：入库件不是修复后（未重烘？）或语料没被 import —— 后续判据无意义"
fi

# ── C1 面 A：内容 + 不改变行为 ──
if [ "$rcA" = 0 ] \
   && grep -q "模块 'mod.px'" "$W/a.err" \
   && grep -q '顶层有 2 条非声明语句' "$W/a.err" \
   && grep -q 'ExprStmt@2' "$W/a.err" && grep -q 'ExprStmt@3' "$W/a.err" \
   && [ "$(sed -n '1p' "$W/a.out")" = "42" ] && [ "$(sed -n '2p' "$W/a.out")" = "{}" ]; then
    ok "C1 面 A：告警含 模块名+条数+种类@行号；rc=0；行为不变（42 / {}）"
else
    bad "C1 失败 rc=$rcA out=[$(tr '\n' '|' < "$W/a.out")] err=[$(tail -1 "$W/a.err")]"
fi

# ── C2 面 A 严格模式 ──
if [ "$rcS" != 0 ] && grep -q 'E4004' "$W/strict.err"; then
    ok "C2 严格模式：PX_STRICT_MODULE=1 ⇒ rc=$rcS + E4004"
else
    bad "C2 失败 rc=$rcS（期望非 0 + E4004）err=[$(tail -1 "$W/strict.err")]"
fi

# ── C3 不误报：纯声明模块零警告 ──
if [ "$rcP" = 0 ] && [ "$(cat "$W/pure.out")" = "2" ] && [ ! -s "$W/pure.err" ]; then
    ok "C3 纯声明模块：零警告 + 输出正常（2）"
else
    bad "C3 失败 rc=$rcP out=[$(cat "$W/pure.out")] err=[$(cat "$W/pure.err")]"
fi

# ── C3b 位置判据：函数体内语句不告警 ──
if [ "$rcI" = 0 ] && [ ! -s "$W/in.err" ] && grep -q 'inside' "$W/in.out"; then
    ok "C3b 函数体内 ExprStmt 不告警（判据按语句位置，不是全文件扫描）"
else
    bad "C3b 失败 rc=$rcI err=[$(cat "$W/in.err")]"
fi

# ── C4 两轨告警行逐字节一致 ──
build_b main.px > "$W/b.log" 2> "$W/b.err"
grep -h '\[警告\] 模块' "$W/a.err" | head -1 > "$W/w_i.txt"
grep -h '\[警告\] 模块' "$W/b.err" | head -1 > "$W/w_b.txt"
if [ -s "$W/w_i.txt" ] && cmp -s "$W/w_i.txt" "$W/w_b.txt"; then
    ok "C4 两轨告警逐字节一致"
else
    bad "C4 失败 interp=[$(cat "$W/w_i.txt")] build=[$(cat "$W/w_b.txt")]"
fi

# ── C6 面 B：TypeConst 两轨导出 ──
b_ok=0
if [ "$rcT" = 0 ] && [ "$(tr '\n' '|' < "$W/t.out")" = "1|c2|" ]; then b_ok=1; fi
build_b tmain.px > "$W/tb.log" 2>&1
tb_ok=0
if [ -x "$W/build/tmain" ] && [ "$(tr '\n' '|' < <("$W/build/tmain" 2>&1))" = "1|c2|" ]; then tb_ok=1; fi
[ "$b_ok" = 1 ] && [ "$tb_ok" = 1 ] && ok "C6 TypeConst 导出：两轨均 Color.Red=1 / name_of(2)=c2" || bad "C6 失败 interp=[$(tr '\n' '|' < "$W/t.out")] build_ok=$tb_ok"

# ── C7 选择性导入 ──
if [ "$rc7a" = 0 ] && [ "$(cat "$W/c7a.out")" = "1" ] && [ "$rc7c" != 0 ] && grep -q "R1001" "$W/c7c.err"; then
    ok "C7 from tmod import Color 成功；未导入名使用时 R1001（不静默给错值）"
else
    bad "C7 失败 rc7a=$rc7a out=[$(cat "$W/c7a.out")] rc7c=$rc7c"
fi

# ── C8 面 C：措辞分流 + 行号 ──
if [ "$rcM" = 0 ] && grep -q '不会导出' "$W/m.err" && grep -q 'main' "$W/m.err" \
   && ! grep -q '非声明语句' "$W/m.err" && grep -q 'mmod.px' "$W/m.err" && ! grep -q '@0' "$W/m.err"; then
    ok "C8 模块 main：措辞为「不会导出」、不含「非声明语句」、行号 > 0"
else
    bad "C8 失败 err=[$(cat "$W/m.err")]"
fi

# ── C5 负控（有牙）：打桩告警 ⇒ C1 必须红 ──
if [ "$NEG" = 1 ]; then
    cp -p "$SRC" "$W/cg_module.px.bak"
    python3 - "$SRC" <<'PY' > "$W/stub.log" 2>&1
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
old = '        cgm_pwarn(dmsg + "；改用 def + 显式调用")'
assert s.count(old) == 1, "打桩锚点不唯一: %d" % s.count(old)
open(p, 'w', encoding='utf-8').write(s.replace(old, '        let _m466_stub = 0'))
print("STUB-OK")
PY
    if grep -q 'STUB-OK' "$W/stub.log"; then
        ( cd "$ROOT" && ./tools/px build selfhost/interp.px ) > "$W/rebuild.log" 2>&1
        if [ -x "$ROOT/selfhost/build/interp" ]; then
            ( cd "$W" && PX_PXI_BIN="$ROOT/selfhost/build/interp" "$PX" run main.px ) > "$W/stub.out" 2> "$W/stub.err"
            if [ ! -s "$W/stub.err" ] && [ "$(tr '\n' '|' < "$W/stub.out")" = "42|{}|" ]; then
                ok "C5 负控：告警打桩后 C1 断言必红（stderr 空、行为不变）⇒ 判据有牙"
            else
                bad "C5 负控失效：打桩后仍有告警 ⇒ C1 不是由被测代码产生 err=[$(cat "$W/stub.err")]"
            fi
        else
            bad "C5 前提不成立：打桩件重建失败（$(tail -2 "$W/rebuild.log" | tr '\n' ' ')）"
        fi
    else
        bad "C5 前提不成立：打桩锚点未命中（$(cat "$W/stub.log")）"
    fi
    restore
    SHA1="$(sha256sum "$SRC" | awk '{print $1}')"
    [ "$SHA1" = "$SHA0" ] && ok "C5b 还原对拍：cg_module.px sha256 一致（$SHA0）" || bad "C5b 还原失败：sha256 不一致"
else
    echo "  ⏭  C5 负控跳过（--neg-skip）"
fi

echo "── m466_import_toplevel 结果：PASS=$PASS FAIL=$FAIL"
[ "$FAIL" = 0 ] && { echo "GATE-OK m466_import_toplevel"; exit 0; } || exit 1
