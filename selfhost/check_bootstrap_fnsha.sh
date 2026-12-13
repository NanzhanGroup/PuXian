#!/usr/bin/env bash
# ============================================================
# bootstrap_fnsha 门（D1225 · M512）：自举对拍「函数级定位」可用
# ------------------------------------------------------------
# 病史：m507/m508 各有一次自举对拍红，diff 上万行（编号重排 + 源行漂移占 90%），
#   人工定位 30–60 分钟。D1225 加「按函数 sha16」索引，把定位变成一行：
#   ❌ 不相等函数 1/352：fn_is_cont_op（golden 779417… vs 实际 171481…）
#
# 本门守三件：
#   P1 索引器对真 golden 正确（切块数 == 顶格 } 数 == 索引行数；352 个函数全等）
#   P2 定位有牙（改函数体一字节 ⇒ 恰 1 条 DIFF 且名字正确；改函数名 ⇒ ONLY 两侧）
#   P3 接线（bootstrap_prove.sh 真调用 fn_compare；只写工具不接 = 行为没变）
# 扫描面为 0 ⇒ 本门自己判红（M410 口径）。
#
# 用法：check_bootstrap_fnsha.sh [--selftest] [--root <仓库根>]
# ============================================================
set -uo pipefail
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SELF_DIR/.." && pwd)
SELFTEST=0
while [ $# -gt 0 ]; do
    case "$1" in
        --selftest) SELFTEST=1 ;;
        --root) shift; ROOT="${1:-$ROOT}" ;;
        *) echo "未知参数：$1" >&2; exit 2 ;;
    esac
    shift
done
SH="$ROOT/selfhost"
LIB="$SH/lib_fnsha.sh"
GOLDEN="$SH/golden/compiler.c"
PROVE="$SH/bootstrap_prove.sh"

[ -f "$LIB" ] || { echo "❌ 缺索引器：$LIB" >&2; exit 2; }
. "$LIB"
[ -f "$GOLDEN" ] || { echo "❌ 缺基准：$GOLDEN" >&2; exit 2; }

n=0; FAIL=0; nscan=0
ok()  { n=$((n+1)); echo "  ✅ $*"; }
bad() { n=$((n+1)); FAIL=$((FAIL+1)); echo "  ❌ $*"; }

selftest() { # 小夹具：两条路径都必判
    local T; T="$(mktemp -d)"; trap 'rm -rf "$T"' RETURN
    cat > "$T/a.c" <<'EOF'
static LXValue fn_one(LXValue* args, int nargs, void* ctx) {
    return px_null();
}
static LXValue fn_two(LXValue* args, int nargs, void* ctx) {
    return px_null();
}
EOF
    local c ii dd
    c="$(fn_count "$T/a.c")"
    [ "$c" = 2 ] && ok "S1 切块：2 个函数" || bad "S1 切块=$c（应 2）"
    ii="$(fn_sha_index "$T/a.c" | wc -l)"
    [ "$ii" = 2 ] && ok "S2 索引行数=2" || bad "S2 索引=$ii"
    [ -z "$(fn_compare "$T/a.c" "$T/a.c")" ] && ok "S3 正控：自身全等无输出" || bad "S3 自身对拍有输出"
    cp "$T/a.c" "$T/b.c"
    sed -i '0,/px_null();/s/px_null();/px_null() ;/' "$T/b.c"
    dd="$(fn_compare "$T/a.c" "$T/b.c")"
    [ "$(printf '%s\n' "$dd" | grep -c '^DIFF ')" = 1 ] && [ "$(printf '%s\n' "$dd" | cut -d' ' -f2)" = fn_one ] \
        && ok "S4 负控：改第一个函数体 ⇒ 恰 1 条 DIFF（fn_one）" || bad "S4 负控输出：$dd"
    cp "$T/a.c" "$T/c.c"; sed -i 's/fn_two/fn_tw0/' "$T/c.c"
    dd="$(fn_compare "$T/a.c" "$T/c.c")"
    [ "$(printf '%s\n' "$dd" | grep -c '^ONLY-GOLDEN ')" = 1 ] && [ "$(printf '%s\n' "$dd" | grep -c '^ONLY-ACTUAL ')" = 1 ] \
        && ok "S5 负控：改函数名 ⇒ ONLY-GOLDEN + ONLY-ACTUAL 各 1" || bad "S5 负控输出：$dd"
    nscan=$((nscan + 5))
}

selftest >/tmp/fnsha_st.$$ 2>&1; st_rc=$?
sed 's/^/     /' /tmp/fnsha_st.$$ | grep -E 'S[0-9]' || true
grep -q 'S5' /tmp/fnsha_st.$$ && { ok "P1 索引器自测通过（$(tail -1 /tmp/fnsha_st.$$)）"; } || bad "P1 索引器自测失败"
rm -f /tmp/fnsha_st.$$
[ "$st_rc" = 0 ] || bad "P1 自测 rc=$st_rc（详见上）"

# ── 正式判定 ──────────────────────────────────────────────
scan=0
for f in "$LIB" "$GOLDEN" "$PROVE"; do [ -f "$f" ] && scan=$((scan+1)); done
nscan=$((nscan + scan))
echo "扫描面 nscan=$nscan（索引器 · golden · 接线点）"
[ "$nscan" -gt 0 ] || { echo "❌ 扫描面为 0 ⇒ 本门判红" >&2; exit 1; }

nfn="$(fn_count "$GOLDEN")"
nbrace="$(grep -c '^}$' "$GOLDEN")"
nidx="$(fn_sha_index "$GOLDEN" | wc -l)"
if [ "$nfn" = "$nbrace" ] && [ "$nfn" = "$nidx" ] && [ "$nfn" -gt 0 ]; then
    ok "P1 前提自证：函数 $nfn = 顶格 } $nbrace = 索引行 $nidx"
else
    bad "P1 切块不自洽：函数=$nfn 顶格}=$nbrace 索引=$nidx（codegen 形态变了 ⇒ 切块规则要更新）"
fi
[ -z "$(fn_compare "$GOLDEN" "$GOLDEN")" ] && ok "P1 正控：golden 自身 $nfn/$nfn 全等" || bad "P1 自身对拍有差异"

# P2 真负控（在真 golden 的副本上改一个字节，证明定位精确）
T2="$(mktemp -d)"; trap 'rm -rf "$T2"' EXIT
cp "$GOLDEN" "$T2/mut.c"
sed -i '0,/args\[0\]/s/args\[0\]/args[7]/' "$T2/mut.c"
mut_line="$(diff -U0 "$GOLDEN" "$T2/mut.c" | grep -c '^[-+][^-+]')"
dout="$(fn_compare "$GOLDEN" "$T2/mut.c")"
ndiff="$(printf '%s\n' "$dout" | grep -c '^DIFF ')"
[ "$mut_line" -ge 1 ] || bad "P2 前提：扰动没发生（diff 行=$mut_line）"
[ "$ndiff" = 1 ] && ok "P2 真负控：真 golden 改一处 ⇒ 恰 1 条 DIFF（$(printf '%s\n' "$dout" | cut -d' ' -f2)）" \
    || bad "P2 真负控：DIFF=$ndiff（应 1）输出=$(printf '%s\n' "$dout" | head -3 | tr '\n' ' ')"
if [ "$ndiff" = 1 ]; then
    nm="$(printf '%s\n' "$dout" | awk '{print $2}')"
    if fn_block "$GOLDEN" "$nm" "$T2/g.fn" && fn_block "$T2/mut.c" "$nm" "$T2/m.fn"; then
        # 文件输入形式（不用 `cmd | grep -q`：pipefail 下 diff 的 rc=1 会撞 SIGPIPE 误判，门 pkg_pipe_grep 禁此形态）
        diff "$T2/g.fn" "$T2/m.fn" > "$T2/fn.diff" 2>/dev/null || true
        if [ -s "$T2/fn.diff" ] && grep -q 'args\[7\]' "$T2/fn.diff"; then
            ok "P2 定位可读：fn_block 抽出的函数 diff 命中扰动（$nm）"
        else
            bad "P2 fn_block 的 diff 未命中扰动（$nm）"
        fi
    else
        bad "P2 fn_block 抽取失败（$nm）"
    fi
fi

# P3 接线：bootstrap_prove.sh 必须真调用
if grep -q 'fn_compare' "$PROVE" 2>/dev/null; then
    ok "P3 bootstrap_prove.sh 已接线 fn_compare"
else
    bad "P3 bootstrap_prove.sh 未接线 fn_compare（工具写了没人用 ⇒ 行为没变）"
fi
if grep -q 'source.*lib_fnsha.sh\|\. .*lib_fnsha.sh' "$PROVE" 2>/dev/null; then
    ok "P3b bootstrap_prove.sh 已 source 索引器"
else
    bad "P3b bootstrap_prove.sh 未 source lib_fnsha.sh"
fi

# P4 生成物：golden/compiler.fnsha 与真 golden 一致
FNF="$SH/golden/compiler.fnsha"
if [ -f "$FNF" ]; then
    if diff -q <(fn_sha_index "$GOLDEN") "$FNF" >/dev/null 2>&1; then
        ok "P4 compiler.fnsha 与 golden 一致（$(wc -l < "$FNF") 行）"
    else
        bad "P4 compiler.fnsha 与 golden 不一致（重定基后未重算 ⇒ 定位会指错函数）"
    fi
else
    bad "P4 缺生成物 golden/compiler.fnsha（--update-golden 应同批产出）"
fi

echo "── 断言：$((n-FAIL))/$n 通过 ──"
[ "$FAIL" = 0 ] && { echo "BOOTSTRAP-FNSHA-OK"; exit 0; } || { echo "BOOTSTRAP-FNSHA-FAIL"; exit 1; }
