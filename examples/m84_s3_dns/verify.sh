#!/bin/bash
# M84-S3 (Issue 22 GAP-DNS-1) 专项验证：dns_lookup 原生域名解析
#   S1 localhost 确定性断言（/etc/hosts 语义，offline 安全）
#   S2 失败可判定：NXDOMAIN(.invalid)/空名 → Err（is_err 可判定，区别于空 list）
#   S3 公网域对拍（网络可用时）：Go net.LookupIP 现算期望 → px 交集 ≥1 + AAAA 域返回 IPv6；
#      断网自动跳过并标注（S1/S2/S4 仍全量断言）
#   S4 健壮性（重复调用稳定）
#   [4/4] native 表对账（dns_lookup 计入 → 301）
# 注：pxi 解释模式双跑留到 M84-S4 收口（relink bootstrap/pxi 后）统一抽查；
#     本批 verify 只验 pxc build 编译产物（runtime.c 自动重建）。
# 依赖：go（net.LookupIP oracle）、getent（系统解析器探测）、tools/pxc
# 用法：bash verify.sh
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -u
cd "$(dirname "$0")"
PX=../../tools/pxc
GOBIN=./build/go_s3
mkdir -p artifacts build
rm -f artifacts/net_on artifacts/go_*.txt

echo "== [1/4] Go oracle（net.LookupIP）现算期望 + 网络探测 =="
# M404：自备 go 构建环境（分片/无人值守环境 HOME 可能未设、GOCACHE 不可写）
export GOCACHE="${GOCACHE:-${TMPDIR:-/tmp}/m404-gocache-s3dns}"
export GOPATH="${GOPATH:-${TMPDIR:-/tmp}/m404-gopath-s3dns}"
export HOME="${HOME:-${TMPDIR:-/tmp}}"
mkdir -p "$GOCACHE" "$GOPATH"
if go build -o "$GOBIN" go_s3.go; then
    "$GOBIN" gen artifacts
else
    echo "[585-SKIP-LOUD] go build 失败 ⇒ S3 公网对拍零观测（本地断言不受影响）"
fi
if timeout 6 getent ahostsv4 www.qq.com >/dev/null 2>&1 && [ -s artifacts/go_v4_qq.txt ]; then
    touch artifacts/net_on
    echo "网络可用：公网对拍开启"
else
    # M404：把「设计性跳过」显式打上仓内统一标记 —— 门级批量运行器只接受**带标记**的 SKIP，
    #   且要求同日志内仍有正向断言（S1-localhost / S2-err / S4-robust 三段离线照跑）。
    echo "[585-SKIP-LOUD] 网络不可用/解析失败：S3 公网项跳过（仅本地断言 S1/S2/S4 仍执行）"
fi
echo "artifacts: $(ls artifacts/ 2>/dev/null | tr '\n' ' ')"

echo "== [2/4] 编译 px（runtime.c 变更 → pxc 自动重建 runtime）=="
$PX build --no-quic s3_verify.px >/tmp/m84s3_build.log 2>&1 || { echo "FAIL build"; tail -30 /tmp/m84s3_build.log; exit 1; }

echo "== [3/4] 运行编译产物验证（全断言）=="
# M536 修（2026-12-24）：S3 外网对拍是 CDN 域 www.qq.com ⇒ 答案是**时间轮转**的。Go oracle 在 [1/4] 取、
#   px 在 [3/4] 取，中间隔着 pxc 编译 ⇒ 两边可能拿到互不相交的两组合法答案
#   （2026-12-24 03:24 实测：Go=43.169.32.67 · px 另一组 ⇒ 「共享 ≥1」假红，连带 m403_orphan_batch 串红）。
#   处置：**只**对 S3 交集类失败重采样（重取 Go oracle → 重跑 px），最多 3 次；其余断言失败立即判红，不回退。
#   判据没被放松（负控）：go_v4_qq.txt 换成不可达 IP ⇒ 3 次采样后仍「共享 ≥1」红
#     （echo 192.0.2.1 > artifacts/go_v4_qq.txt; ./build/s3_verify  ⇒ rc=1 共享 ≥1）。
ATT=0
while :; do
    ATT=$((ATT + 1))
    OUT=$(./build/s3_verify 2>&1); RC=$?
    if [ "$RC" != 0 ] && [ "$ATT" -lt 3 ] && grep -q '共享 ≥1' <<< "$OUT"; then
        echo "（S3 交集红 · 第 $ATT 次采样 ⇒ 重取 Go oracle 再采一次）"
        "$GOBIN" gen artifacts >/dev/null 2>&1 || true
        sleep 2
        continue
    fi
    break
done
echo "$OUT"
[ $RC -eq 0 ] || { echo "FAIL px 运行 rc=$RC（采样 $ATT 次）"; exit 1; }
grep -q 'M84-S3-VERIFY-OK' <<< "$OUT" || { echo "FAIL px 断言未全过"; exit 1; }

echo "== [4/4] native 表对账（dns_lookup 计入，基线 ≥301；最终精确值 S4 收口统一核）=="
cd ../..
bash tools/gen_native_table.sh >/tmp/m84s3_gentab.log 2>&1 || { echo "FAIL gen_native_table"; cat /tmp/m84s3_gentab.log; exit 1; }
N=$(python3 -c "import json;print(json.load(open('docs/native_index.json'))['count'])")
[ "$N" -ge "301" ] || { echo "FAIL native count=$N 低于基线 301"; exit 1; }
echo "m84_s3_dns verify done (native=$N)"
exit 0
