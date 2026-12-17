#!/usr/bin/env bash
# M516 门 · HTTP/2 支持（第一步 h2c 明文 → 公共管道）
# ------------------------------------------------------------
# 口径（docs/HTTP2_DECISION.md v2 · M516）：h2 真实现 ——
#   prior-knowledge 与 Upgrade: h2c 都走真帧层，请求经 px_http_dispatch_h2 进公共管道
#   （vhost / 路由 / 静态 / 日志 / 限流，与 h1.1 / H3 同一张 handler 表）。
# 判据：
#   T1 prior-knowledge ⇒ h2 200 + 真实 docroot 内容（真帧层：有 SETTINGS 帧）
#   T2 h2c Upgrade ⇒ 101 + 原请求作 stream 1 的 h2 200 + 真实内容
#   T3 流控：客户端 INITIAL_WINDOW_SIZE=0 ⇒ 服务端只发 HEADERS 不发 DATA；
#            WINDOW_UPDATE 后补发 DATA（不超窗）
#   T4 多流：同连接 stream 1/3 并发 ⇒ 各自 200 + 各自 body（不串流）
#   T5 POST body（DATA 帧）⇒ handler 收到完整 body
#   T6 /ver ⇒ req.version == "HTTP/2"（协议版本自报）
#   T7 h1.1 回归：明文 HTTP/1.1 GET 仍 200 真实内容
#   NC 负控：--no-h2 构建跑同一客户端 ⇒ T1/T2 FAIL（判据不是恒真），T7 仍 OK（服务活着）
# 用法：./examples/m516_h2c/verify.sh [--neg-skip]
# 退出码：0 = 绿，1 = 红，2 = 门自身前置自查失败。
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$PWD
D=examples/m516_h2c
RT="$ROOT/runtime/runtime.c"
RH2="$ROOT/runtime/runtime_h2.c"
W=/tmp/m516_gate
DOC=/tmp/m516_h2c_docroot
rm -rf "$W"; mkdir -p "$W" "$DOC"
printf 'H2C-DOC-OK\n' > "$DOC/index.html"
printf 'H2-TWO\n' > "$DOC/two.txt"
NEG=1
[ "${1:-}" = "--neg-skip" ] && NEG=0
pass=0; fail=0
chk() { if eval "$2"; then echo "  PASS $1"; pass=$((pass+1)); else echo "  FAIL $1"; fail=$((fail+1)); fi; }

grep -q 'px_h2_serve_prior' "$RT" || { echo "❌ 前置自查失败：runtime.c 缺 px_h2_serve_prior" >&2; exit 2; }
grep -q 'px_http_dispatch_h2' "$RT" || { echo "❌ 前置自查失败：runtime.c 缺 px_http_dispatch_h2" >&2; exit 2; }
grep -q 'H2_MAX_STREAMS' "$RH2" || { echo "❌ 前置自查失败：runtime_h2.c 缺帧循环锚点" >&2; exit 2; }
grep -q 'px_serve=h2' "$ROOT/runtime/native_mod_map.txt" || { echo "❌ 前置自查失败：native_mod_map.txt 缺 px_serve=h2（自动裁剪会裁掉 h2）" >&2; exit 2; }

build() {
    local n=$1 extra=${2:-} tag=${3:-}
    rm -rf "$D/build"
    (cd "$ROOT" && PX_BUILD_FEATURES=1 ./tools/px build $extra "$D/$n.px" > "$W/$n${tag}.build.log" 2>&1) && [ -x "$D/build/$n" ]
}
port_free() { (exec 3<>/dev/tcp/127.0.0.1/"$1") 2>/dev/null && { exec 3<&-; return 1; } || return 0; }
wait_port() { local p=$1 i; for i in $(seq 1 40); do port_free "$p" && return 0; sleep 0.25; done; return 1; }
wait_listen() { local p=$1 i; for i in $(seq 1 60); do port_free "$p" || return 0; sleep 0.25; done; return 1; }
stop_srv() { kill -9 "${1:-0}" 2>/dev/null; sleep 0.4; }

echo "=== [1] 默认构建：h2c（prior-knowledge + Upgrade）→ 真帧层 → 公共管道"
build srv_h2c "" "" || { echo "❌ 服务器构建失败（$W/srv_h2c.build.log）" >&2; tail -5 "$W/srv_h2c.build.log" >&2; exit 2; }
CP=18320
wait_port $CP || { echo "❌ 端口 $CP 被占" >&2; exit 2; }
PX_H2C_PORT=$CP "$D/build/srv_h2c" > "$W/srv.log" 2>&1 &
SRV_PID=$!
trap 'stop_srv ${SRV_PID:-0}; rm -rf "$D/build"' EXIT
wait_listen $CP || { echo "❌ 服务器未监听 $CP（日志见 $W/srv.log）" >&2; cat "$W/srv.log" >&2; exit 2; }
python3 "$D/h2c_client.py" $CP > "$W/client.out" 2>&1
sed 's/^/   /' "$W/client.out"
chk "T1 绿" "grep -q '^T1 prior-knowledge: OK' $W/client.out"
chk "T2 绿" "grep -q '^T2 h2c upgrade: OK' $W/client.out"
chk "T3a 流控窗口=0 不发 DATA" "grep -q '^T3a window=0: OK' $W/client.out"
chk "T3b WINDOW_UPDATE 后补发 DATA" "grep -q '^T3b after WINDOW_UPDATE: OK' $W/client.out"
chk "T4 多流不串流" "grep -q '^T4 multi-stream: OK' $W/client.out"
chk "T5 POST body" "grep -q '^T5 POST body: OK' $W/client.out"
chk "T6 版本自报 HTTP/2" "grep -q '^T6 version self-report: OK' $W/client.out"
chk "T7 h1.1 回归" "grep -q '^T7 h1.1 regression: OK' $W/client.out"
chk "汇总标记 M516-H2C-OK" "grep -q 'M516-H2C-OK' $W/client.out"

echo "=== [1b] T8 真客户端同连接两请求（HPACK 动态表 · M521/缺陷 1234）==="
#   病史：修前 h2_hpack_decode 只认静态表 1..61，≥62 索引 ⇒ -1 ⇒ 帧循环 quit ⇒ 断连；
#   手写客户端 h2c_client.py 只走静态/字面量 ⇒ 门自己没抓到。这里换 curl（nghttp2）独立栈。
if curl --version 2>/dev/null | grep -q 'nghttp2'; then
    T8OUT="$(curl -s --http2-prior-knowledge -o "$W/t8b1" -o "$W/t8b2" \
        -w '%{http_version} %{http_code} %{num_connects}'$'\n' \
        "http://127.0.0.1:$CP/two.txt" "http://127.0.0.1:$CP/ver")"
    echo "$T8OUT" | sed 's/^/   /'
    T8L1="$(printf '%s\n' "$T8OUT" | sed -n 1p)"
    T8L2="$(printf '%s\n' "$T8OUT" | sed -n 2p)"
    chk "T8a curl 同连接两请求：2 200 + 复用连接（第 2 条 num_connects=0）" "[ \"\$T8L1\" = '2 200 1' ] && [ \"\$T8L2\" = '2 200 0' ]"
    chk "T8b 第一请求体正确（H2-TWO）" "grep -q 'H2-TWO' $W/t8b1"
    chk "T8c 第二请求响应正确（ver=HTTP/2）" "grep -q 'ver=HTTP/2' $W/t8b2"
    T8FOUR="$(curl -s --http2-prior-knowledge -o /dev/null -o /dev/null -o /dev/null -o /dev/null \
        -w '%{http_code} ' \
        "http://127.0.0.1:$CP/two.txt" "http://127.0.0.1:$CP/ver" "http://127.0.0.1:$CP/two.txt" "http://127.0.0.1:$CP/ver")"
    chk "T8d 同连接 4 连请求全 200" "[ \"\$T8FOUR\" = '200 200 200 200 ' ]"
else
    echo "   SKIP T8（本机 curl 无 nghttp2）—— 未验到，不算绿"
    fail=$((fail+1)); echo "  FAIL T8 curl 无 nghttp2"
fi
stop_srv $SRV_PID
wait_port $CP || true
rm -rf "$D/build"

if [ $NEG -eq 1 ]; then
echo "=== [NC] 负控：--no-h2 构建跑同一客户端 ⇒ T1/T2 必须 FAIL，T7 仍 OK（服务活着）"
build srv_h2c "--no-h2" ".noh2" || { echo "❌ --no-h2 构建失败" >&2; exit 2; }
NP=18321
wait_port $NP || { echo "❌ 端口 $NP 被占" >&2; exit 2; }
PX_H2C_PORT=$NP "$D/build/srv_h2c" > "$W/srv_noh2.log" 2>&1 &
NOH2_PID=$!
wait_listen $NP || { echo "❌ --no-h2 服务器未监听 $NP" >&2; exit 2; }
python3 "$D/h2c_client.py" $NP > "$W/client_nc.out" 2>&1
stop_srv $NOH2_PID
sed 's/^/   /' "$W/client_nc.out"
chk "NC T1 FAIL（无 h2 帧）" "grep -q '^T1 prior-knowledge: FAIL' $W/client_nc.out"
chk "NC T2 FAIL（无 101）" "grep -q '^T2 h2c upgrade: FAIL' $W/client_nc.out"
chk "NC T7 OK（h1.1 仍服务 = 服务活着，不是崩了）" "grep -q '^T7 h1.1 regression: OK' $W/client_nc.out"
chk "NC 汇总非 OK" "! grep -q 'M516-H2C-OK' $W/client_nc.out"
rm -rf "$D/build"
fi

echo
echo "结果: $pass 通过 / $fail 失败"
if [ $fail -eq 0 ]; then echo "M516-VERIFY-OK"; fi
[ $fail -eq 0 ] || exit 1
