#!/usr/bin/env bash
# ============================================================
# check_m453_builtin.sh —— M453（979/980/981/982）：内建服务端缺陷面
# ------------------------------------------------------------
# 被测产品面（四处，全在语言层）：
#   979  import 解析失败 fail-open  → 默认 fail-closed（selfhost/cg_module.px）
#   980  basic_auth / session_open 无 REQUEST 报裸 R1001 → R1001 + 上下文提示 + 点名内建（runtime.c）
#   981  MIME 两张表分歧（.svg/.md/.xml）→ 合并成唯一源 px_mime_type（runtime.c）
#   982  新增内建 mime_of（暴露同一张表的结果，让用户可自查）
#
# 为什么要有门（2026-11-30 · 用户报 px-issues.html 7 项，语言层归我）：
#   这四处的共同病根是**同一个东西有两个口径**或**错误被推迟到运行期**：
#     · import 找不到 ⇒ 编译成功、跑到才炸（与缺陷 932 同族）
#     · 无请求上下文 ⇒ 报「未定义变量 REQUEST」，用户以为是自己拼错
#     · MIME 两张表 ⇒ 同一文件两条路径给不同 Content-Type，且没有任何自查手段
#   所以门必须钉住「口径唯一 + 失败响亮 + 可自查」，而不只是「代码里有这个函数」。
#
# 判据：
#   P   前提：tools/px · 判据体 · runtime.c · cg_module.px（缺 ⇒ rc=3 ENV）
#   C0  工作目录可写（mktemp -d；CI 上 /data 不可创建 —— 缺陷 967 的教训）
#   C1  mime_of 判据体：M453_BUILTIN: 12P/0F（P 数写死，删断言即红）
#   C2  静态：MIME 唯一源（.svg/.md 各恰 1 行；px_file_content_type 只剩转发）
#   C3  静态：mime_of 声明 1 + 注册 1；px_global_try 定义 1
#   C4  980：非 HTTP 上下文调用两内建 ⇒ rc≠0 + 含 R1001 + 含上下文提示 + 点名内建名
#   C5  979：import 不存在模块 ⇒ 编译失败 + E3005；PX_LENIENT_MODULE=1 ⇒ 编译成功（逃生舱）
#   N1  负控：把判据体一条 MIME 期望改错 ⇒ 必红并点名该条
#   N2  前提自证：负控副本与真资产确实不同
#
# 退出码：0 全绿 / 1 有红 / 3 ENV
# 纪律：绝不改真树 —— 构建与负控全在 $OUT 副本里
# ============================================================
set -uo pipefail
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=${REPO:-$(cd "$SELF_DIR/.." && pwd)}
ASSET="$SELF_DIR/assets/m453_builtin_test.px"
RT_C="$REPO/runtime/runtime.c"
CGM="$REPO/selfhost/cg_module.px"
PX="$REPO/tools/px"

OUT=${M453_OUT:-}
CLEAN_OUT=0
if [ -z "$OUT" ]; then
  OUT=$(mktemp -d "${TMPDIR:-/tmp}/m453-builtin.XXXXXX") || { echo "[m453] ENV：无法创建工作目录 ⇒ rc=3"; exit 3; }
  CLEAN_OUT=1
fi
trap '[ "$CLEAN_OUT" = 1 ] && rm -rf "$OUT"' EXIT

pass=0; fail=0
ck() { if [ "$2" = "$3" ]; then echo "✓ $1"; pass=$((pass+1)); else echo "✗ $1（want [$3] got [$2]）"; fail=$((fail+1)); fi; }
say() { echo "[m453] $*"; }

# ── P 前提 ──
[ -x "$PX" ]    || { say "ENV：缺 $PX ⇒ rc=3"; exit 3; }
[ -f "$ASSET" ] || { say "ENV：缺判据体 $ASSET ⇒ rc=3"; exit 3; }
for f in "$RT_C" "$CGM"; do
  [ -f "$f" ] || { say "ENV：缺 $f ⇒ rc=3"; exit 3; }
done

# ── C0 工作目录 ──
mkdir -p "$OUT" 2>/dev/null || { say "ENV：工作目录不可创建（$OUT）⇒ rc=3"; exit 3; }
ck "C0 工作目录可写" "$([ -w "$OUT" ] && echo yes || echo no)" yes

# ── C1 mime_of 判据体 ──
cp "$ASSET" "$OUT/m453_builtin_test.px" || { say "ENV：复制判据体失败 ⇒ rc=3"; exit 3; }
say "构建判据体（px build → $OUT/build）…"
( cd "$REPO" && "$PX" build "$OUT/m453_builtin_test.px" ) > "$OUT/build.log" 2>&1
if [ $? -ne 0 ]; then
  echo "✗ C1 构建失败"; tail -15 "$OUT/build.log"; fail=$((fail+1))
else
  pass=$((pass+1)); echo "✓ C1 构建成功"
  ( cd "$REPO" && "$OUT/build/m453_builtin_test" ) > "$OUT/run.log" 2>&1
  rc=$?
  sed -e 's/^/  /' "$OUT/run.log"
  ck "C1 判据体 rc" "$rc" 0
  ck "C1 判据体全绿（12P/0F）" "$(grep -c 'M453_BUILTIN: 12P/0F' "$OUT/run.log" 2>/dev/null || true)" 1
fi

# ── C2 静态：MIME 唯一源 ──
# .svg / .md 在唯一表里各恰 1 行（出现 2 行 ⇒ 又长出第二张表）
ck "C2 .svg → image/svg+xml 恰 1 行" "$(grep -c 'strcasecmp(dot, ".svg") == 0) return "image/svg+xml"' "$RT_C" || true)" 1
ck "C2 .md → text/markdown 恰 1 行" "$(grep -c '"text/markdown; charset=utf-8"' "$RT_C" || true)" 1
# 反向：.svg 挂在 text/xml 下的旧写法必须为 0
ck "C2 旧错值 .svg→text/xml 已清零" "$(grep -c 'strcasecmp(dot, ".xml") == 0 || strcasecmp(dot, ".svg") == 0' "$RT_C" || true)" 0
# .md 挂在 text/plain 下的旧写法必须为 0
ck "C2 旧错值 .md→text/plain 已清零" "$(grep -c 'strcasecmp(dot, ".txt") == 0 || strcasecmp(dot, ".md") == 0' "$RT_C" || true)" 0
# px_file_content_type 只允许转发（函数体行数 ≤3）
fct_lines=$(awk '/^static const char\* px_file_content_type\(const char\* path\) \{/{f=1} f{print} f&&/^\}/{exit}' "$RT_C" | wc -l)
ck "C2 px_file_content_type 只做转发（函数体 ≤3 行，实际 $fct_lines）" "$([ "${fct_lines:-99}" -le 3 ] && echo yes || echo no)" yes

# ── C3 静态：mime_of + px_global_try ──
ck "C3 mime_of 声明 1 处" "$(grep -c 'static LXValue bi_mime_of(LXValue\* args, int nargs, void\* ctx);' "$RT_C" || true)" 1
ck "C3 mime_of 注册 1 处" "$(grep -c 'px_set_global("mime_of"' "$RT_C" || true)" 1
ck "C3 px_global_try 定义 1 处" "$(grep -c '^static bool px_global_try(const char\* name, LXValue\* out) {' "$RT_C" || true)" 1

# ── C4 980：非 HTTP 上下文 ⇒ R1001 + 上下文提示（保留码，补可读性）──
cat > "$OUT/req_session.px" <<'PXEOF'
print("before")
session_open()
print("after")
PXEOF
cat > "$OUT/req_basic.px" <<'PXEOF'
print("before")
var ok = basic_auth("u", "p")
print("after")
PXEOF
for one in req_session req_basic; do
  case "$one" in req_session) FN=session_open ;; req_basic) FN=basic_auth ;; *) FN=$one ;; esac
  ( cd "$REPO" && "$PX" build "$OUT/$one.px" ) > "$OUT/$one-build.log" 2>&1
  if [ $? -ne 0 ]; then
    echo "✗ C4 $one 构建失败"; tail -8 "$OUT/$one-build.log"; fail=$((fail+1)); continue
  fi
  ( cd "$REPO" && "$OUT/build/$one" ) > "$OUT/$one-run.log" 2>&1
  rc=$?
  ck "C4 $one 非零退出" "$([ $rc -ne 0 ] && echo yes || echo no)" yes
  # 口径（M453 定档）：保留 R1001（REQUEST 确实未定义，码语义正确），但必须**带上下文提示并点名内建**
  #   —— 用户报的困惑是「为什么说我未定义 REQUEST」，不是码本身。
  #   不新造 R1010（未分配码不当顺手占用）· 不借用 R1004（那是「不可调用/解包失败」，语义不符）。
  ck "C4 $one 保留 R1001（码语义正确）" "$(grep -c 'R1001' "$OUT/$one-run.log" || true)" 1
  ck "C4 $one 带上下文提示" "$(grep -c '只能在 HTTP 请求上下文中调用' "$OUT/$one-run.log" || true)" 1
  ck "C4 $one 点名内建名（$FN）" "$(grep -c "$FN" "$OUT/$one-run.log" || true)" 1
done

# ── C5 979：import fail-closed + 逃生舱 ──
printf 'import nosuchmod_xyz\n\nprint("reached")\n' > "$OUT/imp.px"
( cd "$REPO" && "$PX" build "$OUT/imp.px" ) > "$OUT/imp-err.log" 2>&1
rc_strict=$?
ck "C5 import 缺失 ⇒ 编译失败（rc≠0）" "$([ $rc_strict -ne 0 ] && echo yes || echo no)" yes
ck "C5 报 E3005" "$(grep -c 'E3005' "$OUT/imp-err.log" || true)" 1
( cd "$REPO" && PX_LENIENT_MODULE=1 "$PX" build "$OUT/imp.px" ) > "$OUT/imp-lenient.log" 2>&1
ck "C5 PX_LENIENT_MODULE=1 逃生舱可用（rc=0）" "$?" 0

# ── N1/N2 负控 ──
cp "$ASSET" "$OUT/neg.px"
sed -i 's|mime_of("a.svg") == "image/svg+xml"|mime_of("a.svg") == "text/xml"|' "$OUT/neg.px" 2>/dev/null
ck "N2 前提自证：负控副本与原资产不同" "$(cmp -s "$ASSET" "$OUT/neg.px" && echo same || echo diff)" diff
( cd "$REPO" && "$PX" build "$OUT/neg.px" ) > "$OUT/neg-build.log" 2>&1
if [ $? -ne 0 ]; then
  echo "✗ N1 负控构建失败（负控本身坏了，不算通过）"; tail -10 "$OUT/neg-build.log"; fail=$((fail+1))
else
  ( cd "$REPO" && "$OUT/build/neg" ) > "$OUT/neg-run.log" 2>&1
  ck "N1 负控判据体不再全绿" "$(grep -c 'M453_BUILTIN: 12P/0F' "$OUT/neg-run.log" 2>/dev/null || true)" 0
  ck "N1 负控点名被改的那条（MIME svg）" "$(grep -c 'FAIL: MIME svg' "$OUT/neg-run.log" 2>/dev/null || true)" 1
fi

echo "── M453 内建服务端缺陷面：${pass} 通过 / ${fail} 失败 ──"
if [ "$fail" -ne 0 ]; then
  echo "M453-BUILTIN=FAIL"
  exit 1
fi
echo "M453-BUILTIN=OK"
exit 0
