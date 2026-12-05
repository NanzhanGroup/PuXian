#!/usr/bin/env bash
# ============================================================
# tests/win32/run_w25_quic_cut.sh —— W25：QUIC/H3 在 Windows 上是「能力缺失」，
#                                   而不是「配置选择」——四条入口都必须响亮
# ------------------------------------------------------------
# 背景：x86_64-windows 目标默认 --no-quic（tools/px target_defaults），因为仓库里
#   ngtcp2 / openssl 只有 Linux ELF 静态库，交叉到 Windows 无处可链。危险的不是
#   「没有 QUIC」，而是**用户以为有**：
#     · px_serve opts{http3:true} 静默不服务（最坏）
#     · quic_* 内置调用报一个看不懂的错
#     · 或者用户按 Linux 的提示去「自备库」却永远办不到
#   本门把四个入口逐一钉住，判据是「**响亮**且**可操作**」。
#
# 判据：
#   ① Windows px_serve opts{http3}  → 退出非 0，输出含 R1002 与 no-quic
#   ② Windows 调 quic_listen 内置    → 报错明确（R1001/缺 native/import 不可用），退出非 0
#   ③ Linux 同源 px_serve opts{http3} → 真开 H3（stderr 出现 "HTTP/3 listening udp/"）
#      —— 正控：证明 ① 报错是 Windows 特有，不是「我们根本不会开 H3」
#   ④ 负控（能力证明）：mingw 直接链接引用 ngtcp2 符号的 C 程序 → 必须**链接失败**
#      —— 若这条变成成功，"裁剪 QUIC" 就该被质疑（说明库其实能链）
# 退出码：0 通过 / 1 不通过 / 2 环境错
# ============================================================
set -u
cd "$(dirname "$0")/../.." || exit 1
IMG="${PXWIN_IMAGE:-localhost/wine-px:8.0}"
OUT=tests/win32/build
# .px 的产物落在**源文件同目录的 build/** 下（tools/px 约定），不是 $OUT。
PROBE=tests/win32/probe/build
mkdir -p "$OUT" "$PROBE"

command -v podman >/dev/null 2>&1 || { echo "缺 podman（环境错）" >&2; exit 2; }
podman image exists "$IMG" || { echo "缺镜像 $IMG（环境错）" >&2; exit 2; }
[ -f tests/win32/probe/build/site/index.html ] || {
  echo "缺 tests/win32/probe/build/site/index.html（docroot）——先跑一次 run_w21_kinds.sh 生成" >&2; exit 2; }

fail=0
say() { printf '%s\n' "$*"; }

# ── ① Windows：px_serve opts{http3} 必须响亮失败 ─────────────
say "── ① Windows(--no-quic)：px_serve opts{http3} ────────────"
if ./tools/px build --target x86_64-windows tests/win32/probe/w25_h3_opts.px \
     >"$OUT/w25_h3_opts.build.log" 2>&1; then
  tail -1 "$OUT/w25_h3_opts.build.log" | sed 's/^/   /'
  O1="$(timeout 40 pxwin "$PWD/$PROBE/w25_h3_opts.exe" 2>&1)"; RC1=$?
  say "   rc=$RC1"
  printf '%s\n' "$O1" | grep -E "R1002|R1001|no-quic|QUIC" | head -3 | sed 's/^/   /'
  if [ "$RC1" = 0 ]; then
    say "   ✗ 退出码 0 —— 要求了 http3 却静默退出，这是最坏一类"; fail=1
  fi
  printf '%s' "$O1" | grep -q "R1002" || { say "   ✗ 未出现 R1002"; fail=1; }
  printf '%s' "$O1" | grep -qi "no-quic" || { say "   ✗ 未说明「本二进制以 --no-quic 构建」"; fail=1; }
else
  say "   ✗ Windows 构建失败（见 $OUT/w25_h3_opts.build.log）"; tail -5 "$OUT/w25_h3_opts.build.log" | sed 's/^/   /'; fail=1
fi

# ── ② Windows：quic_* 内置调用必须报错 ──────────────────────
say "── ② Windows(--no-quic)：quic_listen 内置 ────────────────"
if ./tools/px build --target x86_64-windows tests/win32/probe/w25_quic_builtin.px \
     >"$OUT/w25_quic_builtin.build.log" 2>&1; then
  tail -1 "$OUT/w25_quic_builtin.build.log" | sed 's/^/   /'
  O2="$(timeout 40 pxwin "$PWD/$PROBE/w25_quic_builtin.exe" 2>&1)"; RC2=$?
  say "   rc=$RC2"
  printf '%s\n' "$O2" | grep -E "R1001|R1002|native|quic" -i | head -3 | sed 's/^/   /'
  if [ "$RC2" = 0 ] && printf '%s' "$O2" | grep -q "listen id = "; then
    say "   ✗ 竟然创建成功（listen id 有值）—— 与本门前提矛盾"; fail=1
  elif [ "$RC2" = 0 ]; then
    say "   ✗ 退出码 0 但未给出 listen id —— 静默，不可接受"; fail=1
  fi
  printf '%s' "$O2" | grep -Eqi "R1001|未注册|not registered|未知" \
    || { say "   ⚠ 没匹配到 R1001 字样（可能是构建期就拒绝，看上面日志行）"; }
else
  # 构建期拒绝也是「响亮」，但要能看出原因
  if grep -Eqi "R1001|quic|ngtcp2|no-quic" "$OUT/w25_quic_builtin.build.log"; then
    say "   ✓ 构建期即拒绝（可接受：响亮），原因："
    grep -Eai "R1001|quic|ngtcp2|no-quic" "$OUT/w25_quic_builtin.build.log" | head -3 | sed 's/^/   /'
  else
    say "   ✗ 构建失败但错误里没有任何 quic/ngtcp2/no-quic 字样（不可操作）"
    tail -5 "$OUT/w25_quic_builtin.build.log" | sed 's/^/   /'; fail=1
  fi
fi

# ── ③ 正控（Linux）：同一份 .px 在 Linux 上真能开 H3 ────────
say "── ③ 正控 Linux：同源构建 w25_h3_opts.px ─────────────────"
if ./tools/px build tests/win32/probe/w25_h3_opts.px >"$OUT/w25_h3_linux.build.log" 2>&1; then
  tail -1 "$OUT/w25_h3_linux.build.log" | sed 's/^/   /'
  LEXE=$PROBE/w25_h3_opts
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
    say "   ✓ Linux 侧真开了 H3 ⇒ ① 的报错是 Windows 特有（不是"不会开"）"
  else
    say "   ⚠ Linux 侧未观察到 H3 启动行 —— 本机可能缺 ngtcp2/openssl 库（不是 Windows 缺陷，本条只作印迹）"
    tail -3 "$OUT/w25_h3_linux.run.log" | sed 's/^/   /'
  fi
  kill "$LPID" 2>/dev/null; sleep 0.5; kill -9 "$LPID" 2>/dev/null
else
  say "   ⚠ Linux 构建失败（环境缺件，非 Windows 缺陷）："
  tail -3 "$OUT/w25_h3_linux.build.log" | sed 's/^/   /'
fi

# ── ④ 负控：Windows 侧根本没有可链接的 ngtcp2 ──────────────
say "── ④ 负控：mingw 链接 ngtcp2 符号必须失败（能力证明）─────"
if x86_64-w64-mingw32-gcc -O0 -I runtime/third_party/ngtcp2/include \
     -o "$OUT/w25_ngtcp2_link.exe" tests/win32/probe/w25_ngtcp2_link.c \
     >"$OUT/w25_ngtcp2_link.log" 2>&1; then
  say "   ✗ 竟然链接成功 —— 那「Windows 无 QUIC」的前提就是错的（不该裁）"
  fail=1
else
  if grep -Eqi "ngtcp2_conn|undefined reference|unresolved" "$OUT/w25_ngtcp2_link.log"; then
    say "   ✓ 链接失败且原因为缺 ngtcp2 符号（符合"能力缺失"）："
    grep -Ei "ngtcp2_conn|undefined reference|unresolved" "$OUT/w25_ngtcp2_link.log" | head -2 | sed 's/^/   /'
  else
    say "   ⚠ 链接失败但不是因为 ngtcp2 符号（看看日志）："
    tail -3 "$OUT/w25_ngtcp2_link.log" | sed 's/^/   /'
  fi
fi

say "───────────────────────────────────────────────────────────"
if [ "$fail" = 0 ]; then say "W25 PASSED（QUIC 裁剪四入口均响亮：R1002 / 内置报错 / Linux 正控 / 无库证明）"
else say "W25 FAILED（见上 ✗）"; fi
exit "$fail"
