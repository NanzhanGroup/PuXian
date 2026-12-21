#!/usr/bin/env bash
# ============================================================
# m529_hx_bigbody —— D1253：h2 / h3 响应体 16MiB 上限（静默截断）
# ------------------------------------------------------------
# 病史（晨曦 12-20 复现 · 0.2.525）：h2c 取 20MiB ⇒ 收到恰好 16MiB 就 END_STREAM（content-length 却写 20MiB）
#   ⇒ curl(92) PROTOCOL_ERROR。根因：runtime_h2.c H2_OUT_BODY_MAX=16MiB + h2_out_write 超限 return -1 +
#   runtime.c 静态文件 write 返回值未检查（丢块继续）+ h3 同款 H3_OUT_BODY_MAX。
# 修法（M529）：h2 → 流式（>=H2_OUT_FLUSH_AT 就 flush；窗口为 0 在连接上 pump 等 WINDOW_UPDATE，其余帧排队回放）；
#   h3 → 流式（body 超单消息上限就发 HEADERS + DATA 分块）；write 返回值检查；长度不符/失败 ⇒ RST_STREAM（响亮失败）。
# 判据：
#   S1 静态：H2_OUT_BODY_MAX / H3_OUT_BODY_MAX 已消失；H2_OUT_FLUSH_AT 在；h2_pump_window / h3_out_flush_stream 在
#   T1 h1.1 取 20MiB：完整 + md5 一致（对照基线）
#   T2 h2c 取 20MiB：200 + 20971520 字节 + md5 一致（data_size 全）
#   T3 h3  取 20MiB：200 + 20971520 字节 + md5 一致（多 DATA 帧读到 FIN）
#   T4 h2 小响应回归：/index.html 正常（流式改造不伤小响应）
#   T5 h2 窗口饿死：INITIAL_WINDOW_SIZE=0 且不给 WINDOW_UPDATE ⇒ 只发 HEADERS 无 DATA、无 END_STREAM、
#      超时后 RST_STREAM（不「发一半就 END_STREAM」）
#   NC1 负控（注入 16MiB 截断：超过 16MiB 就 RST_STREAM，模拟修前上限）⇒ T2 必红、h1.1 仍 200（服务活着）
#   NC2 前提自证：NC1 注入后 20MiB 只能拿到 ≤16MiB（扰动真的发生了）
# 用法：./examples/m529_hx_bigbody/verify.sh
# 退出码：0 = 绿，1 = 红，2 = 门自身前置自查失败。
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m529_hx_bigbody
RH2="$ROOT/runtime/runtime_h2.c"
RH3="$ROOT/runtime/runtime_h3.c"
W=$(mktemp -d /tmp/m529_bigbody.XXXXXX)
DOC=/tmp/m529_bigbody_docroot
BAK_H2="$W/runtime_h2.c.bak"
SRV_PID=""
pass=0; fail=0; skip=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }
skp() { echo "  ⏭ SKIP $1"; skip=$((skip+1)); }
N=20971520   # 20MiB

cleanup() {
    [ -n "$SRV_PID" ] && kill -9 "$SRV_PID" 2>/dev/null
    if [ -f "$BAK_H2" ]; then cp -f "$BAK_H2" "$RH2"; fi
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

echo "── 静态守卫 ──"
grep -q 'H2_OUT_BODY_MAX' "$RH2" && bad "S1a runtime_h2.c 仍有 H2_OUT_BODY_MAX（16MiB 整包上限没拆）" || ok "S1a runtime_h2.c 无 H2_OUT_BODY_MAX"
grep -q 'H3_OUT_BODY_MAX' "$RH3" && bad "S1b runtime_h3.c 仍有 H3_OUT_BODY_MAX" || ok "S1b runtime_h3.c 无 H3_OUT_BODY_MAX"
grep -q 'H2_OUT_FLUSH_AT' "$RH2" && ok "S1c runtime_h2.c 有 H2_OUT_FLUSH_AT（流式阈值）" || bad "S1c 缺 H2_OUT_FLUSH_AT"
grep -q 'h2_pump_window' "$RH2" && ok "S1d runtime_h2.c 有 h2_pump_window（窗口为 0 等 WINDOW_UPDATE）" || bad "S1d 缺 h2_pump_window"
grep -q 'h3_out_flush_stream' "$RH3" && ok "S1e runtime_h3.c 有 h3_out_flush_stream" || bad "S1e 缺 h3_out_flush_stream"
grep -q 'if (pout->write(pout, chunk, got) < 0) break;' "$ROOT/runtime/runtime.c" && ok "S1f runtime.c 静态文件 write 返回值已检查" || bad "S1f runtime.c 静态文件 write 返回值未检查"

echo "── 夹具：docroot 里 20MiB big.bin ──"
rm -rf "$DOC"; mkdir -p "$DOC"
python3 - "$DOC/big.bin" "$N" <<'PY'
import sys
p, n = sys.argv[1], int(sys.argv[2])
pat = bytes(range(256))
with open(p, 'wb') as f:
    f.write(pat * (n // 256 + 1))
    f.truncate(n)
PY
printf 'BIG-SMALL-OK\n' > "$DOC/index.html"
SRC_MD5="$(md5sum "$DOC/big.bin" | awk '{print $1}')"
SRC_SZ="$(stat -c %s "$DOC/big.bin")"
[ "$SRC_SZ" = "$N" ] && ok "夹具 big.bin = $N 字节（md5 $SRC_MD5）" || { bad "夹具大小 $SRC_SZ ≠ $N"; exit 3; }

port_free() { (exec 3<>/dev/tcp/127.0.0.1/"$1") 2>/dev/null && { exec 3>&-; return 1; } || return 0; }
for p in 18350 18352; do port_free $p || { bad "P1 端口 $p 被占"; exit 3; }; done

NO_QUIC=0
"$PX" build --print-plan "$D/srv.px" > "$W/plan.txt" 2>&1 || true
grep -q '^plan: no_quic=1' "$W/plan.txt" && NO_QUIC=1
echo "── 平台能力：no_quic=$NO_QUIC（1 ⇒ h3 族 SKIP，验 h1.1+h2c）──"

echo "── 编译 ──"
rm -rf "$ROOT/$D/build"
( cd "$ROOT" && PX_BUILD_FEATURES=1 "$PX" build "$D/srv.px" ) > "$W/build_srv.log" 2>&1 || true
[ -x "$ROOT/$D/build/srv" ] && ok "B1 srv 编译（h1+h2+h3）" || { bad "B1 srv 编译失败：$(tail -3 "$W/build_srv.log" | tr '\n' ' ')"; echo "M529-BIGBODY-RED"; exit 1; }
if [ "$NO_QUIC" = 1 ]; then
    skp "B2 cli_h3 编译（no_quic 平台）"
else
    ( cd "$ROOT" && "$PX" build "$D/cli_h3.px" ) > "$W/build_cli.log" 2>&1 || true
    [ -x "$ROOT/$D/build/cli_h3" ] && ok "B2 cli_h3 编译" || { bad "B2 cli_h3 编译失败：$(tail -3 "$W/build_cli.log" | tr '\n' ' ')"; echo "M529-BIGBODY-RED"; exit 1; }
fi

wait_listen() {   # $1=port
    local i
    for i in $(seq 1 60); do
        if [ "$(curl -s -m 2 -o /dev/null -w '%{http_code}' "http://127.0.0.1:$1/index.html" 2>/dev/null)" = 200 ]; then return 0; fi
        sleep 0.25
    done
    return 1
}
startsrv() {   # $1=port  $2=log
    M529_HTTP_PORT=$1 M529_DOCROOT="$DOC" PX_H2_PUMP_TIMEOUT_MS=1500 "$ROOT/$D/build/srv" > "$2" 2>&1 &
    SRV_PID=$!
    wait_listen $1
}

echo "── 起服务器（http 18350 / h3 18351）──"
if [ "$NO_QUIC" = 1 ]; then export M529_NO_H3=1; else unset M529_NO_H3 || true; fi
startsrv 18350 "$W/srv.log" || { bad "服务器未监听 18350"; tail -5 "$W/srv.log"; exit 1; }
ok "服务器就绪"

h11() { curl -s -m 60 "http://127.0.0.1:18350$1"; }
h2get() { local port=${3:-18350}; curl -s -m 120 --http2-prior-knowledge -o "$2" -w '%{http_version} %{http_code} %{size_download}' "http://127.0.0.1:$port$1"; }

echo "── T1 h1.1 取 20MiB（基线）──"
h11 /big.bin > "$W/h11.bin" 2>/dev/null
H11_MD5="$(md5sum "$W/h11.bin" | awk '{print $1}')"
[ "$H11_MD5" = "$SRC_MD5" ] && ok "T1 h1.1 20MiB 完整（md5 一致）" || bad "T1 h1.1 md5 不一致（$(stat -c %s "$W/h11.bin" 2>/dev/null || echo 0) 字节）"

echo "── T2 h2c 取 20MiB ──"
H2OUT="$(h2get /big.bin "$W/h2.bin" 2>"$W/h2.err")"; H2RC=$?
echo "   curl: rc=$H2RC out=[$H2OUT]"
H2_MD5="$(md5sum "$W/h2.bin" 2>/dev/null | awk '{print $1}')"
[ "$H2OUT" = "2 200 $N" ] && ok "T2a h2c 200 + HTTP/2 + 全 $N 字节" || bad "T2a h2c 实得 [$H2OUT] rc=$H2RC"
[ "$H2_MD5" = "$SRC_MD5" ] && ok "T2b h2c body md5 一致" || bad "T2b h2c md5 不一致（$(stat -c %s "$W/h2.bin" 2>/dev/null || echo 0) 字节）"

echo "── T4 h2 小响应回归 ──"
H2S="$(curl -s -m 10 --http2-prior-knowledge -w ' %{http_version} %{http_code}' "http://127.0.0.1:18350/index.html" 2>/dev/null | tr '\n' ' ' | sed 's/  */ /g')"
[ "$H2S" = "BIG-SMALL-OK 2 200" ] && ok "T4 h2 小响应正常（流式改造不伤小响应）" || bad "T4 实得 [$H2S]"

echo "── T5 h2 窗口饿死：不发 DATA、不 END_STREAM、超时 RST_STREAM ──"
STV="$(timeout 20 python3 "$D/starve_client.py" 18350 /big.bin 2>&1 | tail -1)"
echo "   $STV"
case "$STV" in
    "STARVE headers=1 data_bytes=0 rst="*" end_stream=0")
        RSTCODE="$(printf '%s' "$STV" | sed -n 's/.*rst=\([0-9-]*\).*/\1/p')"
        if [ "$RSTCODE" != "-1" ] && [ "$RSTCODE" != "0" ]; then ok "T5 饿死 ⇒ 无 DATA + 无 END_STREAM + RST_STREAM($RSTCODE)"
        else bad "T5 未见 RST_STREAM（rst=$RSTCODE）"; fi ;;
    *) bad "T5 实况不符：[$STV]" ;;
esac

if [ "$NO_QUIC" = 1 ]; then
    skp "T3 h3 20MiB（no_quic 平台；h3 流式面由静态守卫 + CI 的 x86 轨覆盖）"
else
    echo "── T3 h3 取 20MiB（多 DATA 帧 + FIN）──"
    M529_HTTP_PORT=18350 "$ROOT/$D/build/cli_h3" > "$W/h3.out" 2>&1
    sed 's/^/   /' "$W/h3.out"
    grep -q "^H3 200 $N $SRC_MD5$" "$W/h3.out" && ok "T3 h3 200 + $N 字节 + md5 一致" || bad "T3 h3 实得 [$(cat "$W/h3.out" | tr '\n' ' ')]"
fi

kill -9 "$SRV_PID" 2>/dev/null; SRV_PID=""
sleep 0.3

echo "── NC 负控：注入 16MiB 截断（>16MiB 即 RST_STREAM，模拟修前上限）⇒ T2 必红 ──"
cp -f "$RH2" "$BAK_H2"
python3 - "$RH2" <<'PY'
import io, sys
p = sys.argv[1]
s = io.open(p, encoding='utf-8').read()
anchor = '    if (st->o_blen - st->o_off >= H2_OUT_FLUSH_AT && st->hc) {'
inj = '    if ((long long)st->o_sent + (st->o_blen - st->o_off) > (16LL << 20)) { h2_stream_rst(st->hc, st, 0x2); return -1; }   /* M529-NC */\n'
if s.count(anchor) != 1:
    sys.stderr.write('NC anchor 不唯一: %d\n' % s.count(anchor)); sys.exit(3)
io.open(p, 'w', encoding='utf-8').write(s.replace(anchor, inj + anchor))
PY
if [ $? -ne 0 ]; then
    bad "NC 打桩失败（锚点失配）"
else
    rm -rf "$ROOT/$D/build"
    ( cd "$ROOT" && PX_BUILD_FEATURES=1 "$PX" build "$D/srv.px" ) > "$W/build_nc.log" 2>&1 || true
    if [ -x "$ROOT/$D/build/srv" ]; then
        export M529_NO_H3=1
        startsrv 18352 "$W/srv_nc.log" || bad "NC 负控服务器未监听"
        NCOUT="$(h2get /big.bin "$W/h2_nc.bin" 18352 2>"$W/h2nc.err")"; NCRC=$?
        NCMD5="$(md5sum "$W/h2_nc.bin" 2>/dev/null | awk '{print $1}')"
        NCSZ="$(stat -c %s "$W/h2_nc.bin" 2>/dev/null || echo 0)"
        echo "   NC curl: rc=$NCRC out=[$NCOUT] size=$NCSZ"
        # 前提自证：截断真的发生了（≤16MiB 且不是完整 md5）
        if [ "$NCSZ" -le 16777216 ] && [ "$NCMD5" != "$SRC_MD5" ]; then
            ok "NC2 前提自证：截断发生（拿到 $NCSZ 字节 ≠ $N）"
        else
            bad "NC2 前提未成立（拿到 $NCSZ 字节，md5=$NCMD5）—— 负控是空操作"
        fi
        if [ "$NCOUT" = "2 200 $N" ] && [ "$NCMD5" = "$SRC_MD5" ]; then
            bad "NC1 注入 16MiB 截断后 T2 仍绿 —— 判据无牙"
        else
            ok "NC1 注入 16MiB 截断后 T2 红（out=[$NCOUT] rc=$NCRC）"
        fi
        NC11="$(curl -s -m 10 -o /dev/null -w '%{http_code}' "http://127.0.0.1:18352/index.html" 2>/dev/null)"
        [ "$NC11" = "200" ] && ok "NC1b 负控下 h1.1 仍 200（服务活着，红不是崩了）" || bad "NC1b 负控下 h1.1 也坏（$NC11）"
        kill -9 "$SRV_PID" 2>/dev/null; SRV_PID=""
    else
        bad "NC 负控重编失败：$(tail -2 "$W/build_nc.log" | tr '\n' ' ')"
    fi
fi
cp -f "$BAK_H2" "$RH2"
if cmp -s "$BAK_H2" "$RH2"; then ok "NC3 源码逐字节还原（cmp）"; else bad "NC3 还原失败"; fi

echo
echo "════ PASS=$pass FAIL=$fail SKIP=$skip ════"
[ "$fail" -eq 0 ] && { echo "M529-BIGBODY-OK"; exit 0; }
echo "M529-BIGBODY-RED"; exit 1
