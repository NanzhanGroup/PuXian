#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w33_baseline.sh —— W33 真机时延基线的**判据自证**
# ------------------------------------------------------------
# 为什么要有这道门：
#   「记录基线 / 与基线比」这类逻辑最容易写成永远绿 —— 少一档、比对错位、
#   滑动基线吸收劣化（每次跑都把基线覆盖成新值），症状都是「一直是 PASS」。
#   所以门里必须包含**负控**：把基线改小，比较**必须变红**。
#
# 三档（都在 wine 里跑，功能可判；绝对毫秒不判，wine 不可判时延）：
#   ① -record --quick  → 写基线，RESULT: BASELINE OK，且真的落下 2 个基线文件
#   ② 再跑一次（比较）  → 基线**不被覆盖**（BASE kept）+ RESULT: BASELINE OK
#   ③ 负控：把 c10 基线的 p99 改成 0.01（限 20.02ms）→ 必须 RESULT: BASELINE FAIL
#
# 两处「为了不对台架噪声脆弱」的写法（都不影响判据力度，理由写在旁边）：
#   · ② 的容差放到 30 倍：wine 的 c=10 p99 实测 22~111ms（5 倍跨度），
#     这一档要证的是「机制」（写基线 / 不覆盖 / 能读回来），不是「多快」；
#     真正的红由 ③ 保证 —— ③ 用的是**改动前的基线**，与噪声无关。
#   · ② 允许重试一次：wine 的 keep-alive 偶发 RST 会让某档 bad>0，
#     这属于台架噪声（真机不会）；重试一次仍红才判红。
#
# 用法：tests/win32/run_w33_baseline.sh [--ver 0.3.9]
# 退出码：0 通过 / 1 失败 / 2 环境错（缺 podman / 镜像 / 包）
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1

VER="0.3.9"
[ "${1:-}" = "--ver" ] && VER="$2"
IMG="${PXWIN_IMAGE:-localhost/wine-px:8.0}"
PKG="dist/puxian-$VER-windows-x86_64"
TOL_REC="${W33_TOL:-8.0}"      # 记录档：无所谓（没基线时不比）
TOL_CMP="${W33_TOL_CMP:-30.0}" # 比较档：只证机制，放宽躲 wine 噪声
TOL_NEG="${W33_TOL_NEG:-2.0}"  # 负控档：这才是判据力度的证明

command -v podman >/dev/null 2>&1 || { echo "缺 podman（环境错）" >&2; exit 2; }
podman image exists "$IMG" || { echo "缺镜像 $IMG（环境错）" >&2; exit 2; }
[ -d "$PKG" ] || { echo "缺解包目录 $PKG（先跑 tools/win32/make_wintool_pkg.sh）" >&2; exit 2; }
[ -f tools/win32/baseline.cmd ] || { echo "缺 tools/win32/baseline.cmd" >&2; exit 2; }

echo "── 0. 交叉编译 win_loadgen.exe"
x86_64-w64-mingw32-gcc -O2 -static -o "$PKG/bin/win_loadgen.exe" \
    tests/win32/probe/win_loadgen.c -lws2_32 || { echo "编译失败" >&2; exit 1; }
# 用仓库里的最新脚本覆盖包里那份（门测的必须是刚改的源码，不是上次的产物）
sed -e 's/\r$//' -e "s/@PXVER@/$VER/g" -e 's/$/\r/' tools/win32/baseline.cmd > "$PKG/baseline.cmd"
rm -f "$PKG"/baseline/base/*.txt

LAST_OUT=""
run_cmd() {   # $1=期望串 $2..=参数；成功返回 0（输出留在 LAST_OUT）
    local want="$1"; shift
    LAST_OUT="$(timeout 300 tools/win32/pxwin --cmd "$PKG/baseline.cmd" "$@" 2>&1)"
    local rc=$?
    if [ "$want" = "RESULT: BASELINE FAIL" ]; then
        printf '%s' "$LAST_OUT" | grep -q "$want" || return 1
        return 0
    fi
    if [ $rc -ne 0 ]; then return 1; fi
    printf '%s' "$LAST_OUT" | grep -q "$want" || return 1
    return 0
}
show() { printf '%s' "$LAST_OUT" | grep -E 'RESULT c=|CHECK |BASE |RESULT: |FIRSTERR' | sed 's/^/    /'; }

fail=0
echo "── ① 记录基线（-record --quick -tol $TOL_REC，允许重试 2 次躲 wine 偶发 RST）"
ok1=0
for attempt in 1 2 3; do
    if run_cmd "RESULT: BASELINE OK" -record --quick -tol "$TOL_REC"; then ok1=1; break; fi
    echo "    (第 $attempt 次记录未成：wine 的 keep-alive 偶发 RST ⇒ 不完整的轮次会被拒绝落基线)"
done
show
if [ "$ok1" != 1 ]; then fail=1; echo "❌ ① 记录档应判 OK"; fi
n=$(ls "$PKG"/baseline/base/*.txt 2>/dev/null | wc -l)
if [ "$n" -ne 2 ]; then
    echo "❌ 基线文件应有 2 个（c1/c10），实际 $n 个"; fail=1
else
    echo "    ✅ 基线文件 2 个：$(ls "$PKG"/baseline/base | tr '\n' ' ')"
fi

echo "── ② 比较档：基线不许被覆盖（BASE kept）+ 判 OK（tol=$TOL_CMP，允许重试一次）"
ok2=0
for attempt in 1 2; do
    if run_cmd "RESULT: BASELINE OK" --quick -tol "$TOL_CMP"; then ok2=1; break; fi
    echo "    (第 $attempt 次比较未过：wine 的 keep-alive 偶发 RST / 时延抖动，重试)"
done
show
if [ "$ok2" != 1 ]; then
    echo "❌ ② 比较档两次都未判 OK"; fail=1
elif ! printf '%s' "$LAST_OUT" | grep -q "BASE kept"; then
    echo "❌ ② 基线被覆盖了（没有 BASE kept）—— 滑动基线，判据会永远绿"; fail=1
else
    echo "    ✅ 基线未被覆盖，比较档判 OK"
fi

echo "── ③ 负控A：实测值人为抬高 1000ms（-sim-bad）⇒ 必须变红"
if run_cmd "RESULT: BASELINE FAIL" --quick -sim-bad 1000; then
    show
    echo "    ✅ 负控A 生效：时延比较算术真的会开火"
else
    show
    echo "    ❌ 负控A 失效：把实测值抬高 1000ms 还判绿 —— 比较根本没在跑"; fail=1
fi

echo "── ④ 负控B：基线本身不完整（base_ok=0）⇒ 必须报 BASEINVALID 并变红"
cp -f "$PKG/baseline/base/c10.txt" /tmp/w33_c10.bak
sed -i 's/^ok=.*/ok=0/' "$PKG/baseline/base/c10.txt"
if run_cmd "RESULT: BASELINE FAIL" --quick; then
    show
    if printf '%s' "$LAST_OUT" | grep -q "BASEINVALID"; then
        echo "    ✅ 负控B 生效：不完整基线被认出来（而不是默默 PASS/FAIL）"
    else
        echo "    ⚠️  变红了，但不是因为 BASEINVALID（看看上面的 CHECK 行）"
    fi
else
    show
    echo "    ❌ 负控B 失效：拿 ok=0 的基线去比还判绿"; fail=1
fi
cp -f /tmp/w33_c10.bak "$PKG/baseline/base/c10.txt"

echo
if [ "$fail" = 0 ]; then echo "W33 BASELINE SELFTEST: PASS"; else echo "W33 BASELINE SELFTEST: FAIL"; fi
exit "$fail"
