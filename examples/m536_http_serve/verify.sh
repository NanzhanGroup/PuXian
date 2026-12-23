#!/usr/bin/env bash
# ============================================================
# examples/m536_http_serve/verify.sh —— M536 macOS 服务面示例的覆盖入口
# ------------------------------------------------------------
# 为什么有这个文件：examples 覆盖账（m421_examples_coverage）要求每个 examples 单元
#   必须被「已注册的 run 入口」引用。m536_http_serve 的**动态判据**（http_serve 起服 +
#   keep-alive + 并发 + 大响应）只在 Darwin 上有意义 ⇒ 由 GitHub CI 的 macos job
#   （.github/workflows/ci.yml · macos）跑 examples/m536_http_serve/run.sh。
#   Linux 宿主（全量门所在）只做静态守卫，然后**响亮跳过**（[585-SKIP-LOUD]）。
# 判据：
#   S1..S6 静态：serve_smoke.px / run.sh / 三档断言标记 / 两个 OK 标记 / ci.yml macos 引用
#   D  Darwin：委派 run.sh（真跑服务面冒烟）
# 退出码：0 = 绿（静态过）· 1 = 红 · 2 = 用法错
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
. "$ROOT/selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
D=examples/m536_http_serve
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

echo "── 静态守卫（Linux/macOS 都跑）──"
[ -f "$D/serve_smoke.px" ] && ok "S1 serve_smoke.px 在位" || bad "S1 缺 serve_smoke.px"
[ -f "$D/run.sh" ] && ok "S2 run.sh 在位" || bad "S2 缺 run.sh"
grep -q 'A1 keep-alive' "$D/serve_smoke.px" && ok "S3 有 A keep-alive 断言" || bad "S3 缺 A keep-alive 断言"
grep -q 'B 并发 8 连接' "$D/serve_smoke.px" && ok "S4 有 B 并发断言" || bad "S4 缺 B 并发断言"
grep -q 'C 64KB 大响应' "$D/serve_smoke.px" && ok "S5 有 C 大响应断言" || bad "S5 缺 C 大响应断言"
grep -q 'M536 HTTP_SERVE SMOKE PASSED' "$D/run.sh" && ok "S6 run.sh 有 OK 标记" || bad "S6 run.sh 缺 OK 标记"
grep -q 'HTTP-SERVE-OK' "$D/run.sh" && ok "S7 run.sh 有 HTTP-SERVE-OK" || bad "S7 run.sh 缺 HTTP-SERVE-OK"
grep -q 'examples/m536_http_serve/run.sh' .github/workflows/ci.yml \
    && ok "S8 ci.yml macos job 引用了 m536 run.sh" || bad "S8 ci.yml 未引用 m536_http_serve/run.sh"

if [ "$(uname -s 2>/dev/null)" = "Darwin" ]; then
  echo "── Darwin：跑动态判据（run.sh）──"
  bash "$D/run.sh" "$(uname -m)" || exit 1
  echo "M536-HTTP-SERVE-EXAMPLE-OK (darwin)"
  exit 0
fi

# Linux：动态判据只在 CI 的 macos runner 上跑（本宿主没有 kqueue）
echo "SKIP [585-SKIP-LOUD] Darwin 专属动态判据：由 .github/workflows/ci.yml macos job 跑 examples/m536_http_serve/run.sh；Linux 宿主只做静态守卫"
echo "════ m536_http_serve: 通过 $pass · 失败 $fail ════"
[ "$fail" = 0 ] || exit 1
echo "M536-HTTP-SERVE-EXAMPLE-OK (linux-static)"
