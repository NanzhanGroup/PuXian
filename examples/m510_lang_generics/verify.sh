#!/usr/bin/env bash
# ============================================================
# M510（第 6 期 · 语言层）· 泛型 / impl / 约束 / spec 的真断言门
# -------------------------------------------------------------
# 来源：晨曦 2026-12-08 转来的 M486 收件箱门（D1163 / D1164 / D1165 / D1166），
#       基线 px 0.2.475 实跑 PASS=8 FAIL=9。东月 2026-12-12 落成仓库门。
#
# 判据一律「实现无关」（原门头口径，保留）：
#   编译期响亮拒绝，或正确工作，都算修好；
#   静默放行后运行期才失败 = 红。
# 正控（合法用法）必须绿 —— 修缺陷不许改坏合法路径。
#
# 三轨口径（tools/px）：
#   px run          = 解释轨
#   px build        = VM 轨（M91 起默认）
#   px build --c    = C 轨
#
# 判据清单：
#   P1–P5 正控：Box(42) / 类型标注 / 约束满足 / impl Trait for / 结构体方法
#   P6    正控：lint 对合法文件 0 错误
#   D1163 显式类型参数应用（t_box / t_fn_bad）：编译期拒绝 或 正确执行
#   D1163c 三轨同码同文
#   D1164 impl 缺 for / trait 名不存在 / struct 当 trait（t_impl / t3 / t2）
#   D1165 E3007 契约自洽（定案 C：保留码 + §3.6 指向 R1007）+ 约束不满足运行期响亮（含两负控）
#   D1166 spec §3.9 必须记载 impl Trait for Type
#
# 依赖：tools/px（自举 CLI）。缺 ⇒ rc=3 ENV。
# 纪律：只在 $W 里构建，不改真树（gate_lock.sh 兜住并发）。
# 退出码：0=全 PASS；1=有 FAIL；2=锁失败；3=环境缺。
# ============================================================
set -uo pipefail
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M510] 门级互斥锁 source 失败" >&2; exit 2; }

ROOT=$(cd "$(dirname "$0")/../.." && pwd) || exit 3
cd "$ROOT" || exit 3
PX="${PX:-$ROOT/tools/px}"
[ -x "$PX" ] || { echo "❌ [M510] ENV：缺 $PX（自举 CLI）⇒ rc=3"; exit 3; }
SRC="$ROOT/examples/m510_lang_generics"
# 用例与 verify.sh 同层（与 m456 等门一致）—— emitc 发射冻结集的扫描面是
#   examples/*/*.px（一层），放 cases/ 子目录会让新用例不进基准、被 pre-commit 钩子拦下。
CASES="$SRC"
REPO="$ROOT"
[ -d "$CASES" ] || { echo "❌ [M510] ENV：缺 $CASES ⇒ rc=3"; exit 3; }

WORK=$(mktemp -d "${TMPDIR:-/tmp}/m510gate.XXXXXX") || { echo "❌ [M510] ENV：mktemp 失败 ⇒ rc=3"; exit 3; }
trap 'rm -rf "$WORK"' EXIT
cp "$CASES"/*.px "$WORK"/ 2>/dev/null || { echo "❌ [M510] ENV：cases 复制失败 ⇒ rc=3"; exit 3; }

PASS=0; FAIL=0
ok()  { PASS=$((PASS+1)); echo "  PASS  $*"; }
bad() { FAIL=$((FAIL+1)); echo "  FAIL  $*"; }
have() { echo "$1" | grep -q -- "$2"; }

lint_errors() { # 返回 lint 报的错误条数（解析 "N 错误"）
  out=$("$PX" lint "$1" 2>&1)
  n=$(echo "$out" | grep -o '[0-9][0-9]* 错误' | head -1 | grep -o '[0-9][0-9]*')
  echo "${n:-0}"
}
# M510：parser 的语义检查直接 exit(1) 打印「行:列: CODE: msg」，不带 "N 错误" 汇总行
#   ⇒ 判据改用 **lint 退出码**（pxlint 契约：有 Error ⇒ 1）作为主信号，条数作为辅助。
lint_rejects() { # 返回 1 = 拒绝（有 Error / rc!=0）；0 = 通过
  out=$("$PX" lint "$1" 2>&1); rc=$?
  if [ "$rc" != "0" ]; then echo 1; return; fi
  n=$(echo "$out" | grep -o '[0-9][0-9]* 错误' | head -1 | grep -o '[0-9][0-9]*')
  if [ -n "$n" ] && [ "$n" != "0" ]; then echo 1; return; fi
  echo 0
}
run_out() { timeout 60 "$PX" run "$1" 2>&1; }

echo "=== M510 gate · PX=$PX ($("$PX" --version 2>&1)) ==="
cd "$WORK" || exit 3

# ---------- 正控（合法用法必须照常工作） ----------
o=$(run_out p1_ok_box.px);        have "$o" "ok 42"      && ok "P1 正控 Box(42) => ok 42" || bad "P1 正控 Box(42) 未得到 ok 42：$o"
o=$(run_out p2_typeann.px);       have "$o" "ok 42"      && ok "P2 正控 类型标注 let b: Box[int] = Box(42)" || bad "P2 正控 类型标注失败：$o"
o=$(run_out p3_constraint_ok.px); have "$o" "12.56636"   && ok "P3 正控 约束满足 describe[T: Shape](Circle)" || bad "P3 正控 失败：$o"
o=$(run_out t_impl_ok.px);        have "$o" "area = 12.56636" && ok "P4 正控 impl Shape for Circle" || bad "P4 正控 失败：$o"
o=$(run_out p4_struct_method.px); have "$o" "dist = 5"   && ok "P5 正控 impl Point:（结构体方法）" || bad "P5 正控 失败：$o"
n=$(lint_errors p1_ok_box.px);    [ "$n" = "0" ] && ok "P6 正控 lint 对合法文件 0 错误" || bad "P6 lint 对合法文件报 $n 错"

# ---------- D1163：显式类型参数应用 ----------
judge_explicit() { # $1 文件  $2 期望输出
  f=$1; want=$2
  n=$(lint_rejects "$f")
  if [ "$n" = "1" ]; then ok "D1163 $f 编译期拒绝（lint rc!=0）"; return; fi
  if timeout 200 "$PX" build "$f" >"$WORK/b.log" 2>&1; then
    o=$(./build/"$(basename "$f" .px)" 2>&1); rc=$?
    if [ "$rc" = "0" ] && have "$o" "$want"; then ok "D1163 $f 正确执行（显式实例化已实现）"; return; fi
    bad "D1163 $f 静默编译成功（build rc=0）但运行期失败：$o"
    return
  fi
  ok "D1163 $f 编译期拒绝（build rc!=0）"
}
judge_explicit t_box.px "ok 42"
judge_explicit t_fn_bad.px "8"

# ---------- D1163c：三轨同码同文 ----------
tracks() {
  vm="-"; c="-"; ip="-"
  if timeout 200 "$PX" build t_box.px >/dev/null 2>&1; then
    o=$(./build/t_box 2>&1); vm=$(echo "$o" | grep -o 'R[0-9][0-9][0-9][0-9]' | head -1); [ -z "$vm" ] && vm="OK"
  else vm="REJ"; fi
  if timeout 200 "$PX" build --c t_box.px >/dev/null 2>&1; then
    o=$(./build/t_box 2>&1); c=$(echo "$o" | grep -o 'R[0-9][0-9][0-9][0-9]' | head -1); [ -z "$c" ] && c="OK"
  else c="REJ"; fi
  o=$(timeout 60 "$PX" run t_box.px 2>&1); rc=$?
  if [ "$rc" != "0" ]; then ip="REJ"; else
    ip=$(echo "$o" | grep -o 'R[0-9][0-9][0-9][0-9]' | head -1); [ -z "$ip" ] && ip="OK"
  fi
  echo "vm=$vm c=$c interp=$ip"
}
T=$(tracks)
set -- $T
a=${1#vm=}; b=${2#c=}; d=${3#interp=}
if [ "$a" = "$b" ] && [ "$b" = "$d" ]; then ok "D1163c 三轨同码同文（$a）"; else bad "D1163c 三轨不同码：$T"; fi

# ---------- D1164：impl 校验（缺 for / trait 名不存在 / 把 struct 当 trait） ----------
judge_impl() { # $1 文件  $2 期望输出  $3 描述
  f=$1; want=$2; why=$3
  n=$(lint_rejects "$f")
  if [ "$n" = "1" ]; then ok "D1164 $f 编译期拒绝（lint rc!=0）— $why"; return; fi
  if ! timeout 200 "$PX" build "$f" >"$WORK/b.log" 2>&1; then ok "D1164 $f 编译期拒绝（build rc!=0）— $why"; return; fi
  o=$(run_out "$f")
  if have "$o" "$want"; then ok "D1164 $f 语义正确（$want）— $why"; return; fi
  bad "D1164 $f 静默放行后失败：$o — $why"
}
judge_impl t_impl.px "area = 12.56636" "impl Shape: 缺 for（trait 当类型用）"
judge_impl t3_impl_unknown.px "1.0" "impl NoSuchTrait for Circle:（trait 名不存在）"
judge_impl t2_impl_struct_for.px "area = 1.0" "impl Point for Circle:（Point 是 struct 不是 trait）"
# 更严的一半：未知/非 trait 名至少要在 lint 里报出来
for f in t3_impl_unknown.px t2_impl_struct_for.px; do
  n=$(lint_rejects "$f"); [ "$n" = "1" ] && ok "D1164b $f lint 拒绝（未知/非 trait 名）" || bad "D1164b $f lint 0 错误（未知/非 trait 名被静默接受）"
done

# ---------- D1165：泛型约束（定案 C = 文档说真话 + 运行期响亮，用户 2026-12-12 20:36 拍板） ----------
# C 方案契约：spec 的 E3007 标为**保留码**（当前不产生），并写明「约束不满足时运行期报 R1007」；
#            约束不满足必须**运行期响亮失败（R1007）**，绝不静默给出错值。
# 契约自洽的三种合法终局：① 无此契约 ② 真实现（spec 声明 + 实现含之）③ 保留码（标注 + §3.6 指向 R1007）
# 返回 0 = 自洽；1 = 不自洽（声明了、实现 0 处、又没标保留码）
judge_e3007_contract() { # $1 = spec 文件  $2 = 仓根（搜 runtime/selfhost/tools）
  _spec=$1; _root=$2
  _e=$(grep -nE '^E3007[[:space:]]' "$_spec" 2>/dev/null | head -1)   # 只认 §11.1 错误码表行；正文提及不算声明
  [ -z "$_e" ] && return 0                                  # ① 无契约
  # 「真实现」只认代码里的错误码字面量（"E3007" / 'E3007'）：注释、文档、脚本、注册表
  # 里提到 E3007 不算实现 —— 否则我在 gates.registry.sh 的注释里写一句就会把判据永久判绿。
  _cnt=$(grep -rlE "[\"']E3007[\"']" "$_root/runtime" "$_root/selfhost" "$_root/tools" 2>/dev/null \
         | grep -vE '\.(sh|md|json|yaml|yml|txt)$' | wc -l)
  [ "$_cnt" -gt 0 ] && return 0                             # ② 真实现
  echo "$_e" | grep -q '保留码' && echo "$_e" | grep -q 'R1007' || return 1
  _seg=$(awk '/^### 3\.6 /{f=1} /^### 3\.7 /{f=0} f' "$_spec" 2>/dev/null)
  echo "$_seg" | grep -q '不做编译期' && echo "$_seg" | grep -q 'R1007' || return 1
  return 0                                                  # ③ 保留码终局
}

if [ -d "$REPO" ]; then
  if judge_e3007_contract "$REPO/docs/spec.md" "$REPO"; then
    ok "D1165b E3007 契约自洽（无契约 / 真实现 / 保留码+§3.6 指向 R1007 三者之一）"
  else
    bad "D1165b spec 声明 E3007，实现 0 处，且未标为保留码、§3.6 未写明以 R1007 报出（声明未实现）"
  fi
  # 负控①：去掉保留码标注 ⇒ 判据必须红（证明判据不是恒绿）
  awk '{ if ($0 ~ /E3007/) sub(/ *# 【保留码.*$/, ""); print }' "$REPO/docs/spec.md" > "$WORK/nc1.md" 2>/dev/null
  if judge_e3007_contract "$WORK/nc1.md" "$REPO"; then
    bad "D1165b-NC1 负控失效：删掉「保留码」标注后判据仍判绿"
  else
    ok "D1165b-NC1 负控成立：删掉「保留码」标注 ⇒ 判据红"
  fi
  # 负控②：保留码标注在、但 §3.6 的说明被抹掉 ⇒ 判据必须红
  awk '/^### 3\.6 /{f=1; print; next} /^### 3\.7 /{f=0} f && /不做编译期|R1007|泛型约束/{next} {print}' \
      "$REPO/docs/spec.md" > "$WORK/nc2.md" 2>/dev/null
  if judge_e3007_contract "$WORK/nc2.md" "$REPO"; then
    bad "D1165b-NC2 负控失效：删掉 §3.6 的「不做编译期检查 / R1007」说明后判据仍判绿"
  else
    ok "D1165b-NC2 负控成立：§3.6 说明缺失 ⇒ 判据红"
  fi
else
  echo "  SKIP  D1165b 找不到仓 $REPO"
fi

# D1165a：约束不满足必须**运行期响亮**（R1007）——静默给错值是红
o=$(run_out t1_constraint.px)
if have "$o" "R1007"; then
  ok "D1165a 约束不满足运行期响亮（R1007）：$(echo "$o" | head -1)"
elif have "$o" "E3007"; then
  ok "D1165a 约束不满足编译期报 E3007（真实现终局）"
else
  bad "D1165a 约束不满足未响亮失败（疑似静默给错值）：$o"
fi
# D1165c：VM 轨同样必须运行期 R1007（不能只有解释轨响亮）
if timeout 200 "$PX" build t1_constraint.px >"$WORK/d1165.build.log" 2>&1; then
  o2=$(./build/t1_constraint 2>&1)
  have "$o2" "R1007" && ok "D1165c VM 轨约束不满足运行期 R1007" || bad "D1165c VM 轨未报 R1007（静默）：$o2"
else
  ok "D1165c VM 轨编译期拒绝（build rc!=0）"
fi

# ---------- D1166：spec §3.9 未记载 impl Trait for Type ----------
if [ -d "$REPO" ]; then
  seg=$(awk '/^### 3\.9 /{f=1} /^### 3\.10 /{f=0} f' "$REPO/docs/spec.md" 2>/dev/null)
  if echo "$seg" | grep -q "impl .* for "; then
    ok "D1166 spec §3.9 含 impl Trait for Type 示例"
  else
    bad "D1166 spec §3.9 无 impl Trait for Type 示例（trait 实现唯一形式未记载）"
  fi
else
  echo "  SKIP  D1166 找不到仓 $REPO"
fi

echo "=== RESULT: PASS=$PASS FAIL=$FAIL ==="
[ "$FAIL" = "0" ] && exit 0 || exit 1
