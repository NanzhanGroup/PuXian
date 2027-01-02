#!/usr/bin/env bash
# ============================================================
# m521_stream_opts —— http_get_stream 第 3 参 opts 可达（缺陷 1030 · M521）
# ------------------------------------------------------------
# 病史（修前 px 0.2.520 实测）：
#   bi_http_get_stream 第一行 `if (nargs != 2) px_error("R1002: http_get_stream 需要 (url, chunk_handler) 参数")`
#   ⇒ M37/M136 声明的 opts{retries,timeout_ms,proxy,decode_gzip} 永远不可达：传第 3 参即 R1002。
# 修法（12-06 立项口径 · M521 落地）：
#   · 允许 2 或 3 参；第 3 参 dict（非 dict/null ⇒ R1002）；2 参向后兼容。
#   · 真把 opts 接上线：timeout_ms → 明文连接 SO_RCVTIMEO/SO_SNDTIMEO；decode_gzip → 流式解压开关。
# 判据：
#   C1 3 参 opts{timeout_ms} 正常流式下载（修前必红：R1002）· C2 2 参回归 ·
#   C3a gzip 默认解压不变 · C3b decode_gzip=false ⇒ 原始压缩字节 ·
#   C4 timeout_ms=200 对慢响应（800ms）真的超时失败且未等满 ·
#   E1 4 参 ⇒ R1002 · E2 第 3 参非 dict ⇒ R1002 opts 需要字典 ·
#   S1 静态守卫（runtime.c 里 opt 判据在位 —— 修前件必红）。
# 用法：./examples/m521_stream_opts/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m521_stream_opts
TMP=$(mktemp -d /tmp/m521_stream.XXXXXX)
trap 'rm -rf "$TMP"; rm -rf "$ROOT/$D/build"' EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

# ── 端口选择：两道防线（修门自身竞态，判据不变）────────────────────────
#   2027-01-02 · CI run 53214448306（aarch64 job）实测：原 `$((20000 + RANDOM % 30000))` 裸选，
#   抽到 47232 —— 落在 Linux 临时端口区间（ip_local_port_range 默认 32768-60999）⇒ 与同机
#   出站连接抢号 ⇒ 运行时错误「http_serve: 绑定端口 47232 失败」⇒ 假红（非产品回归）。
#   同族 m521_ws_serve_host 2026-12-24 已按此修（同型 CI 假红），这里补齐。
#   ① 区间避开宿主 ephemeral 出站端口池（/proc/sys/net/ipv4/ip_local_port_range 下界）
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
PORT=$(pick_port)
rm -rf "$ROOT/$D/build"
if ( cd "$TMP" && "$PX" build "$ROOT/$D/stream_opts.px" > "$TMP/build.log" 2>&1 ); then
  ok "B1 构建 stream_opts"
else
  bad "B1 构建失败：$(tail -3 "$TMP/build.log" | tr '\n' ' ')"
  echo "════ PASS=$pass FAIL=$fail ════"; exit 1
fi

timeout 60 "$ROOT/$D/build/stream_opts" "$PORT" > "$TMP/out" 2>&1
RC=$?
sed 's/^/   /' "$TMP/out"
[ "$RC" = 0 ] && ok "R1 探针 rc=0" || bad "R1 探针 rc=$RC（tail: $(tail -1 "$TMP/out")）"

for c in C1 C2 C3a C3b C4; do
  if grep -qE "^${c} (true|True)" "$TMP/out"; then ok "$c 绿"; else bad "$c 红（$(grep -E "^${c} " "$TMP/out" | head -1)）"; fi
done

echo "── E1/E2 参数契约（修前 E1 之外的契约也要守住）──"
cat > "$TMP/e1.px" <<'PXEOF'
def on_chunk(c):
    return true
let r = http_get_stream("http://127.0.0.1:1/x", on_chunk, {}, {})
PXEOF
cat > "$TMP/e2.px" <<'PXEOF'
def on_chunk(c):
    return true
let r = http_get_stream("http://127.0.0.1:1/x", on_chunk, 42)
PXEOF
for e in e1 e2; do
  if ( cd "$TMP" && "$PX" build "$TMP/$e.px" > "$TMP/$e.build.log" 2>&1 ); then
    OUT=$(timeout 20 "$TMP/build/$e" 2>&1); ERC=$?
    if [ "$ERC" != 0 ] && grep -q 'R1002' <<< "$OUT"; then
      ok "$e 契约响亮 rc=$ERC"
    else
      bad "$e 应 R1002，实得 rc=$ERC out=[$(printf '%s' "$OUT" | tail -1)]"
    fi
  else
    bad "$e 构建失败：$(tail -2 "$TMP/$e.build.log" | tr '\n' ' ')"
  fi
done
grep -q 'opts 需要字典' <<< "$(timeout 20 "$TMP/build/e2" 2>&1)" && ok "E2 文案含 opts 需要字典" || bad "E2 文案缺 opts 需要字典"

echo "── 静态守卫（修前件必红）──"
grep -q 'http_get_stream 需要 (url, chunk_handler\[, opts\]) 参数' "$ROOT/runtime/runtime.c" \
  && ok "S1 runtime.c 三参契约在位" || bad "S1 runtime.c 缺三参契约"
grep -q 'if (nargs == 3 && args\[2\].type == PX_DICT)' "$ROOT/runtime/runtime.c" \
  && ok "S2 opts 走 args[2]" || bad "S2 opts 未走 args[2]"

echo
echo "════ PASS=$pass FAIL=$fail ════"
[ "$fail" -eq 0 ] && { echo "M521-STREAM-OPTS-OK"; exit 0; }
echo "M521-STREAM-OPTS-RED"; exit 1
