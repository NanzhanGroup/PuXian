#!/usr/bin/env bash
# ============================================================
# packaging/bump_version.sh —— 把「用户可见版本号」改到指定值（M249 新增）
# ------------------------------------------------------------
# 为什么要有它（用户令 2026-10-05 · 方案 B）：
#   tag = `v<次段>.<里程碑>` —— **patch 段就是里程碑号**，所以每轮 tag 的版本号天然不同；
#   而版本号散在 9 处字面量里（2 个 shell + 5 个 .px + 2 份自举基准）。
#     手改 7 处 = 早晚漏一处（M235 缺陷 355「名册同步了、门忘了注册」同族）。
#
# ⚠ 改了 `selfhost/*.px` ⇒ **必须重烘入库件 + 冻结门重定基**（本脚本会在结尾提醒）。
#   `tools/*` 是 shell，不参与烘烤指纹，零成本。
#
# 用法：packaging/bump_version.sh <新版本>       例：packaging/bump_version.sh 0.2.1
#       packaging/bump_version.sh --check        只报告当前各处取值（零副作用）
# 退出码：0 成功 · 2 参数错 · 3 校验失败（有一处没改到，已回滚）
# ============================================================
set -uo pipefail
ROOT="${BUMP_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
cd "$ROOT" || { echo "❌ 进不去仓库根 $ROOT" >&2; exit 2; }

# ── 替换策略：读出现的**旧版本号**，逐文件**全量替换** ──
#   不用行号（会漂 —— M244 教训），也不用「模式」（写法变了就失配）。
#   ⚠ 前提：旧版本号在各文件里**只出现在应改的地方** ——
#     本脚本会先打印逐文件计数并要求 ≥1，改完再校验「新版本在、旧版本无残留」。

die() { echo "❌ $*" >&2; exit "${EC:-1}"; }

peek() {  # 当前版本号：从 tools/px 的 SELFHOST_VER 取（唯一读入口）
    grep -oE '^SELFHOST_VER="[0-9]+\.[0-9]+\.[0-9]+"' tools/px 2>/dev/null \
        | head -1 | sed 's/^SELFHOST_VER="//; s/"$//'
}

NEW=""
case "${1:-}" in
    --check) NEW="" ;;
    -h|--help)
        sed -n '2,20p' "$0" | sed 's/^# \{0,1\}//'
        exit 0 ;;
    '') die "缺少新版本号（例：packaging/bump_version.sh 0.2.1）" ;;
    *) NEW="$1" ;;
esac

grep -qE '^[0-9]+\.[0-9]+\.[0-9]+$' <<< "${NEW}" \
    || [ -z "$NEW" ] || die "版本号格式不对：'$NEW'（要 X.Y.Z）"

CUR="$(peek)"
[ -n "$CUR" ] || die "读不到当前版本号（tools/px 里没有 SELFHOST_VER=\"X.Y.Z\"）"

echo "=== 版本号：当前 $CUR ==="
# M250（缺陷 435）：**自举基准也在版本链上** —— `selfhost/compiler.px` 的 `PXC_VER`
#   进 compiler.px 的 import 链 ⇒ `pxc` 编出的 C 里带这个字符串 ⇒ `selfhost/golden/compiler.c`
#   与 `compiler.bc.dump` **必须同步**，否则 `bootstrap_prove.sh` 必然失败（CI 实测红：
#   aarch64 自举自证 + 自举回归两个 job）。基准是**逐字节副本**，而版本串是**字面量**
#   ⇒ 文本替换与「重编译」等价（下方校验 + `check_version_golden.sh` + CI 的 prove 三重把关）。
# M368（缺陷 638）：**历史陈述行**不进版本链 —— 注释里「实测（本机 0.2.281）」记的是
#   当年的测量现场，随版本号一起改就是把真事改成假话。这类行**既不替换、也不算残留**。
KEEP_RE='#.*实测（本机 '
FILES="tools/px tools/pxc selfhost/compiler.px selfhost/interp.px tools/pxfmt.px tools/pxlsp.px tools/pxmcp.px selfhost/golden/compiler.c selfhost/golden/compiler.bc.dump"
# M517 补2（bootstrap_fnsha P4 红）：版本串替换改了 golden/compiler.c ⇒ 函数级索引
#   golden/compiler.fnsha 必须同批重算（否则 P4 判红：索引与 golden 不一致）。
FNSHA="selfhost/golden/compiler.fnsha"
printf '  %-24s %s\n' "文件" "含 $CUR 的次数（已扣历史陈述行）"
for f in $FILES; do
    [ -f "$f" ] || die "缺文件：$f"
    n="$(grep -F "$CUR" "$f" 2>/dev/null | grep -vcE "$KEEP_RE" || true)"
    n="${n:-0}"
    printf '  %-24s %s\n' "$f" "$n"
    [ "$n" -ge 1 ] || die "$f 里找不到 '$CUR' —— 版本号可能已被改过，或该文件的写法变了"
    case "$f" in
        # 基准必须**恰好 1 处**：多了说明它别处也含这个串 ⇒ 文本替换可能改到不该改的地方
        selfhost/golden/*) [ "$n" = 1 ] || die "$f 含 '$CUR' $n 处（基准要求恰 1）⇒ 拒绝自动改写，请用 --update-golden";;
    esac
done

if [ -z "$NEW" ]; then
    echo "  （--check：零副作用，结束）"
    exit 0
fi
[ "$NEW" = "$CUR" ] && { echo "  （已是 $NEW，无需改动）"; exit 0; }

# ── 备份 + 替换（用 python 逐文件精确替换，失败即整体回滚）──
BAK="$(mktemp -d)"
for f in $FILES $FNSHA; do [ -f "$f" ] && { mkdir -p "$BAK/$(dirname "$f")"; cp "$f" "$BAK/$f"; } || true; done

if ! KEEP_RE="$KEEP_RE" python3 - "$CUR" "$NEW" $FILES <<'PY'
import sys, pathlib, os, re
cur, new = sys.argv[1], sys.argv[2]
keep_re = os.environ.get("KEEP_RE", "")
keep = re.compile(keep_re) if keep_re else None
# ⚠ 去重：`tools/pxc` 是 `tools/px` 的**符号链接** ⇒ 同一实体。
#   不去重的话，处理完 px 再处理 pxc 会读到**已替换**的内容
#   ⇒ 报「找不到旧版本」。（2026-10-03 实测踩到 —— 判据的「找不到」先怀疑判据自己。）
seen = set()
for fs in sys.argv[3:]:
    rp = os.path.realpath(fs)
    if rp in seen:
        print("   ↷ %s：与前面同一实体（符号链接）⇒ 跳过" % fs)
        continue
    seen.add(rp)
    p = pathlib.Path(fs)
    lines = p.read_text(encoding="utf-8").splitlines(keepends=True)
    n = 0
    for i, ln in enumerate(lines):
        # M368（缺陷 638）：历史陈述行（注释里的实测版本）原样保留
        if keep is not None and keep.match(ln):
            continue
        if cur in ln:
            n += ln.count(cur)
            lines[i] = ln.replace(cur, new)
    if n < 1:
        print("   ❌ %s 里没有 %s" % (fs, cur), file=sys.stderr); sys.exit(1)
    p.write_text("".join(lines), encoding="utf-8")
    print("   ✏️  %s：%d 处" % (fs, n))
PY
then
    echo "❌ 替换失败，正在回滚…" >&2
    for f in $FILES; do cp "$BAK/$f" "$f"; done
    [ -f "$BAK/$FNSHA" ] && cp "$BAK/$FNSHA" "$FNSHA" || true
    echo "   已回滚到替换前状态" >&2
    exit 3
fi

# ── 校验：新版本各就各位、旧版本无残留 ──
BAD=0
for f in $FILES; do
    grep -qF "$NEW" "$f" || { echo "  ❌ $f 里没有新版本 $NEW" >&2; BAD=1; }
    # M368（缺陷 638）：历史陈述行不算残留（见上方 KEEP_RE 说明）
    if [ "$(grep -F "$CUR" "$f" 2>/dev/null | grep -vcE "$KEEP_RE" || true)" != "0" ]; then
        echo "  ❌ $f 里仍有旧版本 $CUR（非历史陈述行）" >&2; BAD=1
    fi
done
if [ "$BAD" != 0 ]; then
    for f in $FILES; do cp "$BAK/$f" "$f"; done
    [ -f "$BAK/$FNSHA" ] && cp "$BAK/$FNSHA" "$FNSHA" || true
    echo "❌ 校验失败 ⇒ 已回滚" >&2; exit 3
fi

# ── 同批重算函数级索引（bootstrap_fnsha P4 守）──
if ( . selfhost/lib_fnsha.sh && fn_sha_index selfhost/golden/compiler.c > "$FNSHA.new" ) && [ -s "$FNSHA.new" ]; then
    mv "$FNSHA.new" "$FNSHA"
    echo "  ✏️  $FNSHA：$(wc -l < "$FNSHA") 个函数（已按新 golden 重算）"
else
    rm -f "$FNSHA.new"
    for f in $FILES; do cp "$BAK/$f" "$f"; done
    [ -f "$BAK/$FNSHA" ] && cp "$BAK/$FNSHA" "$FNSHA" || true
    echo "❌ 重算 compiler.fnsha 失败 ⇒ 已回滚" >&2; exit 3
fi
rm -rf "$BAK"


echo "✅ 已把 $CUR → $NEW 写在 9 个文件里（含 2 份自举基准）"
echo
echo "⚠️ 接下来必做（改了 selfhost/*.px ⇒ 源码链变了）："
echo "   ① 重烘入库件：  ./selfhost/rebake_bin.sh --rebake-all"
echo "      ⚠️ **必须 --rebake-all**（缺陷 638 第二层，M368 实测）：默认只烘 pxc / pxc_vm，"
echo "         而 pxi / pxfmt / pxlsp / pxmcp 也内嵌版本串 ⇒ 只跑默认档时"
echo "         ./bootstrap/pxi --version 仍印旧版本（实测 0.2.281），bump 等于做了一半；"
echo "         自证：./selfhost/rebake_bin.sh --check-all（要求 14/14 与当前源码一致）"
echo "   ② 冻定格验证：  见 CHANGELOG M249 的「重烘 + 冻结门」段"
echo "   ③ **确认基准未被误改**：cd selfhost && ./bootstrap_prove.sh && ./bootstrap_prove_bc.sh"
echo "      （版本串是字面量 ⇒ 文本替换与重编译等价；这两条是**最终判据**）"
echo "   ④ 廉价守卫（毫秒级，先跑这个）：bash selfhost/check_version_golden.sh"
echo "   ⑤ 跑门：        ./selfhost/run_gates.sh"
echo "   ④ 打 tag（M272 起 tag = v<次段>.<里程碑>，patch 段**就是**里程碑号）："
echo "      packaging/make_tag.sh --milestone <N>     # 例 --milestone 272 ⇒ v0.2.272"
