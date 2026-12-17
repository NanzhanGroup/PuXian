#!/usr/bin/env bash
# M517 门 · h2 over TLS（ALPN 声明 h2 → 真帧循环 → 公共管道）
# ------------------------------------------------------------
# 口径（docs/HTTP2_DECISION.md v3 · M517）：第一步 h2c 全量门绿 + 实测之后，
#   px_serve 轨的 ALPN 声明 { "h2", "http/1.1" }：协商到 h2 ⇒ 连接起点直接进
#   h2 帧循环（px_h2_serve_alpn → 同一张 handler 表）；协商到 http/1.1 ⇒ 旧行为。
# 判据：
#   T1 ALPN 声明 h2,http/1.1 ⇒ 协商 h2 → 前导 + 帧 ⇒ 200 + 真实 docroot 内容
#   T2 ALPN 只声明 http/1.1 ⇒ 协商 http/1.1 → h1.1 GET 200 + 真实内容
#   T3 ALPN 只声明 h2 ⇒ 协商 h2 → 帧循环 /ver ⇒ ver=HTTP/2（版本自报）
#   T4 ALPN 协商 h2 却发 h1.1 文本 ⇒ GOAWAY(PROTOCOL_ERROR)，不按 h1.1 服务
#   T5 TLS h2 多流：同连接 stream 1/3 ⇒ 各自响应、不串流
#   T6 TLS h2 POST body（DATA 帧）⇒ 路由 handler 回显
#   T7 TLS h1.1 回归：协商 http/1.1 的连接 /index.html 仍 200 + 真实内容
#   T8 curl --http2（独立栈）⇒ HTTP/2 200 + 真实内容；curl --http1.1 ⇒ 1.1 200
#   NC 负控：--no-h2 构建 ⇒ ALPN 只声明 http/1.1（客户端声明 h2,http/1.1 也协商到
#            http/1.1）· T1/T4 判 FAIL · h1.1 仍 OK（服务活着）
# 用法：./examples/m517_h2_alpn/verify.sh [--neg-skip]
# 退出码：0 = 绿，1 = 红，2 = 门自身前置自查失败。
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -u
cd "$(dirname "$0")/../.." || exit 1
ROOT=$PWD
D=examples/m517_h2_alpn
RT="$ROOT/runtime/runtime.c"
RH2="$ROOT/runtime/runtime_h2.c"
W=/tmp/m517_gate
DOC=/tmp/m517_alpn_docroot
CERT=/tmp/m517_alpn_cert.pem
KEY=/tmp/m517_alpn_key.pem
rm -rf "$W"; mkdir -p "$W" "$DOC"
printf 'ALPN-DOC-OK\n' > "$DOC/index.html"
printf 'ALPN-TWO\n' > "$DOC/two.txt"
openssl req -x509 -newkey rsa:2048 -keyout "$KEY" -out "$CERT" -days 1 -nodes -subj /CN=localhost >/dev/null 2>&1
chmod 600 "$KEY"
NEG=1
[ "${1:-}" = "--neg-skip" ] && NEG=0
pass=0; fail=0
chk() { if eval "$2"; then echo "  PASS $1"; pass=$((pass+1)); else echo "  FAIL $1"; fail=$((fail+1)); fi; }

grep -q 'px_h2_serve_alpn' "$RT" || { echo "❌ 前置自查失败：runtime.c 缺 px_h2_serve_alpn 调用点" >&2; exit 2; }
grep -q 'px_h2_serve_alpn' "$RH2" || { echo "❌ 前置自查失败：runtime_h2.c 缺 px_h2_serve_alpn 实现" >&2; exit 2; }
grep -q 'alpn_h2_list\[\]  = { "h2", "http/1.1", NULL }' "$RT" || { echo "❌ 前置自查失败：runtime.c 缺 ALPN h2 列表" >&2; exit 2; }
grep -q 'tl_alpn_h2_offer = 1;' "$RT" || { echo "❌ 前置自查失败：runtime.c 缺 tl_alpn_h2_offer 置位" >&2; exit 2; }

build() {
    local n=$1 extra=${2:-} tag=${3:-}
    rm -rf "$D/build"
    (cd "$ROOT" && PX_BUILD_FEATURES=1 ./tools/px build $extra "$D/$n.px" > "$W/$n${tag}.build.log" 2>&1) && [ -x "$D/build/$n" ]
}
port_free() { (exec 3<>/dev/tcp/127.0.0.1/"$1") 2>/dev/null && { exec 3<&-; return 1; } || return 0; }
wait_port() { local p=$1 i; for i in $(seq 1 40); do port_free "$p" && return 0; sleep 0.25; done; return 1; }
wait_listen() { local p=$1 i; for i in $(seq 1 60); do port_free "$p" || return 0; sleep 0.25; done; return 1; }
stop_srv() { kill -9 "${1:-0}" 2>/dev/null; sleep 0.4; }

echo "=== [1] 默认构建：h2 over TLS（ALPN h2）→ 真帧层 → 公共管道"
build srv_alpn "" "" || { echo "❌ 服务器构建失败（$W/srv_alpn.build.log）" >&2; tail -5 "$W/srv_alpn.build.log" >&2; exit 2; }
CP=18360
wait_port $CP || { echo "❌ 端口 $CP 被占" >&2; exit 2; }
PX_ALPN_PORT=$CP "$D/build/srv_alpn" > "$W/srv.log" 2>&1 &
SRV_PID=$!
trap 'stop_srv ${SRV_PID:-0}; rm -rf "$D/build"' EXIT
wait_listen $CP || { echo "❌ 服务器未监听 $CP（日志见 $W/srv.log）" >&2; cat "$W/srv.log" >&2; exit 2; }
python3 "$D/alpn_client.py" $CP > "$W/client.out" 2>&1
sed 's/^/   /' "$W/client.out"
chk "T1 ALPN h2 → 200 真实内容" "grep -q '^T1 alpn h2: OK' $W/client.out"
chk "T2 ALPN http/1.1 → h1.1 200" "grep -q '^T2 alpn http/1.1 only: OK' $W/client.out"
chk "T3 ALPN h2-only → ver=HTTP/2" "grep -q '^T3 alpn h2 only: OK' $W/client.out"
chk "T4 h2-ALPN 连接发 h1.1 → GOAWAY(PROTOCOL_ERROR)" "grep -q '^T4 h1.1 text on alpn-h2 conn: OK' $W/client.out"
chk "T5 TLS h2 多流不串流" "grep -q '^T5 tls h2 multi-stream: OK' $W/client.out"
chk "T6 TLS h2 POST body" "grep -q '^T6 tls h2 POST body: OK' $W/client.out"
chk "T7 TLS h1.1 回归" "grep -q '^T7 tls h1.1 regression: OK' $W/client.out"
chk "汇总标记 M517-H2-ALPN-OK" "grep -q 'M517-H2-ALPN-OK' $W/client.out"

echo "=== [2] T8 独立栈：curl --http2 / --http1.1"
if curl --version 2>/dev/null | grep -q 'nghttp2'; then
    C2="$(curl -sk --http2 -o "$W/curl_h2.body" -w '%{http_version} %{http_code}' "https://127.0.0.1:$CP/index.html")"
    C1="$(curl -sk --http1.1 -o "$W/curl_h11.body" -w '%{http_version} %{http_code}' "https://127.0.0.1:$CP/index.html")"
    echo "   curl --http2 ⇒ $C2 · --http1.1 ⇒ $C1"
    chk "T8a curl --http2 ⇒ 2 200 + 真实内容" "[ \"$C2\" = '2 200' ] && grep -q 'ALPN-DOC-OK' $W/curl_h2.body"
    chk "T8b curl --http1.1 ⇒ 1.1 200 + 真实内容" "[ \"$C1\" = '1.1 200' ] && grep -q 'ALPN-DOC-OK' $W/curl_h11.body"
else
    echo "   SKIP curl --http2（本机 curl 无 nghttp2）—— 未验到，不算绿"
fi

echo "=== [2b] T9 TLS 上真客户端同连接两请求（HPACK 动态表 · M521/缺陷 1234）==="
#   病史：修前 h2_hpack_decode 只认静态表 1..61 ⇒ 同连接第二请求（引用 ≥62 动态索引）断连。
if curl --version 2>/dev/null | grep -q 'nghttp2'; then
    T9OUT="$(curl -sk --http2 -o "$W/t9b1" -o "$W/t9b2" \
        -w '%{http_version} %{http_code} %{num_connects}'$'\n' \
        "https://127.0.0.1:$CP/index.html" "https://127.0.0.1:$CP/ver")"
    echo "$T9OUT" | sed 's/^/   /'
    T9L1="$(printf '%s\n' "$T9OUT" | sed -n 1p)"
    T9L2="$(printf '%s\n' "$T9OUT" | sed -n 2p)"
    chk "T9a curl TLS 同连接两请求：2 200 + 复用连接（第 2 条 num_connects=0）" "[ \"\$T9L1\" = '2 200 1' ] && [ \"\$T9L2\" = '2 200 0' ]"
    chk "T9b 第一请求体正确（ALPN-DOC-OK）" "grep -q 'ALPN-DOC-OK' $W/t9b1"
    chk "T9c 第二请求响应正确（ver=HTTP/2）" "grep -q 'ver=HTTP/2' $W/t9b2"
else
    echo "   SKIP T9（本机 curl 无 nghttp2）—— 未验到，不算绿"
    fail=$((fail+1)); echo "  FAIL T9 curl 无 nghttp2"
fi

echo "=== [3] 静态判据：只有 px_serve 轨声明 h2（ws_serve / sse_serve 轨不声明）"
chk "S1 tl_alpn_h2_offer 置位仅 1 处（px_conn_worker 内）" "[ \$(grep -c 'tl_alpn_h2_offer = 1;' $RT) -eq 1 ]"
chk "S2 置位紧跟 px_pxpend_enter（同一处）" "grep -B1 'PxPend\* pend = px_pxpend_enter' $RT | grep -q 'tl_alpn_h2_offer = 1;'"
stop_srv $SRV_PID
wait_port $CP || true
rm -rf "$D/build"

if [ $NEG -eq 1 ]; then
echo "=== [NC] 负控：--no-h2 构建 ⇒ ALPN 只声明 http/1.1，h1.1 仍服务"
build srv_alpn "--no-h2" ".noh2" || { echo "❌ --no-h2 构建失败" >&2; exit 2; }
NP=18361
wait_port $NP || { echo "❌ 端口 $NP 被占" >&2; exit 2; }
PX_ALPN_PORT=$NP "$D/build/srv_alpn" > "$W/srv_noh2.log" 2>&1 &
NOH2_PID=$!
trap 'stop_srv ${NOH2_PID:-0}; rm -rf "$D/build"' EXIT
wait_listen $NP || { echo "❌ --no-h2 服务器未监听 $NP" >&2; exit 2; }
python3 "$D/alpn_client.py" $NP > "$W/client_nc.out" 2>&1
python3 "$D/alpn_client.py" $NP nc > "$W/client_nc_probe.out" 2>&1
stop_srv $NOH2_PID
sed 's/^/   /' "$W/client_nc.out"
sed 's/^/   /' "$W/client_nc_probe.out"
chk "NC T1 FAIL（ALPN 未协商到 h2）" "grep -q '^T1 alpn h2: FAIL' $W/client_nc.out"
chk "NC T4 FAIL（无 h2 通道）" "grep -q '^T4 h1.1 text on alpn-h2 conn: FAIL' $W/client_nc.out"
chk "NC T2 OK（h1.1 仍服务 = 服务活着）" "grep -q '^T2 alpn http/1.1 only: OK' $W/client_nc.out"
chk "NC 客户端声明 h2,http/1.1 ⇒ 服务端只协商 http/1.1 + h1.1 200" "grep -q '^NC alpn http/1.1: OK' $W/client_nc_probe.out"
chk "NC 汇总非 OK" "! grep -q 'M517-H2-ALPN-OK' $W/client_nc.out"
rm -rf "$D/build"
fi

echo
echo "结果: $pass 通过 / $fail 失败"
if [ $fail -eq 0 ]; then echo "M517-VERIFY-OK"; fi
[ $fail -eq 0 ] || exit 1
