#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w43_storm.sh —— W43 判据自证（台架：wine）
# ------------------------------------------------------------
# 为什么需要这一道：
#   docs/W39_TAIL_ATTRIBUTION.md §7-1 与 docs/W40_ACCEPT_STALL.md §6 记的
#   「风暴之后服务粘住」只有真机能判（绝对行为与线程调度相关）。但真机跑一遍
#   是人工成本，所以 storm.cmd 自身必须先在台架自证三件事，否则把不确定的
#   脚本丢给真机 = 让客户替我调试。
#
# 三例（都只判脚本行为，不判时延 —— wine 的毫秒一个都不作数）：
#   ① 正常档（c=10 r=10 ×2 轮）            ⇒ W43 STORM: PASS，两个 ok 都满额
#   ② 判据 (1) 必须能开火                  ⇒ -min 100000 必红
#   ③ 负控（-neg-probe：探活前杀服务）      ⇒ PASS 且打印 (4) 负控通过
#      没有 ③，「探活 10/10」就是一条永远不会红的假判据。
#
# 顺带钉住两个 wine cmd 的坑（W43 踩到，脚本因此改成纯 for /f）：
#   · wine 8.0 的 findstr 对任何文件都返回空（哪怕 CRLF）
#   · `call :label` 里打不开相对路径（"File not found"）⇒ 文件读取必须留在主干
#
# 退出码：0 通过 / 1 不通过 / 2 环境错
# ============================================================
set -uo pipefail
cd "$(dirname "$0")/../.." || exit 1
ROOT=$(pwd)

[ -x tools/win32/pxwin ] || { echo "缺 tools/win32/pxwin（环境错）" >&2; exit 2; }

# M519：门内自给 —— 判的是「仓库里这份 storm.cmd 打出来的包」。
#   dist 是 untracked（链的分片 worktree 里没有），且主树 dist 可能是旧包
#   ⇒ 不再扫 dist，一律用当前 rtdir 现打一份临时包（--skip-build，含 storm.cmd 与 pxkill.exe）。
TMP=$(mktemp -d /tmp/w43_pkg.XXXXXX) || exit 2
trap 'rm -rf "$TMP"' EXIT
if ! bash tools/win32/make_wintool_pkg.sh --skip-build --out "$TMP" > "$TMP/mk.log" 2>&1; then
    echo "临时包构建失败（make_wintool_pkg.sh --out $TMP，环境错）" >&2
    tail -20 "$TMP/mk.log" >&2
    exit 2
fi
PKG=$(ls -d "$TMP"/puxian-*-windows-x86_64 2>/dev/null | head -1)
[ -n "$PKG" ] && [ -f "$PKG/storm.cmd" ] || { echo "临时包缺 storm.cmd（环境错）" >&2; exit 2; }
echo "包：$PKG（门内自给临时包）"

FAIL=0
run() {   # $1=参数串 $2=日志后缀
    ./tools/win32/pxwin --cmd "$PKG/storm.cmd" $1 > "/tmp/w43_$2.log" 2>&1
    echo "rc=$? (log /tmp/w43_$2.log)"
}
field() { sed -n "s/^.* $2=\([0-9-]*\).*$/\1/p" "/tmp/w43_$1.log" | head -1; }

echo "── ① 正常档 c=10 r=10 ×2 ──────────────────────────────"
run "-c 10 -r 10 -rounds 2" ok
grep -q "W43 STORM: PASS" /tmp/w43_ok.log && echo "  PASS 退出判定为 PASS" || { echo "  FAIL 未判 PASS"; FAIL=1; }
O1=$(field ok ok1); O2=$(field ok ok2); PR=$(field ok probe_ok)
[ "${O1:-0}" = "100" ] && echo "  PASS 第 1 轮 ok=100" || { echo "  FAIL 第 1 轮 ok=${O1:-空}"; FAIL=1; }
[ "${O2:-0}" = "100" ] && echo "  PASS 第 2 轮 ok=100" || { echo "  FAIL 第 2 轮 ok=${O2:-空}"; FAIL=1; }
[ "${PR:-0}" = "10" ] && echo "  PASS 风暴后探活 10/10" || { echo "  FAIL 探活 ok=${PR:-空}"; FAIL=1; }

echo "── ② 判据 (1) 必须能开火（-min 100000）───────────────"
run "-c 10 -r 10 -rounds 1 -min 100000" fire
grep -q "FAIL (1)" /tmp/w43_fire.log && echo "  PASS 容量判据开火" || { echo "  FAIL 容量判据没开火（假判据）"; FAIL=1; }
grep -q "W43 STORM: FAIL" /tmp/w43_fire.log && echo "  PASS 退出判定为 FAIL" || { echo "  FAIL 仍判 PASS"; FAIL=1; }

echo "── ③ 负控：探活前杀服务，必须判红 ────────────────────"
run "-c 5 -r 10 -rounds 1 -neg-probe" neg
grep -q "PASS (4)" /tmp/w43_neg.log && echo "  PASS 负控开火（探活确实看到死服务）" || { echo "  FAIL 负控没开火"; FAIL=1; }

if [ "$FAIL" = 0 ]; then echo "W43 STORM-SELFTEST: PASS"; exit 0; else echo "W43 STORM-SELFTEST: FAIL"; exit 1; fi
