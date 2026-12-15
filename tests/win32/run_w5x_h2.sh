#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w5x_h2.sh —— W5X（M516）：Windows 上 HTTP/2（h2c）真帧循环
# ------------------------------------------------------------
# 口径（docs/HTTP2_DECISION.md v2）：runtime_h2.c 只经 PxConn 收发（无 _WIN32 分支）
#   ⇒ 跨平台免移植；Windows 产物同样编入（px_serve=h2 常驻）。
#   本门验证 Windows（wine）上 h2c 真帧循环能真跑，并与 Linux 同源产物**逐字节对拍**。
# 判据：
#   ① 同一 .px 的 Linux 产物 与 Windows(wine) 产物，跑同一客户端 w5x_h2_client.py：
#      prior-knowledge / h2c Upgrade / 流控 / 多流 / POST / version 六项输出逐字节一致
#   ② 两侧各自必须 200 + 真实 docroot 内容（H2C-DOC-OK / H2-TWO）且 req.version=HTTP/2
#   ③ 客户端 rc=0（断言在客户端内）
# 退出码：0 通过 / 1 不通过 / 2 环境错
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
IMG="${PXWIN_IMAGE:-localhost/wine-px:8.0}"
OUT=tests/win32/build
SITE=tests/win32/probe/build/w5x_site   # 挂到容器 /work ⇒ docroot=/work/w5x_site
CN="w5xh2_$$"
LPORT=18331
WPORT=18330
mkdir -p "$SITE" "$OUT"
printf 'H2C-DOC-OK\n' > "$SITE/index.html"
printf 'H2-TWO\n' > "$SITE/two.txt"

command -v podman >/dev/null 2>&1 || { echo "缺 podman（环境错）" >&2; exit 2; }
podman image exists "$IMG" || { echo "缺镜像 $IMG（环境错）" >&2; exit 2; }
command -v python3 >/dev/null 2>&1 || { echo "缺 python3（环境错）" >&2; exit 2; }
for p in $LPORT $WPORT; do
  if ss -ltn 2>/dev/null | grep -q ":$p "; then
    echo "端口 $p 已被占用 —— 环境错" >&2; exit 2
  fi
done

echo "── 编译 linux / windows 产物 ───────────────────────────"
./tools/px build tests/win32/probe/w5x_h2_server.px > "$OUT/w5x_h2.lin.build.log" 2>&1 \
  || { echo "Linux 编译失败" >&2; tail -5 "$OUT/w5x_h2.lin.build.log" >&2; exit 2; }
./tools/px build --target x86_64-windows tests/win32/probe/w5x_h2_server.px > "$OUT/w5x_h2.win.build.log" 2>&1 \
  || { echo "Windows 交叉编译失败" >&2; tail -5 "$OUT/w5x_h2.win.build.log" >&2; exit 2; }
tail -1 "$OUT/w5x_h2.lin.build.log"
tail -1 "$OUT/w5x_h2.win.build.log"

cleanup() {
  podman rm -f "$CN" >/dev/null 2>&1
  [ -n "${LPID:-}" ] && kill -9 "$LPID" 2>/dev/null
  return 0
}
trap cleanup EXIT

echo "── ① Linux 同源产物（$LPORT）──────────────────────────"
PX_W5X_PORT=$LPORT PX_W5X_DOC="$PWD/$SITE" tests/win32/probe/build/w5x_h2_server > "$OUT/w5x_h2.lin.log" 2>&1 &
LPID=$!
for _ in $(seq 1 60); do
  grep -q "W5X-H2-READY" "$OUT/w5x_h2.lin.log" 2>/dev/null && break
  sleep 0.25
done
grep -q "W5X-H2-READY" "$OUT/w5x_h2.lin.log" || { echo "Linux 服务未就绪" >&2; cat "$OUT/w5x_h2.lin.log" >&2; exit 2; }
python3 tests/win32/probe/w5x_h2_client.py $LPORT > "$OUT/w5x_h2.lin.out" 2>&1
LRC=$?
sed 's/^/   [linux] /' "$OUT/w5x_h2.lin.out"
kill -9 "$LPID" 2>/dev/null; LPID=""

echo "── ② Windows(wine) 产物（$WPORT）──────────────────────"
podman run -d --name "$CN" --network host --entrypoint wine \
  -e WINEDEBUG=-all -e LANG=C.UTF-8 -e PX_W5X_PORT=$WPORT \
  -v "$PWD/tests/win32/probe/build:/work" --workdir /work \
  "$IMG" w5x_h2_server.exe >/dev/null || { echo "podman run 失败" >&2; exit 2; }
READY=0
for _ in $(seq 1 80); do
  podman logs "$CN" 2>&1 | grep -q "W5X-H2-READY" && { READY=1; break; }
  sleep 0.5
done
[ "$READY" = 1 ] || { echo "Windows 服务未就绪；日志：" >&2; podman logs "$CN" 2>&1 | tail -5 >&2; exit 2; }
python3 tests/win32/probe/w5x_h2_client.py $WPORT > "$OUT/w5x_h2.win.out" 2>&1
WRC=$?
sed 's/^/   [win32] /' "$OUT/w5x_h2.win.out"
podman rm -f "$CN" >/dev/null 2>&1

echo "── ③ 判据 ──────────────────────────────────────────────"
fail=0
[ "$LRC" = 0 ] || { echo "❌ Linux 侧客户端 rc=$LRC"; fail=1; }
[ "$WRC" = 0 ] || { echo "❌ Windows 侧客户端 rc=$WRC"; fail=1; }
if diff -u "$OUT/w5x_h2.lin.out" "$OUT/w5x_h2.win.out" > "$OUT/w5x_h2.diff" 2>&1; then
  echo "PASS 两侧输出逐字节一致（$(wc -l < "$OUT/w5x_h2.lin.out") 行）"
else
  echo "❌ Linux / Windows 输出不一致："; cat "$OUT/w5x_h2.diff"
  fail=1
fi
grep -q "sha=" "$OUT/w5x_h2.win.out" || { echo "❌ Windows 侧无 sha 输出"; fail=1; }
if [ $fail -eq 0 ]; then
  echo "W5X-H2-OK"
  exit 0
fi
exit 1
