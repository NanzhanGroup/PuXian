#!/usr/bin/env bash
# m465_path_sep（M465 · W55-B）· import 模块解析必须同时认 "\" 与 "/"
#   用法：bash examples/m465_path_sep/verify.sh
#   病史（WIN32_LEDGER W55 / PORTING_WINDOWS 陷阱 #32，pxfd 真机）：
#     `px build src\main.px` ⇒ E3005 找不到模块 'globals.px'；写成 src/main.px 一次过。
#     根因：模块搜索目录从**输入路径字符串**里剥（只找最后一个 "/"），反斜杠不参与切分
#     ⇒ base_dir 算成 "." ⇒ 去 ./ 找模块。Windows 的原生写法就是反斜杠，第一步就踩；
#     Linux 上反斜杠是合法文件名字符，所以这条永远暴露不出来。
#   判据（Linux 可判的差分，不依赖 Windows）：
#     ① POSIX 控制：d1/main.px 正常编过
#     ② 修复本体：**文件名字面量** `d1\main.px`（Linux 上就是含反斜杠的文件名，
#        等价于 Windows 的路径字符串）必须编过 ⇒ base_dir 真的从 "\" 切了
#     ③ 负控（有牙）：`d2\main2.px` 依赖的 mod2.px **只放 cwd、不放 d2**
#        ⇒ 新代码必须失败（E3005）；旧代码会因 base_dir="." 而误通过。
#        所以 ③ 红 = 判据真的在测「目录从路径取」，不是在测「碰巧能找到」。
#   前提自证：③ 先断言 d2/mod2.px 不存在、cwd/mod2.px 存在。
set -u
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
PX="$ROOT/tools/px"
W="$(mktemp -d /tmp/m465_pathsep.XXXXXX)"
trap 'rm -rf "$W"; rm -rf "$DIR/build"' EXIT
PASS=0; FAIL=0
ok(){ echo "  ✅ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ❌ $1"; FAIL=$((FAIL+1)); }

echo "══ m465_path_sep · import 解析认反斜杠（W55-B）══"

mkdir -p "$W/d1" "$W/d2"
cat > "$W/d1/mod.px" <<'EOF'
def hello():
    return 42
EOF
printf 'import "mod.px"\n\ndef main():\n    print("HELLO=" + str(hello()))\n' > "$W/d1/main.px"
# Linux 上反斜杠是合法文件名字符：这两行造出的正是 Windows 路径字符串在 Linux 的等价物
printf 'import "mod.px"\n\ndef main():\n    print("HELLO=" + str(hello()))\n' > "$W/d1\\main.px"
printf 'import "mod2.px"\n\ndef main():\n    print("NEG-CTL")\n' > "$W/d2\\main2.px"
printf 'def n2():\n    return 1\n' > "$W/mod2.px"     # 只在 cwd，不在 d2

# ── 前提自证（负控成立的前提）──
[ -f "$W/d2/mod2.px" ] && PREM=1 || PREM=0
[ -f "$W/mod2.px" ]   && PREM_OK=1 || PREM_OK=0
[ "$PREM" = 0 ] && [ "$PREM_OK" = 1 ] && [ -f "$W/d1\\main.px" ] && ok "前提：d2/mod2.px 不存在 · cwd/mod2.px 存在 · 含反斜杠文件名已创建" || bad "前提不成立（负控无意义）"

build() {   # build <相对路径> → 输出 rc，日志留 $W/last.log
    ( cd "$W" && "$PX" build "$1" ) > "$W/last.log" 2>&1
    echo $?
}

# ── ① POSIX 控制 ──
rc=$(build "d1/main.px")
[ "$rc" = 0 ] && ok "① POSIX 控制 d1/main.px 编译通过" || bad "① POSIX 控制失败 rc=$rc（$(tail -2 "$W/last.log" | tr '\n' ' ')）"

# ── ② 修复本体 ──
rc=$(build 'd1\main.px')
if [ "$rc" = 0 ]; then
    BIN="$W/d1/build/main"
    [ -x "$BIN" ] || BIN="$W/build/main"
    out=$("$BIN" 2>&1 | tail -1)
    [ "$out" = "HELLO=42" ] && ok "② 反斜杠路径 d1\\main.px 编译并运行（$out）" || bad "② 编译过但运行输出异常：$out"
else
    bad "② 反斜杠路径 d1\\\\main.px 编译失败 rc=$rc（$(grep -o 'E[0-9]*' "$W/last.log" | head -1)）"
fi

# ── ③ 负控（有牙）：目录必须从路径取，而不是 cwd ──
rc=$(build 'd2\main2.px')
if [ "$rc" != 0 ] && grep -q 'E3005' "$W/last.log"; then
    ok "③ 负控：d2\\main2.px 在 cwd 有 mod2.px 时仍必须 E3005（证明 base_dir 取自路径）"
else
    bad "③ 负控失效：rc=$rc（期望非 0 + E3005；通过说明 base_dir 仍取自 cwd）"
fi

echo "── m465_path_sep 结果：PASS=$PASS FAIL=$FAIL"
[ "$FAIL" = 0 ] && { echo "GATE-OK m465_path_sep"; exit 0; } || exit 1
