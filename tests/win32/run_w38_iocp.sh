#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w38_iocp.sh —— W38：epoll 后端分派 + IOCP 后端（B1+B2a）
# ------------------------------------------------------------
# 背景（docs/IOCP_DESIGN.md §4）：
#   4 节的 poll 后端每次 epoll_wait 都把登记表重建成 WSAPoll 数组并整体重扫，
#   真机实测 p99 随并发近线性爬（c=100/300/700 → 23.6/77.6/192 ms）而 p50 恒定。
#   W38 在垫片内部加 IOCP 后端：完成包取走即入「预读缓冲」，epoll_wait 观察
#   「缓冲非空 ⇒ EPOLLIN」（真 LT），上层 recv 先吃缓冲、吃空才补投（背压），
#   关闭前 CancelIoEx。**调用点零改动**，开关 PX_WIN_IO=poll(默认)|iocp。
#
# 判据（缺一不可）：
#   ① 正控 poll：10 连接 × 5 keep-alive 请求 → 50/50 成功（回归：默认档不许坏）
#   ② 正控 iocp：同用例 → 50/50 成功（证明 IOCP 后端语义等价）
#   ③ 负控 iocp：PX_IOCP_NEG=1（把 LT 故意改成「一次性置位」）→ 必须失败
#      （这条是判据的自证：如果它还是绿的，说明 ② 根本没在测事件语义）
#   ④ 正控 iocp 小缓冲：PX_IOCP_BUF=4096 + 20KB 响应体 → 仍全对
#      （验证「缓冲满 ⇒ 背压 ⇒ 消费后再补投」这条路径）
# 退出码：0 通过 / 1 不通过 / 2 环境错
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
IMG="${PXWIN_IMAGE:-localhost/wine-px:8.0}"
OUT="tests/win32/build"
PORT=18093
mkdir -p "$OUT"

command -v podman >/dev/null 2>&1 || { echo "缺 podman（环境错）" >&2; exit 2; }
podman image exists "$IMG" || { echo "缺镜像 $IMG（环境错）" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "缺 python3（环境错）" >&2; exit 2; }
if ss -ltn 2>/dev/null | grep -q ":$PORT "; then
  echo "端口 $PORT 已被占用（先停旧服务）——环境错" >&2; exit 2
fi
[ -f tests/win32/probe/build/site/index.html ] || {
  echo "缺 tests/win32/probe/build/site/index.html ——环境错" >&2; exit 2; }

echo "── 编译 px_serve 探针（Windows）─────────────────────"
./tools/px build --target x86_64-windows tests/win32/probe/w21_pxserve_server.px \
  >"$OUT/w38.build.log" 2>&1 || { echo "编译失败（见 $OUT/w38.build.log）" >&2; exit 2; }
tail -1 "$OUT/w38.build.log"

CN="w38_$$"
cleanup() { podman rm -f "$CN" >/dev/null 2>&1; }
trap cleanup EXIT

start_srv() {   # $1=就绪标志  $2=PX_WIN_IO  $3=额外 -e（可空）
  podman rm -f "$CN" >/dev/null 2>&1
  podman run -d --name "$CN" --network host --entrypoint wine \
    -e WINEDEBUG=-all -e LANG=C.UTF-8 -e PX_SERVE_DIAG=1 \
    -e "PX_WIN_IO=$2" $3 \
    -v "$PWD/tests/win32/probe/build:/work" --workdir /work \
    "$IMG" w21_pxserve_server.exe >/dev/null || return 1
  for _ in $(seq 1 80); do
    podman logs "$CN" 2>&1 | grep -q "$1" && return 0
    sleep 0.5
  done
  echo "服务未就绪；日志：" >&2
  podman logs "$CN" 2>&1 | tail -8 >&2
  return 1
}

# 10 连接 × 5 次 keep-alive，返回 "ok=N"
run_client() {   # $1=超时秒
  python3 - "$PORT" "$1" <<'PY'
import http.client, sys, concurrent.futures
port, tmo = int(sys.argv[1]), float(sys.argv[2])
CONN, REQ = 10, 5
def worker(_):
    ok = 0
    try:
        c = http.client.HTTPConnection("127.0.0.1", port, timeout=tmo)
        for _ in range(REQ):
            c.request("GET", "/")
            r = c.getresponse()
            b = r.read()
            if r.status == 200 and b:
                ok += 1
        c.close()
    except Exception:
        pass
    return ok
with concurrent.futures.ThreadPoolExecutor(CONN) as ex:
    tot = sum(ex.map(worker, range(CONN)))
print(f"ok={tot}/{CONN*REQ}")
PY
}

fail=0
judge() {   # $1=标签 $2=输出 $3=期望(pass|fail)
  local ok
  ok=$(printf '%s' "$2" | sed -n 's/^ok=\([0-9]*\)\/.*/\1/p')
  echo "   $1: $2"
  if [ "${3}" = "pass" ]; then
    if [ "${ok:-0}" -eq 50 ]; then echo "   ⇒ PASS"; else echo "   ⇒ FAIL（期望 50/50）"; fail=1; fi
  else
    if [ "${ok:-0}" -lt 50 ]; then echo "   ⇒ PASS（负控如期变红：$ok/50）"; else echo "   ⇒ FAIL（负控没红 ⇒ 判据没在测事件语义）"; fail=1; fi
  fi
}

echo "── ① 正控：poll 后端（默认档，回归）────────────────"
start_srv W21-PXSERVE-READY poll "" || exit 2
judge "poll " "$(run_client 5)" pass

echo "── ② 正控：IOCP 后端（语义等价）────────────────────"
start_srv W21-PXSERVE-READY iocp "" || exit 2
judge "iocp " "$(run_client 5)" pass

echo "── ③ 负控：IOCP + PX_IOCP_NEG=1（一次性置位）───────"
start_srv W21-PXSERVE-READY iocp "-e PX_IOCP_NEG=1" || exit 2
# 负控是「一次性置位 + 客户端 3s 超时」的竞态捕获，偶发一次跑出 50/50（20261219-064743 链红，
# 触发 m518 连续两轮 LOAD-SENSITIVE ⇒ ESCALATED）。M525 r2 起最多尝试 3 次：任一次 ok<50
# 即证明判据能抓到事件丢失；3 次全 50/50 才判 FAIL（判据本身一字未改）。
_neg=""
for _try in 1 2 3; do
  _neg="$(run_client 3)"
  _nok=$(printf '%s' "$_neg" | sed -n 's/^ok=\([0-9]*\)\/.*/\1/p')
  [ "${_nok:-0}" -lt 50 ] && break
  echo "   （负控第 ${_try} 次 50/50，未抓到事件丢失 —— 重试）"
done
judge "neg  " "$_neg" fail

echo "── ④ 正控：IOCP + 4KB 预读缓冲（背压路径）──────────"
start_srv W21-PXSERVE-READY iocp "-e PX_IOCP_BUF=4096" || exit 2
judge "buf4k" "$(run_client 5)" pass

podman rm -f "$CN" >/dev/null 2>&1
echo
if [ "$fail" -eq 0 ]; then
  echo "W38 IOCP 判据: PASS（poll 回归 + IOCP 等价 + 负控变红 + 背压路径）"
  exit 0
fi
echo "W38 IOCP 判据: FAIL"
exit 1
