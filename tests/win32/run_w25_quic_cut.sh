#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w25_quic_cut.sh —— W25（M531 翻转版）：Windows 的 QUIC/H3
#                                    从「能力缺失」翻成「默认可用」
# ------------------------------------------------------------
# 沿革：M57-S4 起 Windows 交叉默认 --no-quic（ngtcp2/openssl 只有 Linux 库）；
#   M530 加了 msquic 后端（--with-quic 手动开）；**M531 翻转**：Windows 目标
#   `target_defaults` 不再 --no-quic，默认档即可开 QUIC/H3（msquic 2.6.5）。
#   本门（门⑭）**不删**，四条按新语义翻：
#     ① Windows 默认档 `px build --target x86_64-windows` 的 px_serve opts{http3}
#        → 真开 H3（stderr/stdout 出现 "HTTP/3 listening udp/"；不再 R1002）
#     ② Windows 默认档 quic_listen 内置 → 成功（listen id = 有值；不再 R1001）
#     ③ Linux 正控（保留）：同源 px_serve opts{http3} → "HTTP/3 listening udp/"
#        —— 证明 ① 是 Windows 真具备，不是测试本身错
#     ④ 正控翻转（原负控）：mingw 直链 msquic 符号（MsQuicOpenVersion）**必须成功**
#        —— M531 前是「链 ngtcp2 必须失败」；翻成「链 msquic 必须成功」+
#           前提自证：仓库里有 msquic.lib / msquic.dll / msquic.h
#     ⑤（翻转附带·负控仍在）显式 --no-quic 裁剪档仍**响亮**：
#        px_serve opts{http3} → 退出非 0 且含 R1002 + no-quic（裁剪不是静默）
#
# 运行环境（Windows 两条）：podman + 镜像 localhost/wine-px:10.0（wine 8.0 跑不了
#   msquic —— 缺 IPHLPAPI.GetCurrentThreadCompartmentId）。台架三条 workaround：
#   前缀 registry build=17134（跳过 SIO_ACQUIRE_PORT_RESERVATION）+ env
#   PX_MSQ_WINE_WORKAROUND=1（ProcessorCount=1 / RECV_DSCP）—— 真机不带。
# 退出码：0 通过 / 1 不通过 / 2 环境错
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
IMG="${PXWIN_QUIC_IMAGE:-localhost/wine-px:10.0}"
OUT=tests/win32/build
# .px 的产物落在**源文件同目录的 build/** 下（tools/px 约定），不是 $OUT。
PROBE=tests/win32/probe/build
mkdir -p "$OUT" "$PROBE"

command -v podman >/dev/null 2>&1 || { echo "缺 podman（环境错）" >&2; exit 2; }
podman image exists "$IMG" || { echo "缺镜像 $IMG（wine 10.0 · 环境错）" >&2; exit 2; }
command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1 || { echo "缺 mingw 交叉 cc（环境错）" >&2; exit 2; }
[ -f tests/win32/probe/build/site/index.html ] || {
  echo "缺 tests/win32/probe/build/site/index.html（docroot）——先跑一次 run_w21_kinds.sh 生成" >&2; exit 2; }

fail=0
say() { printf '%s\n' "$*"; }

# 在 wine 10 台架里跑一个 exe：$1=exe 名（相对 $PROBE） $2=超时秒；输出去 $3
# 台架固定：registry build=17134 + PX_MSQ_WINE_WORKAROUND=1（只台架用，真机不带）
run_wine10() {   # $1=exe $2=timeout $3=outfile
  timeout 240 podman run --rm --security-opt label=disable --entrypoint bash \
    -v "$PWD/$PROBE":/work --workdir /work \
    --env WINEDEBUG=-all --env LANG=C.UTF-8 --env LC_ALL=C.UTF-8 \
    "$IMG" -c "
      wine reg add 'HKLM\\Software\\Microsoft\\Windows NT\\CurrentVersion' /v CurrentBuildNumber /d 17134 /f >/dev/null 2>&1
      wine reg add 'HKLM\\Software\\Microsoft\\Windows NT\\CurrentVersion' /v CurrentVersion /d 10.0 /f >/dev/null 2>&1
      export PX_MSQ_WINE_WORKAROUND=1
      timeout $2 wine '$1' > /tmp/w.out 2>&1
      echo \"WINE-RC=\$?\"
      cat /tmp/w.out
      wineserver -k >/dev/null 2>&1
    " > "$3" 2>&1
}

# ── ⑤ 先跑负控（显式 --no-quic 裁剪档仍响亮）—— 也做 ①② 的「默认 vs 裁剪」对照 ──
say "── ⑤ 负控：Windows 显式 --no-quic + px_serve opts{http3} 仍须响亮 ──"
if ./tools/px build --target x86_64-windows --no-quic tests/win32/probe/w25_h3_opts.px \
     >"$OUT/w25_h3_opts.noquic.build.log" 2>&1; then
  tail -1 "$OUT/w25_h3_opts.noquic.build.log" | sed 's/^/   /'
  NOQ_DIR=tests/win32/probe/build
  mv -f "$NOQ_DIR/w25_h3_opts.exe" "$OUT/w25_h3_opts.noquic.exe" 2>/dev/null
  mkdir -p tests/win32/build/noquic
  cp -f "$OUT/w25_h3_opts.noquic.exe" tests/win32/build/noquic/w25_h3_opts.exe
  timeout 60 podman run --rm --security-opt label=disable --entrypoint bash \
    -v "$PWD/tests/win32/build/noquic":/work --workdir /work \
    --env WINEDEBUG=-all --env LANG=C.UTF-8 --env LC_ALL=C.UTF-8 \
    "$IMG" -c 'timeout 30 wine w25_h3_opts.exe 2>&1; echo "WINE-RC=$?"' \
    > "$OUT/w25_h3_opts.noquic.out" 2>&1
  grep -aE "WINE-RC=|R1002|no-quic" "$OUT/w25_h3_opts.noquic.out" | head -4 | sed 's/^/   /'
  if grep -aq "R1002" "$OUT/w25_h3_opts.noquic.out" && grep -aqi "no-quic" "$OUT/w25_h3_opts.noquic.out" \
     && ! grep -aq "HTTP/3 listening udp/" "$OUT/w25_h3_opts.noquic.out"; then
    say "   ✓ 裁剪档仍响亮（R1002 + no-quic 文本；未开 H3）"
  else
    say "   ✗ --no-quic 档不再响亮（或竟然开了 H3）"; fail=1
  fi
else
  say "   ✗ --no-quic 档构建失败（见 $OUT/w25_h3_opts.noquic.build.log）"
  tail -5 "$OUT/w25_h3_opts.noquic.build.log" | sed 's/^/   /'; fail=1
fi

# ── ① Windows 默认档：px_serve opts{http3} → HTTP/3 listening udp/ ─────
say "── ① Windows(默认档 · 无 --with-quic)：px_serve opts{http3} 真开 H3 ──"
if ./tools/px build --target x86_64-windows tests/win32/probe/w25_h3_opts.px \
     >"$OUT/w25_h3_opts.build.log" 2>&1; then
  tail -1 "$OUT/w25_h3_opts.build.log" | sed 's/^/   /'
  if [ -f "$PROBE/msquic.dll" ]; then
    say "   ✓ 默认档产物随带 msquic.dll"
  else
    say "   ✗ 默认档产物没有 msquic.dll（px build 未复制 dll）"; fail=1
  fi
  run_wine10 w25_h3_opts.exe 25 "$OUT/w25_h3_opts.wine.out"
  grep -aE "HTTP/3 listening udp/|R1002|R1001|no-quic" "$OUT/w25_h3_opts.wine.out" | head -3 | sed 's/^/   /'
  if grep -aq "HTTP/3 listening udp/" "$OUT/w25_h3_opts.wine.out"; then
    say "   ✓ Windows 默认档真开 H3（HTTP/3 listening udp/）"
  else
    say "   ✗ Windows 默认档未出现 HTTP/3 listening udp/（见 $OUT/w25_h3_opts.wine.out）"
    tail -6 "$OUT/w25_h3_opts.wine.out" | sed 's/^/   /'; fail=1
  fi
else
  say "   ✗ Windows 默认档构建失败（见 $OUT/w25_h3_opts.build.log）"
  tail -5 "$OUT/w25_h3_opts.build.log" | sed 's/^/   /'; fail=1
fi

# ── ② Windows 默认档：quic_listen 内置 → 成功（listen id 有值）──────
say "── ② Windows(默认档)：quic_listen 内置成功 ────────────────"
if ./tools/px build --target x86_64-windows tests/win32/probe/w25_quic_builtin.px \
     >"$OUT/w25_quic_builtin.build.log" 2>&1; then
  tail -1 "$OUT/w25_quic_builtin.build.log" | sed 's/^/   /'
  run_wine10 w25_quic_builtin.exe 30 "$OUT/w25_quic_builtin.wine.out"
  grep -aE "listen id|WINE-RC|R1001|R1002" "$OUT/w25_quic_builtin.wine.out" | head -3 | sed 's/^/   /'
  if grep -aq "WINE-RC=0" "$OUT/w25_quic_builtin.wine.out" \
     && grep -aEq "listen id = [1-9]" "$OUT/w25_quic_builtin.wine.out"; then
    say "   ✓ Windows 默认档 quic_listen 成功（listen id 有值）"
  else
    say "   ✗ Windows 默认档 quic_listen 失败（见 $OUT/w25_quic_builtin.wine.out）"
    tail -6 "$OUT/w25_quic_builtin.wine.out" | sed 's/^/   /'; fail=1
  fi
else
  say "   ✗ Windows 默认档构建失败（见 $OUT/w25_quic_builtin.build.log）"
  tail -5 "$OUT/w25_quic_builtin.build.log" | sed 's/^/   /'; fail=1
fi

# ── ③ 正控（Linux）：同一份 .px 在 Linux 上真能开 H3 ────────
say "── ③ 正控 Linux：同源构建 w25_h3_opts.px ─────────────────"
if ./tools/px build tests/win32/probe/w25_h3_opts.px >"$OUT/w25_h3_linux.build.log" 2>&1; then
  tail -1 "$OUT/w25_h3_linux.build.log" | sed 's/^/   /'
  LEXE=$PROBE/w25_h3_opts
  # 上一轮异常中断可能留下同名监听者（占 18130/18131 ⇒ 本步假红）——先清
  pkill -9 -x w25_h3_opts 2>/dev/null || true; sleep 0.3
  setsid nohup "$LEXE" >"$OUT/w25_h3_linux.run.log" 2>&1 </dev/null &
  LPID=$!
  ok=0
  for _ in $(seq 1 60); do
    if grep -q "HTTP/3 listening udp/" "$OUT/w25_h3_linux.run.log" 2>/dev/null; then ok=1; break; fi
    kill -0 "$LPID" 2>/dev/null || break
    sleep 0.5
  done
  if [ "$ok" = 1 ]; then
    grep -E "HTTP/3 listening udp/|docroot=" "$OUT/w25_h3_linux.run.log" | sed 's/^/   /'
    say "   ✓ Linux 侧真开了 H3（ngtcp2 后端未回退）"
  else
    say "   ✗ Linux 侧未观察到 H3 启动行 —— Linux 端回归（不是 Windows 缺陷）"; fail=1
    tail -3 "$OUT/w25_h3_linux.run.log" | sed 's/^/   /'
  fi
  kill "$LPID" 2>/dev/null; sleep 0.5; kill -9 "$LPID" 2>/dev/null
else
  say "   ✗ Linux 构建失败（见 $OUT/w25_h3_linux.build.log）"
  tail -3 "$OUT/w25_h3_linux.build.log" | sed 's/^/   /'; fail=1
fi

# ── ④ 正控翻转：mingw 直链 msquic 符号必须成功 ──────────────
say "── ④ 正控（M531 翻转）：mingw 链 msquic 符号必须成功 ────────"
if [ -f runtime/third_party/msquic/lib/msquic.lib ] \
   && [ -f runtime/third_party/msquic/dll/msquic.dll ] \
   && [ -f runtime/third_party/msquic/include/msquic.h ]; then
  say "   ✓ msquic 材料在库（lib/msquic.lib · dll/msquic.dll · include/msquic.h）"
else
  say "   ✗ msquic 材料缺件"; fail=1
fi
if x86_64-w64-mingw32-gcc -O0 -I runtime/third_party/msquic/include \
     -o "$OUT/w25_msquic_link.exe" tests/win32/probe/w25_msquic_link.c \
     runtime/third_party/msquic/lib/msquic.lib -lws2_32 \
     >"$OUT/w25_msquic_link.log" 2>&1 \
   && [ -f "$OUT/w25_msquic_link.exe" ] \
   && grep -aq "MsQuicOpenVersion" "$OUT/w25_msquic_link.exe"; then
  say "   ✓ 链接成功且产物含 MsQuicOpenVersion（msquic 可链 —— 与 M531 前相反）"
else
  say "   ✗ mingw 链 msquic 失败（见 $OUT/w25_msquic_link.log）"
  tail -5 "$OUT/w25_msquic_link.log" | sed 's/^/   /'; fail=1
fi

say "───────────────────────────────────────────────────────────"
if [ "$fail" = 0 ]; then
  say "W25 PASSED（M531 翻转版：Windows 默认档真开 H3 · quic_listen 成功 · Linux 正控 · msquic 可链 · --no-quic 仍响亮）"
else
  say "W25 FAILED（见上 ✗）"
fi
exit "$fail"
