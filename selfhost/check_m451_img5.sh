#!/usr/bin/env bash
# ============================================================
# check_m451_img5.sh —— M451（951 + 953）：图像五内建 + PSD 输入
# ------------------------------------------------------------
# 被测产品面：
#   runtime/runtime_image.c  img_crop / img_flip / img_rotate / img_blend / img_round
#                            以及 img_decode 的 PSD 输入（删除 STBI_NO_PSD）
#   runtime/runtime.c        五个 px_set_global 注册
#   runtime/runtime.h        五个声明
#
# 为什么要有门（2026-11-29）：
#   951 是晨曦报的**头号 P0**：纯 .px 逐像素只能走 bytes_get/bytes_set，而 bytes 不可变 + COW
#   ⇒ O(N²)。4K 图实测 13 分钟。新增的五个原生函数必须**行为与文档公式逐字节一致**，
#   否则「快了但画错了」比慢更坏 —— 像素错位在小图上肉眼看不出来（这与缺陷 872 那族
#   「假文档」同源：错得看不出来，就没人发现）。所以门分三层判据：
#     L1 手算夹具（3×2 / 2×2 / 4×4，期望字节手写）—— 独立于 C 实现的口径锚
#     L2 纯 .px 参照（7×5 逐操作对拍）—— 抓步长/索引/越界裁剪
#     L3 性能比值（512²:1024²:2048²，线性 ≈16×，二次 ≈256×）—— O(N) 的正面判据
#   三层都在 selfhost/assets/m451_img5_test.px 里；本脚本负责环境、构建、静态锚、
#   以及**负控**（把一条期望值改错 ⇒ 必须红，证明判据不是恒真）。
#
# 判据：
#   P    前提：tools/px · cc · 资产文件 · runtime 源（缺 ⇒ rc=3 ENV，不装作绿）
#   C0   工作目录可写（mktemp -d；CI runner 上 /data 不可创建 —— 缺陷 967 的教训）
#   C1   构建+跑判据体：M451_IMG5: 66P/0F（**P 数写死**，少一条就红，防「删断言仍绿」）
#   C2   静态：判据体断言数 ≥60 且关键锚点在（手算 blend / round 207 / CMYK 点名 / 比值判据）
#   C3   静态：runtime_image.c 里 **不得**再有 `#define STBI_NO_PSD`；必须有 img_psd_why
#   C4   静态：runtime.c 注册五个名字 · runtime.h 声明五个（路由缺失 ⇒ R1001，门内看得见）
#   N1   负控：改错一条期望（corner alpha 207→206）⇒ 同一判据体必须 rc≠0
#   N2   前提自证：N1 用的副本与真资产**确实不同**（防「负控跑的是原文件」假绿）
#
# 退出码：0 全绿 / 1 有红 / 3 ENV（缺依赖，跳过）
# 纪律：**绝不改真树** —— 一切构建与负控都在 $OUT 副本里（缺陷 961 的教训）
# ============================================================
set -uo pipefail
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=${REPO:-$(cd "$SELF_DIR/.." && pwd)}
ASSET="$SELF_DIR/assets/m451_img5_test.px"
IMG_C="$REPO/runtime/runtime_image.c"
RT_C="$REPO/runtime/runtime.c"
RT_H="$REPO/runtime/runtime.h"
PX="$REPO/tools/px"

OUT=${M451_IMG5_OUT:-}
CLEAN_OUT=0
if [ -z "$OUT" ]; then
  OUT=$(mktemp -d "${TMPDIR:-/tmp}/m451-img5.XXXXXX") || { echo "[m451_img5] ENV：无法创建工作目录 ⇒ rc=3"; exit 3; }
  CLEAN_OUT=1
fi
trap '[ "$CLEAN_OUT" = 1 ] && rm -rf "$OUT"' EXIT

pass=0; fail=0
ck() { if [ "$2" = "$3" ]; then echo "✓ $1"; pass=$((pass+1)); else echo "✗ $1（want [$3] got [$2]）"; fail=$((fail+1)); fi; }
say() { echo "[m451_img5] $*"; }

# ── P 前提 ──
[ -x "$PX" ]      || { say "ENV：缺 $PX ⇒ rc=3"; exit 3; }
[ -f "$ASSET" ]   || { say "ENV：缺判据体 $ASSET ⇒ rc=3"; exit 3; }
for f in "$IMG_C" "$RT_C" "$RT_H"; do
  [ -f "$f" ] || { say "ENV：缺 $f ⇒ rc=3"; exit 3; }
done
command -v cc >/dev/null 2>&1 || command -v gcc >/dev/null 2>&1 || { say "ENV：缺 cc/gcc ⇒ rc=3"; exit 3; }

# ── C0 工作目录可写（CI runner 无 /data 的正面判据）──
mkdir -p "$OUT" 2>/dev/null || { say "ENV：工作目录不可创建（$OUT）⇒ rc=3"; exit 3; }
ck "C0 工作目录可写" "$([ -w "$OUT" ] && echo yes || echo no)" yes

# ── C1 构建 + 跑判据体 ──
cp "$ASSET" "$OUT/m451_img5_test.px" || { say "ENV：复制判据体失败 ⇒ rc=3"; exit 3; }
say "构建判据体（px build，输出落 $OUT/build）…"
( cd "$REPO" && "$PX" build "$OUT/m451_img5_test.px" ) > "$OUT/build.log" 2>&1
if [ $? -ne 0 ]; then
  echo "✗ C1 构建失败"; tail -15 "$OUT/build.log"; fail=$((fail+1))
else
  pass=$((pass+1)); echo "✓ C1 构建成功"
  "$OUT/build/m451_img5_test" > "$OUT/run.log" 2>&1
  rc=$?
  sed -e 's/^/  /' "$OUT/run.log"
  ck "C1 判据体 rc" "$rc" 0
  # P 数写死：66 —— 断言被删掉一半时这里必红（不是"跑通了就算"）
  ck "C1 判据体全绿（66P/0F）" "$(grep -c 'M451_IMG5: 66P/0F' "$OUT/run.log" 2>/dev/null || true)" 1
  ck "C1 性能测量真的跑了（L3 时耗行在场）" "$(grep -c 'L3 时耗' "$OUT/run.log" 2>/dev/null || true)" 1
fi

# ── C2 静态：判据体不许被删薄 ──
n_ck=$(grep -c '^ck(' "$ASSET" 2>/dev/null || true)
ck "C2 判据体断言数 ≥60（实际 $n_ck）" "$([ "${n_ck:-0}" -ge 60 ] && echo yes || echo no)" yes
for anchor in 'T7 blend px(手算 150/75/50)' 'T10 round 角(0,0) alpha=207' 'T12b CMYK PSD 点名 CMYK' \
              'T13b PSB 点名 PSB' 'L2 blend 对拍（负偏移）' 'L3 线性比值' 'L2 rot90×4 == 原图'; do
  ck "C2 关键断言在场：${anchor:0:16}" "$(grep -cF "$anchor" "$ASSET" 2>/dev/null || true)" 1
done

# ── C3 静态：PSD 面不被偷偷收回去 ──
ck "C3 runtime_image.c 无 #define STBI_NO_PSD（953 不回归）" \
   "$(grep -cE '^[[:space:]]*#define[[:space:]]+STBI_NO_PSD' "$IMG_C" 2>/dev/null || true)" 0
ck "C3 PSD 变体点名实现在场（img_psd_why 至少 3 处：声明/调用/定义）" \
   "$([ "$(grep -c 'img_psd_why' "$IMG_C" 2>/dev/null || true)" -ge 3 ] && echo yes || echo no)" yes

# ── C4 静态：注册与声明五个名字都在（路由缺失 ⇒ R1001，运行期才炸）──
n_reg=0
for nm in img_crop img_flip img_rotate img_blend img_round; do
  grep -q "px_set_global(\"$nm\"" "$RT_C" 2>/dev/null && n_reg=$((n_reg+1))
done
ck "C4 runtime.c 注册五个新内置" "$n_reg" 5
n_dec=0
for nm in bi_img_crop bi_img_flip bi_img_rotate bi_img_blend bi_img_round; do
  grep -q "LXValue $nm(" "$RT_H" 2>/dev/null && n_dec=$((n_dec+1))
done
ck "C4 runtime.h 声明五个实现" "$n_dec" 5

# ── N1 负控：把一条手算期望改错 ⇒ 判据体必须红 ──
cp "$ASSET" "$OUT/neg.px"
sed -i 's/bytes_get(qr, 3) == 207/bytes_get(qr, 3) == 206/' "$OUT/neg.px" 2>/dev/null
# ── N2 前提自证：副本与真资产确实不同（改动真的落盘了）──
ck "N2 前提自证：负控副本与原资产不同" \
   "$(cmp -s "$ASSET" "$OUT/neg.px" && echo same || echo diff)" diff
( cd "$REPO" && "$PX" build "$OUT/neg.px" ) > "$OUT/neg-build.log" 2>&1
if [ $? -ne 0 ]; then
  echo "✗ N1 负控构建失败（负控本身坏了，不算通过）"; tail -10 "$OUT/neg-build.log"; fail=$((fail+1))
else
  "$OUT/build/neg" > "$OUT/neg-run.log" 2>&1
  nrc=$?
  # 期望：rc≠0 且**点名**那条被改错的判据（否则是别的地方红，证明不了这条有牙）
  ck "N1 负控 rc≠0（改错期望 ⇒ 判据有牙）" "$([ "$nrc" -ne 0 ] && echo red || echo green)" red
  ck "N1 负控点名的就是被改的那条（T10 round 角(0,0)）" \
     "$(grep -c 'T10 round 角(0,0) alpha=207' "$OUT/neg-run.log" 2>/dev/null || true)" 1
fi

echo "── M451 图像五内建：${pass} 通过 / ${fail} 失败 ──"
if [ "$fail" -ne 0 ]; then
  echo "M451-IMG5=FAIL"
  exit 1
fi
echo "M451-IMG5=OK"
exit 0
