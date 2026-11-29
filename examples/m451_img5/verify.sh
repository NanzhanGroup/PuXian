#!/usr/bin/env bash
# ============================================================
# examples/m451_img5/verify.sh —— M451 图像五内建「合法侧冒烟」的可执行账
# ------------------------------------------------------------
# 为什么有本文件（2026-11-29 · M451 全量门 r2 判红 m421_examples_coverage）：
#   上一轮为让 check_native_coverage.py 的**语料面**看见 5 个 img_* native，
#   新增了 examples/m451_img5/surface.px；但 examples 覆盖账（M421·缺陷 846）
#   要求每个单元**要么被注册的 run 入口引用、要么进豁免账**。豁免账的规矩是
#   「只减不增」，所以正解是给它一条真断言 + 在 registry 注册为门，而不是记一笔烂账。
#   于是本文件 = surface.px 的真断言（不是注释引用），registry 里 `run … bash
#   examples/m451_img5/verify.sh` ⇒ 单元 COVERED。
#
# 判据（都是「跑出来的」值，不是复述公式）：
#   V1 解释器能把 surface.px 跑通（rc=0）——五个 native 在解释轨也注册了
#   V2 六行输出逐字匹配（24 字节 / crop 同尺寸 / rotate 宽高互换 2×3）
#   V3 行数恰为 6（少打一行就红，防「删断言仍绿」）
#   V4 负控：故意找一个不可能出现的值（p_len=23）⇒ 必须**不**出现
#       （证明 V2 的匹配不是恒真）
# 依赖：bootstrap/pxi（自举解释器，随仓发布）。缺 ⇒ rc=3 ENV，不装作绿。
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")"
ROOT="$(cd ../.. && pwd)"
PXI="${PXI:-$ROOT/bootstrap/pxi}"
SRC=surface.px

[ -x "$PXI" ] || { echo "M451-IMG5-SMOKE=ENV rc=3 原因=缺 $PXI"; exit 3; }
[ -f "$SRC" ] || { echo "M451-IMG5-SMOKE=ENV rc=3 原因=缺 $SRC"; exit 3; }

pass=0; fail=0
ok()  { echo "  ✅ $*"; pass=$((pass+1)); }
bad() { echo "  ❌ $*"; fail=$((fail+1)); }

OUT="$("$PXI" "$SRC" 2>&1)"; rc=$?
[ "$rc" = 0 ] && ok "V1 解释执行 rc=0" || bad "V1 解释执行 rc=$rc"

EXPECT='img5_smoke p_len=24
img5_smoke crop_len=24 same=true
img5_smoke flip_h_len=24
img5_smoke rotate90_w=2 h=3 px_len=24
img5_smoke blend_len=24
img5_smoke round_len=24'

if [ "$OUT" = "$EXPECT" ]; then ok "V2 六行输出逐字一致"; else
  bad "V2 输出不符"; diff <(printf '%s\n' "$EXPECT") <(printf '%s\n' "$OUT") | sed 's/^/      /'
fi

# 注：本文件含 pipefail ⇒ 禁用「命令 | grep」形态（管道下游 grep 提前退出会让上游吃
#     SIGPIPE，pipefail 下整条判据变成随机红 —— m393/pkg_pipe_grep 的棘轮）。
#     一律用 here-string：grep … <<< "$OUT"。
n=$(grep -c '^img5_smoke ' <<< "$OUT")
[ "$n" = 6 ] && ok "V3 输出行数=6" || bad "V3 输出行数=$n（期望 6）"

if grep -q 'p_len=23' <<< "$OUT"; then bad "V4 负控：出现了不可能的 p_len=23（判据恒真）"; else ok "V4 负控：不可能值未出现"; fi

echo "M451-IMG5-SMOKE: ${pass}P/${fail}F"
[ "$fail" = 0 ] || exit 1
exit 0
