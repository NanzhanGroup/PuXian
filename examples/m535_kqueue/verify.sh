#!/usr/bin/env bash
# ============================================================
# examples/m535_kqueue/verify.sh —— M535 macOS kqueue 示例的覆盖入口
# ------------------------------------------------------------
# 为什么有这个文件：examples 覆盖账（m421_examples_coverage）要求每个 examples 单元
#   必须被「已注册的 run 入口」引用。m535_kqueue 的**动态判据**（hello 逐字节对拍 +
#   kqueue keep-alive 冒烟）只在 Darwin 上有意义 ⇒ 由 GitHub CI 的 macos job
#   （.github/workflows/ci.yml · macos）跑 examples/m535_kqueue/run.sh。
#   Linux 宿主（全量门所在）只做静态守卫，然后**响亮跳过**（[585-SKIP-LOUD]）。
# 判据：
#   S1..S6 静态：kq_smoke.px / hello.linux.expected / run.sh / 两个 OK 标记 / ci.yml macos job
#   D  Darwin：委派 run.sh（真跑 hello 对拍 + 冒烟）
# 退出码：0 = 绿（静态过）· 1 = 红 · 2 = 用法错
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
. "$ROOT/selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
D=examples/m535_kqueue
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

echo "── 静态守卫（Linux/macOS 都跑）──"
[ -f "$D/kq_smoke.px" ] && ok "S1 kq_smoke.px 在位" || bad "S1 缺 kq_smoke.px"
[ -f "$D/hello.linux.expected" ] && ok "S2 hello.linux.expected 在位" || bad "S2 缺 hello.linux.expected"
[ -f "$D/run.sh" ] && ok "S3 run.sh 在位" || bad "S3 缺 run.sh"
grep -q 'HELLO-BYTEEQ-OK' "$D/run.sh" && ok "S4 run.sh 有 hello 逐字节对拍" || bad "S4 run.sh 缺 HELLO-BYTEEQ-OK"
grep -q 'KQUEUE-BACKEND-OK' "$D/run.sh" && ok "S5 run.sh 有 KQUEUE-BACKEND-OK" || bad "S5 run.sh 缺 KQUEUE-BACKEND-OK"
grep -q '^  macos:' .github/workflows/ci.yml \
    && ok "S6 ci.yml 有 macos job" || bad "S6 ci.yml 无 macos job"

if [ "$(uname -s 2>/dev/null)" = "Darwin" ]; then
  echo "── Darwin：跑动态判据（run.sh）──"
  bash "$D/run.sh" "$(uname -m)" || exit 1
  echo "M535-KQUEUE-EXAMPLE-OK (darwin)"
  exit 0
fi

# Linux：动态判据只在 CI 的 macos runner 上跑（本宿主没有 kqueue）
echo "SKIP [585-SKIP-LOUD] Darwin 专属动态判据：由 .github/workflows/ci.yml macos job 跑 examples/m535_kqueue/run.sh；Linux 宿主只做静态守卫"
echo "════ m535_kqueue_example: 通过 $pass · 失败 $fail ════"
[ "$fail" = 0 ] || exit 1
echo "M535-KQUEUE-EXAMPLE-OK (linux-static)"
