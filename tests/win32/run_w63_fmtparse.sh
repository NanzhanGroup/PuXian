#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w63_fmtparse.sh —— W63（M525）：Windows 轨 pxpar.exe + px fmt 语法闸
# ------------------------------------------------------------
# 背景（M525 §二 第 1/2/5 条）：M523 · D1079 给 px fmt 加了语法闸（先跑 pxpar --check，
#   rc≠0 不产出不写盘）；但 Windows 轨此前没有 pxpar.exe，pxfmt 自找路径也不带 .exe
#   ⇒ Windows 上 `px fmt` 恒 exit 2（找不到 pxpar，诚实失败但不可用）。
#   本批：① tools/pxfmt.px pxf_parse_gate 在自身为 *.exe 时找同目录 pxpar.exe；
#         ② build_bootstrap_win.sh 增编 pxpar.exe（源 selfhost/parser.px，与 Linux 同源）。
#
# 判据（五段）：
#   ① 静态：tools/pxfmt.px pxf_parse_gate 含 .exe 分支（ends_with(selfp, ".exe") + ".exe" 拼接）
#     负控：剥掉 .exe 分支 ⇒ 判据红
#   ② 产物：bootstrap/win32/pxpar.exe 存在（PE32+）
#   ③ wine 正控：pxfmt.exe 对合法文件 rc=0，stdout 与 Linux bootstrap/pxfmt 逐字节一致（去 CR）；
#      `-w` 写回后再 `--check` rc=0
#   ④ wine 负控（语法错）：pxfmt.exe bad.px rc=1、stdout 无格式化产物、stderr 有诊断；
#      `-w bad.px` rc=1 且文件 sha256 不变（不写盘）
#   ⑤ 负控（缺 pxpar）：把 pxfmt.exe 单独放空目录（无 pxpar.exe）⇒ rc=2 且 stderr 提「找不到 pxpar」
#      （不许退回 D1079 之前的 rc=0 假成功）
#
# 退出码：0 全绿 / 1 有断言红 / 2 缺前置（podman / 镜像 / 产物 / Linux pxfmt）
# 用法：tests/win32/run_w63_fmtparse.sh
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)
FMT="$ROOT/tools/pxfmt.px"
BIN="$ROOT/bootstrap/win32"
IMG="${PXWIN_IMAGE:-localhost/wine-px:8.0}"

PASS=0; FAIL=0
ok()  { echo "  ✅ $*"; PASS=$((PASS + 1)); }
bad() { echo "  ❌ $*"; FAIL=$((FAIL + 1)); }

# ── 前置 ──────────────────────────────────────────────────────
[ -f "$FMT" ] || { echo "缺 $FMT（环境错）" >&2; exit 2; }
[ -f "$BIN/pxfmt.exe" ] || { echo "缺 $BIN/pxfmt.exe（环境错）" >&2; exit 2; }
[ -f "$BIN/pxpar.exe" ] || { echo "缺 $BIN/pxpar.exe（环境错）" >&2; exit 2; }
[ -x "$ROOT/bootstrap/pxfmt" ] || { echo "缺 Linux bootstrap/pxfmt（环境错）" >&2; exit 2; }
command -v podman >/dev/null 2>&1 || { echo "缺 podman（环境错）" >&2; exit 2; }
podman image exists "$IMG" || { echo "缺镜像 $IMG（环境错）" >&2; exit 2; }

# ── ① 静态判据（含负控）────────────────────────────────────
gate_tokens() {   # $1=pxfmt.px ⇒ pxf_parse_gate 函数体里命中的 .exe 判据件数
    awk '/^def pxf_parse_gate\(/{f=1} f{print} f&&/^    return 0$/{exit}' "$1" \
      | grep -cE 'ends_with\(selfp, "\.exe"\)|bin = bin \+ "\.exe"'
}
echo "── ① 静态：pxf_parse_gate 必须带 Windows .exe 分支"
n=$(gate_tokens "$FMT")
if [ "$n" -ge 2 ]; then ok "pxf_parse_gate 含 .exe 分支（ends_with + 拼接，命中 $n/2）"
else bad "pxf_parse_gate 缺 .exe 分支（命中 $n/2）"; fi
T=$(mktemp -d /tmp/w63.XXXXXX) || exit 2
trap 'rm -rf "$T"' EXIT
sed 's/^            bin = bin + ".exe"$//' "$FMT" > "$T/pxfmt_neg.px"
n=$(gate_tokens "$T/pxfmt_neg.px")
if [ "$n" -lt 2 ]; then ok "负控：剥掉 bin + \".exe\" 行 ⇒ 判据红（命中 $n/2）"
else bad "负控不红：剥掉该行后仍命中 $n/2"; fi

# ── ② 产物 ───────────────────────────────────────────────────
echo "── ② 产物：bootstrap/win32/pxpar.exe"
if head -c2 "$BIN/pxpar.exe" 2>/dev/null | grep -q '^MZ$'; then
    ok "pxpar.exe 存在且是 PE（$(stat -c %s "$BIN/pxpar.exe") 字节）"
else
    bad "pxpar.exe 不是 PE 文件"
fi

# ── 夹具 ─────────────────────────────────────────────────────
W="$T/work"; mkdir -p "$W"
cat > "$W/good.px" <<'PXEOF'
def  add( x:int , y:int )->int:
    return x+y
def main():
      print( add( 1 , 2 ) )
PXEOF
cat > "$W/good_fmt.px" <<'PXEOF'
let x = 1
print(x)
PXEOF
cat > "$W/bad.px" <<'PXEOF'
def main()->int:
  for i in range(3):print(i)
  return 0
PXEOF
cp -p "$BIN/pxfmt.exe" "$W/pxfmt.exe"
cp -p "$BIN/pxpar.exe" "$W/pxpar.exe"

# Linux 基准输出（同一 good.px）
"$ROOT/bootstrap/pxfmt" "$W/good.px" > "$T/linux_fmt.out" 2>"$T/linux_fmt.err"
lf_rc=$?
if [ "$lf_rc" -eq 0 ] && [ -s "$T/linux_fmt.out" ]; then ok "基准：Linux bootstrap/pxfmt good.px rc=0"
else bad "基准不成立：Linux pxfmt good.px rc=$lf_rc"; fi

# ── ③④⑤ wine 段（一次容器三档）────────────────────────────
echo "── ③④⑤ wine：pxfmt.exe 正控 / 语法错负控 / 缺 pxpar 负控"
mkdir -p "$T/out" "$T/nopar"
cp -p "$BIN/pxfmt.exe" "$T/nopar/pxfmt.exe"
cp -p "$W/good.px" "$T/nopar/good.px"

timeout 240 podman run --rm --entrypoint "" --network none --security-opt label=disable \
    --env WINEDEBUG=-all --env WINEPREFIX=/root/.wine \
    --env LANG=C.UTF-8 --env LC_ALL=C.UTF-8 \
    -v "$W":/work:rw -v "$T/nopar":/nopar:rw -v "$T/out":/out \
    "$IMG" bash -c '
        cd /work
        wine pxfmt.exe good.px >/out/o_fmt 2>/out/e_fmt; echo $? >/out/rc_fmt
        cp good.px w.px
        wine pxfmt.exe w.px -w >/out/o_w 2>/out/e_w; echo $? >/out/rc_w
        wine pxfmt.exe w.px --check >/out/o_ck 2>/out/e_ck; echo $? >/out/rc_ck
        cp w.px /out/w_after.px
        cp bad.px bad_test.px
        sha256sum bad.px | cut -d" " -f1 >/out/bad_sha0
        wine pxfmt.exe bad_test.px >/out/o_bad 2>/out/e_bad; echo $? >/out/rc_bad
        wine pxfmt.exe bad_test.px -w >/out/o_badw 2>/out/e_badw; echo $? >/out/rc_badw
        sha256sum bad_test.px | cut -d" " -f1 >/out/bad_sha1
        cd /nopar
        wine pxfmt.exe good.px >/out/o_np 2>/out/e_np; echo $? >/out/rc_np
      ' >"$T/podman.log" 2>&1
prc=$?
if [ "$prc" != 0 ] || [ ! -f "$T/out/rc_fmt" ]; then
    echo "  ⚠ wine 运行失败（rc=$prc），见下：" >&2
    tail -5 "$T/podman.log" >&2
    echo "run_w63_fmtparse: 环境错（wine 跑不起来）" >&2
    exit 2
fi

tr -d '\r' < "$T/out/o_fmt" > "$T/win_fmt.out"
rc_fmt=$(cat "$T/out/rc_fmt")
if [ "$rc_fmt" = 0 ] && cmp -s "$T/win_fmt.out" "$T/linux_fmt.out"; then
    ok "③ 正控：pxfmt.exe good.px rc=0 且输出与 Linux pxfmt 逐字节一致"
else
    bad "③ 正控失败：rc=$rc_fmt（应 0）或输出与 Linux 不一致（$(diff <(cat "$T/win_fmt.out") "$T/linux_fmt.out" | head -3 | tr '\n' ' ')）"
fi
rc_w=$(cat "$T/out/rc_w" 2>/dev/null || echo x)
rc_ck=$(cat "$T/out/rc_ck" 2>/dev/null || echo x)
if [ "$rc_w" = 0 ] && [ "$rc_ck" = 0 ]; then
    ok "③ -w 写回 rc=0，写回后 --check rc=0"
else
    bad "③ -w 写回 rc=$rc_w / 写回后 --check rc=$rc_ck（应 0/0）"
fi

rc_bad=$(cat "$T/out/rc_bad" 2>/dev/null || echo x)
rc_badw=$(cat "$T/out/rc_badw" 2>/dev/null || echo x)
sha0=$(cat "$T/out/bad_sha0" 2>/dev/null || echo a)
sha1=$(cat "$T/out/bad_sha1" 2>/dev/null || echo b)
if [ "$rc_bad" = 1 ] && [ ! -s "$T/out/o_bad" ] && grep -q '语法错误' "$T/out/e_bad" 2>/dev/null; then
    ok "④ 负控：语法错 pxfmt.exe bad.px rc=1 · stdout 空 · stderr 有诊断"
else
    bad "④ 语法错假成功：rc=$rc_bad stdout=$(head -c 60 "$T/out/o_bad" 2>/dev/null) stderr=$(head -c 80 "$T/out/e_bad" 2>/dev/null)"
fi
if [ "$rc_badw" = 1 ] && [ "$sha0" = "$sha1" ]; then
    ok "④ 负控：语法错 + -w rc=1 且原文件未被改写（sha 不变）"
else
    bad "④ 破坏性写入：-w rc=$rc_badw sha ${sha0:0:8}→${sha1:0:8}（应 rc=1 且 sha 不变）"
fi

rc_np=$(cat "$T/out/rc_np" 2>/dev/null || echo x)
if [ "$rc_np" = 2 ] && grep -q '找不到 pxpar' "$T/out/e_np" 2>/dev/null; then
    ok "⑤ 负控：无 pxpar.exe 时 rc=2 且明确报「找不到 pxpar」（不假成功）"
else
    bad "⑤ 缺 pxpar 负控不亮：rc=$rc_np（应 2）stderr=$(head -c 100 "$T/out/e_np" 2>/dev/null)"
fi

echo "── W63 小计：通过 $PASS · 失败 $FAIL ──"
if [ "$FAIL" = 0 ]; then echo "W63 FMTPARSE: PASS"; exit 0; fi
echo "W63 FMTPARSE: FAIL"; exit 1
