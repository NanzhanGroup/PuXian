#!/usr/bin/env bash
# ============================================================
# packaging/selftest_tag_requires_chain.sh —— make_tag.sh 的**发布链出口闸**离线自测
#   （M538 · 缺陷 1033：发布链判红后「直接打 tag」无闸）
# ------------------------------------------------------------
# 判据（被测 = packaging/make_tag.sh 的 3.6 段）：
#   A 有 M<MS>-GATE-DONE（或旧形态 M<MS>-CHAIN-EXIT）且 CHAIN-VERDICT=GREEN、
#     rc=0、无红/无超时、green==listed==expect、判绿头（head=）对得上被 tag 的提交 ⇒ 放行
#   B 否则 M<MS>-TAG-OVERRIDE.md 三要素 REASON= / EVIDENCE= / ACCEPT= 齐 ⇒ 放行并记台账
#   C 都没有 ⇒ rc=6，且**不创建 tag**（副作用判据）
# 负控三例（1033 设计稿要求）：无 EXIT 拒 / EXIT 红拒 / OVERRIDE 齐放行。
# 另加：计数不齐拒 · 判绿头不对拒 · 判绿后动代码拒 · OVERRIDE 缺要素拒 ·
#       旧 CHAIN-EXIT 放行 · SKIP 显式旁路 · 证据目录不存在 ⇒ 响亮 SKIP 不误伤
#
# 用法: bash packaging/selftest_tag_requires_chain.sh
# 退出码: 0 = 全部通过；非 0 = 失败用例数
# ============================================================
set -uo pipefail

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
MT="$SELF_DIR/make_tag.sh"
[ -f "$MT" ] || { echo "❌ 缺 $MT"; exit 1; }
bash -n "$MT" || { echo "❌ $MT 语法错误"; exit 1; }

TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
# 隔离：收据闸 / 出口闸都不要读宿主 /data/autodrive
export DY_RECEIPT_DIR="$TMP/receipts-none"
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.com
export GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.com

pass=0; fail=0
ok()  { pass=$((pass+1)); printf '  ✅ %s\n' "$1"; }
bad() { fail=$((fail+1)); printf '  ❌ %s\n' "$1"; }
chk() { if [ "$2" = "$3" ]; then ok "$1（$2）"; else bad "$1 —— 期望 $3，实得 $2"; fi; }

# 夹具仓：只有 CHANGELOG（无 tools/px ⇒ 版本链闸明示 SKIP），两笔提交（A=第一笔）
newrepo() {  # newrepo <名>  → 打印路径；把 HEAD sha 写进 $TMP/<名>.headA
    local d="$TMP/$1"
    rm -rf "$d"; mkdir -p "$d"
    git -C "$d" init -q -b main
    printf '# CHANGELOG\n\n## M537：前一轮\n\n## M538：本轮\n' > "$d/CHANGELOG.md"
    git -C "$d" add -A
    git -C "$d" commit -qm "M538：夹具提交 A"
    git -C "$d" rev-parse --short=7 HEAD > "$TMP/$1.headA"
    printf '%s' "$d"
}
tags() { git -C "$1" tag -l | sort | tr '\n' ' '; }
run() {  # run <仓> <证据目录> <参数...>
    local d="$1" ev="$2"; shift 2
    out="$(PX_TAG_REPO="$d" DY_TAG_CHAIN_DIR="$ev" bash "$MT" "$@" 2>&1)"; RC=$?
    return 0
}
evdir() { local e="$TMP/ev-$1"; mkdir -p "$e"; printf '%s' "$e"; }

echo "── N1 无证据 ⇒ 拒（rc=6）且不建 tag ──"
R="$(newrepo n1)"; E="$(evdir n1)"
run "$R" "$E" --milestone 538
chk "N1 rc=6" "$RC" "6"
chk "N1 拒绝后无 tag（副作用判据）" "$(tags "$R")" ""
case "$out" in *"1033"*) ok "N1 报错点名缺陷 1033";; *) bad "N1 未点名 1033: $out";; esac

echo "── N2 证据判红（M538-GATE-DONE 有红）⇒ 拒 ──"
R="$(newrepo n2)"; E="$(evdir n2)"; A="$(cat "$TMP/n2.headA")"
printf 'CHAIN-VERDICT=RED reason=red-2 green=422 red=2 listed=424 expect=424 timeout=0 head=%s log=/dev/null\n' "$A" > "$E/M538-GATE-DONE"
run "$R" "$E" --milestone 538
chk "N2 rc=6" "$RC" "6"
chk "N2 无 tag" "$(tags "$R")" ""
case "$out" in *"CHAIN-VERDICT=RED"*) ok "N2 报错带出判词 RED";; *) bad "N2 未带出判词: $out";; esac

echo "── N3 证据 GREEN 但计数不齐 ⇒ 拒 ──"
R="$(newrepo n3)"; E="$(evdir n3)"; A="$(cat "$TMP/n3.headA")"
printf 'CHAIN-VERDICT=GREEN rc=0 green=423 red=0 listed=424 expect=424 timeout=0 head=%s\n' "$A" > "$E/M538-GATE-DONE"
run "$R" "$E" --milestone 538
chk "N3 rc=6" "$RC" "6"
case "$out" in *"计数不齐"*) ok "N3 报错点名计数不齐";; *) bad "N3 未点名计数: $out";; esac

echo "── N4 判绿头不是被 tag 提交的祖先 ⇒ 拒 ──"
R="$(newrepo n4)"; E="$(evdir n4)"
printf 'CHAIN-VERDICT=GREEN rc=0 green=424 red=0 listed=424 expect=424 timeout=0 head=deadbeef\n' > "$E/M538-GATE-DONE"
run "$R" "$E" --milestone 538
chk "N4 rc=6" "$RC" "6"
case "$out" in *"TAG-SCOPE-REJECT"*|*"祖先"*) ok "N4 报错来自 tag_scope 口径（祖先）";; *) bad "N4 未点名祖先: $out";; esac

echo "── N5 判绿之后又动了代码（非基线 tsv）⇒ 拒 ──"
R="$(newrepo n5)"; E="$(evdir n5)"; A="$(cat "$TMP/n5.headA")"
printf 'code x\n' > "$R/runtime_x.c"   # 真实仓里判绿后改代码 = 未过门的改动
git -C "$R" add -A; git -C "$R" commit -qm "M538：判绿后改码"
printf 'CHAIN-VERDICT=GREEN rc=0 green=424 red=0 listed=424 expect=424 timeout=0 head=%s\n' "$A" > "$E/M538-GATE-DONE"
run "$R" "$E" --milestone 538
chk "N5 rc=6" "$RC" "6"
case "$out" in *"ungated-code"*|*"非基线面"*) ok "N5 报错点名未过门改动";; *) bad "N5 未点名未过门改动: $out";; esac

echo "── N6 OVERRIDE 缺三要素（缺 ACCEPT）⇒ 拒 ──"
R="$(newrepo n6)"; E="$(evdir n6)"
printf 'REASON=宿主面假红\nEVIDENCE=手跑 347 门全绿 log=/x\n' > "$E/M538-TAG-OVERRIDE.md"
run "$R" "$E" --milestone 538
chk "N6 rc=6" "$RC" "6"
case "$out" in *"ACCEPT="*) ok "N6 报错点名缺 ACCEPT=";; *) bad "N6 未点名 ACCEPT=: $out";; esac

echo "── P1 证据 GREEN + 判绿头==HEAD ⇒ 放行建 tag ──"
R="$(newrepo p1)"; E="$(evdir p1)"; A="$(cat "$TMP/p1.headA")"
printf 'CHAIN-VERDICT=GREEN rc=0 green=424 red=0 listed=424 expect=424 timeout=0 head=%s log=/dev/null\n' "$A" > "$E/M538-GATE-DONE"
run "$R" "$E" --milestone 538
chk "P1 rc=0" "$RC" "0"
chk "P1 建出 v0.2.538" "$(tags "$R")" "v0.2.538 "

echo "── P2 判绿后只动基线 tsv（现行 publish 路径）⇒ 放行 ──"
R="$(newrepo p2)"; E="$(evdir p2)"; A="$(cat "$TMP/p2.headA")"
mkdir -p "$R/selfhost"; printf '# 基线\n' > "$R/selfhost/gate_time_baseline.tsv"
git -C "$R" add -A; git -C "$R" commit -qm "chore(基线) 回灌"
printf 'CHAIN-VERDICT=GREEN rc=0 green=424 red=0 listed=424 expect=424 timeout=0 head=%s\n' "$A" > "$E/M538-GATE-DONE"
run "$R" "$E" --milestone 538 --dry-run
chk "P2 rc=0（dry-run 放行）" "$RC" "0"

echo "── P3 OVERRIDE 三要素齐（无证据）⇒ 放行 + 记台账 ──"
R="$(newrepo p3)"; E="$(evdir p3)"
printf 'REASON=宿主面假红（1016 在册）\nEVIDENCE=手跑 m317 46/46 log=/data/autodrive/x.log\nACCEPT=dy-mutate-grant:user-20261225\n' > "$E/M538-TAG-OVERRIDE.md"
run "$R" "$E" --milestone 538
chk "P3 rc=0" "$RC" "0"
chk "P3 建出 v0.2.538" "$(tags "$R")" "v0.2.538 "
if grep -q 'M538	v0.2.538' "$E/tag-override-ledger.tsv" 2>/dev/null; then ok "P3 台账已记（含 ACCEPT）"; else bad "P3 台账没记: $(cat "$E/tag-override-ledger.tsv" 2>/dev/null)"; fi

echo "── P4 旧形态 M538-CHAIN-EXIT（STAMP= 行）⇒ 放行 ──"
R="$(newrepo p4)"; E="$(evdir p4)"; A="$(cat "$TMP/p4.headA")"
printf 'EXIT-AT=2026-12-25T01:00:00+08:00\nSTAMP=CHAIN-VERDICT=GREEN rc=0 green=330 listed=330 expect=330 timeout=0 head=%s log=/dev/null\nRC=0\n' "$A" > "$E/M538-CHAIN-EXIT"
run "$R" "$E" --milestone 538 --dry-run
chk "P4 rc=0" "$RC" "0"

echo "── P5 SKIP_TAG_CHAIN_GATE=1 显式旁路 ⇒ 放行 ──"
R="$(newrepo p5)"; E="$(evdir p5)"
out="$(PX_TAG_REPO="$R" DY_TAG_CHAIN_DIR="$E" SKIP_TAG_CHAIN_GATE=1 bash "$MT" --milestone 538 2>&1)"; RC=$?
chk "P5 rc=0" "$RC" "0"
chk "P5 建出 v0.2.538" "$(tags "$R")" "v0.2.538 "

echo "── P6 证据目录不存在（夹具/CI）⇒ 响亮 SKIP 不误伤 ──"
R="$(newrepo p6)"
run "$R" "$TMP/no-such-dir" --milestone 538 --dry-run
chk "P6 rc=0" "$RC" "0"
case "$out" in *"SKIP"*) ok "P6 有 SKIP 明示";; *) bad "P6 无 SKIP 明示: $out";; esac

echo
echo "══ selftest_tag_requires_chain: 通过 $pass / 失败 $fail ══"
[ "$fail" -eq 0 ] || exit "$fail"
exit 0
