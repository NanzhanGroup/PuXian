#!/usr/bin/env bash
# ============================================================
# m526_http_target —— 缺陷 1251：h2/h3 桥的 req 没有 "target" 键（h1.1 有）
# ------------------------------------------------------------
# 病史：h1.1 三处 px_dict_set(req, "target") 给「原始未解码 path（? 截断）」；
#   h2（runtime_h2.c:980）/ h3（runtime_h3.c:819）只给 req["path"]（已解码）⇒
#   进 px_http_dispatch_hx 后从不设 target。依赖 req["target"] 的代码在 CF 回源 h2 上
#   回落 "/"（跳转丢 path / REQUEST_URI 变 "/?q=1"）。
# 修法：px_http_dispatch_hx 在 URL 解码之前（tbuf 的 *q=0 之后）设
#   px_dict_set(req, "target", px_str(tbuf)) —— 与 h1.1 同义。
#
# 判据（同一服务端三栈：h1.1 / h2c prior-knowledge / h3）：
#   T1 h1.1 /target%2Fseg?x=1 ⇒ body "target=/target%2Fseg"（%2F 未解码、? 截断）
#   T2 h1.1 /target/q?x=1     ⇒ body "target=/target/q"
#   T3 h2   /target%2Fseg?x=1 ⇒ body 同 T1 且 http_version=2
#   T4 h2   /target/q?x=1     ⇒ body 同 T2
#   T5 h3   /target%2Fseg?x=1 ⇒ 200 body 同 T1
#   T6 h3   /target/q?x=1     ⇒ 200 body 同 T2
#   N1 负控（撤掉那行 target 赋值 · 重编 srv · 重起）：h2 必须不再给 target（body 不匹配
#      / 非 200），而 h1.1 仍 200 同值（服务活着 —— 红不是崩了）。跑完源逐字节还原 + cmp。
#   S1 静态：runtime.c 的 hx 桥有那行 px_dict_set(req, "target", px_str(tbuf))。
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m526_http_target
RT="$ROOT/runtime/runtime.c"
W=$(mktemp -d /tmp/m526_target.XXXXXX)
BAK="$W/runtime.c.bak"
SRV_PID=""
pass=0; fail=0; skip=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }
skp() { echo "  ⏭ SKIP $1"; skip=$((skip+1)); }

cleanup() {
    [ -n "$SRV_PID" ] && kill -9 "$SRV_PID" 2>/dev/null
    if [ -f "$BAK" ]; then cp -f "$BAK" "$RT"; fi
    rm -rf "$ROOT/$D/build" "$W"
}
trap cleanup EXIT

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac
CV="$(curl --version 2>/dev/null)"
case "$CV" in
    *nghttp2*) ok "P1 curl 含 nghttp2（h2 客户端）" ;;
    *) bad "P1 本机 curl 无 nghttp2"; exit 3 ;;
esac

port_free() { (exec 3<>/dev/tcp/127.0.0.1/"$1") 2>/dev/null && { exec 3>&-; return 1; } || return 0; }
for p in 18330 18332; do port_free $p || { bad "P1 端口 $p 被占"; exit 3; }; done

# ── 平台能力：no_quic（aarch64 等无 QUIC 预置库的宿主自动 --no-quic）──
#   m180 口径：--no-quic 二进制 + opts.http3 ⇒ R1002 响亮退出（aarch64 CI run 50575138799 实测）。
#   no_quic 平台只验 h1.1 + h2c（h2/h3 共用 px_http_dispatch_hx，target 赋值同一处）；
#   h3 族（B2/T5/T6）显式 SKIP 并计数，不静默免检。
NO_QUIC=0
"$PX" build --print-plan "$D/srv.px" > "$W/plan.txt" 2>&1 || true
grep -q '^plan: no_quic=1' "$W/plan.txt" && NO_QUIC=1
[ -n "${M526T_FORCE_NO_QUIC:-}" ] && NO_QUIC=1   # 自测钩子：x86 上模拟 no_quic 平台
SRVPREFIX=()
[ "$NO_QUIC" = 1 ] && SRVPREFIX=(env M526T_NO_H3=1)
echo "── 平台能力：no_quic=$NO_QUIC（1 ⇒ h3 族 SKIP，验 h1.1+h2c）──"

echo "── 静态守卫 ──"
grep -qF 'px_dict_set(req, "target", px_str(tbuf));' "$RT" && ok "S1 runtime.c hx 桥设 target" || bad "S1 缺 target 赋值行"

echo "── 编译（VM 轨）──"
rm -rf "$ROOT/$D/build"
if ( cd "$ROOT" && PX_BUILD_FEATURES=1 "$PX" build "$D/srv.px" ) > "$W/build_srv.log" 2>&1 && [ -x "$ROOT/$D/build/srv" ]; then
    ok "B1 srv 编译（h1+h2+h3）"
else
    bad "B1 srv 编译失败：$(tail -2 "$W/build_srv.log" | tr '\n' ' ')"; echo "M526-HTTP-TARGET-RED"; exit 1
fi
if [ "$NO_QUIC" = 1 ]; then
    skp "B2 cli_h3 编译（no_quic 平台：c/ngtcp2 桥缺席）"
else
if ( cd "$ROOT" && "$PX" build "$D/cli_h3.px" ) > "$W/build_cli.log" 2>&1 && [ -x "$ROOT/$D/build/cli_h3" ]; then
    ok "B2 cli_h3 编译"
else
    bad "B2 cli_h3 编译失败：$(tail -2 "$W/build_cli.log" | tr '\n' ' ')"; echo "M526-HTTP-TARGET-RED"; exit 1
fi
fi

h1_body() { curl -s -m 5 --path-as-is "http://127.0.0.1:$1$2"; }
h2_body() { curl -s -m 5 --http2-prior-knowledge --path-as-is "http://127.0.0.1:$1$2"; }
h2_code() { curl -s -m 5 --http2-prior-knowledge --path-as-is -o /dev/null -w '%{http_code}' "http://127.0.0.1:$1$2"; }

wait_listen() {   # $1=port
    local i
    for i in $(seq 1 60); do
        if [ "$(curl -s -m 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$1/target/x")" = 200 ]; then return 0; fi
        sleep 0.25
    done
    return 1
}

echo "── 正控：三栈同值 ──"
M526T_HTTP_PORT=18330 "${SRVPREFIX[@]}" "$ROOT/$D/build/srv" > "$W/srv.log" 2>&1 &
SRV_PID=$!
wait_listen 18330 || { bad "服务器未监听 18330"; tail -5 "$W/srv.log"; exit 1; }
if [ "$NO_QUIC" = 1 ]; then
    ok "服务器就绪（h1 18330 · no_quic：无 h3）"
    skp "HTTP/3 listener（no_quic 平台）"
else
    ok "服务器就绪（h1 18330 / h3 18331）"
    grep -q 'HTTP/3 listening udp/18331' "$W/srv.log" && ok "HTTP/3 listener 在位" || bad "HTTP/3 listener 未见"
fi

B="$(h1_body 18330 '/target%2Fseg?x=1')"
[ "$B" = "target=/target%2Fseg" ] && ok "T1 h1.1 %2F 未解码 + ? 截断" || bad "T1 h1.1 实得 [$B]"
B="$(h1_body 18330 '/target/q?x=1')"
[ "$B" = "target=/target/q" ] && ok "T2 h1.1 query 截断" || bad "T2 h1.1 实得 [$B]"

H2V="$(curl -s -m 5 --http2-prior-knowledge --path-as-is -w '|%{http_version}' "http://127.0.0.1:18330/target%2Fseg?x=1")"
[ "$H2V" = "target=/target%2Fseg|2" ] && ok "T3 h2 %2F 未解码 + 版本 2" || bad "T3 h2 实得 [$H2V]"
B="$(h2_body 18330 '/target/q?x=1')"
[ "$B" = "target=/target/q" ] && ok "T4 h2 query 截断" || bad "T4 h2 实得 [$B]"

if [ "$NO_QUIC" = 1 ]; then
    skp "T5/T6 h3（no_quic 平台；h3/h2 共用 px_http_dispatch_hx，T3/T4 已覆盖同一条赋值）"
else
"$ROOT/$D/build/cli_h3" > "$W/h3.out" 2>&1
sed 's/^/   h3 /' "$W/h3.out"
grep -q '^H3 /target%2Fseg?x=1 200 target=/target%2Fseg$' "$W/h3.out" && ok "T5 h3 %2F 未解码" || bad "T5 h3 缺期望行"
grep -q '^H3 /target/q?x=1 200 target=/target/q$' "$W/h3.out" && ok "T6 h3 query 截断" || bad "T6 h3 缺期望行"
fi

kill -9 "$SRV_PID" 2>/dev/null; SRV_PID=""
sleep 0.3

echo "── 负控 N1：撤掉 target 赋值行 ⇒ h2 必须红、h1.1 仍活 ──"
cp -f "$RT" "$BAK"
python3 - "$RT" <<'PY'
import io, sys
p = sys.argv[1]
s = io.open(p, encoding='utf-8').read()
line = '    px_dict_set(req, "target", px_str(tbuf));\n'
if s.count(line) != 1:
    sys.stderr.write('锚点不唯一: %d\n' % s.count(line)); sys.exit(3)
io.open(p, 'w', encoding='utf-8').write(s.replace(line, ''))
PY
if [ $? -ne 0 ]; then bad "N1 打桩失败（锚点失配）"; else
    rm -rf "$ROOT/$D/build"
    if ( cd "$ROOT" && PX_BUILD_FEATURES=1 "$PX" build "$D/srv.px" ) > "$W/build_nc.log" 2>&1 && [ -x "$ROOT/$D/build/srv" ]; then
        M526T_HTTP_PORT=18332 "${SRVPREFIX[@]}" "$ROOT/$D/build/srv" > "$W/srv_nc.log" 2>&1 &
        SRV_PID=$!
        wait_listen 18332 || { bad "N1 负控服务器未监听"; }
        NCH2="$(h2_body 18332 '/target%2Fseg?x=1')"
        NCCODE="$(h2_code 18332 '/target%2Fseg?x=1')"
        NCH1="$(h1_body 18332 '/target%2Fseg?x=1')"
        if [ "$NCH2" != "target=/target%2Fseg" ] && [ "$NCCODE" != 200 ]; then
            ok "N1a 撤行后 h2 不再给 target（code=$NCCODE body=[${NCH2:0:60}]）"
        else
            bad "N1a 撤行后 h2 仍对（code=$NCCODE body=[$NCH2]）—— 判据无牙"
        fi
        [ "$NCH1" = "target=/target%2Fseg" ] && ok "N1b 撤行后 h1.1 仍对（服务活着，红不是崩了）" || bad "N1b h1.1 也坏了 [$NCH1]"
        kill -9 "$SRV_PID" 2>/dev/null; SRV_PID=""
    else
        bad "N1 负控重编失败：$(tail -2 "$W/build_nc.log" | tr '\n' ' ')"
    fi
fi
cp -f "$BAK" "$RT"
if cmp -s "$BAK" "$RT"; then ok "N1c 源码逐字节还原（cmp）"; else bad "N1c 还原失败"; fi

echo
echo "════ PASS=$pass FAIL=$fail SKIP=$skip ════"
[ "$fail" -eq 0 ] && { echo "M526-HTTP-TARGET-OK"; exit 0; }
echo "M526-HTTP-TARGET-RED"; exit 1
