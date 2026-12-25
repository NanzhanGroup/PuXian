#!/usr/bin/env bash
# ============================================================
# m540_macos_arm64 —— macOS arm64 发行包接入（M540 · 用户 2026-12-24 04:11 令「macOS 收尾」）
# ------------------------------------------------------------
# 为什么有它：M536 只发了 x86_64 的 Mac 包（M540-PLAN B 件 = arm64 取证）。
#   本门纯静态（Linux 可跑）：确认 arm64 发行包的接入点真的在，且负控能把缺件抓出来。
#   ⚠️ arm64 包「真做出来了」的判据在 v0.2.540 发布那轮 CI（release.yml macos-arm64 job）——
#      本门只证「接入完整」，不冒充已验（HONESTY）。
#
# 判据：
#   P1 tools/make_release_macos.sh：按 uname -m 出 arch（x86_64|arm64 都收）、
#      旧硬闸 `= "x86_64" ]` 已撤、NAME 带 ${HOST_ARCH}
#   P2 release.yml：有 job macos-arm64（runs-on macos-15 · needs macos-x86_64 ·
#      产出 puxian-<ver>-macos-arm64.tar.gz）；assets-verify 的 needs 含 macos-arm64
#   P3 packaging/check_release_assets.sh：有 A8（arm64 资产位）+ --self-test 9/0
#   P4 packaging/chain/publish_windows_asset.sh：Release 就绪条件含 -macos-arm64.tar.gz
#   P5 docs/PORTING_MACOS.md：写明 arm64 发行包（M540）
#   N1 负控：去掉 release.yml 的 macos-arm64 job → 必须红（证判据有牙）
#   N2 负控：make_release_macos.sh 恢复旧 x86_64 硬闸 → 必须红
#   N3 负控：check_release_assets.sh 去掉 A8 → 必须红
# 用法：bash selfhost/check_m540_macos_arm64.sh
# 退出码：0 = 绿 · 1 = 红
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
. "$(dirname "$0")/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)
TMP=$(mktemp -d /tmp/m540_macos_arm64.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

# ── 检查器：对一个树根跑全部判据（打印 PROBLEM: 行；有 PROBLEM 即返 1）──
CHK="$TMP/chk.py"
cat > "$CHK" <<'PY'
import re, sys
root = sys.argv[1]
probs = []
def rd(p):
    try:
        return open(root + '/' + p, encoding='utf-8', errors='replace').read()
    except Exception as e:
        probs.append('READ-FAIL %s: %s' % (p, e)); return ''

mk = rd('tools/make_release_macos.sh')
if 'uname -m' not in mk:
    probs.append('P1 make_release_macos.sh 里没有 uname -m 取架构')
if 'x86_64|arm64' not in mk:
    probs.append('P1 make_release_macos.sh 未收 arm64（缺 x86_64|arm64 分支）')
if re.search(r'\[ "\$\(uname -m[^\)]*\)" = "x86_64" \]', mk):
    probs.append('P1 make_release_macos.sh 仍留着旧 x86_64 硬闸')
if 'NAME="puxian-${VER}-macos-${HOST_ARCH}"' not in mk:
    probs.append('P1 make_release_macos.sh 的 NAME 未用 ${HOST_ARCH}')

yml = rd('.github/workflows/release.yml')
lines = yml.splitlines()
def job_block(name):
    for i, l in enumerate(lines):
        if l.strip() == name + ':' and l.startswith('  ') and not l.startswith('    '):
            j = i + 1
            while j < len(lines):
                l2 = lines[j]
                if l2.strip() and not l2.startswith('    ') and l2.startswith('  '):
                    break
                j += 1
            return '\n'.join(lines[i:j])
    return None
blk = job_block('macos-arm64')
if blk is None:
    probs.append('P2 release.yml 缺 job macos-arm64')
else:
    if 'runs-on: macos-15\n' not in blk + '\n' and 'runs-on: macos-15' not in blk:
        probs.append('P2 macos-arm64 job 的 runs-on 不是 macos-15（arm64 runner）')
    if 'needs: [macos-x86_64]' not in blk:
        probs.append('P2 macos-arm64 job 的 needs 不是 [macos-x86_64]（sha256sums 追加要串行）')
    if '-macos-arm64.tar.gz' not in blk:
        probs.append('P2 macos-arm64 job 未产出 -macos-arm64.tar.gz')
av = job_block('assets-verify')
if av is None:
    probs.append('P2 release.yml 缺 assets-verify job')
elif 'macos-arm64' not in (av.splitlines()[1] if len(av.splitlines()) > 1 else ''):
    probs.append('P2 assets-verify 的 needs 未含 macos-arm64')

cra = rd('packaging/check_release_assets.sh')
if 'puxian-${VER}-macos-arm64.tar.gz' not in cra:
    probs.append('P3 check_release_assets.sh 缺 A8（arm64 资产位）')
if 'A8' not in cra:
    probs.append('P3 check_release_assets.sh 未标 A8')
if 'noarm' not in cra:
    probs.append('P3 check_release_assets.sh 自测缺 S9 负控（缺 arm64 包）')

pwa = rd('packaging/chain/publish_windows_asset.sh')
if '-macos-arm64.tar.gz' not in pwa:
    probs.append('P4 publish_windows_asset.sh 就绪条件未含 -macos-arm64.tar.gz')

doc = rd('docs/PORTING_MACOS.md')
if 'macos-arm64' not in doc:
    probs.append('P5 docs/PORTING_MACOS.md 未写 arm64 发行包')
if 'M540' not in doc:
    probs.append('P5 docs/PORTING_MACOS.md 未标 M540')

for p in probs:
    print('PROBLEM: ' + p)
sys.exit(1 if probs else 0)
PY

run_chk() { python3 "$CHK" "$1"; }

echo "── 正控：真树 ──"
if out=$(run_chk "$ROOT" 2>&1); then
    ok "P1-P5 接入完整（make_release_macos.sh · release.yml · check_release_assets A8 · publish_windows_asset · PORTING_MACOS）"
else
    bad "正控不通过：$(printf '%s' "$out" | head -3 | tr '\n' ' ')"
fi

echo "── P3 自证：check_release_assets.sh --self-test ──"
st=$(bash packaging/check_release_assets.sh --self-test 2>&1); strc=$?
if [ "$strc" = 0 ] && grep -q '自证：9 通过 / 0 失败' <<< "$st"; then
    ok "check_release_assets --self-test = 9 通过 / 0 失败（含 S9 arm64 负控）"
else
    bad "check_release_assets --self-test 不符（rc=$strc）：$(tail -2 <<< "$st" | tr '\n' ' ')"
fi

echo "── 负控 N1：去掉 release.yml 的 macos-arm64 job ──"
mk_tree() {  # mk_tree <dir>：把被判的 5 个文件原样拷进 <dir>
    local d="$1" f
    for f in tools/make_release_macos.sh .github/workflows/release.yml \
             packaging/check_release_assets.sh packaging/chain/publish_windows_asset.sh \
             docs/PORTING_MACOS.md; do
        mkdir -p "$d/$(dirname "$f")"; cp "$f" "$d/$f"
    done
}
mk_tree "$TMP/n1"
python3 - "$TMP/n1/.github/workflows/release.yml" <<'PY'
import sys
p = sys.argv[1]; s = open(p, encoding='utf-8').read()
i = s.index('  macos-arm64:'); j = s.index('  assets-verify:')
open(p, 'w', encoding='utf-8').write(s[:i] + s[j:])
PY
if out=$(run_chk "$TMP/n1" 2>&1); then
    bad "N1 去 arm64 job 后仍绿（判据无牙）"
else
    grep -q 'macos-arm64' <<< "$out" && ok "N1 去 macos-arm64 job ⇒ 红且指名" || bad "N1 红但未指名 macos-arm64"
fi

echo "── 负控 N2：make_release_macos.sh 恢复旧 x86_64 硬闸 ──"
mk_tree "$TMP/n2"
python3 - "$TMP/n2/tools/make_release_macos.sh" <<'PY'
import sys
p = sys.argv[1]; s = open(p, encoding='utf-8').read()
s += '\n[ "$(uname -m 2>/dev/null)" = "x86_64" ] || { echo old-gate; exit 2; }\n'
open(p, 'w', encoding='utf-8').write(s)
PY
if out=$(run_chk "$TMP/n2" 2>&1); then
    bad "N2 恢复 x86_64 硬闸后仍绿（判据无牙）"
else
    grep -q '旧 x86_64 硬闸' <<< "$out" && ok "N2 恢复旧硬闸 ⇒ 红且指名" || bad "N2 红但未指名旧硬闸"
fi

echo "── 负控 N3：check_release_assets.sh 去掉 A8 段 ──"
mk_tree "$TMP/n3"
python3 - "$TMP/n3/packaging/check_release_assets.sh" <<'PY'
import sys
p = sys.argv[1]; s = open(p, encoding='utf-8').read()
i = s.index('# ── A8（M540）')
j = s.index('echo ""\necho "══ 汇总')
open(p, 'w', encoding='utf-8').write(s[:i] + s[j:])
PY
if out=$(run_chk "$TMP/n3" 2>&1); then
    bad "N3 去 A8 后仍绿（判据无牙）"
else
    grep -q 'A8' <<< "$out" && ok "N3 去 A8 ⇒ 红且指名" || bad "N3 红但未指名 A8"
fi

echo
echo "m540_macos_arm64：pass=$pass fail=$fail"
if [ "$fail" = 0 ]; then echo "M540-MACOS-ARM64-PASS"; exit 0; fi
echo "M540-MACOS-ARM64-FAIL"; exit 1
