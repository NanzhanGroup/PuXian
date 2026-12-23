#!/usr/bin/env bash
# ============================================================
# m521_ws_serve_host —— ws_serve opts{host}（缺陷 1026 · M521）
# ------------------------------------------------------------
# 病史（修前 px 0.2.520 实测）：ws_serve 只有 opts{heartbeat}；bind 恒 INADDR_ANY
#   ⇒ 语言层表达不出「只监听回环」（http_serve 自 M115 已有 opts{host}）。
# 修法：ws_serve opts 加 host（IPv4 字面量 / localhost / 0.0.0.0；非法 ⇒ R1002），与 http_serve 同形。
# 判据（读 /proc/net/tcp 的 LISTEN 本地地址）：
#   T1 host=127.0.0.1 ⇒ 0100007F:<port> · T2 host=localhost ⇒ 0100007F · 
#   T3 无 host（回归）⇒ 00000000 · T4 host=0.0.0.0 ⇒ 00000000 ·
#   E1 host=999.1.1.1 ⇒ R1002 非法 host · S1 静态守卫（修前件必红）。
# 用法：./examples/m521_ws_serve_host/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m521_ws_serve_host
TMP=$(mktemp -d /tmp/m521_wshost.XXXXXX)
trap 'rm -rf "$TMP"; rm -rf "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

rm -rf "$ROOT/$D/build"
if ( cd "$TMP" && "$PX" build "$ROOT/$D/ws_host.px" > "$TMP/build.log" 2>&1 ); then
  ok "B1 构建 ws_host"
else
  bad "B1 构建失败：$(tail -3 "$TMP/build.log" | tr '\n' ' ')"
  echo "════ PASS=$pass FAIL=$fail ════"; exit 1
fi

listen_addr() {   # <port> → 本地地址（如 0100007F:4846）；无监听则空
  local port=$1 hex
  hex=$(printf '%04X' "$port")
  awk -v s=":$hex" 'substr($2, length($2)-4) == s && $4 == "0A" {print $2; exit}' /proc/net/tcp
}

# ── 端口选择：两道防线（修门自身竞态，判据不变）────────────────────────
#   2026-12-24 · CI run 51420898412（aarch64 job）实测：原 `$((20000 + RANDOM % 30000))` 裸选，
#   T4_host_any 撞上已占用端口 ⇒ 运行时错误「ws_serve: 绑定端口 … 失败」（协程隔离终止）
#   ⇒ 监听地址读空 ⇒ 假红。根因 = 门自己的端口竞态，不是产品回归。
#   ① 区间避开宿主 ephemeral 出站端口池（/proc/sys/net/ipv4/ip_local_port_range 下界，一般 32768）
#   ② 先确认空闲再用（无 LISTEN、无 TIME_WAIT；无 ss 时退化为纯随机，不阻断）
EPHEM_LO=$(awk '{print $1}' /proc/sys/net/ipv4/ip_local_port_range 2>/dev/null || echo 32768)
case "$EPHEM_LO" in ''|*[!0-9]*) EPHEM_LO=32768 ;; esac
PORT_HI=$(( EPHEM_LO - 1 ))
[ "$PORT_HI" -gt 32767 ] && PORT_HI=32767
[ "$PORT_HI" -lt 21000 ] && PORT_HI=21000
PORT_SPAN=$(( PORT_HI - 20000 + 1 ))
port_free() {   # $1=port ⇒ 0=空闲
  command -v ss >/dev/null 2>&1 || return 0
  grep -q . <<< "$(ss -H -ltn "sport = :$1" 2>/dev/null)" && return 1
  grep -q . <<< "$(ss -H -tan "sport = :$1" 2>/dev/null)" && return 1
  return 0
}
pick_port() {
  local p n=0
  while [ "$n" -lt 50 ]; do
    p=$((20000 + RANDOM % PORT_SPAN))
    port_free "$p" && { printf '%s\n' "$p"; return 0; }
    n=$((n+1))
  done
  printf '%s\n' "$((20000 + RANDOM % PORT_SPAN))"
}

try_mode() {  # <名字> <mode> <期望地址前缀 0100007F|00000000>
  local name=$1 mode=$2 want=$3 port got
  port=$(pick_port)
  timeout 8 "$ROOT/$D/build/ws_host" "$port" "$mode" > "$TMP/srv_$name.log" 2>&1 &
  local spid=$!
  got=""
  for i in $(seq 1 50); do
    got=$(listen_addr "$port")
    [ -n "$got" ] && break
    sleep 0.1
  done
  kill "$spid" 2>/dev/null; wait "$spid" 2>/dev/null
  local hex; hex=$(printf '%04X' "$port")
  if [ -n "$got" ] && [ "${got%%:*}" = "$want" ]; then
    ok "$name 监听地址 = $got（期望 $want:$hex）"
  else
    bad "$name 监听地址 = [${got:-空}]（期望 $want:$hex）$(tail -3 "$TMP/srv_$name.log" 2>/dev/null | tr '\n' ' ')"
  fi
}

try_mode T1_host_loopback  "127.0.0.1" "0100007F"
try_mode T2_host_localhost "localhost" "0100007F"
try_mode T3_default        "default"   "00000000"
try_mode T4_host_any       "0.0.0.0"   "00000000"

echo "── E1 非法 host ──"
OUT=$(timeout 15 "$ROOT/$D/build/ws_host" 18593 "999.1.1.1" 2>&1); ERC=$?
if [ "$ERC" != 0 ] && grep -q '非法 host' <<< "$OUT"; then
  ok "E1 非法 host ⇒ rc=$ERC + 非法 host"
else
  bad "E1 非法 host 应响亮 rc≠0，实得 rc=$ERC out=[$(printf '%s' "$OUT" | tail -1)]"
fi

echo "── 静态守卫（修前件必红）──"
grep -q 'ws_serve: 非法 host' "$ROOT/runtime/runtime_ws.c" \
  && ok "S1 runtime_ws.c 含 host 解析" || bad "S1 runtime_ws.c 缺 host 解析"
grep -q 'ws_serve 的 opts 需要字典' "$ROOT/runtime/runtime_ws.c" \
  && ok "S2 opts 校验在位" || bad "S2 opts 校验缺失"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M521-WS-SERVE-HOST-OK"; exit 0; }
echo "M521-WS-SERVE-HOST-RED"; exit 1
