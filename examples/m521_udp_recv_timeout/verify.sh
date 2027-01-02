#!/usr/bin/env bash
# ============================================================
# m521_udp_recv_timeout —— udp_recv 第 3 参 opts{read_timeout_ms}（缺陷 1029 · M521）
# ------------------------------------------------------------
# 病史（修前 px 0.2.520 实测）：udp_recv(sock, maxlen) 只认 2 参（多传即 R1002），
#   裸 recvfrom 无包时永久阻塞；M464 的 udp_opt{read_timeout_ms} 是绕法。
# 修法：udp_recv(sock, maxlen[, opts]) —— opts{read_timeout_ms | timeout_ms} 用 poll 等读就绪；
#   超时 ⇒ null（旧语义不变）；2 参向后兼容。
# 判据：C1 无包 opts 超时 ⇒ null 且真等待 · C2 有包正常收（源地址保留）·
#       C3 timeout_ms 别名 · C4 2 参 + udp_opt 旧绕法不回归 ·
#       E1 非 dict opts ⇒ R1002 · S1 静态守卫（修前件必红）。
# 用法：./examples/m521_udp_recv_timeout/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m521_udp_recv_timeout
TMP=$(mktemp -d /tmp/m521_udptmo.XXXXXX)
trap 'rm -rf "$TMP"; rm -rf "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

# ── 端口选择：两道防线（修门自身竞态，判据不变）────────────────────────
#   2027-01-02 · 同族 m521_stream_opts / m539_stream_meta 在 CI 实测：原 `$((20000 + RANDOM % 30000))`
#   裸选会抽到 Linux 临时端口区间（ip_local_port_range 默认 32768-60999）⇒ 与同机出站连接抢号
#   ⇒ 偶发「绑定端口 … 失败」假红。① 区间避开 ephemeral 下界 · ② 先确认空闲再用（同 m521_ws_serve_host）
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
PORT=$(pick_port)
rm -rf "$ROOT/$D/build"
if ( cd "$TMP" && "$PX" build "$ROOT/$D/udp_tmo.px" > "$TMP/build.log" 2>&1 ); then
  ok "B1 构建 udp_tmo"
else
  bad "B1 构建失败：$(tail -3 "$TMP/build.log" | tr '\n' ' ')"
  echo "════ PASS=$pass FAIL=$fail ════"; exit 1
fi

timeout 60 "$ROOT/$D/build/udp_tmo" "$PORT" > "$TMP/out" 2>&1
RC=$?
sed 's/^/   /' "$TMP/out"
[ "$RC" = 0 ] && ok "R1 探针 rc=0" || bad "R1 探针 rc=$RC（tail: $(tail -1 "$TMP/out")）"
for c in C1 C2 C3 C4; do
  if grep -qE "^${c} (true|True)" "$TMP/out"; then ok "$c 绿"; else bad "$c 红（$(grep -E "^${c} " "$TMP/out" | head -1)）"; fi
done

echo "── E1 参数契约 ──"
cat > "$TMP/e1.px" <<'PXEOF'
let s = udp_open(18599)
let r = udp_recv(s, 64, 42)
PXEOF
if ( cd "$TMP" && "$PX" build "$TMP/e1.px" > "$TMP/e1.build.log" 2>&1 ); then
  OUT=$(timeout 20 "$TMP/build/e1" 2>&1); ERC=$?
  if [ "$ERC" != 0 ] && grep -q 'R1002' <<< "$OUT" && grep -q 'opts 需要 dict' <<< "$OUT"; then
    ok "E1 非 dict opts ⇒ R1002 opts 需要 dict"
  else
    bad "E1 应 R1002，实得 rc=$ERC out=[$(printf '%s' "$OUT" | tail -1)]"
  fi
else
  bad "E1 构建失败：$(tail -2 "$TMP/e1.build.log" | tr '\n' ' ')"
fi

echo "── 静态守卫（修前件必红）──"
grep -q 'udp_recv 需要 (sock, maxlen\[, opts\]) 参数' "$ROOT/runtime/runtime.c" \
  && ok "S1 runtime.c 三参契约在位" || bad "S1 runtime.c 缺三参契约"
grep -q 'udp_recv 的 opts 需要 dict{read_timeout_ms}' "$ROOT/runtime/runtime.c" \
  && ok "S2 opts 解析在位" || bad "S2 opts 解析缺失"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M521-UDP-RECV-TIMEOUT-OK"; exit 0; }
echo "M521-UDP-RECV-TIMEOUT-RED"; exit 1
