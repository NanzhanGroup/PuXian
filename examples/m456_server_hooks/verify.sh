#!/usr/bin/env bash
# ============================================================
# M456（缺口 GA-1 / GA-2）· examples/m456_server_hooks 的真断言
# ------------------------------------------------------------
# 存在理由（同 M451/M452/M453）：examples/ 单元若只是「能跑」，m421 记 UNLISTED、
#   m250 的 native 覆盖台账看不见 client_ip / pre_handler 面。本文件是三个
#   判据体的**真断言**（编译 + 运行 + 逐字比对），并在 registry 里入册。
#
# 判据：
#   C1 pre_hook.px  → M456_PRE_HOOK: 7P/0F 且 rc=0
#   C2 auth.px      → M456_AUTH: 6P/0F 且 rc=0
#   C3 client_ip.px → M456_CLIENT_IP: 6P/0F 且 rc=0
#   N1 负控：把 pre_hook 的「静态拦截」期望改成放行 ⇒ 计数行必不再是 7P/0F
#   N2 前提自证：负控副本与原文件确实不同（cmp）
# 依赖：tools/px。缺 ⇒ rc=3 ENV。
# 纪律：只在 $W 里构建，不改真树。
# ============================================================
set -uo pipefail
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M456] 门级互斥锁 source 失败" >&2; exit 2; }
cd "$(dirname "$0")/../.." || exit 1
ROOT=$PWD
PX="${PX:-$ROOT/tools/px}"
[ -x "$PX" ] || { echo "❌ [M456] ENV：缺 $PX（自举编译器）⇒ rc=3"; exit 3; }
SRC="$ROOT/examples/m456_server_hooks"

P=0; F=0
chk() { if [ "$2" = "$3" ]; then echo "  ✅ $1"; P=$((P+1)); else echo "  ❌ $1（want [$3] got [$2]）"; F=$((F+1)); fi; }
W=$(mktemp -d "${TMPDIR:-/tmp}/m456-hooks.XXXXXX") || { echo "❌ ENV：mktemp 失败 ⇒ rc=3"; exit 3; }
trap 'rm -rf "$W"' EXIT

run_one() {   # $1=文件名 $2=期望计数行
  local f=$1 want=$2
  cp "$SRC/$f" "$W/$f" || { echo "❌ ENV：复制 $f 失败"; F=$((F+1)); return 1; }
  if ! ( cd "$ROOT" && "$PX" build "$W/$f" ) > "$W/$f.build.log" 2>&1; then
    echo "❌ $f 构建失败"; tail -8 "$W/$f.build.log"; F=$((F+1)); return 1
  fi
  ( cd "$ROOT" && "$W/build/${f%.px}" ) > "$W/$f.run.log" 2>&1
  local rc=$?
  chk "$f rc=0" "$rc" 0
  chk "$f 计数行 $want" "$(grep -c "$want" "$W/$f.run.log" || true)" 1
}

echo "── M456 判据体 ──"
run_one pre_hook.px  "M456_PRE_HOOK: 7P/0F"
run_one auth.px      "M456_AUTH: 6P/0F"
run_one client_ip.px "M456_CLIENT_IP: 6P/0F"

echo "── N1/N2 负控 ──"
cp "$SRC/pre_hook.px" "$W/neg.px"
# 把「静态拦截」改成放行：pre() 里 blocked.txt 的 403 → null
python3 - "$W/neg.px" <<'PY'
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
needle = '    if p == "/blocked.txt":\n        return 403\n'
if needle not in s:
    sys.exit(1)   # 前提不成立要说出来（下面 N2 会红）
s = s.replace(needle, '    if p == "/blocked.txt":\n        return null\n')
open(p, 'w', encoding='utf-8').write(s)
PY
chk "N2 前提自证：负控副本与原文件不同" "$(cmp -s "$SRC/pre_hook.px" "$W/neg.px" && echo same || echo diff)" diff
if ! ( cd "$ROOT" && "$PX" build "$W/neg.px" ) > "$W/neg.build.log" 2>&1; then
  echo "❌ N1 负控构建失败（负控本身坏了，不算通过）"; tail -8 "$W/neg.build.log"; F=$((F+1))
else
  ( cd "$ROOT" && "$W/build/neg" ) > "$W/neg.run.log" 2>&1
  chk "N1 负控不再全绿（计数行消失）" "$(grep -c 'M456_PRE_HOOK: 7P/0F' "$W/neg.run.log" || true)" 0
  chk "N1 负控点名 P2-static-block" "$(grep -c 'FAIL: P2-static-block' "$W/neg.run.log" || true)" 1
fi

echo "── M456 服务端钩子：${P} 通过 / ${F} 失败 ──"
[ "$F" -eq 0 ] || { echo "M456-SERVER-HOOKS=FAIL"; exit 1; }
echo "M456-SERVER-HOOKS=OK"
exit 0
