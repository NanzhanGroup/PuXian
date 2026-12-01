#!/bin/bash
# ============================================================
# imap955_run.sh —— 缺陷 955（M457）E1 判据执行体
#   配对：imap955_server.py（假 IMAP 端·四模式）+ imap955_client.px（registry/imap 0.3.0）
#   用法：imap955_run.sh [仓库根]
#   退出：0 全绿 / 1 有红（每条断言打印 want/got）
#   端口：服务端 --port 0 由内核分配 ⇒ 可并发、不撞端口
# 判据分组：
#   S1 明文 143 不回归（0.2.0 行为基线：LOGIN/LIST/SELECT/FETCH 全通 + 服务端记录明文登录）
#   S2 STARTTLS：升级成功 · 升级后**重新 CAPABILITY** · 明文阶段没有 LOGIN · body 逐字节可取
#   S3 implicit（993）：全程 TLS 登录成功
#   S4 verify 负控：自签名证书 + tls_verify=true ⇒ **必须响亮失败**，且服务端没收到 LOGIN
#   S5 服务端未通告 STARTTLS ⇒ 报错点名「未通告」（绝不许退回明文）
#   S6 广告了却拒绝 STARTTLS ⇒ 报错，且服务端没收到明文 LOGIN
#   S7 非法 tls 值 ⇒ 报错点名可接受值
# ============================================================
set -u
D=$(cd "$(dirname "$0")" && pwd)
REPO=${1:-$(cd "$D/../.." && pwd)}
OUT=${IMAP955_OUT:-$(mktemp -d "${TMPDIR:-/tmp}/m457-955-run.XXXXXX")}
PY=python3
pass=0; fail=0
ck() { if [ "$2" = "$3" ]; then echo "✅ $1"; pass=$((pass+1)); else echo "❌ $1（want [$3] got [$2]）"; fail=$((fail+1)); fi; }
jget() { $PY -c "import json,sys;d=json.load(open(sys.argv[1]));print(d.get(sys.argv[2]))" "$1" "$2" 2>/dev/null; }

rm -rf "$OUT"; mkdir -p "$OUT"
cd "$D" || exit 1
# 自签名证书（只在回环；verify=false 的正常用例 + verify=true 的负控用例共用）
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$OUT/key.pem" -out "$OUT/cert.pem" \
    -days 2 -subj "/CN=localhost" >/dev/null 2>&1 || { echo "❌ 证书生成失败"; exit 1; }

# 客户端：保持相对 import 结构（selfhost/assets → ../registry/imap/0.3.0）
#   IMAP955_LIB：覆盖被编译进去的库文件（负控用：只替换库副本，不动真树）
LIB=${IMAP955_LIB:-$REPO/registry/imap/0.3.0/imap.px}
SRC=$OUT/src; mkdir -p "$SRC/selfhost/assets" "$SRC/registry/imap/0.3.0"
cp "$D/imap955_client.px" "$SRC/selfhost/assets/"
cp "$LIB" "$SRC/registry/imap/0.3.0/"
( cd "$REPO" && ./tools/px build "$SRC/selfhost/assets/imap955_client.px" ) > "$OUT/build.log" 2>&1 \
    || { echo "❌ 客户端编译失败"; tail -5 "$OUT/build.log"; exit 1; }
BIN=$SRC/selfhost/assets/build/imap955_client
ck "前提：客户端编译成功" "$([ -x "$BIN" ] && echo yes || echo no)" yes

# run <tag> <server-mode> <client-mode>
run() {
    local tag=$1 smode=$2 cmode=$3
    local rj="$OUT/$tag.json" rl="$OUT/$tag.ready" out="$OUT/$tag.client.txt"
    $PY "$D/imap955_server.py" --port 0 --mode "$smode" \
        --cert "$OUT/cert.pem" --key "$OUT/key.pem" --out "$rj" > "$rl" 2>&1 &
    local spid=$!
    local port=""
    for i in $(seq 1 40); do
        port=$($PY -c "import sys;l=open(sys.argv[1]).readline().split();print(l[1] if len(l)>1 and l[0]=='READY' else '')" "$rl" 2>/dev/null)
        [ -n "$port" ] && break; sleep 0.15
    done
    if [ -z "$port" ]; then echo "❌ 前提：[$tag] 假端未就绪：$(head -2 "$rl")"; fail=$((fail+1)); return 1; fi
    timeout 90 "$BIN" 127.0.0.1 "$port" "$cmode" > "$out" 2>&1
    # 服务端单连接、20s accept 超时；这里再兜一层 watchdog（进程卡住就收掉）
    for i in $(seq 1 300); do kill -0 $spid 2>/dev/null || break; sleep 0.1; done
    kill $spid 2>/dev/null
    wait $spid 2>/dev/null
    echo "  [$tag] $(tail -1 "$out")"
    return 0
}

# ── S1 默认明文：不传 opts，行为与 0.2.0 一致（不回归）──
run s1 plain plain
ck "S1 明文默认 ok=true" "$(grep -c 'ok=true' "$OUT/s1.client.txt")" 1
ck "S1b 明文连接 tls=false（前提自证）" "$(grep -c 'tls=false' "$OUT/s1.client.txt")" 1
ck "S1c 服务端记录：确实走的明文（tls=false 且发生过明文 LOGIN）" \
   "$(jget "$OUT/s1.json" tls)/$(jget "$OUT/s1.json" plaintext_login)" "False/True"
ck "S1d LIST 三邮箱 + SELECT EXISTS=2" "$(grep -c 'boxes=3 exists=2' "$OUT/s1.client.txt")" 1
ck "S1e FETCH literal 逐字节可读（Subject + UTF-8 都在）" \
   "$(grep -c 'subj=1 utf8=1' "$OUT/s1.client.txt")" 1

# ── S2 STARTTLS（143 风格）──
run s2 starttls starttls
ck "S2 STARTTLS ok=true" "$(grep -c 'ok=true' "$OUT/s2.client.txt")" 1
ck "S2b 连接确实升级为 TLS（客户端 tls=true）" "$(grep -c 'tls=true' "$OUT/s2.client.txt")" 1
ck "S2c 服务端记录 upgraded=true" "$(jget "$OUT/s2.json" upgraded)" True
ck "S2d 走的是现代 TLS 版本" \
   "$(case "$(jget "$OUT/s2.json" tls_version)" in TLSv1.2|TLSv1.3) echo yes;; *) echo no;; esac)" yes
ck "S2e 升级后**重新 CAPABILITY**（RFC 3501）" "$(jget "$OUT/s2.json" cap_after_tls)" True
ck "S2f 明文阶段没有 LOGIN（没有先泄露凭据）" "$(jget "$OUT/s2.json" plaintext_login)" False
ck "S2g TLS 内 FETCH 仍逐字节可读" "$(grep -c 'subj=1 utf8=1' "$OUT/s2.client.txt")" 1

# ── S3 implicit TLS（993 风格）──
run s3 implicit implicit
ck "S3 implicit ok=true" "$(grep -c 'ok=true' "$OUT/s3.client.txt")" 1
ck "S3b 全程 TLS（服务端在 accept 后即完成握手）" "$(jget "$OUT/s3.json" tls)" True
ck "S3c 登录成功且没有明文阶段" "$(jget "$OUT/s3.json" plaintext_login)" False

# ── S4 负控 A：证书校验必须响亮（自签名 + verify=true）──
run s4 implicit-verify implicit-verify
ck "S4a implicit+verify 失败（ok=false）" "$(grep -c 'ok=false' "$OUT/s4.client.txt")" 1
ck "S4b 报错点名证书/校验（不是含糊的连不上）" "$(grep -c '证书' "$OUT/s4.client.txt")" 1
ck "S4c 握手失败后服务端没收到登录（没有降级行为）" "$(jget "$OUT/s4.json" logins)" 0
run s4b starttls starttls-verify
ck "S4d starttls+verify 失败（ok=false）" "$(grep -c 'ok=false' "$OUT/s4b.client.txt")" 1
ck "S4e 报错点名证书/校验" "$(grep -c '证书' "$OUT/s4b.client.txt")" 1
ck "S4f 明文阶段没有 LOGIN" "$(jget "$OUT/s4b.json" plaintext_login)" False
ck "S4g 服务端没收到任何登录" "$(jget "$OUT/s4b.json" logins)" 0

# ── S5 负控 B：服务端不广告 STARTTLS ⇒ 报错，不许退回明文 ──
run s5 plain starttls
ck "S5 未通告 ⇒ ok=false" "$(grep -c 'ok=false' "$OUT/s5.client.txt")" 1
ck "S5b 报错点名「未通告」" "$(grep -c '未通告' "$OUT/s5.client.txt")" 1
ck "S5c 服务端没收到明文 LOGIN" "$(jget "$OUT/s5.json" logins)" 0

# ── S6 负控 C：广告了却拒绝 STARTTLS ──
run s6 starttls-deny starttls
ck "S6 STARTTLS 被拒 ⇒ ok=false" "$(grep -c 'ok=false' "$OUT/s6.client.txt")" 1
ck "S6b 服务端没收到明文 LOGIN" "$(jget "$OUT/s6.json" logins)" 0

# ── S7 非法值 ──
run s7 plain bogus
ck "S7 非法 tls 值 ⇒ ok=false" "$(grep -c 'ok=false' "$OUT/s7.client.txt")" 1
ck "S7b 报错点名可接受值" "$(grep -c '只接受' "$OUT/s7.client.txt")" 1

echo "----------------------------------------"
echo "M457_IMAP_TLS pass=$pass fail=$fail"
[ "$fail" = 0 ] || exit 1
