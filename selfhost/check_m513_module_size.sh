#!/usr/bin/env bash
. "$(dirname "$0")/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
# ============================================================
# M513 门 · D1230：selfhost 大模块拆分（工程债）
# ------------------------------------------------------------
# 主题：selfhost/*.px 里最大的三个文件按职责拆开（只搬家不改语义），
#   把「一次整读会记不准」的 6× 超长文件降到 ≤700/≤600/≤500 行。
#   拆后：
#     bc_emit.px  2946 → 6 件（core/expr/call/stmt/ctrl/module，各 ≤700）+ 聚合壳
#     parser.px   1807 → 6 件（core/stmt/decl/expr/atom/type，各 ≤600）+ 入口壳
#     ibuiltin.px 1657 → 5 件（str/cont/num/net/sys，各 ≤500）+ 派发壳
#
# 判据：
#   [1] 体量：17 个拆分件逐件 ≤ 阈值（且扫描面 == 17，少了就是没扫到）
#   [2] 聚合壳接线：bc_emit.px / parser.px / ibuiltin.px 的 import 覆盖全部拆件
#   [3] 状态唯一：bc_emit 的三个模块级状态只在 bc_emit_core.px 声明；
#       parser 的顶层 var/let 只在 parser_core.px（拆件里 0 处）
#   [4] 负控 A（尺寸门有牙）：副本把 bc_emit_core.px 撑到 701 行 ⇒ [1] 的判据必红
#   [5] 负控 B（同名函数响亮）：两份文件各 def f() ⇒ 三轨（C/VM/解释）编译必须红 + E4001
#   [6] 负控 C（import 真接线）：副本里从 bc_emit.px 删一行 import ⇒ 编出的 C 少掉
#       该件的函数（fn_bc_emit_expr 消失）—— 证明「拆件确实经由 import 合并生效」
#
# 用法：bash selfhost/check_m513_module_size.sh [--root DIR]
# 退出码：0 = 绿 · 1 = 红 · 2 = 环境不成立
# ============================================================
set -uo pipefail
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SELF_DIR/.." && pwd)
while [ $# -gt 0 ]; do
  case "$1" in
    --root) ROOT="$2"; shift 2 ;;
    *) echo "未知参数：$1" >&2; exit 2 ;;
  esac
done
export LC_ALL=C LANG=C
cd "$ROOT" || exit 2

PXC=bootstrap/pxc; PXI=bootstrap/pxi; PXTOOL=tools/px
[ -x "$PXC" ] && [ -x "$PXI" ] && [ -x "$PXTOOL" ] || { echo "❌ ENV rc=2 缺 bootstrap/pxc|pxi / tools/px"; exit 2; }

W=$(mktemp -d /tmp/m513_gate.XXXXXX) || { echo "❌ ENV rc=2 mktemp"; exit 2; }
trap 'rm -rf "$W"' EXIT
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }
chk() { if eval "$2"; then ok "$1"; else bad "$1"; fi; }

# ── 族清单（阈值）──
BC_FILES="bc_emit_core bc_emit_expr bc_emit_call bc_emit_stmt bc_emit_ctrl bc_emit_module"
PARSE_FILES="parser_core parse_stmt parse_decl parse_expr parse_atom parse_type"
IB_FILES="ibuiltin_str ibuiltin_cont ibuiltin_num ibuiltin_net ibuiltin_sys"

# [1] 体量判据（抽成函数：负控 A 复用同一判据）
check_sizes() {   # $1=root → 0 全过 / 1 有超限或缺失
  local base="$1" f n lim badn=0
  for f in $BC_FILES; do
    lim=700
    if [ ! -f "$base/selfhost/$f.px" ]; then echo "  MISSING selfhost/$f.px"; badn=$((badn+1)); continue; fi
    n=$(wc -l < "$base/selfhost/$f.px")
    if [ "$n" -le "$lim" ]; then echo "    $f.px $n ≤ $lim"; else echo "    $f.px $n > $lim ❌"; badn=$((badn+1)); fi
  done
  for f in $PARSE_FILES; do
    lim=600
    if [ ! -f "$base/selfhost/$f.px" ]; then echo "  MISSING selfhost/$f.px"; badn=$((badn+1)); continue; fi
    n=$(wc -l < "$base/selfhost/$f.px")
    if [ "$n" -le "$lim" ]; then echo "    $f.px $n ≤ $lim"; else echo "    $f.px $n > $lim ❌"; badn=$((badn+1)); fi
  done
  for f in $IB_FILES; do
    lim=500
    if [ ! -f "$base/selfhost/$f.px" ]; then echo "  MISSING selfhost/$f.px"; badn=$((badn+1)); continue; fi
    n=$(wc -l < "$base/selfhost/$f.px")
    if [ "$n" -le "$lim" ]; then echo "    $f.px $n ≤ $lim"; else echo "    $f.px $n > $lim ❌"; badn=$((badn+1)); fi
  done
  return $badn
}

echo "== M513 门 · selfhost 大模块拆分（D1230） =="
echo "[1/6] 体量判据（17 个拆件 ≤700 / ≤600 / ≤500）"
scanned=$(printf '%s\n' $BC_FILES $PARSE_FILES $IB_FILES | wc -l)
chk "扫描面 = 17 个拆件（实 $scanned）" "[ \"$scanned\" = 17 ]"
if check_sizes "$ROOT"; then ok "17 个拆件体量全部达标"; else bad "有拆件超限或缺文件"; fi

echo "[2/6] 聚合壳接线"
for f in $BC_FILES; do
  chk "bc_emit.px import $f.px" "grep -q \"^import \\\"$f.px\\\"\" selfhost/bc_emit.px"
done
for f in $PARSE_FILES; do
  chk "parser.px import $f.px" "grep -q \"^import \\\"$f.px\\\"\" selfhost/parser.px"
done
for f in $IB_FILES; do
  chk "ibuiltin.px import $f.px" "grep -q \"^import \\\"$f.px\\\"\" selfhost/ibuiltin.px"
done

echo "[3/6] 状态声明唯一（只在 core）"
for v in g_bcm g_bc_cur_line g_topnames; do
  hits=$(grep -l "^var $v" selfhost/bc_emit_*.px 2>/dev/null | wc -l)
  who=$(grep -l "^var $v" selfhost/bc_emit_*.px 2>/dev/null | tr '\n' ' ')
  chk "状态 $v 只声明 1 处（实 $hits：$who）" "[ \"$hits\" = 1 ] && [ \"$who\" = 'selfhost/bc_emit_core.px ' ]"
done
oth=$(grep -lE '^(var|let|const) ' selfhost/parse_stmt.px selfhost/parse_decl.px selfhost/parse_expr.px selfhost/parse_atom.px selfhost/parse_type.px 2>/dev/null | wc -l)
chk "parser 拆件（非 core）顶层 var/let/const 0 处（实 $oth）" "[ \"$oth\" = 0 ]"
ibv=$(grep -lE '^(var|let|const) ' selfhost/ibuiltin_str.px selfhost/ibuiltin_cont.px selfhost/ibuiltin_num.px selfhost/ibuiltin_net.px selfhost/ibuiltin_sys.px 2>/dev/null | wc -l)
chk "ibuiltin 拆件顶层 var/let/const 0 处（实 $ibv）" "[ \"$ibv\" = 0 ]"

echo "[4/6] 负控 A：体量门有牙（副本把 bc_emit_core.px 撑到 701 行 ⇒ 必红）"
NC="$W/ncsize"; mkdir -p "$NC/selfhost"
cp -a selfhost/bc_emit_*.px selfhost/parser*.px selfhost/parse_*.px selfhost/ibuiltin*.px "$NC/selfhost/" 2>/dev/null
pad=$((701 - $(wc -l < "$NC/selfhost/bc_emit_core.px")))
if [ "$pad" -gt 0 ]; then i=0; while [ $i -lt "$pad" ]; do echo "# m513-nc-pad" >> "$NC/selfhost/bc_emit_core.px"; i=$((i+1)); done; fi
ncf=$(wc -l < "$NC/selfhost/bc_emit_core.px")
if check_sizes "$NC" >/dev/null 2>&1; then bad "负控 A 未判红（撑到 $ncf 行仍通过 ⇒ 体量判据没牙）"; else ok "负控 A 判红：撑到 $ncf 行 ⇒ check_sizes 拒绝（判据有牙）"; fi

echo "[5/6] 负控 B：同名函数 ⇒ 三轨响亮 E4001"
D="$W/dup"; mkdir -p "$D"
printf 'def f_m513():\n    return 1\n' > "$D/a.px"
printf 'import "a.px"\ndef f_m513():\n    return 2\ndef main():\n    print(f_m513())\n' > "$D/main.px"
out_c=$("$PXC" build "$D/main.px" 2>&1 >/dev/null); rc_c=$?
chk "C 轨 build 报 E4001（rc=$rc_c）" "[ $rc_c -ne 0 ] && grep -q 'E4001' <<< \"\$out_c\""
out_i=$("$PXI" "$D/main.px" 2>&1 >/dev/null); rc_i=$?
chk "解释轨 run 报 E4001（rc=$rc_i）" "[ $rc_i -ne 0 ] && grep -q 'E4001' <<< \"\$out_i\""
out_v=$(cd "$D" && "$ROOT/$PXTOOL" build main.px 2>&1 >/dev/null); rc_v=$?
chk "VM 轨 build 报 E4001（rc=$rc_v）" "[ $rc_v -ne 0 ] && grep -q 'E4001' <<< \"\$out_v\""

echo "[6/6] 负控 C：import 真接线（副本删一行 import ⇒ 编出的 C 少该件函数）"
CD="$W/ncimp"; mkdir -p "$CD"; cp -a selfhost "$CD/selfhost"
sed -i '/^import "bc_emit_expr.px"$/d' "$CD/selfhost/bc_emit.px"
( cd "$CD/selfhost" && timeout 300 "$ROOT/$PXC" build compiler.px ) > "$CD/out.c" 2>"$CD/err.log"; rc_imp=$?
if [ "$rc_imp" -ne 0 ]; then
  ok "负控 C：删 import 后编译不再成功（rc=$rc_imp）"
else
  if grep -q "fn_bc_emit_expr(" "$CD/out.c"; then
    bad "负控 C：删掉 import \"bc_emit_expr.px\" 后产物仍含 fn_bc_emit_expr ⇒ 接线/判据无效"
  else
    ok "负控 C 判红：删 import 后 fn_bc_emit_expr 从产物中消失（证明确经 import 合并）"
  fi
fi

echo
echo "汇总：pass=$pass fail=$fail"
[ "$fail" = 0 ] && { echo "✅ m513_module_size PASS"; exit 0; }
echo "❌ m513_module_size FAIL"; exit 1
