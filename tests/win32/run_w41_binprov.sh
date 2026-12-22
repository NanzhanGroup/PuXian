#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w41_binprov.sh —— 产物来源校验的门（W41）
# ------------------------------------------------------------
# 背景：`--skip-build` 一直无条件信任 bootstrap/win32 里 exe 的年龄
#   （W36 文档 §145 留的口子）。W41 加 tools/win32/check_bin_src.sh +
#   check_pkg_bins.sh，本门证明它**真的会拦**，且不恒真/不恒假。
#
# 四段（全部相对判据，无人值守）：
#   ① 正向：产物新于全部源 ⇒ rc=0
#   ② 负控 A：只把一个垫片源改新（产物没重编）⇒ 必须 rc=1
#   ③ 负控 B：产物里出现 CRT `_mkdir`（未链垫片）⇒ 必须 rc=1
#   ④ 真仓库：把 bootstrap/win32 的 9 个 exe 摆成"包"，跑 check_pkg_bins
#      ⇒ 必须 PASS（这一条是验收：源码改了没重编就会被抓出来，要去重建）
#
# 退出码：0 全过 / 1 有用例不通过 / 2 环境错
# 用法：tests/win32/run_w41_binprov.sh
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 2
ROOT="$(pwd)"

TMP="$(mktemp -d /tmp/w41binprov.XXXXXX)" || exit 2
trap 'rm -rf "$TMP"' EXIT

SRC="$TMP/src"; PKG="$TMP/pkg/bin"
mkdir -p "$SRC/runtime/win32/shim" "$SRC/runtime" "$SRC/selfhost/golden" \
         "$SRC/tools/win32" "$PKG"
cp -f tools/win32/check_bin_src.sh tools/win32/check_pkg_bins.sh "$SRC/tools/win32/"

# 最小源树（内容无所谓，判定只看 mtime 与 _mkdir 指纹）
printf 'x\n' > "$SRC/runtime/win32/shim/shim.h"
printf 'x\n' > "$SRC/runtime/runtime.c"
printf 'x\n' > "$SRC/selfhost/interp.px"
printf 'x\n' > "$SRC/selfhost/golden/compiler.c"
for t in pxfmt pxlint pxlsp pxcheck pxtest; do printf 'x\n' > "$SRC/tools/$t.px"; done
printf 'x\n' > "$SRC/selfhost/parser.px"
chmod +x "$SRC/tools/win32/"*.sh

mkbins() { for t in pxc pxi pxfmt pxlint pxlsp pxcheck pxtest pxpar pxvm; do printf 'MZ fake\n' > "$PKG/$t.exe"; done; }
mkbins
touch -d '2026-01-01 00:00' "$SRC/runtime/win32/shim/shim.h" "$SRC/runtime/runtime.c" \
      "$SRC/selfhost/interp.px" "$SRC/selfhost/parser.px" "$SRC/selfhost/golden/compiler.c" "$SRC"/tools/*.px
touch -d '2026-06-01 00:00' "$PKG"/*.exe

pass=0; fail=0
run_case() { # name expect_rc cmd...
    local name="$1" exp="$2"; shift 2
    local out rc
    out=$("$@" 2>&1); rc=$?
    if [ "$rc" -eq "$exp" ]; then
        echo "  PASS $name (rc=$rc)"
        pass=$((pass+1))
    else
        echo "  FAIL $name：期望 rc=$exp 实得 rc=$rc"
        printf '%s\n' "$out" | sed 's/^/       /' | head -6
        fail=$((fail+1))
    fi
}

echo "① 正向（产物 06-01 > 源 01-01）"
run_case "forward" 0 env PX_SRC_ROOT="$SRC" bash "$SRC/tools/win32/check_pkg_bins.sh" "$TMP/pkg"

echo "② 负控 A：垫片源改新、产物没重编"
touch "$SRC/runtime/win32/shim/shim.h"
run_case "stale-source" 1 env PX_SRC_ROOT="$SRC" bash "$SRC/tools/win32/check_pkg_bins.sh" "$TMP/pkg"
touch -d '2026-01-01 00:00' "$SRC/runtime/win32/shim/shim.h"

echo "③ 负控 B：产物导入 CRT _mkdir"
printf 'MZ\n_mkdir\n' > "$PKG/pxfmt.exe"
touch -d '2026-06-01 00:00' "$PKG/pxfmt.exe"
run_case "no-shim" 1 env PX_SRC_ROOT="$SRC" bash "$SRC/tools/win32/check_pkg_bins.sh" "$TMP/pkg"
mkbins; touch -d '2026-06-01 00:00' "$PKG"/*.exe

echo "⑤ W42：内容指纹 —— 篡改 exe 但 mtime 保持不动 ⇒ 必须 rc=1"
#   夹具里造一份指纹表（算法与 check_bin_src.sh --digest-only 同源）
mkdir -p "$SRC/bootstrap/win32"; PROVF="$SRC/bootstrap/win32/PROVENANCE.tsv"
mkevidence() {
    { printf '# fixture\n# TOOL\tsha\tsize\tdigest\tn\n'
      for t in pxc pxi pxfmt pxlint pxlsp pxcheck pxtest pxpar pxvm; do
          dg=$(bash "$SRC/tools/win32/check_bin_src.sh" --root "$SRC" --bin "$PKG/$t.exe" \
                    --src-set "$t" --digest-only) || return 1
          printf '%s\t%s\t%s\t%s\n' "$t" "$(sha256sum "$PKG/$t.exe" | cut -d' ' -f1)" \
                 "$(stat -c %s "$PKG/$t.exe")" "$dg"
      done
    } > "$PROVF"
}
mkevidence || { echo "  环境错：造指纹表失败"; exit 2; }
cp -p "$PKG/pxfmt.exe" "$TMP/pxfmt.bak"
printf 'MZ tampered\n' > "$PKG/pxfmt.exe"; touch -d '2026-06-01 00:00' "$PKG/pxfmt.exe"
run_case "tampered-exe" 1 env PX_SRC_ROOT="$SRC" bash "$SRC/tools/win32/check_pkg_bins.sh" "$TMP/pkg"
cp -p "$TMP/pxfmt.bak" "$PKG/pxfmt.exe"

echo "⑥ W42：源内容改了但 mtime 钉成与产物相同（干净克隆形状）⇒ 必须 rc=1"
touch -d '2026-06-01 00:00' "$SRC"/runtime/runtime.c
printf 'changed\n' > "$SRC/runtime/runtime.c"
touch -d '2026-06-01 00:00' "$SRC/runtime/runtime.c"
run_case "src-content-changed" 1 env PX_SRC_ROOT="$SRC" bash "$SRC/tools/win32/check_pkg_bins.sh" "$TMP/pkg"

echo "⑦ 干净克隆：全部源 mtime == 产物 mtime、内容未变 ⇒ 必须 rc=0（不假红）"
printf 'x\n' > "$SRC/runtime/runtime.c"
touch -d '2026-06-01 00:00' "$SRC"/runtime/runtime.c "$SRC"/runtime/win32/shim/*.h \
      "$SRC"/selfhost/*.px "$SRC"/selfhost/golden/*.c "$SRC"/tools/*.px
run_case "clean-clone-equal-mtime" 0 env PX_SRC_ROOT="$SRC" bash "$SRC/tools/win32/check_pkg_bins.sh" "$TMP/pkg"

echo "④ 真仓库：bootstrap/win32 的 9 个 exe 对当前源码"
REAL="$TMP/realpkg/bin"; mkdir -p "$REAL"
cp -p bootstrap/win32/*.exe "$REAL/" 2>/dev/null
run_case "real-repo" 0 bash tools/win32/check_pkg_bins.sh "$TMP/realpkg"

echo
echo "W41 BINPROV: pass=$pass fail=$fail"
[ "$fail" -eq 0 ] || exit 1
exit 0
