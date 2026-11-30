#!/usr/bin/env bash
# ============================================================
# tests/win32/run_win32_tests.sh —— Windows 交叉回归跑批（W01 起）
# ------------------------------------------------------------
# 干什么：对 tests/win32/*.px 逐个
#   ① 编 Linux 产物 → 跑 → 记 stdout（基准）
#   ② 编 Windows 产物（--target x86_64-windows）→ wine 跑 → 记 stdout
#   ③ 归一化换行（\r\n → \n）后**逐字节比对**；不一致即 FAIL
# 判据口径：PORTING_WINDOWS §4 P0-C1「Windows 产物与 Linux 产物行为对拍」。
#
# 依赖（服务器侧已装）：zig 0.16.0（提供 x86_64-w64-mingw32-gcc）、
#   podman + localhost/wine-px、tools/win32/pxwin。
# 退出码：0 全绿 / 1 有 FAIL
# 用法：tests/win32/run_win32_tests.sh [-k 关键字] [--keep-build]
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
REPO="$PWD"
OUT="$REPO/tests/win32/.out"
mkdir -p "$OUT"

filter=""
keep=0
while [ $# -gt 0 ]; do
  case "$1" in
    -k) filter="${2:-}"; shift 2 ;;
    --keep-build) keep=1; shift ;;
    *) echo "未知参数: $1" >&2; exit 2 ;;
  esac
done

command -v pxwin >/dev/null 2>&1 || { echo "缺 pxwin（tools/win32/pxwin）→ 先在服务器装 podman+wine 容器" >&2; exit 2; }
command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1 || { echo "缺 x86_64-w64-mingw32-gcc（zig 包装器）" >&2; exit 2; }

pass=0; fail=0; skip=0
failed_list=""

for f in tests/win32/*.px; do
  [ -e "$f" ] || continue
  base="$(basename "$f" .px)"
  if [ -n "$filter" ]; then
    case "$base" in *"$filter"*) ;; *) continue ;; esac
  fi

  echo "── $base ───────────────────────────────────────────────"

  # ① Linux 基准
  if ! ./tools/px build "$f" >"$OUT/$base.linux.build.log" 2>&1; then
    echo "   ✗ Linux 构建失败（见 $OUT/$base.linux.build.log）"
    fail=$((fail+1)); failed_list="$failed_list $base(linux-build)"; continue
  fi
  lin_bin="$(dirname "$f")/build/$base"
  "$lin_bin" >"$OUT/$base.linux.out" 2>"$OUT/$base.linux.err"
  lin_rc=$?

  # ② Windows 产物
  if ! ./tools/px build --target x86_64-windows "$f" >"$OUT/$base.win.build.log" 2>&1; then
    echo "   ✗ Windows 构建失败（见 $OUT/$base.win.build.log）"
    fail=$((fail+1)); failed_list="$failed_list $base(win-build)"; continue
  fi
  win_bin="$(dirname "$f")/build/$base.exe"
  if [ ! -x "$win_bin" ]; then
    echo "   ✗ Windows 产物缺失（$win_bin）"
    fail=$((fail+1)); failed_list="$failed_list $base(win-missing)"; continue
  fi
  pxwin "$win_bin" >"$OUT/$base.win.out" 2>"$OUT/$base.win.err"
  win_rc=$?

  # ③ 归一化 + 比对
  sed -e 's/\r$//' "$OUT/$base.win.out" >"$OUT/$base.win.norm"
  cp "$OUT/$base.linux.out" "$OUT/$base.linux.norm"
  if [ "$lin_rc" != "$win_rc" ]; then
    echo "   ✗ 退出码不一致：linux=$lin_rc win=$win_rc"
    fail=$((fail+1)); failed_list="$failed_list $base(rc)"; continue
  fi
  if ! diff -u "$OUT/$base.linux.norm" "$OUT/$base.win.norm" >"$OUT/$base.diff"; then
    echo "   ✗ 输出不一致（diff 见 $OUT/$base.diff）"
    head -20 "$OUT/$base.diff" | sed 's/^/     /'
    fail=$((fail+1)); failed_list="$failed_list $base(diff)"; continue
  fi
  # 至少要有一行输出，防止「两边都空」假绿
  if [ ! -s "$OUT/$base.norm" ] && [ ! -s "$OUT/$base.linux.norm" ]; then
    echo "   ✗ 双边输出为空 —— 判据不成立（负控保护）"
    fail=$((fail+1)); failed_list="$failed_list $base(empty)"; continue
  fi
  echo "   ✓ 一致（$(wc -l <"$OUT/$base.linux.norm") 行，rc=0）"
  pass=$((pass+1))
done

[ "$keep" = 1 ] || rm -rf "$(dirname "$f")/build"

echo "═══════════════════════════════════════════════════════"
echo "PASS $pass   FAIL $fail   SKIP $skip"
[ -n "$failed_list" ] && echo "失败：$failed_list"
[ "$fail" = 0 ] && exit 0 || exit 1
