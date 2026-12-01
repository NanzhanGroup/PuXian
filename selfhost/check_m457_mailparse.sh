#!/usr/bin/env bash
# ============================================================
# check_m457_mailparse.sh —— M457（956）：std.mailparse 的 MIME 多段解析
# ------------------------------------------------------------
# 为什么有这条门（2026-12-01 14:4x 东月）：
#   registry/imap 0.1/0.2 与 registry/mailparse 0.1/0.2 都**没有** MIME 多段解析
#   （mailparse 明写「0.1.0 不解 MIME 主体」），而 stdlib/multipart.px 只有
#   **编码**（form-data 上传）没有解码 ⇒ 收到的多段邮件在语言层无处可解。
#   本轮把「多段解析」补进 stdlib（纯 px·零重烘），本门是它的判据。
#
# 判据分层：
#   P   前提：tools/px · stdlib/mailparse.px · examples/m457_mime 缺 ⇒ rc=3（ENV）
#   C0  工作目录可写（CI runner 没有 /data 写权限 —— 2026-11-27 的假红教训）
#   C1  examples/m457_mime/verify.sh 全绿（内含解释轨/编译轨双轨 + 测试侧负控）
#   C2  静态：判据体断言数 ≥40 且关键断言在场（防空跑恒绿 / 防被人删掉一半）
#   C3  语义锚：stdlib/mailparse.px 里 multipart 与 boundary 两条真在（不是空壳）
#   C3b 写库规范：单文件 <500 行
#   N1  库级负控：PX_STDLIB 指向「把畸形多段当叶子返回」的副本 ⇒ 判据体必红（证明有牙）
#   N1b 负控红的正是畸形那条（M5 组），不是别的偶然红
#   N1c 真树未被碰（缺陷 961 的纪律）
#
# 退出：0 全绿 / 1 有红 / 3 ENV（缺依赖，跳过）
# ============================================================
set -uo pipefail
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=${REPO:-$(cd "$SELF_DIR/.." && pwd)}
LIB="$REPO/stdlib/mailparse.px"
TEST="$REPO/examples/m457_mime/mail_parse_test.px"
VER="$REPO/examples/m457_mime/verify.sh"
OUT=${M457_MAILPARSE_OUT:-}
CLEAN_OUT=0
if [ -z "$OUT" ]; then
  OUT=$(mktemp -d "${TMPDIR:-/tmp}/m457-mailparse.XXXXXX") || { echo "[m457_mailparse] ENV：无法创建工作目录 ⇒ rc=3"; exit 3; }
  CLEAN_OUT=1
fi
trap '[ "$CLEAN_OUT" = 1 ] && rm -rf "$OUT"' EXIT
mkdir -p "$OUT" 2>/dev/null || { echo "[m457_mailparse] ENV：工作目录不可写（$OUT）⇒ rc=3"; exit 3; }
pass=0; fail=0
ck() { if [ "$2" = "$3" ]; then echo "✓ $1"; pass=$((pass+1)); else echo "✗ $1（want [$3] got [$2]）"; fail=$((fail+1)); fi; }
say() { echo "[m457_mailparse] $*"; }

# ── P 前提 ──
[ -x "$REPO/tools/px" ] || { say "ENV：缺 $REPO/tools/px ⇒ rc=3"; exit 3; }
[ -f "$LIB" ]           || { say "ENV：缺 $LIB ⇒ rc=3"; exit 3; }
[ -f "$TEST" ]          || { say "ENV：缺 $TEST ⇒ rc=3"; exit 3; }
[ -f "$VER" ]           || { say "ENV：缺 $VER ⇒ rc=3"; exit 3; }

ck "C0 工作目录可写（CI runner 无 /data 写权限）" "$([ -w "$OUT" ] && echo yes || echo no)" yes

# ── C2 静态：断言不许被删掉一半、不许空跑 ──
n_ck=$(grep -c 'ck("M' "$TEST" 2>/dev/null || :)
ck "C2 判据体断言数 ≥40（防被删剩几条仍绿）" "$([ "${n_ck:-0}" -ge 40 ] && echo yes || echo no)" yes
for anchor in 'M2b gbk 段字节原样' 'M5 缺结束分隔符' 'M6 前缀陷阱' 'M8c message/rfc822'; do
  ck "C2 关键断言在场：${anchor:0:14}" "$(grep -c "$anchor" "$TEST" 2>/dev/null || :)" 1
done

# ── C3 语义锚：multipart / boundary 真的在库里 ──
ck "C3 库里有 multipart/* 识别" "$(grep -c 'starts_with("multipart/")' "$LIB" 2>/dev/null || echo 0)" 1
ck "C3b 库里有 boundary 取参数与切段" "$([ "$(grep -c 'mp_param(ct, "boundary")' "$LIB" 2>/dev/null || echo 0)" -ge 1 ] && echo yes || echo no)" yes
lines=$(wc -l < "$LIB" 2>/dev/null || echo 9999)
ck "C3c 写库规范：单文件 <500 行（实际 $lines）" "$([ "${lines:-9999}" -lt 500 ] && echo yes || echo no)" yes

# ── C1 判据体（双轨 + 测试侧负控）──
M457_VER_OUT="$OUT/ver" bash "$VER" > "$OUT/ver.log" 2>&1
rc_ver=$?
tail -3 "$OUT/ver.log" | sed 's/^/    /'
ck "C1 examples/m457_mime/verify.sh 全绿 rc=0" "$rc_ver" 0
ck "C1b 汇总行 pass>0 且 fail=0" "$(grep -c 'M457_MIME_VERIFY pass=[1-9][0-9]* fail=0' "$OUT/ver.log" 2>/dev/null || echo 0)" 1

# ── N1 库级负控：畸形多段当叶子返回（最典型的假绿）⇒ 判据体必红 ──
NEG="$OUT/negstd"
mkdir -p "$NEG"
cp "$REPO"/stdlib/*.px "$NEG"/ 2>/dev/null
python3 - "$LIB" "$NEG/mailparse.px" <<'PY'
import sys
src, dst = sys.argv[1], sys.argv[2]
s = open(src, encoding="utf-8").read()
old = '''    if segs == null:
        return Err("mailparse: 分隔符不完整'''
new = '''    if segs == null:
        acc.append(mp_leaf(headers, body, depth))
        return Ok(null)
        return Err("mailparse: 分隔符不完整'''
assert old in s, "负控锚点不在库里（判据腐烂）"
open(dst, "w", encoding="utf-8").write(s.replace(old, new))
PY
ck "N1 前提自证：负控副本真的被改了" "$(cmp -s "$LIB" "$NEG/mailparse.px" && echo no || echo yes)" yes
( cd "$REPO" && PX_STDLIB="$NEG" ./tools/px run "$TEST" ) > "$OUT/neg.log" 2>&1
rc_neg=$?
ck "N1 库级负控：畸形当叶子 ⇒ 判据体必红（rc≠0 或计数行不是 43P/0F）" \
   "$([ "$rc_neg" -ne 0 ] || [ "$(grep -c '^M457_MIME: 43P/0F$' "$OUT/neg.log")" = 0 ] && echo yes || echo no)" yes
ck "N1b 负控红的正是畸形那条（M5 组）" "$([ "$(grep -c '❌ M5' "$OUT/neg.log" 2>/dev/null || echo 0)" -ge 1 ] && echo yes || echo no)" yes

# ── N1c 真树没被碰 ──
ck "N1c 真树 stdlib/mailparse.px 未被改动" "$(cd "$REPO" && git status --porcelain stdlib/mailparse.px examples/m457_mime 2>/dev/null | wc -l)" 0

echo "----------------------------------------"
echo "M457_MAILPARSE-OK pass=$pass fail=$fail"
[ "$fail" = 0 ] || exit 1
exit 0
