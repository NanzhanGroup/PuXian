#!/usr/bin/env bash
# ============================================================
# check_m457_imap955.sh —— 缺陷 955（M457）：registry/imap 接入 STARTTLS / implicit TLS
# ------------------------------------------------------------
# 为什么有这条门：
#   registry/imap 0.1/0.2 只有 `tcp_connect_ex`（docs/EXTERNAL_REQUESTS.md:138 记着），
#   ⇒ 993 隐式 TLS 连不上、143 STARTTLS 做不了，而邮件服务商早已全面要求加密
#   ⇒ 这个库在生产上只能连本地 mock（实为「纸面库」）。
#
# 判据分层：
#   P   前提：tools/px · python3 · openssl · timeout · 0.3.0 库与夹具齐全 ⇒ 缺则 rc=3（ENV）
#   C0  工作目录可写（CI runner 无 /data 写权限 —— M448 那次假红的正面判据）
#   C2  静态：断言数 ≥28 且五条关键断言在场（防空跑恒绿 / 防删掉一半仍绿）
#   C3  语义锚：0.3.0 真有 TLS 分支（"starttls"/"implicit"/tls_upgrade/「拒绝明文降级」）
#   C1  E1 判据体全绿（imap955_run.sh：S1 明文不回归 / S2 STARTTLS / S3 implicit /
#       S4 证书校验必须响亮（implicit+starttls 两路）/ S5 未通告不许降级 / S6 拒绝后不降级 /
#       S7 非法值响亮）
#   N1  负控：把库副本的 starttls 分支降级成明文 ⇒ S2/S5 必红（证明断言有牙）
#   N1d 真树未被改动（负控只在 /tmp 副本上做：真树只读，改动面必须可核对）
#
# 退出：0 全绿 / 1 有红 / 3 ENV（缺依赖，跳过）
# ============================================================
set -uo pipefail
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=${REPO:-$(cd "$SELF_DIR/.." && pwd)}
RUN="$SELF_DIR/assets/imap955_run.sh"
CLI="$SELF_DIR/assets/imap955_client.px"
SRV="$SELF_DIR/assets/imap955_server.py"
LIB="$REPO/registry/imap/0.3.0/imap.px"

OUT=${M457_IMAP955_OUT:-}
CLEAN_OUT=0
if [ -z "$OUT" ]; then
  OUT=$(mktemp -d "${TMPDIR:-/tmp}/m457-955-gate.XXXXXX") || { echo "[m457_imap955] ENV：无法创建工作目录 ⇒ rc=3"; exit 3; }
  CLEAN_OUT=1
fi
trap '[ "$CLEAN_OUT" = 1 ] && rm -rf "$OUT"' EXIT
mkdir -p "$OUT" 2>/dev/null || { echo "[m457_imap955] ENV：工作目录不可写（$OUT）⇒ rc=3"; exit 3; }
pass=0; fail=0
ck() { if [ "$2" = "$3" ]; then echo "✓ $1"; pass=$((pass+1)); else echo "✗ $1（want [$3] got [$2]）"; fail=$((fail+1)); fi; }
say() { echo "[m457_imap955] $*"; }

# ── P 前提 ──
for c in python3 openssl timeout; do
  command -v "$c" >/dev/null 2>&1 || { say "ENV：缺 $c ⇒ rc=3（跳过）"; exit 3; }
done
[ -x "$REPO/tools/px" ] || { say "ENV：缺 $REPO/tools/px ⇒ rc=3"; exit 3; }
[ -f "$LIB" ]           || { say "ENV：缺 $LIB ⇒ rc=3"; exit 3; }
[ -f "$RUN" ]           || { say "ENV：缺 $RUN ⇒ rc=3"; exit 3; }
[ -f "$CLI" ]           || { say "ENV：缺 $CLI ⇒ rc=3"; exit 3; }
[ -f "$SRV" ]           || { say "ENV：缺 $SRV ⇒ rc=3"; exit 3; }

# ── C0 工作目录可写（CI runner 没有 /data 写权限）──
ck "C0 工作目录可写" "$([ -w "$OUT" ] && echo yes || echo no)" yes

# ── C2 静态：判据不许被删掉一半、不许空跑 ──
n_ck=$(grep -c '^ck ' "$RUN" 2>/dev/null || echo 0)
ck "C2 判据体断言数 ≥28（防被删剩几条仍绿）" "$([ "${n_ck:-0}" -ge 28 ] && echo yes || echo no)" yes
for anchor in 'S2c 服务端记录 upgraded=true' 'S2e 升级后' 'S2f 明文阶段没有 LOGIN' 'S4b 报错点名证书' 'S5b 报错点名「未通告」' 'S7b 报错点名可接受值'; do
  ck "C2 关键断言在场：${anchor:0:14}" "$(grep -c "$anchor" "$RUN" 2>/dev/null || echo 0)" 1
done

# ── C3 语义锚：TLS 分支真的在库里 ──
ck "C3 imap.px 有 starttls 分支" "$([ "$(grep -c '"starttls"' "$LIB" 2>/dev/null || echo 0)" -ge 1 ] && echo yes || echo no)" yes
ck "C3b imap.px 有 implicit 分支" "$([ "$(grep -c '"implicit"' "$LIB" 2>/dev/null || echo 0)" -ge 1 ] && echo yes || echo no)" yes
ck "C3c imap.px 走 tls_upgrade 升级现有连接" "$([ "$(grep -c 'tls_upgrade(' "$LIB" 2>/dev/null || echo 0)" -ge 1 ] && echo yes || echo no)" yes
ck "C3d 未通告 STARTTLS 时明确拒绝降级" "$([ "$(grep -c '拒绝明文降级' "$LIB" 2>/dev/null || echo 0)" -ge 1 ] && echo yes || echo no)" yes

# ── C1 E1 判据体 ──
sha_before=$(sha256sum "$LIB" | awk '{print $1}')
mkdir -p "$OUT/main"
IMAP955_OUT="$OUT/main" bash "$RUN" "$REPO" > "$OUT/main.log" 2>&1
rc_main=$?
tail -3 "$OUT/main.log" | sed 's/^/    /'
ck "C1 E1 判据体全绿 rc=0" "$rc_main" 0
ck "C1b 汇总行 fail=0" "$(grep -c 'M457_IMAP_TLS pass=[0-9]* fail=0' "$OUT/main.log" 2>/dev/null || echo 0)" 1

# ── N1 负控：库副本里把 starttls 降级成明文 ⇒ S2/S5 必红 ──
NEG="$OUT/neg"
mkdir -p "$NEG"
cp "$LIB" "$NEG/imap.px"
# 精确改两行：**只把 starttls 降级成明文**（implicit 保持原样）——
#   模拟「没接 STARTTLS 却静默用明文」，正是缺陷 955 的危险面。
#   不连 implicit 一起降级：那会让客户端拿明文去撞 TLS 服务端（双方互等），负控会拖到 timeout。
python3 - "$NEG/imap.px" <<'PY' || { say "负控构造失败 ⇒ rc=3"; exit 3; }
import sys
p = sys.argv[1]
s = open(p, encoding="utf-8").read()
old = '        if tl == "starttls" or tl == "implicit":\n            mode = tl'
new = '        if tl == "implicit":\n            mode = tl\n        elif tl == "starttls":\n            mode = "none"'
if old not in s:
    sys.exit("锚点未命中")
open(p, "w", encoding="utf-8").write(s.replace(old, new, 1))
PY
ck "N1 前提自证：负控副本真的被改了" "$(cmp -s "$LIB" "$NEG/imap.px" && echo same || echo diff)" diff
IMAP955_LIB="$NEG/imap.px" IMAP955_OUT="$OUT/neg-out" bash "$RUN" "$REPO" > "$OUT/neg.log" 2>&1
rc_neg=$?
ck "N1 负控必须红（rc≠0）" "$([ "$rc_neg" -ne 0 ] && echo yes || echo no)" yes
ck "N1b 负控红在「确实升级为 TLS」（S2b：降级后客户端 tls=false）" \
   "$([ "$(grep -c '❌ S2b 连接确实升级为 TLS' "$OUT/neg.log" 2>/dev/null || echo 0)" -ge 1 ] && echo yes || echo no)" yes
ck "N1b3 负控红在「明文阶段没有 LOGIN」（S2f：降级后凭据真走了明文）" \
   "$([ "$(grep -c '❌ S2f 明文阶段没有 LOGIN' "$OUT/neg.log" 2>/dev/null || echo 0)" -ge 1 ] && echo yes || echo no)" yes
ck "N1c 负控红在「未通告 ⇒ 必须报错」（S5：降级后它反而连上了）" \
   "$([ "$(grep -c '❌ S5 未通告' "$OUT/neg.log" 2>/dev/null || echo 0)" -ge 1 ] && echo yes || echo no)" yes

# ── N1b 真树未被改动 ──
sha_after=$(sha256sum "$LIB" | awk '{print $1}')
ck "N1d 真树 registry/imap/0.3.0/imap.px 未被改动" "$sha_before" "$sha_after"

echo "----------------------------------------"
echo "M457_IMAP955-GATE pass=$pass fail=$fail"
[ "$fail" = 0 ] || exit 1
