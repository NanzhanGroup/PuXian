#!/usr/bin/env bash
# m465_ca_env（M465 · W55-C）· TLS 的 CA 来源：SSL_CERT_FILE / SSL_CERT_DIR / Windows 候选
#   用法：bash examples/m465_ca_env/verify.sh
#   病史（WIN32_LEDGER W55-C，pxfd 真机）：runtime.c 的 CA 候选表只写死三个 Linux 路径，
#     无 Windows 候选、不读 SSL_CERT_FILE ⇒ Windows 上所有 https 报 R1010；
#     PX_TLS_INSECURE=1 时同一请求正常 ⇒ 缺的只是「CA 从哪儿来」。
#   修法：① SSL_CERT_FILE（文件）② SSL_CERT_DIR（目录）③ 系统 bundle（含 Windows 候选）。
#   本门判据（全部本机回环，本地 openssl s_server，不连外网）：
#     P1 PX_TLS_CA_FILE 仍生效（旧通道不回归）
#     P2 无 CA 注入 ⇒ 拒绝（防「不验证也判绿」）
#     C1 mount ns 里把系统 bundle 全换 /dev/null ⇒ 必须拒绝且打印 R1010（前提自证）
#     C2 SSL_CERT_FILE=<测试 CA> ⇒ 必须成功      ← 修复本体（W55-C 判据）
#     C3 SSL_CERT_DIR=<目录>     ⇒ 必须成功
#     C4 SSL_CERT_FILE=<另一个 CA> ⇒ 必须拒绝    （证明真的验链，不是「有 env 就过」）
#     N1 负控（打桩 runtime.c：env 读取恒 NULL）⇒ C2 必须变红；还原后 sha256 对拍
#   边界：Windows 候选路径（Git/ProgramData）本机无法构造 ⇒ 只覆盖 env 两条 + Linux 回退；
#         Windows 侧真机复测由分支方（观音）执行。
set -u
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
PX="$ROOT/tools/px"
RT="$ROOT/runtime/runtime.c"
W="$(mktemp -d /tmp/m465_caenv.XXXXXX)"
RT_SHA_BEFORE=$(sha256sum "$RT" | cut -d' ' -f1)
SRV_PID=""
cleanup() {
    [ -n "$SRV_PID" ] && kill "$SRV_PID" 2>/dev/null
    [ -n "$SRV_PID" ] && wait "$SRV_PID" 2>/dev/null
    cp "$W/runtime.c.snap" "$RT" 2>/dev/null || true
    rm -rf "$W"
    # 缺陷 1063（CI run 47572182731 实测）：本门在 CI 里以 sudo 跑（C1–C4 要 unshare -m），
    #   不主动带走锁 ⇒ root 属主的 /tmp/.px_gate_lock 留在 sticky /tmp 里，
    #   普通用户删不掉 ⇒ 其后每一扇门 rc=2（该轮 92 门假红）。同 m324 口径：显式释放。
    #   `|| true`：EXIT trap 的最后一条命令状态会成为脚本退出码 —— 函数缺位时不许把门判红。
    { type px_gate_lock_release >/dev/null 2>&1 && px_gate_lock_release; } || true
}
trap cleanup EXIT INT TERM
PASS=0; FAIL=0
ok(){ echo "  ✅ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ❌ $1"; FAIL=$((FAIL+1)); }

echo "══ m465_ca_env · TLS CA 来源（W55-C）══"

cp "$RT" "$W/runtime.c.snap" || { echo "❌ runtime.c 快照失败"; exit 2; }
cp "$DIR/probe.px" "$W/probe.px"

# ── 前置：unshare -m（构造「系统 CA 全部不可用」的唯一可靠办法；不碰宿主 /etc）──
if ! unshare -m true 2>/dev/null; then
    echo "  ❌ 前置不成立：本机 unshare -m 不可用（需 CAP_SYS_ADMIN）⇒ C1–C4 无法构造"
    echo "     ⇒ 不跳过、不判绿：请以 root 运行（CI 用 sudo -E），否则缺陷未被验证。"
    exit 1
fi

# ── ① 证书：测试 CA + 叶子（SAN IP:127.0.0.1）+ 另一张无关 CA ──
( cd "$W" && openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.pem -days 3650 \
      -subj "/CN=M465 Test CA" -addext "basicConstraints=critical,CA:TRUE" 2>/dev/null ) || { echo "❌ CA 生成失败"; exit 2; }
( cd "$W" && openssl req -x509 -newkey rsa:2048 -nodes -keyout other.key -out other.pem -days 3650 \
      -subj "/CN=M465 Other CA" -addext "basicConstraints=critical,CA:TRUE" 2>/dev/null ) || { echo "❌ 另一 CA 生成失败"; exit 2; }
( cd "$W" && openssl req -newkey rsa:2048 -nodes -keyout srv.key -out srv.csr -subj "/CN=127.0.0.1" 2>/dev/null \
  && printf "subjectAltName=IP:127.0.0.1\nbasicConstraints=CA:FALSE\nextendedKeyUsage=serverAuth\n" > srv.ext \
  && openssl x509 -req -in srv.csr -CA ca.pem -CAkey ca.key -CAcreateserial -out srv.pem -days 3650 -extfile srv.ext 2>/dev/null ) \
  || { echo "❌ 叶子证书生成失败"; exit 2; }
mkdir -p "$W/cadir" && cp "$W/ca.pem" "$W/cadir/ca.pem"
[ -s "$W/srv.pem" ] && [ -s "$W/ca.pem" ] && [ -s "$W/cadir/ca.pem" ] && ok "证书就绪（CA / 叶子 SAN=IP:127.0.0.1 / cadir）" || bad "证书生成不完整"

# ── ② 探针 + 本地 TLS 服务端 ──
free_port() { local p=$1; while ss -ltn 2>/dev/null | grep -q ":$p "; do p=$((p+1)); done; echo $p; }
PORT=$(free_port 19971)
setsid openssl s_server -quiet -accept "$PORT" -cert "$W/srv.pem" -key "$W/srv.key" -www >/dev/null 2>&1 &
SRV_PID=$!
sleep 2
ss -ltn 2>/dev/null | grep -q ":$PORT " && ok "本地 TLS 服务端监听 :$PORT" || bad "TLS 服务端未监听"

build_probe() {   # 在 $W 里构建（产物 $W/build/probe）
    rm -rf "$W/build"
    ( cd "$W" && "$PX" build probe.px ) > "$W/build.log" 2>&1
}
build_probe || { echo "❌ 探针构建失败：$(tail -3 "$W/build.log" | tr '\n' ' ')"; exit 2; }
BIN="$W/build/probe"
[ -x "$BIN" ] || { echo "❌ 探针未生成 $BIN"; exit 2; }

run_plain() { env "$@" "$BIN" "$PORT" 2>&1; }                 # 不遮蔽系统 bundle
run_blank() { env "$@" unshare -m bash -c 'for f in /etc/pki/tls/certs/ca-bundle.crt /etc/ssl/certs/ca-certificates.crt /etc/ssl/cert.pem; do [ -e "$f" ] && mount --bind /dev/null "$f" 2>/dev/null; done; exec "$@"' _ "$BIN" "$PORT" 2>&1; }

# ── ③ 矩阵 ──
out_p1=$(run_plain PX_TLS_CA_FILE="$W/ca.pem")
out_p2=$(run_plain -u PX_TLS_CA_FILE)
out_c1=$(run_blank -u SSL_CERT_FILE -u SSL_CERT_DIR -u PX_TLS_CA_FILE)
# ⚠️ env 的 -u 必须排在变量赋值**之前**（GNU env：`env A=1 -u B cmd` ⇒ -u 被当成命令名）。
out_c2=$(run_blank -u PX_TLS_CA_FILE SSL_CERT_FILE="$W/ca.pem")
out_c3=$(run_blank -u PX_TLS_CA_FILE SSL_CERT_DIR="$W/cadir")
out_c4=$(run_blank -u PX_TLS_CA_FILE SSL_CERT_FILE="$W/other.pem")
for k in p1 p2 c1 c2 c3 c4; do eval "v=\$out_$k"; echo "$v" | tail -1 | sed "s/^/    ${k^^}| /"; done

ck(){ if echo "$2" | grep -q "$3"; then ok "$1"; else bad "$1（实际：$(echo "$2" | tail -1)）"; fi; }
ckn(){ if echo "$2" | grep -q "$3"; then bad "$1（实际：$(echo "$2" | tail -1)）"; else ok "$1"; fi; }

ck  "P1 PX_TLS_CA_FILE 仍生效"                       "$out_p1" "TLS_OK"
ckn "P2 无 CA 注入 ⇒ 拒绝（防不验证也判绿）"          "$out_p2" "TLS_OK"
ckn "C1 系统 bundle 全部遮蔽 ⇒ 拒绝"                  "$out_c1" "TLS_OK"
ck  "C1 前提自证：打印 R1010（确实走到了无 CA 分支）"  "$out_c1" "R1010"
ck  "C2 SSL_CERT_FILE ⇒ 成功（W55-C 判据）"           "$out_c2" "TLS_OK"
ck  "C3 SSL_CERT_DIR ⇒ 成功"                          "$out_c3" "TLS_OK"
ckn "C4 无关 CA ⇒ 拒绝（证明真验链）"                  "$out_c4" "TLS_OK"

# ── ④ 负控 N1：打桩（env 读取恒 NULL）⇒ C2 必须变红 ──
python3 - "$RT" <<'PY' || bad "N1 打桩失败（源码未改动）"
import sys
p = sys.argv[1]
s = open(p, encoding='utf-8').read()
old = 'const char* sf = getenv("SSL_CERT_FILE");'
new = 'const char* sf = (const char*)0; /* NEGCTL m465_ca_env */'
if old not in s:
    sys.exit(3)
open(p, 'w', encoding='utf-8').write(s.replace(old, new, 1))
PY
if grep -q 'NEGCTL m465_ca_env' "$RT"; then
    build_probe >/dev/null 2>&1
    out_n1=$(run_blank -u PX_TLS_CA_FILE SSL_CERT_FILE="$W/ca.pem")
    ckn "N1 负控：打桩后 SSL_CERT_FILE 失效 ⇒ C2 变红（判据有牙）" "$out_n1" "TLS_OK"
    cp "$W/runtime.c.snap" "$RT"
    [ "$(sha256sum "$RT" | cut -d' ' -f1)" = "$RT_SHA_BEFORE" ] && ok "N1 还原：runtime.c sha256 对拍一致" || bad "N1 还原失败（sha256 不一致）"
else
    bad "N1 打桩未落地（判据未验证）"
fi

grep -q 'NEGCTL' "$RT" && bad "NEGCTL 残留：runtime.c 仍含打桩标记" || ok "无 NEGCTL 残留"

echo "── m465_ca_env 结果：PASS=$PASS FAIL=$FAIL"
[ "$FAIL" = 0 ] && { echo "GATE-OK m465_ca_env"; exit 0; } || exit 1
