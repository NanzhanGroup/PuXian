#!/usr/bin/env bash
# ============================================================
# m542_gc_redzone —— 保守栈扫含 128B 红区（M542 · 缺陷 1256 根因）
# ------------------------------------------------------------
# 病（macOS x86_64 · CI run 51684334839 job 159767105314 · v0.2.537~539 release 连续 3 轮）：
#   pxc 现编 tools/pxlint.px 偶发 SIGSEGV（崩栈 _platform_memmove ← px_add ← fn_cg_generate）。
#   复现装置 .github/workflows/m542-macos-flake.yml（macos-15-intel）实测：
#     · 默认档 5/60（8.3%）· 关 gc-tick（PX_GC_MAX_INTERVAL_MS=0）0/60
#     · 崩时 gc-tick 线程正在 px_gc_collect（…px_gc_poll ← gc_tick_thread）⇒ 并发 STW 漏根
#     · PX_GC_DEBUG=1 的 [M542-REDZONE] 探针命中：待 sweep 的 PX_STR 0x116a59008
#       被暂停主线程的红区（sp-104 与 sp-8 两处）指着 ⇒ 只落在红区里的活指针没被扫到
# 修：三处「从 sp 起扫」的入口统一下探 PX_GC_RED_ZONE=128（gc_scan_floor）
#
# 判据（纯静态 · Linux 可跑）：
#   P1 PX_GC_RED_ZONE == 128
#   P2 gc_scan_floor：(sp-128)&~7，且 sp>PX_GC_RED_ZONE 守卫（防下溢）
#   P3 三处扫描入口都用 gc_scan_floor：gc_scan_stack · gc_scan_stack_range · gc_scan_thread_stack
#   P4 旧的「rsp & ~7」起扫写法残留 0 处
#   P5 docs/GC_TRIGGER.md 写明红区（M542 · 缺陷 1256）
#   N1 负控：gc_scan_thread_stack 打回 rsp&~7 → 必红
#   N2 负控：PX_GC_RED_ZONE 128→0 → 必红
#   N3 负控：gc_scan_stack 打回 rsp&~7 → 必红
# ⚠️ 「macOS 真机上不再崩」的判据在复现装置 / release 的 macos-x86_64 job —— 本门只证修法在位
# 用法：bash selfhost/check_m542_gc_redzone.sh
# 退出码：0 = 绿 · 1 = 红
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
. "$(dirname "$0")/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/.."
ROOT=$(pwd)
TMP=$(mktemp -d /tmp/m542_gc_redzone.XXXXXX)
trap 'rm -rf "$TMP"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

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

rt = rd('runtime/runtime.c')

# ---- P1：红区常量 = 128 ----
m = re.search(r'#define\s+PX_GC_RED_ZONE\s+\(\(uintptr_t\)(\d+)\)', rt)
if not m:
    probs.append('P1 缺 #define PX_GC_RED_ZONE ((uintptr_t)128)')
elif m.group(1) != '128':
    probs.append('P1 PX_GC_RED_ZONE 现值 %s ≠ 128' % m.group(1))

# ---- P2：gc_scan_floor 实现 ----
sig = 'static inline uintptr_t gc_scan_floor(uintptr_t sp)'
if sig not in rt:
    probs.append('P2 缺 gc_scan_floor 定义')
else:
    body = rt[rt.index(sig):][:500]
    if '(sp - PX_GC_RED_ZONE)' not in body:
        probs.append('P2 gc_scan_floor 未减 PX_GC_RED_ZONE')
    if 'sp > PX_GC_RED_ZONE' not in body:
        probs.append('P2 gc_scan_floor 缺 sp>PX_GC_RED_ZONE 下溢守卫')

# ---- 取函数体（花括号配平）----
def fn_body(src, sig):
    i = src.find(sig)
    if i < 0:
        return None
    j = src.find('{', i)
    if j < 0:
        return None
    depth = 0
    for k in range(j, len(src)):
        c = src[k]
        if c == '{':
            depth += 1
        elif c == '}':
            depth -= 1
            if depth == 0:
                return src[j:k + 1]
    return None

# ---- P3：三处扫描入口都用 gc_scan_floor ----
for sig2, want in (
    ('static void gc_scan_stack(GCHash* set)', 'gc_scan_floor(rsp)'),
    ('static void gc_scan_stack_range(GCHash* set, void* sp, void* end)', 'gc_scan_floor((uintptr_t)sp)'),
    ('static void gc_scan_thread_stack(GCHash* set, pthread_t tid, ucontext_t* uc)', 'gc_scan_floor(rsp)'),
):
    b = fn_body(rt, sig2)
    if b is None:
        probs.append('P3 找不到函数 %s' % sig2.split('(')[0])
    elif want not in b:
        probs.append('P3 %s 未用 %s 起扫（红区漏扫回来了）' % (sig2.split('(')[0], want))

# ---- P4：旧写法残留 0 ----
old1 = re.findall(r'\brsp\s*&\s*~\(uintptr_t\)7', rt)
old2 = re.findall(r'\(\(uintptr_t\)sp\)\s*&\s*~\(uintptr_t\)7', rt)
if old1 or old2:
    probs.append('P4 仍有旧的起扫写法 `& ~(uintptr_t)7`（rsp %d 处 · sp %d 处）' % (len(old1), len(old2)))

# ---- P5：文档 ----
doc = rd('docs/GC_TRIGGER.md')
if '红区' not in doc:
    probs.append('P5 docs/GC_TRIGGER.md 未写「红区」条')
if '1256' not in doc:
    probs.append('P5 docs/GC_TRIGGER.md 未标缺陷 1256')

for p in probs:
    print('PROBLEM: ' + p)
sys.exit(1 if probs else 0)
PY

run_chk() { python3 "$CHK" "$1"; }

echo "── 正控：真树 ──"
if out=$(run_chk "$ROOT" 2>&1); then
    ok "P1-P5 红区修法在位（PX_GC_RED_ZONE=128 · gc_scan_floor · 三处入口 · 旧写法 0 · 文档）"
else
    bad "正控不通过：$(printf '%s' "$out" | head -3 | tr '\n' ' ')"
fi

mk_tree() {  # mk_tree <dir>：把被判的 2 个文件原样拷进 <dir>
    local d="$1" f
    for f in runtime/runtime.c docs/GC_TRIGGER.md; do
        mkdir -p "$d/$(dirname "$f")"; cp "$f" "$d/$f"
    done
}

echo "── 负控 N1：gc_scan_thread_stack 打回 rsp&~7 ──"
mk_tree "$TMP/n1"
python3 - "$TMP/n1/runtime/runtime.c" <<'PY2'
import sys
p = sys.argv[1]; s = open(p, encoding='utf-8').read()
i = s.index('static void gc_scan_thread_stack(GCHash* set, pthread_t tid, ucontext_t* uc)')
j = s.index('uintptr_t start = gc_scan_floor(rsp);', i)
s = s[:j] + 'uintptr_t start = rsp & ~(uintptr_t)7;' + s[j + len('uintptr_t start = gc_scan_floor(rsp);'):]
open(p, 'w', encoding='utf-8').write(s)
PY2
if out=$(run_chk "$TMP/n1" 2>&1); then
    bad "N1 打回旧写法后仍绿（判据无牙）"
else
    grep -q 'gc_scan_thread_stack' <<< "$out" && ok "N1 打回 rsp&~7 ⇒ 红且指名 gc_scan_thread_stack" || bad "N1 红但未指名"
fi

echo "── 负控 N2：PX_GC_RED_ZONE 128 → 0 ──"
mk_tree "$TMP/n2"
python3 - "$TMP/n2/runtime/runtime.c" <<'PY2'
import sys
p = sys.argv[1]; s = open(p, encoding='utf-8').read()
s = s.replace('#define PX_GC_RED_ZONE ((uintptr_t)128)', '#define PX_GC_RED_ZONE ((uintptr_t)0)', 1)
open(p, 'w', encoding='utf-8').write(s)
PY2
if out=$(run_chk "$TMP/n2" 2>&1); then
    bad "N2 红区置 0 后仍绿（判据无牙）"
else
    grep -q 'P1' <<< "$out" && ok "N2 红区=0 ⇒ 红且指名 P1" || bad "N2 红但未指名 P1"
fi

echo "── 负控 N3：gc_scan_stack 打回 rsp&~7 ──"
mk_tree "$TMP/n3"
python3 - "$TMP/n3/runtime/runtime.c" <<'PY2'
import sys
p = sys.argv[1]; s = open(p, encoding='utf-8').read()
i = s.index('static void gc_scan_stack(GCHash* set)')
j = s.index('uintptr_t start = gc_scan_floor(rsp);', i)
s = s[:j] + 'uintptr_t start = rsp & ~(uintptr_t)7;' + s[j + len('uintptr_t start = gc_scan_floor(rsp);'):]
open(p, 'w', encoding='utf-8').write(s)
PY2
if out=$(run_chk "$TMP/n3" 2>&1); then
    bad "N3 打回旧写法后仍绿（判据无牙）"
else
    grep -q 'gc_scan_stack' <<< "$out" && ok "N3 打回 rsp&~7 ⇒ 红且指名 gc_scan_stack" || bad "N3 红但未指名"
fi

echo
echo "m542_gc_redzone：pass=$pass fail=$fail"
if [ "$fail" = 0 ]; then echo "M542-GC-REDZONE-PASS"; exit 0; fi
echo "M542-GC-REDZONE-FAIL"; exit 1
