#!/usr/bin/env bash
# ============================================================
# m526_registry_bytes_concat —— 缺陷 1250：bytes_concat 收紧（D1121）后的 registry/mysql 收口
# ------------------------------------------------------------
# 病史（0.2.525 实测）：`import mysql` 后第一次 my_recv_n 就
#   `R1002: bytes_concat 的实参需要 bytes，实际是 string` ⇒ registry/mysql 包全挂。
# 定性：**D1121 是设计行为**（不再静默串化）；仓内 registry/mysql/0.2.0 与 0.1.0 的
#   proto.px:54 早已是 `bytes_concat(buf, bytes(r["data"]))`（commit 77dddfcc · 在 v0.2.522 内）
#   ⇒ 现网挂的是旧拷贝（晨曦侧 5 份 .px_modules/mysql）。本门把「仓内版能跑 + 不再回归」钉住。
#
# 判据：
#   S1 静态扫 registry/**/*.px：bytes_concat 的顶层实参无字面量（SCANNED≥300 · HITS=0）
#   S2 扫描器有牙（负控）：把一条 bytes_concat(buf, "x") 注入副本 ⇒ 必须 HIT=1 rc=1
#   S3 静态锚点：mysql 0.2.0 / 0.1.0 proto.px:54 是 bytes(r["data"]) 形式
#   T1 冒烟：本地 TCP 服务器发 "hello-mysql"(11B) → my_recv_n(fd,11) ⇒ GOT|11|hello-mysql|
#   N1 负控：proto 副本去掉 bytes(...) ⇒ 同一探针必须 R1002（判据不是恒绿）
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m526_registry_bytes_concat
W=$(mktemp -d /tmp/m526_regbc.XXXXXX)
SRV_PID=""
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }
cleanup() { [ -n "$SRV_PID" ] && kill -9 "$SRV_PID" 2>/dev/null; rm -rf "$W"; }
trap cleanup EXIT

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac
[ -d "$ROOT/registry" ] && ok "P1 registry 在" || { bad "P1 缺 registry"; exit 3; }

echo "── 静态扫（S1）──"
SCAN_OUT="$(python3 "$ROOT/$D/scan_bytes_concat.py" "$ROOT/registry" 2>&1)"; SCAN_RC=$?
echo "   $SCAN_OUT" | head -5
NFILES="$(printf '%s\n' "$SCAN_OUT" | sed -n 's/.*SCANNED_FILES=\([0-9]*\).*/\1/p' | head -1)"
NHITS="$(printf '%s\n' "$SCAN_OUT" | sed -n 's/.*HITS=\([0-9]*\).*/\1/p' | head -1)"
[ "${NFILES:-0}" -ge 300 ] && ok "S1a 扫描面 $NFILES 个 .px（≥300）" || bad "S1a 扫描面只 ${NFILES:-0} 个（提取器塌缩？）"
if [ "$SCAN_RC" = 0 ] && [ "${NHITS:-1}" = 0 ]; then ok "S1b registry 无 bytes_concat 字面量实参（HITS=0）"; else bad "S1b 有命中：$SCAN_OUT"; fi

echo "── 扫描器有牙（S2 负控）──"
mkdir -p "$W/scan/registry/x/0.1.0"
printf 'def f(a):\n    return bytes_concat(a, "lit")\n' > "$W/scan/registry/x/0.1.0/a.px"
SO2="$(python3 "$ROOT/$D/scan_bytes_concat.py" "$W/scan/registry" 2>&1)"; RC2=$?
if [ "$RC2" = 1 ] && grep -q 'HIT .*arg=\["lit"\]' <<< "$SO2"; then
    ok "S2 注入副本 bytes_concat(a, \"lit\") ⇒ HIT 且 rc=1"
else bad "S2 扫描器无牙 rc=$RC2 out=[$SO2]"; fi

echo "── 静态锚点（S3）──"
for ver in 0.2.0 0.1.0; do
    if grep -qF 'bytes_concat(buf, bytes(r["data"]))' "$ROOT/registry/mysql/$ver/proto.px"; then
        ok "S3 mysql/$ver proto.px 用 bytes(r[\"data\"])"
    else bad "S3 mysql/$ver proto.px 缺 bytes(r[\"data\"])"; fi
done

echo "── 冒烟（T1）──"
cat > "$W/srv.py" <<'PY'
import socket, sys
port = int(sys.argv[1])
s = socket.socket()
s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
s.bind(("127.0.0.1", port)); s.listen(5)
print("READY", flush=True)
for _ in range(2):
    c, _a = s.accept()
    c.sendall(b"hello-mysql")
    c.close()
s.close()
PY
PORT=18340
python3 "$W/srv.py" $PORT > "$W/srv.out" 2>&1 &
SRV_PID=$!
for i in $(seq 1 40); do grep -q READY "$W/srv.out" 2>/dev/null && break; sleep 0.1; done
grep -q READY "$W/srv.out" && ok "T0 TCP 服务器就绪（:$PORT）" || bad "T0 TCP 服务器未就绪"

OUT="$(M526R_PORT=$PORT timeout 20 "$PX" run "$D/probe.px" 2>&1)"; RC=$?
L="$(printf '%s\n' "$OUT" | tail -1)"
if [ "$RC" = 0 ] && [ "$L" = "GOT|11|hello-mysql|" ]; then ok "T1 my_recv_n(11) ⇒ GOT|11|hello-mysql|"; else bad "T1 rc=$RC out=[$L]"; fi

echo "── 负控（N1）：proto 副本去掉 bytes(...) ⇒ 必须 R1002 ──"
mkdir -p "$W/nc"
sed 's/bytes(r\["data"\])/r["data"]/' "$ROOT/registry/mysql/0.2.0/proto.px" > "$W/nc/proto.px"
if grep -qF 'bytes_concat(buf, r["data"])' "$W/nc/proto.px"; then
    sed 's#\.\./\.\./registry/mysql/0\.2\.0/proto\.px#./proto.px#' "$D/probe.px" > "$W/nc/probe.px"
    NOUT="$(M526R_PORT=$PORT timeout 20 "$PX" run "$W/nc/probe.px" 2>&1)"; NRC=$?
    if [ "$NRC" != 0 ] && grep -q 'R1002' <<< "$NOUT" && grep -q 'bytes_concat 的实参需要 bytes' <<< "$NOUT"; then
        ok "N1 去掉 bytes(...) ⇒ rc=$NRC 且 R1002（判据不是恒绿）"
    else bad "N1 负控不红 rc=$NRC out=[$(printf '%s\n' "$NOUT" | tail -1)]"; fi
else
    bad "N1 打桩失败（锚点失配）"
fi

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M526-REGISTRY-BYTES-CONCAT-OK"; exit 0; }
echo "M526-REGISTRY-BYTES-CONCAT-RED"; exit 1
