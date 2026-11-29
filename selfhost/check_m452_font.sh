#!/usr/bin/env bash
# ============================================================
# check_m452_font.sh —— M452（952）：字体渲染内建（stb_truetype）
# ------------------------------------------------------------
# 被测产品面：
#   runtime/runtime_font.c    font_load / font_metrics / font_text_size / font_render / font_close
#   runtime/third_party/stb/stb_truetype.h   v1.28（public domain，sha256 记录在源码头）
#   runtime/runtime.c         五个 px_set_global 注册（PX_NO_FONT 裁剪块内）
#   runtime/runtime.h         五个声明
#   runtime/native_mod_map.txt  五个 font 名（--no-font 裁剪的分组依据）
#
# 为什么要有门（2026-11-29）：
#   952 是晨曦报的 P0：纯 .px 只有 5×7 位图 36 字符（stdlib/gfx.px），中文/任意字号/任意字体
#   全都做不到。字体渲染最容易出的错**不是崩，是错得看不出来**：
#     · 前进量把 font units 当像素（整篇文字挤成一团或散开）
#     · 基线/行高差 1 行（多行叠字）
#     · 缺字静默给 0（中文变成空白，用户以为字体支持）
#   所以判据必须有**外部口径**锚（FreeType），不能只和自己对拍：
#     L1 冻结量：前进量 / ascent / descent / 墨迹 bbox_x **逐值等于 FreeType**；
#                bbox_y ±1（AA 滤波差）；墨迹总量 ±10%
#     L2 不变量：空串 / 换行 / 行宽取最大 / 无 kern 可加性 / 单调 / pixels=w*h*4 /
#                基线 = ascent_px / 透明底 / bg / color 选项
#     L3 性能**比值**（1000 vs 100 字符 ≤40×）—— 不用绝对秒数（缺陷 971 的教训）
#     E  边界 Err：坏字体 / OTTO / 单 ttf 传 index / 无效句柄 / px 越界 / 关闭后使用
#   三层与 E 都在 selfhost/assets/m452_font_test.px；本脚本负责环境、静态锚与**负控**。
#
# 判据：
#   P    前提：tools/px · cc · 判据体 · 夹具字体 · runtime 源（缺 ⇒ rc=3 ENV）
#   C0   工作目录可写（mktemp -d；CI runner 上 /data 不可创建 —— 缺陷 967 的教训）
#   C1   构建+跑：M452_FONT: 84P/0F（**P 数写死**，少一条即红，防「删断言仍绿」）
#   C2   静态：断言数 ≥80 且关键锚点在（FreeType 冻结值 / 中文 missing / L3 比值 / E 族）
#   C3   静态：runtime_font.c 五个 bi_font_* 定义 · stb_truetype v1.28 sha256 记录在场
#   C4   静态：runtime.c 注册五个 · runtime.h 声明五个 · native_mod_map 五条 =font
#   C5   夹具完整性：DejaVuSans.ttf sha256 = 5870105…（换字体 ⇒ 冻结量必须重算，不许静默）
#   N1   负控：把「Hello@32 w=82」改成 81 ⇒ 同一判据体必须红且**点名该条**
#   N2   前提自证：负控副本与真资产确实不同（防「负控跑的是原文件」假绿）
#
# 退出码：0 全绿 / 1 有红 / 3 ENV
# 纪律：绝不改真树 —— 构建与负控全在 $OUT 副本里
# ============================================================
set -uo pipefail
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=${REPO:-$(cd "$SELF_DIR/.." && pwd)}
ASSET="$SELF_DIR/assets/m452_font_test.px"
FIXTURE="$SELF_DIR/assets/fonts/DejaVuSans.ttf"
FONT_C="$REPO/runtime/runtime_font.c"
STB_H="$REPO/runtime/third_party/stb/stb_truetype.h"
RT_C="$REPO/runtime/runtime.c"
RT_H="$REPO/runtime/runtime.h"
MODMAP="$REPO/runtime/native_mod_map.txt"
PX="$REPO/tools/px"

OUT=${M452_FONT_OUT:-}
CLEAN_OUT=0
if [ -z "$OUT" ]; then
  OUT=$(mktemp -d "${TMPDIR:-/tmp}/m452-font.XXXXXX") || { echo "[m452_font] ENV：无法创建工作目录 ⇒ rc=3"; exit 3; }
  CLEAN_OUT=1
fi
trap '[ "$CLEAN_OUT" = 1 ] && rm -rf "$OUT"' EXIT

pass=0; fail=0
ck() { if [ "$2" = "$3" ]; then echo "✓ $1"; pass=$((pass+1)); else echo "✗ $1（want [$3] got [$2]）"; fail=$((fail+1)); fi; }
say() { echo "[m452_font] $*"; }

# ── P 前提 ──
[ -x "$PX" ]        || { say "ENV：缺 $PX ⇒ rc=3"; exit 3; }
[ -f "$ASSET" ]     || { say "ENV：缺判据体 $ASSET ⇒ rc=3"; exit 3; }
[ -f "$FIXTURE" ]   || { say "ENV：缺夹具字体 $FIXTURE ⇒ rc=3"; exit 3; }
for f in "$FONT_C" "$STB_H" "$RT_C" "$RT_H" "$MODMAP"; do
  [ -f "$f" ] || { say "ENV：缺 $f ⇒ rc=3"; exit 3; }
done
command -v cc >/dev/null 2>&1 || command -v gcc >/dev/null 2>&1 || { say "ENV：缺 cc/gcc ⇒ rc=3"; exit 3; }

# ── C0 工作目录可写 ──
mkdir -p "$OUT" 2>/dev/null || { say "ENV：工作目录不可创建（$OUT）⇒ rc=3"; exit 3; }
ck "C0 工作目录可写" "$([ -w "$OUT" ] && echo yes || echo no)" yes

# ── C1 构建 + 跑判据体 ──
cp "$ASSET" "$OUT/m452_font_test.px" || { say "ENV：复制判据体失败 ⇒ rc=3"; exit 3; }
say "构建判据体（px build，输出落 $OUT/build）…"
( cd "$REPO" && "$PX" build "$OUT/m452_font_test.px" ) > "$OUT/build.log" 2>&1
if [ $? -ne 0 ]; then
  echo "✗ C1 构建失败"; tail -15 "$OUT/build.log"; fail=$((fail+1))
else
  pass=$((pass+1)); echo "✓ C1 构建成功"
  # 判据体用**仓库相对路径**取夹具 ⇒ 必须在仓库根跑
  ( cd "$REPO" && "$OUT/build/m452_font_test" ) > "$OUT/run.log" 2>&1
  rc=$?
  sed -e 's/^/  /' "$OUT/run.log"
  ck "C1 判据体 rc" "$rc" 0
  # P 数写死：84 —— 断言被删掉一半时这里必红
  ck "C1 判据体全绿（84P/0F）" "$(grep -c 'M452_FONT: 84P/0F' "$OUT/run.log" 2>/dev/null || true)" 1
  ck "C1 性能测量真的跑了（L3 时耗行在场）" "$(grep -c 'L3 时耗' "$OUT/run.log" 2>/dev/null || true)" 1
fi

# ── C2 静态：判据体不许被删薄 ──
n_ck=$(grep -c '^ck(' "$ASSET" 2>/dev/null || true)
ck "C2 判据体断言数 ≥80（实际 $n_ck）" "$([ "${n_ck:-0}" -ge 80 ] && echo yes || echo no)" yes
for anchor in 'L1 Hello@32 w' 'L1 m32 ascent_px' 'L1 rA bbox_x 0..21（FT 逐值相等）' \
              'L1 中文 missing=2' 'L2 可加性 HH=2×H' 'L2 换行高 = 2×line_h' \
              'L3 比值 ≤40×（线性行为）' 'E3 点名 OTF/CFF' 'E4 单 ttf 传 index=1 Err' \
              'E9 关闭后使用 Err'; do
  ck "C2 关键断言在场：${anchor:0:20}" "$(grep -cF "$anchor" "$ASSET" 2>/dev/null || true)" 1
done

# ── C3 静态：产品面五个实现 + 第三方来历 ──
n_def=0
for nm in bi_font_load bi_font_metrics bi_font_text_size bi_font_render bi_font_close; do
  grep -q "LXValue $nm(LXValue\* args, int nargs, void\* ctx) {" "$FONT_C" 2>/dev/null && n_def=$((n_def+1))
done
ck "C3 runtime_font.c 五个实现定义在场" "$n_def" 5
ck "C3 第三方来历：stb_truetype v1.28 版本行记录" \
   "$(grep -c 'stb_truetype.h - v1.28' "$FONT_C" 2>/dev/null || true)" 1
ck "C3 第三方来历：sha256 与实物一致（428cfe93…）" \
   "$(grep -c '428cfe93520f2aed5e413a220b0db5bba5b17e2ebe5a64e4a8efa9eeeb67ec5f' "$FONT_C" 2>/dev/null || true)" 1
ck "C3 第三方实物 sha256 自校验" "$(sha256sum "$STB_H" 2>/dev/null | cut -d' ' -f1)" \
   "428cfe93520f2aed5e413a220b0db5bba5b17e2ebe5a64e4a8efa9eeeb67ec5f"
ck "C3 OTF/CFF 边界点名实现在场" \
   "$([ "$(grep -c 'OTF/CFF' "$FONT_C" 2>/dev/null || true)" -ge 1 ] && echo yes || echo no)" yes
ck "C3 非法 UTF-8 不静默替换（U+FFFD 口径写明）" \
   "$([ "$(grep -c '不静默替换' "$FONT_C" 2>/dev/null || true)" -ge 2 ] && echo yes || echo no)" yes
ck "C3 bytes 入口整份拷贝（不是引用调用方缓冲）" \
   "$([ "$(grep -c 'memcpy(copy, src, len)' "$FONT_C" 2>/dev/null || true)" -ge 1 ] && echo yes || echo no)" yes

# ── C4 静态：注册 / 声明 / 裁剪台账 ──
n_reg=0
for nm in font_load font_metrics font_text_size font_render font_close; do
  grep -q "px_set_global(\"$nm\"" "$RT_C" 2>/dev/null && n_reg=$((n_reg+1))
done
ck "C4 runtime.c 注册五个新内置" "$n_reg" 5
n_dec=0
for nm in bi_font_load bi_font_metrics bi_font_text_size bi_font_render bi_font_close; do
  grep -q "LXValue $nm(" "$RT_H" 2>/dev/null && n_dec=$((n_dec+1))
done
ck "C4 runtime.h 声明五个实现" "$n_dec" 5
ck "C4 native_mod_map 五条 =font（--no-font 分组依据）" \
   "$(grep -c '=font$' "$MODMAP" 2>/dev/null || true)" 5
ck "C4 PX_NO_FONT 裁剪块在位（runtime.c）" \
   "$(grep -c '#ifndef PX_NO_FONT' "$RT_C" 2>/dev/null || true)" 1

# ── C5 夹具完整性（换字体 ⇒ 冻结量必须重算）──
ck "C5 夹具字体 sha256 = 5870105…（757076 B）" "$(sha256sum "$FIXTURE" 2>/dev/null | cut -d' ' -f1)" \
   "587010532e5204dc3015d8fb5ff4e04beb58cd211a3cdd1fe0dc47cefed0f942"

# ── N1/N2 负控：把一条 FreeType 冻结量改错 ⇒ 判据体必须红并点名 ──
cp "$ASSET" "$OUT/neg.px"
sed -i 's/ck("L1 Hello@32 w", sHello\["w"\] == 82/ck("L1 Hello@32 w", sHello["w"] == 81/' "$OUT/neg.px" 2>/dev/null
ck "N2 前提自证：负控副本与原资产不同" "$(cmp -s "$ASSET" "$OUT/neg.px" && echo same || echo diff)" diff
( cd "$REPO" && "$PX" build "$OUT/neg.px" ) > "$OUT/neg-build.log" 2>&1
if [ $? -ne 0 ]; then
  echo "✗ N1 负控构建失败（负控本身坏了，不算通过）"; tail -10 "$OUT/neg-build.log"; fail=$((fail+1))
else
  ( cd "$REPO" && "$OUT/build/neg" ) > "$OUT/neg-run.log" 2>&1
  # 期望：P 数不再是 84/0，且点名被改的那条
  ck "N1 负控判据体不再全绿" "$(grep -c 'M452_FONT: 84P/0F' "$OUT/neg-run.log" 2>/dev/null || true)" 0
  ck "N1 负控点名的就是被改的那条（L1 Hello@32 w）" \
     "$(grep -c 'FAIL: L1 Hello@32 w' "$OUT/neg-run.log" 2>/dev/null || true)" 1
fi

echo "── M452 字体渲染：${pass} 通过 / ${fail} 失败 ──"
if [ "$fail" -ne 0 ]; then
  echo "M452-FONT=FAIL"
  exit 1
fi
echo "M452-FONT=OK"
exit 0
