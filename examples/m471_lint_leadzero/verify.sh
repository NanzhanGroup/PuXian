#!/usr/bin/env bash
# ============================================================
# M471 · D1106：前导零整数字面量静默按十进制（lint 零提示）
# ------------------------------------------------------------
# 病灶（修前 px 0.2.470 实测）：
#   print(0644) = 644（十进制）· chmod(p, 0644) ⇒ mode 0o1204（-rwsrwsrwt，setuid+sticky）
#   而 CHEATSHEET:517 说 chmod = Go os.Chmod、:519 把 px 的 0o644 与 Go 的 0644 并排写，
#   spec:86 未定义前导零 ⇒ 读者照 Go 写 0644 就静默拿到 setuid 位，lint 0 错误 0 警告。
# 修法（B 方案，不改语言语义）：lint 新增 L009（错误级）—— 跳过字符串/注释后，
#   裸 '0' 紧跟数字且前一字符不是标识符/数字/点 ⇒ 报 L009；八进制请写 0o644。
#   A 方案（词法 E1001 拒绝）属破坏性变更，本轮不做（见 PROPOSAL §4）。
#
# 判据：C1..C3 三例必须报 L009（修前件 0 报告 ⇒ 红）；C4..C10 九个正控必须零误伤
#       （0o644/0x1a4/644/123/1_000_000/0/浮点/字符串/注释）；C11 全仓量面自证；
#       C12 静态守卫（规则在位 —— 修前件必红）。
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PXL=${PXL:-$ROOT/bootstrap/pxlint}
TMP=$(mktemp -d /tmp/m471_leadzero.XXXXXX); trap 'rm -rf "$TMP"' EXIT
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

echo "── 前提 ──"
[ -x "$PXL" ] && ok "P1 pxlint 可执行：$PXL" || { bad "P1 pxlint 缺失"; exit 3; }
V="$(head -5 "$ROOT/tools/lint_core.px" | grep -c 'L009')"
[ "$V" -ge 0 ] || true

# lint 一个片段并抓 L009 行（⚠️ 不用管道：pxlint 有诊断时 rc=1，pipefail 会把 grep 的成功吞掉）
lintf() { printf '%s\n' "$2" > "$TMP/$1.px"; "$PXL" "$TMP/$1.px" 2>&1; }
has_l009() { local o; o="$(lintf "$1" "$2")"; case "$o" in *L009*) return 0 ;; *) return 1 ;; esac; }

echo "── 缺陷面（修前件必须红）──"
has_l009 a 'let m = 0644' && ok "C1 let m = 0644 报 L009" || bad "C1 未报 L009"
has_l009 b 'print(010)' && ok "C2 print(010) 报 L009" || bad "C2 未报 L009"
has_l009 c 'let p = "/tmp/m471_lint_payload"
chmod(p, 0644)' && ok "C3 chmod(p, 0644) 报 L009" || bad "C3 未报 L009"
o_c="$(lintf c 'let p = "/tmp/m471_lint_payload"
chmod(p, 0644)')"
case "$o_c" in *"E L009"*) ok "C4 L009 是 E 级（错误，不是警告）" ;; *) bad "C4 L009 非 E 级" ;; esac

echo "── 正控（零误伤）──"
nz() { if has_l009 "$1" "$2"; then bad "C$3 $1 误报 L009"; else ok "C$3 $1 不误报"; fi; }
nz d 'let m = 0o644' 5
nz e 'let m = 0x1a4' 6
nz f 'let m = 644' 7
nz g 'let m = 123' 8
nz h 'let m = 1_000_000' 9
nz i 'let m = 0' 10
nz j 'let x = 1.05
let y = 0.5
let z = 10.07' 11
nz k 'let s = "0644 与 010"' 12
nz l 'let m = 1  # 注释里写 0644 不算' 13
nz m 'let a = 10
let b = 100
let c = 2026' 14

echo "── 量面自证（用户代码面前导零字面量应为 0）──"
# 口径：examples / stdlib / tools 三个面的 .px，**先剥字符串与 # 注释**再找裸前导零
#   （粗 grep 会把 "00:00:00"/"%H:%M:%S"/"0600" 这类字符串内容算进来 —— 45 处全是误报）。
#   selfhost/cases/s09_unicode_edge.px 有 1 处是**故意的边界语料**（超长前导零解析为 123），
#   不在 lint_gate 覆盖面（compiler.px + tools 16 文件）内 ⇒ 不计入本判据。
if command -v python3 >/dev/null 2>&1; then
  cnt=$(python3 - "$ROOT" <<'PYEOF'
import os, re, sys
root = sys.argv[1]
hits = 0
for r in ("examples", "stdlib", "tools"):
    for dp, dn, fn in os.walk(os.path.join(root, r)):
        for f in fn:
            if not f.endswith(".px"):
                continue
            try:
                s = open(os.path.join(dp, f), encoding="utf-8", errors="replace").read()
            except Exception:
                continue
            for line in s.split("\n"):
                code = ""; j = 0; q = None
                while j < len(line):
                    c = line[j]
                    if q:
                        if c == "\\": j += 2; continue
                        if c == q: q = None
                        j += 1; continue
                    if c in "\"'": q = c; j += 1; continue
                    if c == "#": break
                    code += c; j += 1
                hits += len(re.findall(r"(?<![A-Za-z0-9_.])0[0-9]+", code))
print(hits)
PYEOF
)
  if [ "${cnt:-1}" -eq 0 ]; then ok "C15 用户代码面前导零字面量 0 处（零误伤前提）"
  else bad "C15 用户代码面仍有 $cnt 处（先修这些，再上规则）"; fi
else
  ok "C15 SKIP（无 python3，量面自证跳过 —— 不假红）"
fi

echo "── 静态守卫（修法在位）──"
grep -q 'def lc_scan_leadzero' "$ROOT/tools/lint_core.px" \
  && ok "C16 lc_scan_leadzero 在位" || bad "C16 规则函数缺失"
grep -q '"L009"' "$ROOT/tools/lint_core.px" \
  && ok "C17 L009 已接线" || bad "C17 L009 未接线"

echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M471-LINT-LEADZERO-OK"; exit 0; }
echo "M471-LINT-LEADZERO-RED"; exit 1
