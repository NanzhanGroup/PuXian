#!/usr/bin/env bash
# M180 门 · HTTP/2 口径 v2（M516）+ HTTP/3 的能力自证（第 58 轮 · 晨曦 QA 清单 P0-3 / P1-4）
# ------------------------------------------------------------
# 病史（M180 · 2026-09）：h2c Upgrade / prior-knowledge 会进不接管道的演示帧层 ⇒
#   200 + 固定演示页（静默错内容）；当时口径是「h2 不做」：忽略升级 / 前导 505。
# M516（2026-12-15）起口径 v2（docs/HTTP2_DECISION.md 修订）：h2 真实现 ——
#   两条入口都走真帧层 + 公共管道（与 h1.1 / H3 同一张 handler 表）。
#
# 判据：
#   [1] 口径 A：h2c 升级请求 ⇒ `HTTP/1.1 101 Switching Protocols` + h2 帧
#       （HEADERS :status 200 + DATA = 真实 docroot `STANCE-DOC-OK`）· 无演示页
#   [2] 口径 B：prior-knowledge 前导 ⇒ h2 帧响应 200 + 真实内容（不再是 505）
#   [3] 双证（--no-h2 构建 = 旧行为）：前导 ⇒ HTTP/1.1 505 +「HTTP/2 未支持」；
#       h2c 升级 ⇒ 忽略升级按 HTTP/1.1 200 服务真实内容
#   [4] 口径 C：`--no-quic` 构建 + `opts.http3` ⇒ rc≠0 + stderr 含 R1002 + 「--no-quic」
#   [5] 能力自证：要求 H3 的程序（默认构建）产物 `strings` 含 `ngtcp2`/`Alt-Svc`；
#       `--no-quic` 产物**不**含 + 构建 stderr 能力行写 `quic=off`
#   [6] 负控：同一 h2 客户端打 --no-h2 产物 ⇒ A/B 必须判 FAIL（证明判据不是恒真）
# 用法：./examples/m180_h2_h3_stance/verify.sh [--neg-skip]
# 退出码：0 = 绿，1 = 红，2 = 门自身前置自查失败。
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$PWD
D=examples/m180_h2_h3_stance
RT="$ROOT/runtime/runtime.c"
W=/tmp/m180_gate
DOC=/tmp/m180_stance_docroot
rm -rf "$W"; mkdir -p "$W" "$DOC"
printf 'STANCE-DOC-OK\n' > "$DOC/index.html"
NEG=1
[ "${1:-}" = "--neg-skip" ] && NEG=0
pass=0; fail=0
chk() { if eval "$2"; then echo "  PASS $1"; pass=$((pass+1)); else echo "  FAIL $1"; fail=$((fail+1)); fi; }

# ── 前置不变量自查
grep -q 'px_h2_serve_prior' "$RT" || { echo "❌ 前置自查失败：runtime.c 缺 M516 px_h2_serve_prior 锚点" >&2; exit 2; }
grep -q 'HTTP/2 未支持（PuXian 口径：不做 h2）' "$RT" || { echo "❌ 前置自查失败：runtime.c 缺 --no-h2 505 文案锚点" >&2; exit 2; }

build() {   # $1=用例 $2=额外参数 $3=日志后缀
    local n=$1 extra=${2:-} tag=${3:-}
    rm -rf "$D/build"
    # 门需要「能力行」⇒ 显式打开（默认静默，避免污染 engine_parity 的"正例 stderr 必须为空"）
    (cd "$ROOT" && PX_BUILD_FEATURES=1 ./tools/px build $extra "$D/$n.px" > "$W/$n${tag}.build.log" 2>&1) && [ -x "$D/build/$n" ]
}
port_free() { (exec 3<>/dev/tcp/127.0.0.1/"$1") 2>/dev/null && { exec 3<&-; return 1; } || return 0; }
wait_port() { local p=$1 i; for i in $(seq 1 40); do port_free "$p" && return 0; sleep 0.25; done; return 1; }
wait_listen() { local p=$1 i; for i in $(seq 1 60); do port_free "$p" || return 0; sleep 0.25; done; return 1; }
stop_srv() { kill -9 "${1:-0}" 2>/dev/null; sleep 0.4; }

# ── [1][2] 服务器（默认口径）
echo "=== [1][2] 口径 A/B：h2c 升级 ⇒ 101 + h2 帧；prior-knowledge ⇒ h2 帧 200 真实内容"
build srv_stance "" "" || { echo "❌ 服务器构建失败（$W/srv_stance.build.log）" >&2; tail -5 "$W/srv_stance.build.log" >&2; exit 2; }
CP=18290
wait_port $CP || { echo "❌ 端口 $CP 被占" >&2; exit 2; }
PX_STANCE_PORT=$CP "$D/build/srv_stance" > "$W/srv.log" 2>&1 &
SRV_PID=$!
trap 'stop_srv ${SRV_PID:-0}; rm -rf "$D/build"' EXIT
wait_listen $CP || { echo "❌ 服务器未监听 $CP（日志见 $W/srv.log）" >&2; cat "$W/srv.log" >&2; exit 2; }
python3 "$D/h2_stance_client.py" $CP > "$W/client.out" 2>&1
sed 's/^/   /' "$W/client.out"
chk "A h2c 升级 ⇒ 101 + h2 帧 200 真实内容" "grep -q 'A_h2c_upgrade: OK' $W/client.out"
chk "B prior-knowledge ⇒ h2 帧 200 真实内容" "grep -q 'B_prior_knowledge: OK' $W/client.out"
chk "A/B 汇总标记" "grep -q 'M180-H2STANCE-OK' $W/client.out"
chk "无演示页残留（真管道）" "! grep -q 'PuXian HTTP/2' $W/client.out"
chk "服务端不再说「忽略 h2c」" "! grep -q '忽略 h2c 升级请求' $W/srv.log"
stop_srv $SRV_PID
wait_port $CP || echo "   (提示：端口 $CP 仍在监听)"
rm -rf "$D/build"

# ── [3] 双证：--no-h2 构建保持旧行为（505 / 忽略升级）
echo "=== [3] 双证：--no-h2 构建 ⇒ prior-knowledge 505 + h2c 升级按 h1.1 服务（旧行为）"
build srv_stance "--no-h2" ".noh2" || { echo "❌ --no-h2 构建失败（$W/srv_stance.noh2.build.log）" >&2; tail -5 "$W/srv_stance.noh2.build.log" >&2; exit 2; }
NP=18294
wait_port $NP || { echo "❌ 端口 $NP 被占" >&2; exit 2; }
PX_STANCE_PORT=$NP "$D/build/srv_stance" > "$W/srv_noh2.log" 2>&1 &
NOH2_PID=$!
wait_listen $NP || { echo "❌ --no-h2 服务器未监听 $NP" >&2; cat "$W/srv_noh2.log" >&2; exit 2; }
python3 "$D/h2_stance_client.py" $NP --noh2 > "$W/client_noh2.out" 2>&1
sed 's/^/   /' "$W/client_noh2.out"
chk "双证 A：--no-h2 h2c 升级 ⇒ 忽略升级按 HTTP/1.1 200 真实内容" "grep -q 'A_h2c_upgrade_noh2: OK' $W/client_noh2.out"
chk "双证 B：--no-h2 prior-knowledge ⇒ HTTP/1.1 505 + HTTP/2 未支持" "grep -q 'B_prior_knowledge_noh2: OK' $W/client_noh2.out"

# ── [6] 负控（在 --no-h2 服务器还活着时跑同一 hi 客户端 ⇒ 必须 FAIL）
if [ $NEG -eq 1 ]; then
echo "=== [6] 负控：同一 h2 客户端打 --no-h2 产物 ⇒ A/B 必须判 FAIL"
python3 "$D/h2_stance_client.py" $NP > "$W/client_nc.out" 2>&1
stop_srv $NOH2_PID
sed 's/^/   /' "$W/client_nc.out"
chk "NC A 判红（no-h2 下无 101/h2 帧）" "grep -q 'A_h2c_upgrade: FAIL' $W/client_nc.out"
chk "NC B 判红（no-h2 下无 h2 帧响应）" "grep -q 'B_prior_knowledge: FAIL' $W/client_nc.out"
else
stop_srv $NOH2_PID
fi
rm -rf "$D/build"

echo "=== [4] 口径 C：--no-quic 构建 + opts.http3 ⇒ 响亮报错（修前静默）"
build noquic_http3 "--no-quic" ".noquic" || { echo "❌ --no-quic 构建失败" >&2; exit 2; }
PX_STANCE_PORT=18291 "$D/build/noquic_http3" > "$W/noquic.out" 2> "$W/noquic.err"; rc=$?
chk "C rc≠0" "[ $rc -ne 0 ]"
chk "C stdout 无诊断（\"before\" 或已被 abort 吞掉）" "o=\$(cat $W/noquic.out); [ -z \"\$o\" ] || [ \"\$o\" = before ]"
chk "C stdout 不含错误码（诊断不混进产物通道）" "! grep -q 'R1002' $W/noquic.out"
chk "C stderr 含 R1002 + --no-quic 指引" "grep -q 'R1002' $W/noquic.err && grep -q -- '--no-quic' $W/noquic.err && grep -q 'opts.http3' $W/noquic.err"
chk "C 构建 stderr 能力行写 quic=off" "grep -q 'quic=off' $W/noquic_http3.noquic.build.log"
rm -rf "$D/build"

echo "=== [5] 能力自证：要求 H3 的程序在默认构建里链 ngtcp2；--no-quic 构建不链"
build noquic_http3 "" ".def" || { echo "❌ 默认构建失败" >&2; exit 2; }
DEF_BIN="$D/build/noquic_http3"
chk "默认构建产物含 ngtcp2（H3 能力在）" "strings -a $DEF_BIN | grep -q ngtcp2"
chk "默认构建产物含 Alt-Svc（H3 通告）" "strings -a $DEF_BIN | grep -q Alt-Svc"
chk "默认构建 stderr 能力行写 quic=on" "grep -q 'quic=on' $W/noquic_http3.def.build.log"
chk "默认构建产物**可执行**且能起 H3（跑一下看 listener 行）" "timeout 8 env PX_STANCE_PORT=18293 $DEF_BIN > $W/h3run.out 2> $W/h3run.err; grep -q 'HTTP/3 listening udp/18293' $W/h3run.err"
rm -rf "$D/build"
build noquic_http3 "--no-quic" ".noquic2" || exit 2
chk "--no-quic 产物**不含** ngtcp2" "! strings -a $D/build/noquic_http3 | grep -q ngtcp2"
rm -rf "$D/build"

echo
echo "结果: $pass 通过 / $fail 失败"
if [ $fail -eq 0 ]; then echo "M180-VERIFY-OK"; fi
[ $fail -eq 0 ] || exit 1
