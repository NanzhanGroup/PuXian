#!/usr/bin/env bash
# ═══════════════════════════════════════════════════════════════════════════
# m544_json_parse_linear（缺陷 1258 · M544）· json_parse 大单行 JSON 的 O(n²) 预分配
# ---------------------------------------------------------------------------
# 病（ws-backup state 14.8MB 加载 36 分钟只走到 14.5% · 清歌 12-27 转交）：
#   runtime/runtime.c 的 json_str_raw() 头一行是 `char* out = xmalloc(strlen(j->p) + 1);`
#   —— 每个字符串 token 都按「当前位置到文档尾」的 strlen 预分配。单行 JSON 下
#   757,139 个 token ⇒ Σ strlen ≈ 5.56 TB，且每次 >1MB 走 mmap/munmap。
# 修（M544）：
#   先扫一遍找到本串结尾那个未转义的 `"`（`\` 跳 2 字节），按「原始跨度 + 1」分配
#   （解码后字节数恒 ≤ 原始跨度）⇒ 两遍合计 O(串长)。扫不到结尾（未闭合）时退回旧写法
#   （单次分配），让解码循环给出与修前**一字不差**的错误。
#   逃生口 PX_JSON_STR_WIDE_ALLOC=1 还原旧写法（只供负控/对照，同 M543 的 PX_NO_STR_SLICE_POOL）。
#
# 判据（逐组可单独变红）：
#   [1] 静态形状：json_str_raw 里不再是 `xmalloc(strlen(j->p) + 1)`；分配按跨度
#       `cap = (*q == '"') ? (size_t)(q - j->p) + 1 : ...`；逃生口 PX_JSON_STR_WIDE_ALLOC 在位
#   [2] 语义等价：json_sem.px（转义 / 代理对 / 控制字符 / NUL / 未闭合 / 非法转义 24 例）
#       解释 · VM · C 三轨输出与 golden.txt（**修前**解释器产出）逐字节一致
#   [3] 修法生效（同二进制同输入，3 次取最小）：默认 1MB 档 vs PX_JSON_STR_WIDE_ALLOC=1 同档
#       ⇒ 宽分配 ≥ 10 × 默认（实测 ~28–47×）。把修法拿掉 ⇒ 两档相等 ⇒ 判据必红（有牙）
#   [4] 线性形状：默认 4MB 档 / 1MB 档 ≤ 10.0（实测 5.5–7.2；旧写法 ≈16）
#   [5] 前提自证：对照档（宽分配）自身呈二次增长 —— 2MB 档 / 1MB 档 ≥ 2.5（实测 ~3.4；线性=2.0）
#       ⇒ [3][4] 量到的不是空转
#   ⚠️ 不覆盖：dict 追加写的二次项（缺陷 1259，另立账）——本装置用「字符串 token 密集」的
#      数组，每串 ~200 字节 ⇒ 1MB 只有 ~6.5k 对象（对象太多会把 GC 压出来，测不到本缺陷）。
#   退出码：0 = 绿 · 1 = 红 · 2 = 环境不成立
# ═══════════════════════════════════════════════════════════════════════════
set -u
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
W="$(mktemp -d /tmp/m544jsonlin.XXXXXX)" || { echo "❌ ENV rc=2 mktemp 失败"; exit 2; }
trap 'rm -rf "$W"' EXIT
PASS=0; FAIL=0
ok(){ echo "  ✅ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ❌ $1"; FAIL=$((FAIL+1)); }
PX="${PX:-$ROOT/tools/px}"

[ -x "$ROOT/tools/px" ] && [ -x "$ROOT/bootstrap/pxi" ] || { echo "❌ ENV rc=2 缺 tools/px 或 bootstrap/pxi"; exit 2; }

echo "══ m544_json_parse_linear · json_parse 大单行 JSON 线性化（缺陷 1258） ══"

echo "[1/5] 静态形状（按跨度分配 · 逃生口在位 · 旧写法不在默认路径）"
JS=$(awk '/^static char\* json_str_raw\(JsonCtx\* j, int\* out_len\) \{/{f=1} f{print} f&&/^\}/{exit}' "$ROOT/runtime/runtime.c")
if [ -z "$JS" ]; then
  bad "runtime/runtime.c 里找不到 json_str_raw()（源码形状变了）"
else
  grep -Fq 'px_json_str_wide_alloc()' <<< "$JS" \
    && ok "json_str_raw 走逃生口 px_json_str_wide_alloc()" || bad "json_str_raw 未见逃生口调用"
  grep -Fq 'cap = (*q == '\''"'\'') ? (size_t)(q - j->p) + 1 : strlen(j->p) + 1;' <<< "$JS" \
    && ok "分配按「本串原始跨度 + 1」（cap = (*q == '\"') ? (q - j->p) + 1 : …）" \
    || bad "未见按跨度定 cap 的写法"
  grep -Fq 'char* out = xmalloc(cap);' <<< "$JS" \
    && ok "xmalloc 用 cap（一处分派）" || bad "未见 char* out = xmalloc(cap);"
  if grep -Fq 'char* out = xmalloc(strlen(j->p) + 1);' <<< "$JS"; then
    bad "旧写法 char* out = xmalloc(strlen(j->p) + 1); 仍在 json_str_raw 里"
  else
    ok "旧写法（按全文 strlen 预分配）已不在 json_str_raw"
  fi
fi
grep -Fq 'PX_JSON_STR_WIDE_ALLOC' "$ROOT/runtime/runtime.c" \
  && ok "逃生口 PX_JSON_STR_WIDE_ALLOC 在位（供 [3][5] 对照）" || bad "缺逃生口 PX_JSON_STR_WIDE_ALLOC"

echo "[2/5] 语义等价（解释 · VM · C 三轨 × golden（修前解释器产出））"
timeout 300 "$ROOT/bootstrap/pxi" "$DIR/json_sem.px" > "$W/sem_i.out" 2> "$W/sem_i.err"
if cmp -s "$W/sem_i.out" "$DIR/golden.txt"; then
  ok "解释轨与 golden 逐字节一致（$(wc -l < "$DIR/golden.txt") 行）"
else
  bad "解释轨与 golden 不一致：$(diff "$W/sem_i.out" "$DIR/golden.txt" | head -4 | tr '\n' ' ')"
fi

cp "$DIR/json_sem.px" "$W/" 2>/dev/null
if ( cd "$W" && timeout 600 "$PX" build json_sem.px > "$W/vm_build.log" 2>&1 ) && [ -x "$W/build/json_sem" ]; then
  timeout 300 "$W/build/json_sem" > "$W/sem_vm.out" 2>&1
  if cmp -s "$W/sem_vm.out" "$DIR/golden.txt"; then ok "VM 轨与 golden 逐字节一致"; else bad "VM 轨与 golden 不一致"; fi
else
  bad "VM 轨构建（$(tail -2 "$W/vm_build.log" 2>/dev/null | tr '\n' ' ')）"
fi

rm -rf "$W/build"
if ( cd "$W" && PX_BUILD_ENGINE=c timeout 600 "$PX" build json_sem.px > "$W/c_build.log" 2>&1 ) && [ -x "$W/build/json_sem" ]; then
  timeout 300 "$W/build/json_sem" > "$W/sem_c.out" 2>&1
  if cmp -s "$W/sem_c.out" "$DIR/golden.txt"; then ok "C 轨与 golden 逐字节一致"; else bad "C 轨与 golden 不一致"; fi
else
  bad "C 轨构建（$(tail -2 "$W/c_build.log" 2>/dev/null | tr '\n' ' ')）"
fi

echo "[3/5] 修法生效（同二进制同输入：默认 vs PX_JSON_STR_WIDE_ALLOC=1，各 3 次取最小）"
mkdir -p "$W/g" && cp "$DIR/bench.px" "$W/g/"
rm -rf "$W/build"
if ( cd "$W/g" && timeout 600 "$PX" build bench.px > "$W/bench_build.log" 2>&1 ) && [ -x "$W/g/build/bench" ]; then
  BENCH="$W/g/build/bench"
  ms_of() {  # $1=target $2=wide(0/1) → 毫秒
    local out
    if [ "$2" = 1 ]; then
      out=$(PX_JSON_STR_WIDE_ALLOC=1 timeout 300 "$BENCH" "$1" 2>/dev/null)
    else
      out=$(timeout 300 "$BENCH" "$1" 2>/dev/null)
    fi
    echo "$out" | sed -n 's/^bytes=[0-9][0-9]* ms=\([0-9][0-9]*\) items=[0-9][0-9]*$/\1/p'
  }
  min_of() {  # $1=target $2=wide $3=reps
    local best="" v i
    i=0
    while [ "$i" -lt "$3" ]; do
      v=$(ms_of "$1" "$2")
      [ -n "$v" ] || { echo ""; return; }
      if [ -z "$best" ] || [ "$v" -lt "$best" ]; then best="$v"; fi
      i=$((i+1))
    done
    echo "$best"
  }
  T_D1=$(min_of 1048576 0 5)
  T_D4=$(min_of 4194304 0 5)
  T_W1=$(min_of 1048576 1 3)
  T_W2=$(min_of 2097152 1 3)
  echo "     实测（min）：默认 1MB档=${T_D1:-?}ms · 默认 4MB档=${T_D4:-?}ms · 宽分配 1MB档=${T_W1:-?}ms · 宽分配 2MB档=${T_W2:-?}ms"

  if [ -z "$T_D1" ] || [ -z "$T_W1" ]; then
    bad "计时跑不出数字（T_D1=[$T_D1] T_W1=[$T_W1]）"
  elif awk -v w="$T_W1" -v d="$T_D1" 'BEGIN{ exit !(w >= 10 * d) }'; then
    ok "宽分配 ${T_W1}ms ≥ 10 × 默认 ${T_D1}ms（≈ $(awk -v w="$T_W1" -v d="$T_D1" 'BEGIN{ printf "%.1f", w/d }')×）⇒ 修法真在起作用"
  else
    bad "宽分配 ${T_W1}ms < 10 × 默认 ${T_D1}ms ⇒ 修法没生效（或逃生口失效）"
  fi

  echo "[4/5] 线性形状（默认 4MB档 / 1MB档 ≤ 10.0）"
  if [ -z "$T_D1" ] || [ -z "$T_D4" ] || [ "$T_D1" -le 0 ]; then
    bad "缺数字，无法判线性（T_D1=[$T_D1] T_D4=[$T_D4]）"
  elif awk -v a="$T_D4" -v b="$T_D1" 'BEGIN{ exit !(a <= 10.0 * b) }'; then
    ok "4MB档 ${T_D4}ms ≤ 10.0 × 1MB档 ${T_D1}ms（= $(awk -v a="$T_D4" -v b="$T_D1" 'BEGIN{ printf "%.2f", a/b }')×· 4 倍输入；旧写法 ≈16×）"
  else
    bad "4MB档 ${T_D4}ms / 1MB档 ${T_D1}ms = $(awk -v a="$T_D4" -v b="$T_D1" 'BEGIN{ printf "%.2f", a/b }')× > 10.0 ⇒ 仍呈二次增长"
  fi

  echo "[5/5] 前提自证（对照档自身必须呈二次增长 ⇒ [3][4] 量到的不是空转）"
  if [ -z "$T_W1" ] || [ -z "$T_W2" ] || [ "$T_W1" -le 0 ]; then
    bad "缺数字，无法做前提自证（T_W1=[$T_W1] T_W2=[$T_W2]）"
  elif awk -v a="$T_W2" -v b="$T_W1" 'BEGIN{ exit !(a >= 2.5 * b) }'; then
    echo "     宽分配 2MB档/1MB档 = $(awk -v a="$T_W2" -v b="$T_W1" 'BEGIN{ printf "%.2f", a/b }')×（线性=2.0 · 二次≈4）"
    ok "对照档呈二次增长（${T_W2}ms / ${T_W1}ms ⇒ ≥2.5×）⇒ 扰动真发生"
  else
    bad "对照档 2MB档/1MB档 = $(awk -v a="$T_W2" -v b="$T_W1" 'BEGIN{ printf "%.2f", a/b }')× < 2.5 ⇒ 对照档没还原出二次项（判据可能空转）"
  fi
else
  bad "bench.px 构建失败（$(tail -2 "$W/bench_build.log" 2>/dev/null | tr '\n' ' ')）"
  bad "缺 bench 产物 ⇒ [3][4][5] 全红"
fi

echo "── PASS=$PASS FAIL=$FAIL"
[ "$FAIL" -eq 0 ] || exit 1
echo "✅ m544_json_parse_linear 门通过"
