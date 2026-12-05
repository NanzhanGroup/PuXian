#!/usr/bin/env bash
# m464_udp_ex（缺陷 1059 · 观音 W56）· UDP 超时与分类接收
#   用法：bash examples/m464_udp_ex/verify.sh
#   病史（pxfd 真机 · Windows 10 19045 / SDK 0.3.16，Linux 同款复现）：
#     udp_recv(sock,maxlen) 是裸 recvfrom —— 打黑洞 192.0.2.1 永久阻塞；
#     没有 udp_opt / udp_recv_ex，TCP 侧 M149 早有 tcp_opt({read_timeout_ms}) / tcp_recv_ex。
#     fd_wait 绕法能等，但「超时 / EOF / 出错」三者仍不可分，且 fd_wait 与 recv 之间有竞态。
#   本门判据（详见 equiv.px 头注释）：C1 opts 回读 · C2 超时分类 + 前提自证 ·
#     C3 源地址保留 · C4 DGRAM n==0 不是 EOF · C5 旧 udp_recv 语义不变 · C6 清零超时。
#   解释轨不覆盖：UDP 族不在 Mini 子集（ibuiltin.px 从未有 udp_open/udp_recv），这是既有边界。
set -u
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
DIR="$(cd "$(dirname "$0")" && pwd)"
ROOT="$(cd "$DIR/../.." && pwd)"
PX="$ROOT/tools/px"
W="$(mktemp -d /tmp/m464_udpex.XXXXXX)"
trap 'rm -rf "$W"; rm -rf "$DIR/build"' EXIT
PASS=0; FAIL=0
ok(){ echo "  ✅ $1"; PASS=$((PASS+1)); }
bad(){ echo "  ❌ $1"; FAIL=$((FAIL+1)); }

echo "══ m464_udp_ex · udp_opt / udp_recv_ex（缺陷 1059）══"

# ── ① VM 轨（px build 默认）──
rm -rf "$DIR/build"
if ( cd "$W" && "$PX" build "$DIR/equiv.px" > "$W/vm_build.log" 2>&1 ); then
  if "$DIR/build/equiv" > "$W/vm.log" 2>&1 && grep -q "fail=0" "$W/vm.log"; then
    ok "VM 轨 $(grep -o 'cases=[0-9]* fail=0' "$W/vm.log" | tail -1)"
  else
    bad "VM 轨运行（$(tail -2 "$W/vm.log" 2>/dev/null | tr '\n' ' ')）"
  fi
else
  bad "VM 轨构建（$(tail -3 "$W/vm_build.log" 2>/dev/null | tr '\n' ' ')）"
fi

# ── ② C 轨 ──
rm -rf "$DIR/build"
if ( cd "$W" && PX_BUILD_ENGINE=c "$PX" build "$DIR/equiv.px" > "$W/c_build.log" 2>&1 ); then
  if "$DIR/build/equiv" > "$W/c.log" 2>&1 && grep -q "fail=0" "$W/c.log"; then
    ok "C 轨 $(grep -o 'cases=[0-9]* fail=0' "$W/c.log" | tail -1)"
  else
    bad "C 轨运行（$(tail -2 "$W/c.log" 2>/dev/null | tr '\n' ' ')）"
  fi
else
  bad "C 轨构建（$(tail -3 "$W/c_build.log" 2>/dev/null | tr '\n' ' ')）"
fi

# ── ③ 负控：把 C2 的超时期望翻成 false ⇒ 必须红，且红的正是 C2 ──
rm -rf "$DIR/build"
if ( cd "$W" && "$PX" build "$DIR/equiv.px" > /dev/null 2>&1 ); then
  if "$DIR/build/equiv" --neg > "$W/neg.log" 2>&1; then
    bad "负控未红（篡改超时期望后仍 rc=0 ⇒ 判据没牙）"
  else
    if grep -q "FAIL C2 timeout=" "$W/neg.log"; then
      ok "负控判红（FAIL C2 timeout=）"
    else
      bad "负控判红但不是 C2（$(tail -2 "$W/neg.log" 2>/dev/null | tr '\n' ' ')）"
    fi
  fi
else
  bad "负控构建"
fi

# ── ④ udp_serve opts：多次超时后服务仍 echo ──
rm -rf "$DIR/build"
if ( cd "$W" && PX_BUILD_ENGINE=c "$PX" build "$DIR/serve.px" > "$W/s_build.log" 2>&1 ); then
  if timeout 20 "$DIR/build/serve" > "$W/s.log" 2>&1 && grep -q "SERVE-DONE" "$W/s.log"; then
    if grep -q "R1 ok=true data=echo:a" "$W/s.log" && grep -q "R2 ok=true data=echo:b" "$W/s.log"; then
      ok "udp_serve opts：静默 1s（≥4 次 200ms 超时）后仍 echo"
    else
      bad "udp_serve opts echo 不正确（$(grep -E '^R1|^R2' "$W/s.log" | tr '\n' ' ')）"
    fi
  else
    bad "udp_serve opts 装置失败（rc=$? $(tail -2 "$W/s.log" 2>/dev/null | tr '\n' ' ')）"
  fi
else
  bad "udp_serve 装置构建（$(tail -3 "$W/s_build.log" 2>/dev/null | tr '\n' ' ')）"
fi

echo "══ 汇总：pass=$PASS fail=$FAIL ══"
[ "$FAIL" -eq 0 ] && exit 0 || exit 1
