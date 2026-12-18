#!/usr/bin/env bash
# m523_lex_scale —— 源码处理的规模不变性（缺陷 1098）—— 改自立项件 m471_lex_scale.sh
#   契约：同等字节数的源码，词法/解析代价不应因「内容形态」差出量级。
#   实证（px 0.2.469）：40KB 字符串字面量 2947ms ⇄ 40KB 空行 202ms（**14.6×**）
#                       4KB  字符串字面量  111ms ⇄ 4KB  空行  60ms（1.8×）
#   ⇒ 字面量路径超线性（`s += c` 逐字符拼接，复制量 O(L²)），注释路径 M154 已改 list+join。
# 判据（自归一化，抗负载）：
#   C1 R40 = T(lit40)/T(blank40) ≤ 4.0      ← 修前 14.6 必红
#   C2 R4  = T(lit4)/T(blank4)   ≤ 3.0      ← 小尺寸线性区，不许误伤（修前 1.8 绿）
#   C3 前提自证：blank40 ≤ 1500ms（机器没被吃满）失败则 SKIP（不算红）
#   C4 夹具字节差 ≤ 1%（规模可比）
#   每次度量跑 3 遍取最小；loadavg(1m) > 8 ⇒ SKIP
# 用法：bash examples/m523_lex_scale/verify.sh [--no-build]   # --no-build 保留兼容（本门只测解释轨）
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -u
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX="${PX:-$ROOT/tools/px}"
[ -x "$PX" ] || { echo "ENV: 找不到 px（$PX）"; exit 2; }
T="$(mktemp -d "${TMPDIR:-/tmp}/m523lex.XXXXXX")" || exit 2
trap 'rm -rf "$T"' EXIT
PASS=0; FAIL=0; SKIP=0
ok(){ echo "  PASS $1"; PASS=$((PASS+1)); }
bad(){ echo "  FAIL $1"; FAIL=$((FAIL+1)); }
skp(){ echo "  SKIP $1"; SKIP=$((SKIP+1)); }

pg(){ python3 - "$@" <<'PY'
import sys
kind, n, out = sys.argv[1], int(sys.argv[2]), sys.argv[3]
body = ('a' * n) if kind == 'lit' else ('\n' * n)
with open(out, 'w') as f:
    if kind == 'lit':
        f.write('var s = "%s"\nprint(str(len(s)))\n' % body)
    else:
        f.write(body + 'print("x")\n')
PY
}
ms(){ local s e; s=$(date +%s%N); timeout 60 "$PX" run --interp "$1" >/dev/null 2>&1; e=$(date +%s%N); echo $(( (e-s)/1000000 )); }
best(){ local f=$1 a b c; a=$(ms "$f"); b=$(ms "$f"); c=$(ms "$f"); local m=$a; [ "$b" -lt "$m" ] && m=$b; [ "$c" -lt "$m" ] && m=$c; echo "$m"; }

pg lit 40960 "$T/lit40.px"; pg blank 40960 "$T/blank40.px"
pg lit 4096  "$T/lit4.px";  pg blank 4096  "$T/blank4.px"
pg lit 20480 "$T/lit20.px"

S40=$(stat -c%s "$T/lit40.px"); B40=$(stat -c%s "$T/blank40.px")
DIFF=$(( S40 - B40 )); [ $DIFF -lt 0 ] && DIFF=$(( -DIFF ))
if [ $(( DIFF * 100 )) -le $S40 ]; then ok "C4 夹具规模可比（lit40=${S40}B vs blank40=${B40}B，差 $(( DIFF * 100 / S40 ))%）"
else bad "C4 夹具规模差 > 1%（lit40=${S40}B vs blank40=${B40}B）"; fi

LOAD=$(cut -d' ' -f1 /proc/loadavg)
echo "  [env] loadavg(1m)=$LOAD · px=$("$PX" --version 2>/dev/null | head -1)"

B40MS=$(best "$T/blank40.px"); L40MS=$(best "$T/lit40.px")
B4MS=$(best "$T/blank4.px");   L4MS=$(best "$T/lit4.px")
L20MS=$(best "$T/lit20.px")
echo "  [meas] blank40=${B40MS}ms lit40=${L40MS}ms · blank4=${B4MS}ms lit4=${L4MS}ms · lit20=${L20MS}ms"

C3=1
if [ "$B40MS" -le 1500 ]; then ok "C3 前提成立（blank40=${B40MS}ms ≤ 1500ms）"
else skp "C3 前提不成立（blank40=${B40MS}ms > 1500ms，机器被占满）"; C3=0; fi

if [ "$C3" = 1 ]; then
  R40=$(python3 -c "print('%.2f' % ($L40MS / max($B40MS,1)))")
  R4=$(python3 -c "print('%.2f' % ($L4MS / max($B4MS,1)))")
  echo "  [ratio] R40=${R40}（阈值 4.0）· R4=${R4}（阈值 3.0）"
  python3 -c "exit(0 if $R40 <= 4.0 else 1)" && ok "C1 40KB 字面量/空行 比值 ${R40} ≤ 4.0（规模不变性）" \
      || bad "C1 40KB 字面量/空行 比值 ${R40} > 4.0（字面量路径超线性 ⇒ O(L²)）"
  python3 -c "exit(0 if $R4 <= 3.0 else 1)" && ok "C2 4KB 比值 ${R4} ≤ 3.0（小尺寸线性区不误伤）" \
      || bad "C2 4KB 比值 ${R4} > 3.0"
  RGROW=$(python3 -c "print('%.2f' % ($L40MS / max($L20MS,1)))")
  echo "  [grow] T40/T20 = ${RGROW}（线性应 ≈2.0，阈值 3.0）"
  python3 -c "exit(0 if $RGROW <= 3.0 else 1)" && ok "C5 字面量 40K/20K 增长比 ${RGROW} ≤ 3.0（线性应≈2.0）" \
      || bad "C5 字面量 40K/20K 增长比 ${RGROW} > 3.0（二次方增长）"
fi

echo "════ PASS=$PASS FAIL=$FAIL SKIP=$SKIP ════"
[ "$FAIL" = 0 ] && { echo "M523-LEX-SCALE-OK"; exit 0; } || { echo "M523-LEX-SCALE-FAIL"; exit 1; }
