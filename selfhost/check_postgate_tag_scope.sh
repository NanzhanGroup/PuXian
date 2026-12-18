#!/usr/bin/env bash
# ============================================================
# selfhost/check_postgate_tag_scope.sh —— tag 面断言（M524 · 缺陷 1101）
# ------------------------------------------------------------
# 病史（2026-12-07 12:2x 实测 · v0.2.469）：
#   判绿头 6166a26 之后又落了 96bd4f49（改 selfhost/gates.registry.sh = 代码），
#   postgate 照常把 tag 打在含**从未过门代码**的 HEAD 上；postupgrade 的 E2
#   不采信（祖先 head 但中间改了代码）且静默每 2 分钟一行 ⇒ 等了 6h 才超时报警。
#
# 判据：
#   P1  helper 自测 7/7（正控 2 · 负控 4 · 环境 1）
#   A1  机制锚：publish_on_green.sh 在 make_tag **之前**调 tag_scope_check.sh
#       负控：把这段挪到 make_tag 之后 ⇒ 判据立即红
#   A2  机制锚：release_postupgrade.sh 有 E2 连续拒绝计数 + alert key postupgrade-e2-reject
#       负控：摘掉 alert 行 ⇒ 判据立即红
#   A3  同源：放行面 selfhost/gate_time_baseline.tsv 在 helper 与 postupgrade 的 M466 case 表一致
#       负控：改 helper 的 ALLOW_FILE ⇒ 同源判据立即红
#   D1  真仓只读：以当前 HEAD 为判绿头 ⇒ TAG-SCOPE-OK
#   G2  零污染：真仓 git status 行数前后一致
# 退出码：0 全过 / 1 有违例 / 3 环境不成立
# ============================================================
set -u

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
HELPER="$ROOT/packaging/chain/tag_scope_check.sh"
PUB="$ROOT/packaging/publish_on_green.sh"
POST="$ROOT/packaging/chain/release_postupgrade.sh"
ALLOW="selfhost/gate_time_baseline.tsv"
PASS=0; FAIL=0
ok()  { echo "  ✅ $1"; PASS=$((PASS+1)); }
bad() { echo "  ❌ $1"; FAIL=$((FAIL+1)); }

command -v git >/dev/null 2>&1 || { echo "ENV-GUARD 无 git ⇒ rc=3" >&2; exit 3; }
for f in "$HELPER" "$PUB" "$POST"; do
    [ -s "$f" ] || { echo "ENV-GUARD 缺件 $f ⇒ rc=3" >&2; exit 3; }
done

STATUS_BEFORE="$(git -C "$ROOT" status --porcelain=v1 2>/dev/null | wc -l)"
TMP="$(mktemp -d "${TMPDIR:-/tmp}/m524_tagscope.XXXXXX")"
trap 'rm -rf "$TMP" 2>/dev/null' EXIT INT TERM

# ── P1 helper 自测 ───────────────────────────────────────────────────────
if bash "$HELPER" --self-test 2>&1 | grep -q 'TAG-SCOPE-SELFTEST pass=7 fail=0'; then
    ok "P1 helper 自测 7/7（正控 2 · 负控 4 · 环境 1）"
else
    bad "P1 helper 自测未通过（bash $HELPER --self-test）"
fi

# ── A1 机制锚：调用在 make_tag 之前 + 负控（挪到之后必红）────────────────
judge_pub_order() {  # $1 = publish_on_green 文本路径 ⇒ 0=调用存在且早于 make_tag
    local f="$1" l_call l_tag
    l_call="$(grep -nF 'bash "$TAG_SCOPE_SH"' "$f" | head -1 | cut -d: -f1)"
    l_tag="$(grep -nF 'packaging/make_tag.sh --milestone' "$f" | head -1 | cut -d: -f1)"
    [ -n "$l_call" ] && [ -n "$l_tag" ] || return 1
    [ "$l_call" -lt "$l_tag" ] || return 1
    grep -qF 'NO-GO tag-scope' "$f" || return 1
    return 0
}
if judge_pub_order "$PUB"; then
    ok "A1 publish_on_green.sh 在 make_tag 之前调 tag_scope_check.sh（越界即 NO-GO tag-scope）"
else
    bad "A1 publish_on_green.sh 缺 tag 面断言、或调用在 make_tag 之后"
fi
# 负控：删掉调用行 ⇒ 判据必红
NEG1="$TMP/pub_neg.sh"; cp "$PUB" "$NEG1"
grep -vF 'bash "$TAG_SCOPE_SH"' "$NEG1" > "$NEG1.tmp" && mv "$NEG1.tmp" "$NEG1"
if judge_pub_order "$NEG1"; then
    bad "A1 负控不成立：删掉 tag_scope 调用行后判据仍绿（没牙）"
else
    ok "A1 负控成立：删掉调用行 ⇒ 判据立刻红"
fi

# ── A2 机制锚：E2 连续拒绝计数 + alert key + 负控 ─────────────────────────
judge_post_e2() {  # $1 = release_postupgrade 文本路径
    local f="$1"
    grep -qF 'e2_rej=$((e2_rej+1))' "$f" || return 1
    grep -qF 'postupgrade-e2-reject' "$f" || return 1
    grep -qF 'alert "m${MS}-postupgrade-e2-reject"' "$f" || return 1
    return 0
}
if judge_post_e2 "$POST"; then
    ok "A2 release_postupgrade.sh 有 E2 连续拒绝计数 + alert（postupgrade-e2-reject）"
else
    bad "A2 release_postupgrade.sh 缺 E2 拒绝计数/alert"
fi
NEG2="$TMP/post_neg.sh"; cp "$POST" "$NEG2"
grep -vF 'alert "m${MS}-postupgrade-e2-reject"' "$NEG2" > "$NEG2.tmp" && mv "$NEG2.tmp" "$NEG2"
if judge_post_e2 "$NEG2"; then
    bad "A2 负控不成立：摘掉 alert 行后判据仍绿（没牙）"
else
    ok "A2 负控成立：摘掉 alert 行 ⇒ 判据立刻红"
fi

# ── A3 同源：放行面在 helper 与 postupgrade M466 case 表里一致 + 负控 ──────
judge_allow_same() {  # $1 = helper 路径, $2 = postupgrade 路径
    local hA hB
    hA="$(grep -oE '^ALLOW_FILE="[^"]+"' "$1" | head -1 | cut -d'"' -f2)"
    hB="$(grep -B1 -A1 'selfhost/gate_time_baseline.tsv) ;;' "$2" | grep -oE 'selfhost/gate_time_baseline\.tsv' | head -1)"
    [ "$hA" = "$ALLOW" ] && [ "$hB" = "$ALLOW" ] && [ "$hA" = "$hB" ]
}
if judge_allow_same "$HELPER" "$POST"; then
    ok "A3 放行面同源：helper ALLOW_FILE == postupgrade M466 case == $ALLOW"
else
    bad "A3 放行面不同源（helper/postupgrade 的允许文件面不一致或不是 $ALLOW）"
fi
NEG3="$TMP/helper_neg.sh"; cp "$HELPER" "$NEG3"
sed 's|^ALLOW_FILE="selfhost/gate_time_baseline.tsv"|ALLOW_FILE="selfhost/anything.tsv"|' "$HELPER" > "$NEG3"
if judge_allow_same "$NEG3" "$POST"; then
    bad "A3 负控不成立：改 helper 的 ALLOW_FILE 后同源判据仍绿"
else
    ok "A3 负控成立：改 helper 的 ALLOW_FILE ⇒ 同源判据立刻红"
fi

# ── D1 真仓只读：当前 HEAD 为判绿头 ⇒ TAG-SCOPE-OK ────────────────────────
REAL_HEAD="$(git -C "$ROOT" rev-parse --short=7 HEAD 2>/dev/null)"
printf 'CHAIN-VERDICT=GREEN rc=0 green=404 listed=404 head=%s log=/dev/null\n' "$REAL_HEAD" > "$TMP/real.stamp"
D1_OUT="$(bash "$HELPER" --repo "$ROOT" --stamp "$TMP/real.stamp" 2>&1)"; D1_RC=$?
if [ "$D1_RC" -eq 0 ] && grep -q "TAG-SCOPE-OK gated=$REAL_HEAD" <<< "$D1_OUT"; then
    ok "D1 真仓只读：判绿头=HEAD=$REAL_HEAD ⇒ TAG-SCOPE-OK"
else
    bad "D1 真仓只读判据失败 rc=$D1_RC：$D1_OUT"
fi

# ── G2 零污染 ─────────────────────────────────────────────────────────────
STATUS_AFTER="$(git -C "$ROOT" status --porcelain=v1 2>/dev/null | wc -l)"
if [ "$STATUS_BEFORE" = "$STATUS_AFTER" ]; then
    ok "G2 零污染：真仓 git status 行数前后一致（$STATUS_BEFORE）"
else
    bad "G2 真仓被改：status 行数 $STATUS_BEFORE → $STATUS_AFTER"
fi

echo "──────────────────────────────"
echo "M524-POSTGATE-TAG-SCOPE pass=$PASS fail=$FAIL"
[ "$FAIL" -eq 0 ] && { echo "M524-TAG-SCOPE-OK"; exit 0; }
echo "M524-TAG-SCOPE-FAIL"; exit 1
