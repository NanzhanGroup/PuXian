#!/usr/bin/env bash
# ============================================================
# selfhost/check_ci_push_scope.sh —— **CI push 路径口径守卫**（M530 · 2026-12-22 用户令）
# ------------------------------------------------------------
# 口径（用户令 2026-12-22）：
#   「先打 tag 发布；CI 作为后期检验和发现 bug 的一种方式，问题在下一个版本修复。」
#   ⇒ 全量 example 门不再跑在 push 路径上（挪到 examples-full job，仅 tag v* / schedule /
#     workflow_dispatch 触发）；push 路径只留：守卫 + fmt/lint + 自举回归 + 跨架构。
#
# 本守卫防**退化**（以后有人把 example 门塞回 push 路径 ⇒ 判红）：
#   P1 至少存在一个「后期检验 job」（job 级 if 里含 schedule / workflow_dispatch / refs/tags 三个关键词）
#   P2 后期检验 job 里的 example 门引用数 ≥ 100（规模锚点：防提取器坏了 ⇒ 空集 ⊇ 空集）
#   P3 push 路径 job（非后期检验 job）里 **0** 个 examples/*/verify.sh 引用
#      —— 白名单（带理由，见 ALLOW）：multiarch-cross / native-arm64
#         （CI 独有的跨架构 job —— 用户令「保留 CI 独有的部分」，所以破例）
#   P4 白名单每条必须仍然成立：job 还在 ci.yml 里、不是后期检验 job、且确有 example 门（否则过期 ⇒ 判红）
#
# 用法：check_ci_push_scope.sh [--ci-yml FILE] [--self-test]
#   --ci-yml    默认 .github/workflows/ci.yml（自测传 fixture）
#   --self-test 5 条自证（1 正控 + 4 负控，各自只考一件事）
# 退出码：0 绿 / 1 判红 / 2 用法错
# ============================================================
set -uo pipefail
cd "$(cd "$(dirname "$0")/.." && pwd)"

CI="${GATE_CI_YML:-.github/workflows/ci.yml}"
SELFTEST=0
while [ $# -gt 0 ]; do
    case "$1" in
        --ci-yml)   shift; CI="${1:-}";;
        --self-test) SELFTEST=1;;
        *) echo "未知参数：$1" >&2; exit 2;;
    esac
    shift
done

# 白名单：CI 独有的跨架构 job（用户令「保留 CI 独有的部分」）。改这里要带理由。
ALLOW_REASON() {
    case "$1" in
        multiarch-cross) echo "CI 独有：多架构交叉 + qemu（armv7/aarch64/riscv64）—— 用户令 2026-12-22 保留";;
        native-arm64)    echo "CI 独有：原生 aarch64 自举自证 + 裸 build（ubuntu-24.04-arm runner）—— 同上";;
        *) return 1;;
    esac
}

# ── 判定核心（正式跑与自测同一份）────────────────────────────
# 输出行约定：以 "  ✅ " / "  ❌ " 开头 = 逐条判据；
#             以 "      " 开头 = 细节；末行 CI-PUSH-SCOPE-OK / FAIL。
run_check() {
python3 - "$1" <<'PY'
import re, sys

path = sys.argv[1]
try:
    lines = open(path, encoding='utf-8').read().split('\n')
except OSError as e:
    print(f"  ❌ 读不到 ci.yml: {e}")
    print("CI-PUSH-SCOPE-FAIL"); sys.exit(1)

ALLOW = ('multiarch-cross', 'native-arm64')
PASS = FAIL = 0

def ok(msg):
    global PASS
    PASS += 1; print(f"  ✅ {msg}")

def bad(msg):
    global FAIL
    FAIL += 1; print(f"  ❌ {msg}")

# ── 解析：jobs: 之后的顶层 job（缩进 2 的 key）──────────────
try:
    ji = next(i for i, l in enumerate(lines) if l.rstrip() == 'jobs:')
except StopIteration:
    print("  ❌ ci.yml 里没有 jobs: 段"); print("CI-PUSH-SCOPE-FAIL"); sys.exit(1)

job_hdr = [(i, re.match(r'^  ([A-Za-z0-9_-]+):\s*$', l).group(1))
           for i, l in enumerate(lines) if i > ji and re.match(r'^  ([A-Za-z0-9_-]+):\s*$', l)]
jobs = {}
for k, (i, nm) in enumerate(job_hdr):
    e = job_hdr[k + 1][0] if k + 1 < len(job_hdr) else len(lines)
    jobs[nm] = lines[i:e]

GATE_RE = re.compile(r'examples/[A-Za-z0-9_]+/verify\.sh')

def gate_refs(job_lines):
    """非注释行里的 example 门引用（含行号，1-based 绝对行号用 offset 修）。"""
    out = []
    for l in job_lines:
        if l.strip().startswith('#'):
            continue          # 注释不算收录（同 check_orphan_gates 的 M401 口径）
        if GATE_RE.search(l):
            out.append(l)
    return out

def job_if(job_lines):
    for l in job_lines[:12]:
        m = re.match(r'^    if:\s*(.+)$', l)
        if m:
            return m.group(1)
    return ''

post = {}
for nm, blk in jobs.items():
    cond = job_if(blk)
    post[nm] = all(k in cond for k in ('schedule', 'workflow_dispatch', 'refs/tags'))

# ── P1 后期检验 job 存在 + 三触发齐全 ──────────────────────
post_names = [n for n in jobs if post[n]]
if post_names:
    ok(f"P1 存在后期检验 job（trigger 三件齐全：schedule+workflow_dispatch+refs/tags）：{', '.join(post_names)}")
else:
    bad("P1 没有「后期检验 job」（job 级 if 需同时含 schedule / workflow_dispatch / refs/tags）")

# ── P2 规模锚点：后期检验 job 的 example 门引用数 ──────────
post_refs = sum(len(gate_refs(jobs[n])) for n in post_names)
if post_refs >= 100:
    ok(f"P2 后期检验 job 的 example 门引用 = {post_refs}（规模锚点 ≥100）")
else:
    bad(f"P2 后期检验 job 只有 {post_refs} 个 example 门引用（规模锚点 ≥100）—— 提取器坏了 / 门被搬空了？")

# ── P3 push 路径（非后期检验 job）零 example 门（白名单除外）──
bad_hits, allow_hits = [], {}
for nm, blk in jobs.items():
    if post[nm]:
        continue
    refs = gate_refs(blk)
    if not refs:
        continue
    if nm in ALLOW:
        allow_hits[nm] = len(refs)
    else:
        bad_hits.append((nm, refs))
if bad_hits:
    for nm, refs in bad_hits:
        bad(f"P3 push 路径 job「{nm}」里出现 {len(refs)} 个 example 门引用（应 0）")
        for r in refs[:5]:
            print("      " + r.strip()[:110])
else:
    ok("P3 push 路径 job 零 example 门（未超出白名单）")

# ── P4 白名单必须仍然成立（过期即判红）───────────────────
stale = []
for nm in ALLOW:
    if nm not in jobs:
        stale.append(f"{nm}（job 已不在 ci.yml）")
    elif post[nm]:
        stale.append(f"{nm}（已变成后期检验 job —— 应从白名单移除）")
    elif nm not in allow_hits:
        stale.append(f"{nm}（job 里已无 example 门 —— 白名单条目过期）")
if stale:
    for s in stale:
        bad(f"P4 白名单条目过期：{s}")
else:
    ok("P4 白名单条目全部仍然成立：" + " · ".join(f"{n}({c})" for n, c in sorted(allow_hits.items())))

# ── 汇总 ─────────────────────────────────────────────────
print(f"  结果：通过 {PASS} / 失败 {FAIL}")
print("CI-PUSH-SCOPE-OK" if FAIL == 0 else "CI-PUSH-SCOPE-FAIL")
sys.exit(0 if FAIL == 0 else 1)
PY
}

# ── 自测 ───────────────────────────────────────────────────
if [ "$SELFTEST" = 1 ]; then
    T=$(mktemp -d /tmp/cipushscope.XXXXXX); trap 'rm -rf "$T"' EXIT
    pass=0; fail=0
    ck() { if [ "$2" = "$3" ]; then pass=$((pass+1)); echo "  PASS  $1"; else fail=$((fail+1)); echo "  FAIL  $1（期望 $3 实得 $2）"; fi; }

    mkfixture() { # $1=out  用 $2 控制变体
        local out="$1" variant="${2:-ok}"
        {
            printf 'name: fixture\non:\n  push:\n  schedule:\n    - cron: "0 0 * * *"\n  workflow_dispatch:\n\njobs:\n'
            printf '  guard:\n    runs-on: ubuntu-24.04\n    steps:\n      - name: guard\n        run: bash selfhost/check_x.sh\n'
            # 白名单两 job（各 1 个 example 门）—— 基线形态
            if [ "$variant" != "no-native" ]; then
                printf '  native-arm64:\n    runs-on: ubuntu-24.04-arm\n    steps:\n      - name: n\n        run: bash examples/m159_hostarch/verify.sh\n'
            fi
            printf '  multiarch-cross:\n    runs-on: ubuntu-24.04\n    steps:\n      - name: x\n        run: bash examples/m67_multiarch/verify.sh\n'
            # 后期检验 job
            if [ "$variant" = "nopost" ]; then
                printf '  examples-full:\n    runs-on: ubuntu-24.04\n    steps:\n      - name: g\n        run: |\n'
            else
                printf '  examples-full:\n    runs-on: ubuntu-24.04\n    if: github.event_name == '\''schedule'\'' || github.event_name == '\''workflow_dispatch'\'' || startsWith(github.ref, '\''refs/tags/v'\'')\n    steps:\n      - name: g\n        run: |\n'
            fi
            if [ "$variant" = "anchor" ]; then
                printf '          bash examples/m001/verify.sh\n          bash examples/m002/verify.sh\n          bash examples/m003/verify.sh\n'
            else
                local i
                for i in $(seq 1 120); do printf '          bash examples/m%03d/verify.sh\n' "$i"; done
            fi
            # 负控注入：往 push 路径的 guard job 塞一个 example 门
            if [ "$variant" = "leak" ]; then
                printf '  guard2:\n    runs-on: ubuntu-24.04\n    steps:\n      - name: leak\n        run: bash examples/m999_leak/verify.sh\n'
            fi
            # 负控：后期检验 job 的 if 少了 schedule 关键词
            if [ "$variant" = "noif" ]; then
                :
            fi
        } > "$out"
    }

    mkfixture "$T/ok.yml"    ok
    mkfixture "$T/leak.yml"  leak
    mkfixture "$T/anchor.yml" anchor
    mkfixture "$T/nonative.yml" no-native

    # 负控 noif：把 if 行删掉（后期检验 job 没有触发条件）
    mkfixture "$T/noif.yml" ok
    grep -v '^    if:' "$T/noif.yml" > "$T/noif2.yml" && mv "$T/noif2.yml" "$T/noif.yml"

    rc_of() { GATE_CI_YML="$1" bash "$0" --ci-yml "$1" >/dev/null 2>&1; echo $?; }

    ck "正控：合规 fixture ⇒ 绿(0)"                    "$(rc_of "$T/ok.yml")"      0
    ck "负控 A：push 路径漏进 1 个 example 门 ⇒ 红(1)"   "$(rc_of "$T/leak.yml")"    1
    ck "负控 B：后期检验 job 的 if 缺触发词 ⇒ 红(1)"     "$(rc_of "$T/noif.yml")"    1
    ck "负控 C：后期检验 job 只 3 个门（规模锚点）⇒ 红(1)" "$(rc_of "$T/anchor.yml")"  1
    ck "负控 D：白名单 job 不在 ci.yml（过期）⇒ 红(1)"     "$(rc_of "$T/nonative.yml")" 1
    echo
    if [ "$fail" = 0 ]; then echo "CI-PUSH-SCOPE-SELFTEST-OK pass=$pass"; exit 0; fi
    echo "CI-PUSH-SCOPE-SELFTEST-FAIL pass=$pass fail=$fail"; exit 1
fi

# ── 正式跑 ─────────────────────────────────────────────────
echo "=== CI push 路径口径守卫（M530 · push 路径不许出现 example 门）==="
echo "  ci.yml = $CI"
run_check "$CI"
