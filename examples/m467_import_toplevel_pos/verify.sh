#!/usr/bin/env bash
# ============================================================
# m467_import_toplevel_pos（M467 · 缺陷 1065）· 块内 import
# ------------------------------------------------------------
# 病史（0.2.466 实测，两轮复现）：
#   import 是**编译期模块合并**，只支持文件/模块顶层。写在函数体或控制流块内时，
#   三条轨给出**三种不同的失败方式，没有一个说出真因**：
#     · 解释轨 `px run`      → 静默 no-op：rc=0、零告警（模块顶层副作用永不执行）
#     · 编译轨 `pxc build`   → rc=0，C 里生成 `/* import 忽略（MVP） */`（产物照出）
#     · 用到导入名           → 拖到运行期 R1001「未定义变量」，指不到声明处
#     · lint                 → 0 错误 0 警告（本该静态检查的一轨全盲）
#   与 1061 / 1067 / 1068 同族：**同一个不受支持的写法，以静默或误导方式失败**。
#
# 修法（0 行语义变更）：parser 加 `p_block_depth`（parse_block / 括号内列模式块 /
#   匿名函数花括号体 / 括号内多行体 各 +1，单点出口），`parse_import*` 入口处
#   `> 0 ⇒ E2016`（解析期拒绝，三轨同一函数 ⇒ 天然同口径）。
#
# 判据（9 条）：
#   P1 前提：入库件是**修复后**的（块内 import 必须 rc≠0）—— 旧件会静默 rc=0
#   C1 解释轨：rc=1 · stderr 含 E2016 + 「只能写在文件或模块顶层」· 不含 R2001 / 「import 忽略」
#   C2 编译轨：build 同程序 rc≠0 · stderr 含 E2016 · **不产出** build/<name>
#   C3 位置判据：函数体 / if / for / while / try / match case / 匿名函数花括号体
#      —— 七种位置逐一必须 E2016（防"只挡函数体第一层"的假实现）
#   C4 两轨逐字节：同一程序 run 与 build 的 stderr 逐字节一致
#   C5 lint 同口径：pxlint 对块内 import 必须报 E2016（修前全盲）
#   C6 不误伤：顶层 `import` 与 `from ... import` 两轨 rc=0，且输出一致
#   C7 全仓零误报：仓内全部 .px（registry/stdlib/selfhost/examples 顶层）过 pxlint
#      ⇒ 不得出现 E2016
#   C8 负控（有牙）：把 depth 检查打桩成 `if false` ⇒ C1 语料必须回到静默 rc=0；
#      还原后 sha256 对拍（重建解释器约 50s ⇒ CI 传 --neg-skip）
#
# 用法：bash examples/m467_import_toplevel_pos/verify.sh [--neg-skip]
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"  # 缺陷 1100（M524）：门判据自足，不依赖运行器/CI 顶层 env
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -u
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
PX="$ROOT/tools/px"
SRC="$ROOT/selfhost/parse_decl.px"
W="$(mktemp -d /tmp/m469_pos.XXXXXX)"
NEG=1
[ "${1:-}" = "--neg-skip" ] && NEG=0
SHA0="$(sha256sum "$SRC" | awk '{print $1}')"
restore() {
    if [ -f "$W/parser.px.bak" ]; then cp -p "$W/parser.px.bak" "$SRC"; fi
}
trap 'restore; rm -rf "$W"' EXIT
PASS=0; FAIL=0
ok(){ echo "  ✅ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ❌ $1"; FAIL=$((FAIL+1)); }
run_i(){ ( cd "$W" && "$PX" run "$1" ) ; }
build_b(){ ( cd "$W" && "$PX" build "$1" ) ; }

echo "══ m467_import_toplevel_pos · 块内 import（缺陷 1065）══"

# ── 语料 ──
cat > "$W/hid.px" <<'EOF'
var H = 99
def hi() -> int:
    return 1
EOF
cat > "$W/fn_body.px" <<'EOF'
def f() -> int:
    import "hid.px"
    return 1
print("f=" + str(f()))
EOF
cat > "$W/fn_use.px" <<'EOF'
def f() -> int:
    import "hid.px"
    return hi()
print("r=" + str(f()))
EOF
cat > "$W/if_body.px" <<'EOF'
var n = 1
if n > 0:
    import "hid.px"
print("done")
EOF
cat > "$W/for_body.px" <<'EOF'
for i in range(2):
    import "hid.px"
print("done")
EOF
cat > "$W/while_body.px" <<'EOF'
var i = 0
while i < 1:
    import "hid.px"
    i += 1
print("done")
EOF
cat > "$W/try_body.px" <<'EOF'
def t() -> int:
    try:
        import "hid.px"
        return 1
    catch e:
        return 0
print("t=" + str(t()))
EOF
cat > "$W/match_body.px" <<'EOF'
def m(x) -> int:
    match x:
        case 1:
            import "hid.px"
            return 1
        case _:
            return 0
print("m=" + str(m(1)))
EOF
cat > "$W/closure_body.px" <<'EOF'
var f = fn () {
    import "hid.px"
    return 1
}
print("c=" + str(f()))
EOF
cat > "$W/from_body.px" <<'EOF'
def f() -> int:
    from hid import H
    return 1
print("f=" + str(f()))
EOF
cat > "$W/top_ok.px" <<'EOF'
import "hid.px"
from hid import H
print("H=" + str(H))
print("hi=" + str(hi()))
EOF

run_i fn_body.px  > "$W/a.out" 2> "$W/a.err"; rcA=$?
run_i fn_use.px   > "$W/u.out" 2> "$W/u.err"; rcU=$?
run_i top_ok.px   > "$W/t.out" 2> "$W/t.err"; rcT=$?
for p in if_body for_body while_body try_body match_body closure_body from_body; do
    run_i "$p.px" > "$W/$p.out" 2> "$W/$p.err"; eval "rc_$p=$?"
done

# ── P1 前提：入库件是修复后的 ──
if [ "$rcA" != 0 ] && grep -q 'E2016' "$W/a.err"; then
    ok "P1 前提：入库件含 E2016 检查（块内 import 已被拒绝）"
else
    bad "P1 前提不成立：入库件不是修复后（未重烘？）—— 块内 import rc=$rcA，stderr=[$(tail -1 "$W/a.err")]"
fi

# ── C1 解释轨：指向真因 ──
if [ "$rcA" = 1 ] \
   && grep -q 'E2016' "$W/a.err" \
   && grep -q '只能写在文件或模块顶层' "$W/a.err" \
   && ! grep -q 'R2001' "$W/a.err" \
   && ! grep -q '未定义变量' "$W/a.err" \
   && ! grep -q 'import 忽略' "$W/a.err"; then
    ok "C1 解释轨：rc=1 · E2016 · 指明「只能写顶层」· 不泄漏内部符号"
else
    bad "C1 失败 rc=$rcA err=[$(tail -1 "$W/a.err")]"
fi

# ── C1b 用到导入名时也不能拖到 R1001（解析期就该拒）──
if [ "$rcU" = 1 ] && grep -q 'E2016' "$W/u.err" && ! grep -q 'R1001' "$W/u.err"; then
    ok "C1b 块内 import + 使用导入名：解析期 E2016（不再拖到运行期 R1001）"
else
    bad "C1b 失败 rcU=$rcU err=[$(tail -1 "$W/u.err")]"
fi

# ── C2 编译轨 ──
rm -rf "$W/build"
build_b fn_body.px > "$W/b.log" 2> "$W/b.err"; rcB=$?
if [ "$rcB" != 0 ] && grep -q 'E2016' "$W/b.err" && [ ! -e "$W/build/fn_body" ]; then
    ok "C2 编译轨：rc=$rcB · E2016 · 未产出可执行文件"
else
    bad "C2 失败 rc=$rcB 产物=$([ -e "$W/build/fn_body" ] && echo 有 || echo 无) err=[$(tail -1 "$W/b.err")]"
fi

# ── C3 七种块位置 ──
c3_fail=""
for p in if_body for_body while_body try_body match_body closure_body from_body; do
    eval "rc=\$rc_$p"
    if [ "$rc" = 0 ] || ! grep -q 'E2016' "$W/$p.err"; then
        c3_fail="$c3_fail $p(rc=$rc)"
    fi
done
if [ -z "$c3_fail" ]; then
    ok "C3 位置判据：if/for/while/try/match/匿名函数/from —— 七种块内一律 E2016"
else
    bad "C3 失败：未被拒绝的位置=$c3_fail"
fi

# ── C4 两轨诊断行逐字节 ──
#   注：build 轨在 parser 诊断之外还多一行包装「错误: 编译失败（file）」，
#   逐字节比的是**诊断本体**（E2016 那一行），不是包装行。
grep -h 'E2016' "$W/a.err" > "$W/d_i.txt"
grep -h 'E2016' "$W/b.err" > "$W/d_b.txt"
if [ -s "$W/d_i.txt" ] && cmp -s "$W/d_i.txt" "$W/d_b.txt"; then
    ok "C4 两轨 E2016 诊断行逐字节一致"
else
    bad "C4 失败 interp=[$(cat "$W/d_i.txt")] build=[$(cat "$W/d_b.txt")]"
fi

# ── C5 lint 同口径 ──
"$ROOT/bootstrap/pxlint" "$W/fn_body.px" > "$W/lint.out" 2>&1; rcL=$?
if [ "$rcL" != 0 ] && grep -q 'E2016' "$W/lint.out"; then
    ok "C5 lint：块内 import 报 E2016（rc=$rcL）"
else
    bad "C5 失败 rc=$rcL（期望非 0 + E2016）out=[$(head -2 "$W/lint.out" | tr '\n' '|')]"
fi

# ── C6 不误伤顶层 ──
if [ "$rcT" = 0 ] && [ "$(tr '\n' '|' < "$W/t.out")" = "H=99|hi=1|" ]; then
    ok "C6 顶层 import / from import 仍正常（H=99 / hi=1）"
else
    bad "C6 失败 rc=$rcT out=[$(tr '\n' '|' < "$W/t.out")] err=[$(head -1 "$W/t.err")]"
fi

# ── C7 全仓零误报 ──
#   1404 个 .px × 52ms ≈ 73s（串行）⇒ 8 路并行（pxlint 只读，无共享状态）
find "$ROOT/registry" "$ROOT/stdlib" "$ROOT/selfhost" "$ROOT/examples" -name '*.px' -type f 2>/dev/null \
    | grep -v '/m467_import_toplevel_pos/' > "$W/c7.list"
c7_files=$(wc -l < "$W/c7.list")
xargs -a "$W/c7.list" -P 8 -I{} sh -c \
    'out=$(timeout 20 "'"$ROOT"'/bootstrap/pxlint" "{}" 2>&1); echo "$out" | grep -q "E2016" && echo "{}"' \
    > "$W/c7.hits" 2>/dev/null
c7_hits=$(wc -l < "$W/c7.hits")
if [ "$c7_hits" = 0 ] && [ "$c7_files" -gt 100 ]; then
    ok "C7 全仓零误报：$c7_files 个 .px 无一命中 E2016"
else
    bad "C7 失败：$c7_files 个文件里 $c7_hits 处 E2016（误报），前 3 个：$(head -3 "$W/c7.hits" | tr '\n' ' ')"
fi

# ── C8 负控（有牙）──
if [ "$NEG" = 1 ]; then
    cp -p "$SRC" "$W/parser.px.bak"
    python3 - "$SRC" <<'PY' > "$W/stub.log" 2>&1
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
old = '    if p_block_depth > 0:'
n = s.count(old)
assert n == 2, "打桩锚点应出现 2 次（parse_import + parse_import_from），实际 %d" % n
open(p, 'w', encoding='utf-8').write(s.replace(old, '    if false:'))
print("STUB-OK")
PY
    if grep -q 'STUB-OK' "$W/stub.log"; then
        ( cd "$ROOT" && ./tools/px build selfhost/interp.px ) > "$W/rebuild.log" 2>&1
        if [ -x "$ROOT/selfhost/build/interp" ]; then
            ( cd "$W" && PX_PXI_BIN="$ROOT/selfhost/build/interp" "$PX" run fn_body.px ) > "$W/stub.out" 2> "$W/stub.err"; rcS=$?
            if [ "$rcS" = 0 ] && [ ! -s "$W/stub.err" ] && grep -qx 'f=1' "$W/stub.out"; then
                ok "C8 负控：检查打桩后 C1 语料回到静默 rc=0（stderr 空、f=1）⇒ 判据有牙"
            else
                bad "C8 负控失效：打桩后仍被拒 rc=$rcS err=[$(head -1 "$W/stub.err")]"
            fi
        else
            bad "C8 前提不成立：打桩件重建失败（$(tail -2 "$W/rebuild.log" | tr '\n' ' ')）"
        fi
    else
        bad "C8 前提不成立：打桩锚点未命中（$(cat "$W/stub.log")）"
    fi
    restore
    SHA1="$(sha256sum "$SRC" | awk '{print $1}')"
    [ "$SHA1" = "$SHA0" ] && ok "C8b 还原对拍：parser.px sha256 一致（$SHA0）" || bad "C8b 还原失败：sha256 不一致"
else
    echo "  ⏭  C8 负控跳过（--neg-skip）"
fi

echo "── m467_import_toplevel_pos 结果：PASS=$PASS FAIL=$FAIL"
[ "$FAIL" = 0 ] && { echo "GATE-OK m467_import_toplevel_pos"; exit 0; } || exit 1
