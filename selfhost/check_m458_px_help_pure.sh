#!/usr/bin/env bash
# ============================================================
# selfhost/check_m458_px_help_pure.sh —— px 帮助必须零副作用（M458 · 缺陷 1011）
# ------------------------------------------------------------
# 病史（用户 2026-12-01 19:50 报）：`px --help` / `px version` / 未知子命令会多打两行
#   `pxvm: 加载失败 [x.pxe] EIO…` / `错误: 无法读取文件 x.px`。
#   根因：tools/px 的 usage() 是**未加引号 heredoc** ⇒ 正文里的反引号被 bash 当命令替换
#   真的执行了：正文有三段示例（`px build` / `px run x.pxe` / `px build x.px`）。
#   ⇒ 不只多两行噪音：cwd 里有合法 x.px 时，看帮助会**真的编译一遍并写出 build/x（3.3MB）**。
#   溯源：病根 M159（2026-09-20），三行全齐自 M442-S3（v0.2.443），v0.2.454 输出逐字相同。
#
# 判据：
#   C1 静态锚点：usage() 的定界符是带引号形式（cat <<'EOF'），且版本行由 printf 出
#   C2 px --help：stderr 为空 · rc=0 · stdout 首行 `px <ver>`
#   C3 px / px help / px -h：stderr 不含编译器噪音（pxvm: / 无法读取文件 / 编译失败）
#   C4 px version（未知子命令）：rc≠0 · stderr 有「未知子命令」· 且无编译器噪音
#   C5 副作用（核心）：临时目录放**合法** x.px ⇒ 调用前后目录快照完全相同、不许出现 build/
#   C6 不按内容分叉：x.px 有语法错时，输出与 C5 逐字节相同（不因内容不同而不同）
#   N1 负控：副本还原成未引号定界符 ⇒ C5 必红（出现 build/ 或噪音），且必须点名红点
#   N2 负控前提自证：同一夹具下，未引号副本确实产生了噪音/产物（证明扰动真的发生了）
# 退出码：0 全过 / 1 有违例 / 3 环境不成立
# ============================================================
set -uo pipefail
cd "$(cd "$(dirname "$0")/.." && pwd)"
PX="./tools/px"
PASS=0; FAIL=0
ok()  { echo "  ✅ $1"; PASS=$((PASS+1)); }
bad() { echo "  ❌ $1"; FAIL=$((FAIL+1)); }

echo "=== m458_px_help_pure · px 帮助零副作用（缺陷 1011）==="
[ -f "$PX" ] || { echo "❌ 环境不成立：$PX 不存在" >&2; exit 3; }
command -v bash >/dev/null 2>&1 || { echo "❌ 环境不成立：缺 bash" >&2; exit 3; }

VER="$(bash "$PX" --version 2>/dev/null | head -1 | awk '{print $2}')"
[ -n "$VER" ] || { echo "❌ 环境不成立：px --version 取不到版本号" >&2; exit 3; }

# 噪音特征（帮助/未知子命令下都不该出现）
NOISE_RE='pxvm:|无法读取文件|编译失败'

# ── 夹具：临时目录 + 合法 x.px ──
W="$(mktemp -d)"; trap 'rm -rf "$W"' EXIT
printf 'def main():\n    print("hello")\n' > "$W/x.px"

snap() { (cd "$1" && find . -mindepth 1 -maxdepth 2 | sort); }

# ── C1 静态 ──
grep -qF "cat <<'EOF'" "$PX" && ok "C1a usage 定界符带引号（cat <<'EOF'）" \
                            || bad "C1a usage 定界符没引号（反引号会被 bash 执行）"
grep -qF "printf 'px %s\\n\\n' \"\$RELEASE_VER\"" "$PX" && ok "C1b 版本行由 printf 展开（正文其余为字面量）" \
                                                    || bad "C1b 版本行没有提到 printf（引号化后 \${RELEASE_VER} 会不展开）"

# ── C2 px --help ──
(cd "$W" && bash "$OLDPWD/$PX" --help >o.txt 2>e.txt); RC=$?
[ "$RC" -eq 0 ] && ok "C2a px --help rc=0" || bad "C2a px --help rc=$RC（期望 0）"
[ -s "$W/e.txt" ] && bad "C2b px --help stderr 非空：$(head -2 "$W/e.txt" | tr '\n' ' ')" \
                  || ok "C2b px --help stderr 为空"
grep -q "^px $VER" <<< "$(head -1 "$W/o.txt")" && ok "C2c stdout 首行是 'px $VER'" \
                                       || bad "C2c stdout 首行不是版本号：$(head -1 "$W/o.txt")"

# ── C3 其它帮助入口 ──
for ent in "" "help" "-h"; do
    (cd "$W" && bash "$OLDPWD/$PX" $ent >o2.txt 2>e2.txt); r=$?
    if grep -qE "$NOISE_RE" "$W/e2.txt" "$W/o2.txt"; then
        bad "C3 '$PX ${ent:-<无参>}' 有编译器噪音：$(grep -m1 -E "$NOISE_RE" "$W/e2.txt" "$W/o2.txt" | head -1)"
    else
        ok "C3 '$PX ${ent:-<无参>}' 无编译器噪音（rc=$r）"
    fi
done

# ── C4 未知子命令 ──
(cd "$W" && bash "$OLDPWD/$PX" version >o3.txt 2>e3.txt); RC=$?
[ "$RC" -ne 0 ] && ok "C4a px version rc=$RC（未知子命令应失败）" || bad "C4a px version rc=0（未知子命令不该成功）"
grep -q "未知子命令" "$W/e3.txt" "$W/o3.txt" && ok "C4b 明确报「未知子命令」" || bad "C4b 没报「未知子命令」"
grep -qE "$NOISE_RE" "$W/e3.txt" "$W/o3.txt" && bad "C4c 未知子命令路径有编译器噪音" || ok "C4c 未知子命令路径无编译器噪音"

# ── C5 副作用（核心）──
B1="$(snap "$W")"
(cd "$W" && bash "$OLDPWD/$PX" --help >/dev/null 2>/dev/null)
B2="$(snap "$W")"
if [ "$B1" = "$B2" ]; then ok "C5a 目录快照前后完全相同（帮助没写任何文件）"
else bad "C5a 目录快照变了：$(diff <(printf '%s\n' "$B1") <(printf '%s\n' "$B2") | tr '\n' ' ')"; fi
[ -e "$W/build" ] && bad "C5b 出现 build/（帮助真的编译了 x.px）" || ok "C5b 未生成 build/"

# ── C6 不按内容分叉（语法错的 x.px）──
W2="$(mktemp -d)"; printf 'def main(:\n' > "$W2/x.px"
(cd "$W2" && bash "$OLDPWD/$PX" --help >o.txt 2>e.txt); r2=$?
[ -s "$W2/e.txt" ] && bad "C6a 语法错 x.px 下 stderr 非空（帮助不该读文件内容）" || ok "C6a 语法错 x.px 下 stderr 仍为空"
[ -e "$W2/build" ] && bad "C6b 语法错 x.px 下出现 build/" || ok "C6b 语法错 x.px 下无产物"
diff -q "$W/e.txt" "$W2/e.txt" >/dev/null 2>&1 && ok "C6c 两种 x.px 内容的 stderr 逐字节相同（不按内容分叉）" \
                                              || bad "C6c 两种内容的 stderr 不同"
rm -rf "$W2"

# ── N0 负控 shim（缺陷 1021）：未引号 heredoc 里的 `px` 走 PATH 解析，
#    宿主没装 px 就测不到扰动（CI runner 即如此 ⇒ N2 前提不成立、N1 空判据 ⇒ 假红）。
#    用 wrapper 不用 symlink：tools/px 内 dirname "$0" 必须落到仓库内才算得出 PX_ROOT。
BASHP="$(command -v bash)"
SHIM="$(mktemp -d)"
printf '#!/bin/sh\nexec "%s" "%s/tools/px" "$@"\n' "$BASHP" "$PWD" > "$SHIM/px"
chmod +x "$SHIM/px"
PATH="$SHIM:$PATH" px --version >/dev/null 2>&1 \
    || { echo "❌ 环境不成立：负控 shim 不可用（$SHIM/px）" >&2; exit 3; }
ok "N0 负控 shim 就绪：PATH 里的 px 由仓库 tools/px 提供，不依赖宿主是否装 px"

# ── N1/N2 负控：副本还原成未引号定界符 ──
CP="$(mktemp)"; cp -f "$PX" "$CP"
python3 - "$CP" <<'PY'
import sys,io
p=sys.argv[1]
s=io.open(p,encoding='utf-8').read()
old="""    printf 'px %s\\n\\n' "$RELEASE_VER"\n    cat <<'EOF'\n"""
new="""    cat <<EOF\npx $RELEASE_VER\n\n"""
assert old in s, "打桩锚点未命中"
io.open(p,'w',encoding='utf-8').write(s.replace(old,new,1))
PY
[ $? -eq 0 ] || { echo "❌ 负控打桩失败" >&2; exit 3; }
# N2 前提自证：未引号副本在同一夹具下确实出噪音/产物（PATH 隔离到 shim）
W3="$(mktemp -d)"; cp "$W/x.px" "$W3/x.px"
(cd "$W3" && PATH="$SHIM:$PATH" bash "$CP" --help >o.txt 2>e.txt)
if grep -qE "$NOISE_RE" "$W3/e.txt" "$W3/o.txt" || [ -e "$W3/build" ]; then
    ok "N2 前提自证：未引号副本确实产生噪音/产物（扰动真的发生了）"
else
    bad "N2 前提不成立：把定界符还原成未引号竟没有噪音 ⇒ 本负控测不到东西"
fi
# N1：同一判据（C5a/C5b 的口径）在副本上必须红
N1RED=0
[ -e "$W3/build" ] && N1RED=1
grep -q '^\./build' <<< "$(snap "$W3")" && N1RED=1
[ "$N1RED" -eq 1 ] && ok "N1 负控：未引号副本下「无 build/」判据变红（判据有牙）" \
                  || bad "N1 负控失效：未引号副本仍无 build/，C5 可能是空判据"
rm -rf "$W3" "$CP"

# ── N3 反溯断言（缺陷 1021）：撤掉 PATH 里的 px ⇒ 扰动必须消失 ──
#    证明负控靠的正是 PATH 解析（故 shim 隔离有牙）；若撤掉仍有扰动，说明负控与被控同一失效源。
W4="$(mktemp -d)"; cp "$W/x.px" "$W4/x.px"
(cd "$W4" && env PATH=/tmp/empty "$BASHP" "$CP" --help >o.txt 2>e.txt)
if [ ! -e "$W4/build" ] && ! grep -qE "$NOISE_RE" "$W4/e.txt" "$W4/o.txt"; then
    ok "N3 反溯：撤掉 PATH 里的 px 后扰动消失（负控经 PATH 触发，隔离有效）"
else
    bad "N3 反溯失败：撤掉 PATH 后仍有噪音/产物 ⇒ 负控与被控同一失效源（判据不可信）"
fi
rm -rf "$W4" "$SHIM"

echo "---"
echo "m458_px_help_pure: ${PASS}P / ${FAIL}F"
[ "$FAIL" -eq 0 ] || exit 1
exit 0
