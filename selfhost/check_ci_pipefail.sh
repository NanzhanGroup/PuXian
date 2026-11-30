#!/usr/bin/env bash
# ============================================================
# selfhost/check_ci_pipefail.sh —— CI 工作流「管道吞退出码」守卫（M454 · 缺陷 977）
# ------------------------------------------------------------
# 病象（2026-11-30 实测 · job 141359252566）：
#   release.yml 的「现编全部 12 件原生工具」step 只有 `set -e`，而主体是
#
#       if ! bash selfhost/build_native_tools.sh … 2>&1 | tee "$RUNNER_TEMP/bnt.log"; then
#
#   管道的退出码是**最右一条命令**（tee）的 ⇒ build_pxvm 在 aarch64 上链接失败，
#   step 依然 success。日志里 `❌ pxvm：现编失败` 与 `❌ 构建失败` 都在，job 是绿的。
#   ⇒ 失败不可见 ⇒ 后面两道门「只验存在的件」⇒ 缺 pxvm 的 aarch64 包一路发出。
#
# 判据：
#   P1 提取面：workflow 目录存在、可读（缺 ⇒ rc=3 ENV）
#   C1 规模锚点：含 `| tee` 的 run 块 ≥ MIN_BLOCKS（默认 6）—— 防「提取器坏了 ⇒ 0 块 ⇒ 假绿」
#   C2 每个含 `| tee` 的 run 块必须设 pipefail（`set -o pipefail` / `set -euo pipefail` 等）
#      豁免：块内一行 `# PX-NO-PIPEFAIL: <非空理由>`（理由为空不算豁免 —— 例外必须带理由）
#   N1 负控：删掉一个含 tee 块的 pipefail 行 ⇒ 必红且指名「文件:行」
#   N2 前提自证：负控副本与真文件确实不同（diff 非空），否则负控不成立
#
# 用法：selfhost/check_ci_pipefail.sh [--self-test]
# 环境：CI_WF_DIR 覆盖 workflow 目录（自测用）· CI_MIN_TEE_BLOCKS 覆盖规模锚点
# 退出码：0 全绿 / 1 有违例 / 3 ENV
# ============================================================
set -uo pipefail

SELF_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=${REPO:-$(cd "$SELF_DIR/.." && pwd)}
WF_DIR=${CI_WF_DIR:-$REPO/.github/workflows}
MIN_BLOCKS=${CI_MIN_TEE_BLOCKS:-6}

# extract <file> → 每行 "文件<TAB>行号<TAB>OK|WAIVER|NO"
extract() {
    awk -v F="$1" '
      function flush() {
        if (blk ~ /\|[[:space:]]*tee/) {
          st="NO"
          if (blk ~ /pipefail/) st="OK"
          else if (blk ~ /PX-NO-PIPEFAIL:[ \t]*[^ \t\r\n"]/) st="WAIVER"
          printf "%s\t%d\t%s\n", F, ln, st
        }
        blk=""
      }
      /^[[:space:]]*run: *\|[[:space:]]*$/ { if (inb) flush(); inb=1; indent=match($0,/run:/)-1; ln=FNR; next }
      inb {
        if ($0 ~ /^[[:space:]]*$/) { blk=blk"\n"; next }
        ind=match($0,/[^ ]/)-1
        if (ind<=indent) { flush(); inb=0 }
        else blk=blk"\n"$0
      }
      END { if (inb) flush() }' "$1"
}

selftest() {
    local W; W=$(mktemp -d "${TMPDIR:-/tmp}/m454pf.XXXXXX") || { echo "ENV：无法建临时目录"; exit 3; }
    trap 'rm -rf "$W"' EXIT
    local p=0 f=0
    ok()  { p=$((p+1)); echo "  ✅ $*"; }
    bad() { f=$((f+1)); echo "  ❌ $*"; }

    run_gate() { CI_WF_DIR="$1" CI_MIN_TEE_BLOCKS="${2:-1}" CI_SKIP_SELFTEST=1 bash "$0" >"$W/out.log" 2>&1; }
    mk() { mkdir -p "$W/$1"; }

    # ---- 正控：全部带 pipefail ----
    mk good
    cat > "$W/good/a.yml" <<'YML'
jobs:
  j:
    steps:
      - name: ok
        run: |
          set -o pipefail
          if ! bash x.sh 2>&1 | tee /tmp/a.log; then exit 1; fi
YML
    if run_gate "$W/good" 1; then ok "C2a 正控：全部带 pipefail ⇒ 绿"; else bad "C2a 正控应绿：$(grep '❌' "$W/out.log" | head -1)"; fi

    # ---- 负控：删掉 pipefail ----
    mk bad; cp "$W/good/a.yml" "$W/bad/a.yml"
    sed -i '/set -o pipefail/d' "$W/bad/a.yml"
    if diff -q "$W/good/a.yml" "$W/bad/a.yml" >/dev/null; then
        bad "N2 前提不成立：负控副本与正控完全相同"
    else
        ok "N2 前提自证：负控副本确实去掉了 pipefail"
        if run_gate "$W/bad" 1; then bad "N1 负控失效：去掉 pipefail 仍判绿"
        else
            if grep -q 'a.yml:5' "$W/out.log" || grep -q 'a\.yml:[0-9]*' "$W/out.log"; then ok "N1 负控：判红且指名文件:行"
            else bad "N1 判红但没指名位置：$(head -3 "$W/out.log" | tr '\n' ' ')"; fi
        fi
    fi

    # ---- 豁免必须带理由 ----
    mk waive
    cat > "$W/waive/a.yml" <<'YML'
jobs:
  j:
    steps:
      - name: w
        run: |
          # PX-NO-PIPEFAIL: 这里的 tee 只做展示，失败判定不靠退出码
          echo hi | tee /tmp/w.log
YML
    if run_gate "$W/waive" 1; then ok "C2b 带理由的豁免 ⇒ 绿"; else bad "C2b 带理由的豁免应绿：$(grep '❌' "$W/out.log" | head -1)"; fi

    # ---- 空理由不算豁免 ----
    mk waive2
    sed 's|# PX-NO-PIPEFAIL: .*|# PX-NO-PIPEFAIL:|' "$W/waive/a.yml" > "$W/waive2/a.yml"
    if run_gate "$W/waive2" 1; then bad "C2c 空理由竟然也算豁免（例外必须带理由）"; else ok "C2c 空理由不豁免 ⇒ 红"; fi

    # ---- 规模锚点 ----
    mk tiny
    cat > "$W/tiny/a.yml" <<'YML'
jobs:
  j:
    steps:
      - name: one
        run: |
          set -o pipefail
          echo hi | tee /tmp/t.log
YML
    if run_gate "$W/tiny" 6; then bad "C1 规模锚点失效：只有 1 块却判绿"
    else grep -q '规模锚点' "$W/out.log" && ok "C1 规模锚点：块数不足 ⇒ 红并点名" || bad "C1 红但没提规模锚点"; fi

    echo "PIPEFAIL-GATE-SELFTEST pass=$p fail=$f"
    [ "$f" = 0 ] && exit 0 || exit 1
}

[ "${1:-}" = "--self-test" ] && { selftest; exit $?; }
[ "${CI_SKIP_SELFTEST:-0}" = 1 ] || true

[ -d "$WF_DIR" ] || { echo "ENV：workflow 目录不存在 $WF_DIR" >&2; exit 3; }
shopt -s nullglob
files=("$WF_DIR"/*.yml "$WF_DIR"/*.yaml)
[ "${#files[@]}" -gt 0 ] || { echo "ENV：$WF_DIR 下没有 yml" >&2; exit 3; }

T=$(mktemp -d) || exit 3
trap 'rm -rf "$T"' EXIT
for f in "${files[@]}"; do extract "$f"; done > "$T/blocks.tsv"

total=$(wc -l < "$T/blocks.tsv" | tr -d ' ')
[ "$total" -ge "$MIN_BLOCKS" ] || {
    echo "❌ 规模锚点：含 | tee 的 run 块只有 $total 个（< $MIN_BLOCKS）—— 提取器坏了或工作流结构变了，判红"
    exit 1
}

bad=0
while IFS=$'\t' read -r file line st; do
    case "$st" in
        OK) ;;
        WAIVER) echo "  ⚠ 豁免（带理由）：$(basename "$file"):$line" ;;
        NO) echo "  ❌ $(basename "$file"):$line 含 | tee 但没设 pipefail —— 失败会被 tee 吞掉"; bad=$((bad+1)) ;;
    esac
done < "$T/blocks.tsv"

if [ "$bad" -gt 0 ]; then
    echo "❌ 缺陷 977：$bad 处 run 块缺 pipefail（在块首加 set -o pipefail，或写带理由的 PX-NO-PIPEFAIL 豁免）"
    exit 1
fi
echo "✅ CI 管道退出码：$total 个含 tee 的 run 块全部可传播失败（缺陷 977）"
exit 0
