#!/usr/bin/env bash
# ============================================================
# packaging/chain/ci_parity_check.sh —— **远端 CI 与本地裁决的对账器**（M415 · 缺陷 826）
# ------------------------------------------------------------
# 为什么有它（2026-11-18 04:2x 实测）：
#   GitHub 上 PuXian CI **连续 15 轮红**（最早可查到 11-14），本地全量门 289/289 绿，
#   发布链照常判 GREEN 并打 tag —— **两条判据给出相反结论，没有任何人知道**。
#   「本地绿」只证明这台机器；只要不说清楚这一点，绿就是局部真理冒充全局真理。
#
# 契约（口径贴契约，不贴表象）：
#   0  OK        —— 远端 CI 绿（没有可对账的红）
#   0  SYNC      —— 远端 CI 红，但每个红门都在 ci_known_red.tsv 登记且未过期
#   1  GAP       —— 出现**未登记**的红门，或登记已过期（= 红在漂，没人负责）
#   2  ENV-FAIL  —— 取不到数（令牌失效 / 网络 / 无 fixture）⇒ 响亮失败，**不许当空结果**
#
# M530（2026-12-22 · 用户令）· **CI 改后期检验通道**：
#   CI 红 = 「下一轮修」的待办，**不阻断发布、不半夜叫醒**。
#   ⇒ 调用方（dy-ops-ci-parity.sh）拿 GAP 时不再 p1，而是把未登记的红门**自动登记**进
#     仓外台账（--known-auto，见下）—— 所以本脚本多了一个可选已知表：
#   --known-auto FILE  追加已知红表（与 --known 同格式，后读覆盖先读）
#   环境变量 CIP_GAP_OUT=<file>：把 GAP 的门名写成机器可读行（UNREG<tab>门名 / EXPIRED<tab>门名），
#     供调用方自动登记（不去解析中文输出）。
#
# 数据来源：packaging/gh_get.sh（唯一实现，401/降级/失败语义都由它承担）；
#   自测用 --fixture <dir>（内含 runs.json + jobs.json），不碰网络。
# 台账：<门名>\t<定性>\t<到期 YYYY-MM-DD>（到期过了 ⇒ GAP）
#
# 用法：
#   ci_parity_check.sh [--fixture DIR] [--known FILE] [--quiet]
#   ci_parity_check.sh --selftest
# ============================================================
set -uo pipefail
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
ROOT=$(cd "$SELF_DIR/../.." && pwd)
KNOWN="$ROOT/packaging/ci_known_red.tsv"
KNOWN_AUTO=""       # M530：仓外自动登记表（可选；与 --known 同格式）
ALIAS="$ROOT/packaging/ci_step_alias.tsv"
FIXTURE=""; QUIET=0

while [ $# -gt 0 ]; do
    case "$1" in
        --fixture) shift; FIXTURE="${1:-}";;
        --known)   shift; KNOWN="${1:-$KNOWN}";;
        --known-auto) shift; KNOWN_AUTO="${1:-}";;
        # M431 · 缺陷 888：CI 的 step 名与门名不是同一命名体系（ci.yml 里用中文描述），
        #   拿 step 名直接查门台账 ⇒ 「门超时口径守卫」永远「未登记」。
        #   本参数允许显式传空串（自测用）：空串 = 不读别名表，而不是「用默认表」。
        --alias)   shift; ALIAS="${1:-}";;
        --quiet)   QUIET=1;;
        --selftest) SELFTEST=1;;
        *) echo "未知参数：$1" >&2; exit 2;;
    esac
    shift
done

TMP=$(mktemp -d /tmp/ciparity.XXXXXX); trap 'rm -rf "$TMP"' EXIT

# ── 取数 ───────────────────────────────────────────────────
fetch(){
    if [ -n "$FIXTURE" ]; then
        [ -f "$FIXTURE/runs.json" ] || return 4
        cp "$FIXTURE/runs.json" "$TMP/runs.json"
        [ -f "$FIXTURE/jobs.json" ] && cp "$FIXTURE/jobs.json" "$TMP/jobs.json"
        return 0
    fi
    # 2026-12-28 ci-parity-envfail 加固：取数载荷 616495B → wire 5022B
    #   原 = runs?per_page=40&branch=main（616KB）；链路抖到 ~20KB/s 时 20s 窗口传不完
    #   （实测 04:41 停在 196886/621901、06:11 停在 117726/621098）⇒ rc=4 假 ENV-FAIL。
    #   判据只看 ci[0]（main 上最新一条 PuXian CI）⇒ 改 workflow 端点 per_page=5
    #   （解压前 73933B；gh_get 的 --compressed 后 wire 实测 5022B）。
    #   ⚠ 不用「runs?per_page=5」：main 上还有 PuXian Tag Guard（实测 top5 里 3 条是它）⇒ 会把 CI 挤出前 5。
    ( . "$ROOT/packaging/gh_get.sh"
      gh_get "/repos/NanzhanGroup/PuXian/actions/workflows/ci.yml/runs?per_page=5&branch=main" "$TMP/runs.json" ) || return $?
    # 兜底：ci.yml 若改名/删除 ⇒ workflow 端点 404（gh_get 把 404 当合法答案 rc=0，body 里没有 workflow_runs）
    if ! grep -q '"workflow_runs"' "$TMP/runs.json" 2>/dev/null; then
        echo "ci_parity: workflow 端点无 workflow_runs（ci.yml 改名？）⇒ 回落 runs?per_page=10" >&2
        ( . "$ROOT/packaging/gh_get.sh"
          gh_get "/repos/NanzhanGroup/PuXian/actions/runs?per_page=10&branch=main" "$TMP/runs.json" ) || return $?
    fi
    return 0
}
fetch_ci_jobs(){   # $1 = run id
    [ -n "$FIXTURE" ] && return 0
    # 缺陷 1054（2026-12-04 09:02 实测）：jobs 端点是 GitHub edge 上最容易抖的一段。
    #   那一轮连吃三次 502（默认 3 次 / 2s 退避 ⇒ 总共只有 ~6s 窗口），而 CI 本身早已 success。
    #   ⇒ 只对 jobs 取数放大重试面（默认 5 次 / 3s 基数 ≈ 30s），仍失败才 rc=4 响亮；
    #   语义答案（401/403/404）依旧一次就够 —— 那条语义在 gh_get 里，不在这里改。
    ( GH_RETRY="${CIP_JOBS_RETRY:-5}" GH_RETRY_SLEEP="${CIP_JOBS_RETRY_SLEEP:-3}"
      . "$ROOT/packaging/gh_get.sh"
      gh_get "/repos/NanzhanGroup/PuXian/actions/runs/$1/jobs?per_page=100" "$TMP/jobs.json" ) || return $?
    return 0
}

# ── 判定核心（自测与正式跑同一份）───────────────────────────
judge(){
    python3 - "$TMP/runs.json" "${TMP}/jobs.json" "$KNOWN" "${ALIAS:-}" "${KNOWN_AUTO:-}" <<'PY'
import json, os, re, sys, datetime
runs_p, jobs_p, known_p, alias_p = sys.argv[1], sys.argv[2], sys.argv[3], sys.argv[4]
known_auto_p = sys.argv[5] if len(sys.argv) > 5 else ''

def load(p):
    try:
        with open(p, encoding='utf-8') as f: return json.load(f)
    except Exception: return None

runs = load(runs_p)
if not runs or 'workflow_runs' not in runs:
    print("CI-PARITY-ENV-FAIL 取不到 runs.json（测量失败 ≠ 没有红）"); sys.exit(2)

ci = [r for r in runs['workflow_runs'] if r.get('name') == 'PuXian CI' and r.get('head_branch') == 'main']
if not ci:
    print("CI-PARITY-ENV-FAIL runs.json 里没有 main 上的 PuXian CI 记录"); sys.exit(2)
run = ci[0]
sha = (run.get('head_sha') or '')[:7]
conc = run.get('conclusion') or run.get('status')

known = {}
def _load_known(p):
    if p and os.path.exists(p):
        for ln in open(p, encoding='utf-8'):
            ln = ln.strip()
            if not ln or ln.startswith('#'): continue
            parts = ln.split('\t')
            if len(parts) >= 3:
                known[parts[0].strip()] = (parts[1].strip(), parts[2].strip())
_load_known(known_p)
_load_known(known_auto_p)      # M530：仓外自动登记表（后读覆盖先读）
today = datetime.date.today().isoformat()

# ── M431 · 缺陷 888：step 名 → 门名 的两步归一 ──────────────────
# 第 1 步：剥括号说明。ci.yml 里的 step 名长这样（括号分全角/半角两种都出现过）：
#   m400_baseline_feedback（门耗时基线的输入回路 · M400 · 缺陷 763）
#   门超时口径守卫（声明 ⇄ 实测基线 · M311 · 缺陷 532）
# 第 2 步：查别名表把「中文描述」翻译成 registry 门名（ci_step_alias.tsv）：
#   门超时口径守卫 → gate_timeouts
#   为什么不用模糊匹配：模糊匹配会让“名字像就放过”变成新的静默通道。
#   别名表是**显式穷举**，新增一行要人写 ⇒ 不会自己长出口子。
alias = {}
if alias_p and os.path.exists(alias_p):
    for ln in open(alias_p, encoding='utf-8'):
        ln = ln.strip()
        if not ln or ln.startswith('#'): continue
        p = ln.split('\t')
        if len(p) >= 2 and p[0].strip() and p[1].strip():
            alias[p[0].strip()] = p[1].strip()

def step_base(name):
    """剥掉括号及其后的说明（全角（ 与半角 ( 都剥）。"""
    for ch in ('（', '('):
        i = name.find(ch)
        if i > 0:
            name = name[:i]
    return name.strip()


if conc == 'success':
    print(f"CI-PARITY-OK sha={sha} ci=success（远端与本地无分歧）"); print(f"nred=0 nreg={len(known)}"); sys.exit(0)

jobs = load(jobs_p) or {}
# 粒度：CI 把全部门塞进一个 job（「工具链自举质量门」）里当 step 跑 ⇒ 红门名在 **step** 上。
# 只用 job 名会把十几门红压成一行「XX 质量门」，等于把信息扔掉（2026-11-18 实测）。
failed = []
for j in jobs.get('jobs', []):
    if j.get('conclusion') in ('success', 'skipped', None):
        continue
    steps = [s.get('name') for s in j.get('steps', []) if s.get('conclusion') == 'failure']
    if steps:
        failed.extend(steps)
    else:
        failed.append(j.get('name'))
gap, reg_ok, expired, gap_out = [], [], [], []
for name in failed:
    # 原名 → 剥括号后的主名；主名先查别名表（中文描述 → 门名），再回落前导 slug
    base = step_base(name)
    m = re.match(r'[A-Za-z0-9_.\-]+', base)
    gid = m.group(0) if m else base
    # 候选顺序：别名映射的门名 → 原名 → 主名 → 首段 slug。命中即用，全部落空才是 GAP。
    cands = []
    if base in alias: cands.append(alias[base])
    for c in (name, base, gid):
        if c not in cands: cands.append(c)
    key = next((c for c in cands if c in known), None)
    if key is None:
        if base in alias:
            gap.append(f"未登记：{alias[base]}（已由别名表 {base} → {alias[base]} 翻译，但台账里没有它）")
            gap_out.append("UNREG\t" + alias[base])
        else:
            gap.append(f"未登记：{gid}（step：{name}）")
            gap_out.append("UNREG\t" + gid)
        continue
    why, due = known[key]
    if due and due < today:
        expired.append(f"登记过期 {gid}（到期 {due} · {why}）")
        gap_out.append("EXPIRED\t" + key)
    else:
        reg_ok.append(f"已登记 {gid}（到期 {due} · {why}）")

gpo = os.environ.get('CIP_GAP_OUT', '')
if gpo:
    try:
        with open(gpo, 'w', encoding='utf-8') as f:
            for x in gap_out:
                f.write(x + '\n')
    except OSError:
        pass
print(f"CI-PARITY sha={sha} ci={conc} 红门={len(failed)}")
for x in reg_ok: print("  登记在册 " + x)
for x in gap:    print("  GAP     " + x)
for x in expired:print("  GAP     " + x)
if gap or expired:
    print(f"CI-PARITY-GAP nred={len(failed)} gap={len(gap)+len(expired)} nreg={len(reg_ok)}")
    sys.exit(1)
print(f"CI-PARITY-SYNC nred={len(failed)} nreg={len(reg_ok)}（红都在账上；到期前必须修或重新定性）")
sys.exit(0)
PY
}

# ── 自测：四个方向各自要有牙 ────────────────────────────────
if [ "${1:-}" = "--selftest" ] || [ "${SELFTEST:-0}" = "1" ]; then
    T=$(mktemp -d /tmp/ciparity_st.XXXXXX); trap 'rm -rf "$T"' EXIT
    mkdir -p "$T/red" "$T/green" "$T/none"
    pass=0; fail=0
    ck(){ if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "  PASS  $1"; else fail=$((fail+1)); echo "  FAIL  $1（期望 $3 实得 $2）"; fi; }
    run_case(){ # $1 fixture dir  $2 known file  $3 alias file（空串 = 明确不读别名表） → echo rc
        local fx="$1" kn="$2" al="${3-}"
        FIXTURE="$fx" KNOWN="$kn" bash "$SELF_DIR/ci_parity_check.sh" --fixture "$fx" --known "$kn" --alias "$al" --quiet >/dev/null 2>&1
        echo $?
    }
    cat > "$T/red/runs.json" <<'J'
{"workflow_runs":[{"name":"PuXian CI","head_branch":"main","head_sha":"deadbeefcafe","conclusion":"failure","status":"completed"}]}
J
    cat > "$T/red/jobs.json" <<'J'
{"jobs":[{"name":"工具链自举质量门","conclusion":"failure"},{"name":"m256_eintr","conclusion":"failure"}]}
J
    cat > "$T/green/runs.json" <<'J'
{"workflow_runs":[{"name":"PuXian CI","head_branch":"main","head_sha":"deadbeefcafe","conclusion":"success","status":"completed"}]}
J
    : > "$T/empty.tsv"
    # ⚠ 夹具「未过期」日期写 2099-12-31（原写 2026-12-31 → 2027-01-01 过期 ⇒ 4 条自测假红：
    #   「全部登记且未过期」「F1 剥括号」「F2 别名」「F7 自动登记」。M551 修）
    printf '工具链自举质量门\t夹具：编排步\t2099-12-31\nm256_eintr\t夹具：负载敏感\t2099-12-31\n' > "$T/ok.tsv"
    printf '工具链自举质量门\t夹具：编排步\t2099-12-31\nm256_eintr\t夹具：负载敏感\t2026-01-01\n' > "$T/expired.tsv"
    printf '工具链自举质量门\t夹具：编排步\t2099-12-31\n' > "$T/partial.tsv"

    ck "正控：未登记的红 ⇒ GAP(1)"        "$(run_case "$T/red" "$T/empty.tsv")"   1
    ck "正控：只登记一半 ⇒ GAP(1)"        "$(run_case "$T/red" "$T/partial.tsv")" 1
    ck "负控：全部登记且未过期 ⇒ SYNC(0)" "$(run_case "$T/red" "$T/ok.tsv")"      0
    ck "负控：登记过期 ⇒ GAP(1)"          "$(run_case "$T/red" "$T/expired.tsv")" 1
    ck "负控：CI 绿 ⇒ OK(0)"              "$(run_case "$T/green" "$T/empty.tsv")" 0
    ck "环境：无 fixture ⇒ ENV-FAIL(2)"   "$(run_case "$T/none" "$T/empty.tsv")"  2

    # ── M431 · 缺陷 888：step 名归一化 / 别名表 ──
    # 每个用例只考一件事（多件事混在一份 fixture 里，红绿都说不清是谁造成的）。
    mkdir -p "$T/red_slug" "$T/red_cn"
    for d in red_slug red_cn; do
        cat > "$T/$d/runs.json" <<'J'
{"workflow_runs":[{"name":"PuXian CI","head_branch":"main","head_sha":"deadbeefcafe","conclusion":"failure","status":"completed"}]}
J
    done
    cat > "$T/red_slug/jobs.json" <<'J'
{"jobs":[{"name":"工具链自举质量门（fmt + lint）","conclusion":"failure","steps":[{"name":"m400_baseline_feedback（门耗时基线的输入回路 · M400 · 缺陷 763）","conclusion":"failure"}]}]}
J
    cat > "$T/red_cn/jobs.json" <<'J'
{"jobs":[{"name":"工具链自举质量门（fmt + lint）","conclusion":"failure","steps":[{"name":"门超时口径守卫（声明 ⇄ 实测基线 · M311 · 缺陷 532）","conclusion":"failure"}]}]}
J
    printf 'm400_baseline_feedback\t夹具：剥括号后对上\t2099-12-31\n' > "$T/k_slug.tsv"
    printf 'gate_timeouts\t夹具：别名翻译后对上\t2099-12-31\n' > "$T/k_gate.tsv"
    printf '门超时口径守卫\tgate_timeouts\n' > "$T/alias.tsv"

    ck "F1 剥括号：slug（长说明）在册 ⇒ SYNC(0)"          "$(run_case "$T/red_slug" "$T/k_slug.tsv" "")" 0
    ck "F1b 前提自证：台账换成空 ⇒ 同一 fixture 必红"       "$(run_case "$T/red_slug" "$T/empty.tsv" "")" 1
    ck "F2 别名：中文 step → 门名在册 ⇒ SYNC(0)"            "$(run_case "$T/red_cn" "$T/k_gate.tsv" "$T/alias.tsv")" 0
    ck "F3 无别名表 ⇒ 同一中文 step 必报 GAP(1)"            "$(run_case "$T/red_cn" "$T/k_gate.tsv" "")" 1
    ck "F4 别名指向的门未入账 ⇒ 仍 GAP(1)（别名不洗白）"    "$(run_case "$T/red_cn" "$T/empty.tsv" "$T/alias.tsv")" 1

    # ── M530（2026-12-22）· CI 后期检验口径：--known-auto（仓外自动登记表）+ CIP_GAP_OUT ──
    #   调用方（dy-ops-ci-parity.sh）拿 GAP 后不再 p1，而是把门名写进仓外自动登记表
    #   （--known-auto），下一轮对账即 SYNC。这里证「自动登记表被采信」+「门名可机器读回」
    #   + 负控「自动登记表过期照样判红」。
    printf 'm400_baseline_feedback\t夹具：仓外自动登记表\t2099-12-31\n' > "$T/k_auto.tsv"
    printf 'm400_baseline_feedback\t夹具：仓外自动登记表（已过期）\t2026-01-01\n' > "$T/k_auto_exp.tsv"
    _auto_rc() { bash "$SELF_DIR/ci_parity_check.sh" --fixture "$T/red_slug" --known "$T/empty.tsv" --alias "" --known-auto "$1" --quiet >/dev/null 2>&1; echo $?; }
    ck "F7 --known-auto 新登记的门也命中 ⇒ SYNC(0)" "$(_auto_rc "$T/k_auto.tsv")" 0
    ck "F7b 负控：自动登记表条目过期 ⇒ 仍 GAP(1)"   "$(_auto_rc "$T/k_auto_exp.tsv")" 1
    rm -f "$T/gapout.txt"
    CIP_GAP_OUT="$T/gapout.txt" bash "$SELF_DIR/ci_parity_check.sh" --fixture "$T/red_slug" --known "$T/empty.tsv" --alias "" --quiet >/dev/null 2>&1
    ck "F8 CIP_GAP_OUT 写出机器可读门名（UNREG<TAB>m400_baseline_feedback）" "$(head -1 "$T/gapout.txt" 2>/dev/null)" "UNREG	m400_baseline_feedback"

    # ── 缺陷 1054：未完成的 run 不判红（PENDING），但卡死 >6h 仍必须响亮 ──
    mkdir -p "$T/pending" "$T/pending_stuck"
    ago_iso(){ date -u -d "-$1 minutes" +%Y-%m-%dT%H:%M:%SZ; }
    cat > "$T/pending/runs.json" <<J
{"workflow_runs":[{"name":"PuXian CI","head_branch":"main","head_sha":"deadbeefcafe","status":"in_progress","conclusion":null,"created_at":"$(ago_iso 10)"}]}
J
    cat > "$T/pending_stuck/runs.json" <<J
{"workflow_runs":[{"name":"PuXian CI","head_branch":"main","head_sha":"deadbeefcafe","status":"in_progress","conclusion":null,"created_at":"$(ago_iso 420)"}]}
J
    ck "F5 在跑的 run ⇒ PENDING(0)（不判红、不冒充绿）"      "$(run_case "$T/pending" "$T/empty.tsv" "")" 0
    ck "F6 跑 7h 仍未完成 ⇒ ENV-FAIL(2)（卡死必须响亮）"     "$(run_case "$T/pending_stuck" "$T/empty.tsv" "")" 2

    # ── 2026-12-28 ci-parity-envfail：取数载荷回归守卫 ──
    #   实测 per_page=40 = 616KB，链路退化到 ~20KB/s 时 20s 窗口传不完 ⇒ rc=4 假 ENV-FAIL。
    #   静态判据（只认执行行，注释不算）：gh_get 的 runs 取数走 ci.yml workflow 端点 per_page=5，
    #   且执行行里不再出现 per_page=40。负控（P1）：把执行行改回 per_page=40 ⇒ 本判据必须红。
    F9_RE='^[^#]*gh_get .*actions/workflows/ci\.yml/runs\?per_page=5'
    F9_BAD='^[^#]*gh_get .*actions/runs\?per_page=40'
    if grep -qE "$F9_RE" "$SELF_DIR/ci_parity_check.sh" && ! grep -qE "$F9_BAD" "$SELF_DIR/ci_parity_check.sh"; then
        ck "F9 取数走 ci.yml workflow 端点 per_page=5、无 per_page=40 执行行" ok ok
    else
        ck "F9 取数走 ci.yml workflow 端点 per_page=5、无 per_page=40 执行行" bad ok
    fi
    if grep -qE "$F9_BAD" <(sed 's#workflows/ci\.yml/runs?per_page=5&branch=main#runs?per_page=40\&branch=main#' "$SELF_DIR/ci_parity_check.sh"); then
        ck "F9-P1 负控前提：改回 per_page=40 后上面那条静态判据真的会命中" ok ok
    else
        ck "F9-P1 负控前提：改回 per_page=40 后上面那条静态判据真的会命中" bad ok
    fi
    echo
    if [ "$fail" = 0 ]; then echo "CI-PARITY-SELFTEST-OK pass=$pass"; exit 0; fi
    echo "CI-PARITY-SELFTEST-FAIL pass=$pass fail=$fail"; exit 1
fi

# ── 正式跑 ─────────────────────────────────────────────────
fetch; rc=$?
if [ "$rc" != 0 ]; then
    echo "CI-PARITY-ENV-FAIL 取数失败 rc=$rc（令牌失效 / 网络 / 无 fixture）——测量失败不等于没有红"
    exit 2
fi
# 最新一条 main 上的 PuXian CI：id / status / conclusion / created_at / sha
# 字段分隔用 0x1f（US），不用 tab：tab 属 IFS 空白符，read 会把连续空字段折叠（实测踩过）
IFS=$'\x1f' read -r run_id run_status run_conc run_created run_sha < <(python3 - "$TMP/runs.json" <<'PY'
import json,sys
try:
    d=json.load(open(sys.argv[1],encoding='utf-8'))
except Exception:
    d={}
r=[x for x in d.get("workflow_runs",[]) if x.get("name")=="PuXian CI" and x.get("head_branch")=="main"]
if not r:
    print("\x1f\x1f\x1f\x1f"); raise SystemExit(0)
x=r[0]
print("\x1f".join([str(x.get("id") or ""), x.get("status",""), x.get("conclusion") or "",
                  x.get("created_at",""), (x.get("head_sha") or "")[:7]]))
PY
) 2>/dev/null || run_id=""

# ── 缺陷 1054：未跑完的 run 既不是红也不是绿 ──────────────────
# 原实现把 conclusion 为空当成「非 success ⇒ 去抓 jobs」，而跑着的 run 的 jobs 是半成品，
# GitHub 对这类请求还容易回 502 ⇒ 测量失败被报成「有问题」的 p1（2026-12-04 09:02 那轮就是这样：
# CI 早在 12-03 10:33 就 success，对账却因 jobs 端点 502 判 ENV-FAIL）。
# 新口径：status != completed ⇒ PENDING（rc=0，不判红、也不冒充绿）；
#         但 >6h 仍未完成是卡死，仍然是 ENV-FAIL(2) 响亮失败，不许静音。
if [ -n "${run_status:-}" ] && [ "${run_status:-}" != "completed" ]; then
    age_min=$(python3 - "${run_created:-}" <<'PY'
import sys,datetime
try:
    t=datetime.datetime.strptime(sys.argv[1], "%Y-%m-%dT%H:%M:%SZ").replace(tzinfo=datetime.timezone.utc)
    print(int((datetime.datetime.now(datetime.timezone.utc)-t).total_seconds()//60))
except Exception:
    print(-1)
PY
)
    if [ "${age_min:--1}" -ge 360 ]; then
        echo "CI-PARITY-ENV-FAIL 最新 run=${run_id} status=${run_status} 已 ${age_min}m 未完成（>360m 视为卡死，须人看）"
        exit 2
    fi
    echo "CI-PARITY-PENDING run=${run_id} sha=${run_sha} status=${run_status} 已 ${age_min}m（未完成：不判红，也不算绿）"
    exit 0
fi

# 只有「结论非 success」才需要 jobs 明细。CI 绿时抓 jobs 只是白加一次失败面（缺陷 1054 的直接触发点）。
if [ -n "${run_id:-}" ] && [ -z "$FIXTURE" ] && [ "${run_conc:-}" != "success" ]; then
    fetch_ci_jobs "$run_id" || { echo "CI-PARITY-ENV-FAIL 取不到 jobs.json（run=$run_id）"; exit 2; }
fi
judge
