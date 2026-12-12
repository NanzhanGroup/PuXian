#!/usr/bin/env bash
# ============================================================
# check_m456_server_hooks.sh —— M456（缺口 GA-1 / GA-2）：px_serve 请求钩子 + 真实客户端 IP
# ------------------------------------------------------------
# 被测产品面（runtime/runtime.c，动 http 核心）：
#   GA-1  opts{pre_handler}：在 CORS/限流之后、vhost/route/**静态**之前执行；
#         null 继续、非 null 短路（与 middleware 同语义）；opts{auth} 是其 Basic 简写。
#         —— 修前 px_serve 连这个键都不收（R1002 未知键），且 middleware 只拦 route
#             ⇒ 静态文件裸奔（缺陷 983 的运行时侧）。
#   GA-2  client_ip(req[, trusted_proxies]) + opts{trusted_proxies}；
#         内置限流与内建**共用同一解析**；req.version 截断到 token
#         —— 修前 px_serve 的 req.version 是整段原始请求头，http_serve 轨却是 "HTTP/1.1"。
#
# 判据：
#   P   前提：tools/px · runtime.c · verify.sh（缺 ⇒ rc=3 ENV）
#   C0  工作目录可写（mktemp -d；CI 上 /data 不可创建 —— 缺陷 967 的教训）
#   C1  行为面：examples/m456_server_hooks/verify.sh 全绿（18P/0F 计数写死在 verify 里）
#   C2  静态：px_pre_hook_run 定义 1 + 调用 1，且调用点**在静态段之前**（行号比较）
#   C3  静态：client_ip 声明 1 + 注册 1；限流块调用 px_client_ip_of；旧的手剥 IP 已清零
#   C4  静态：opts 键表含三键；ver 截断（旧写法清零）
#   C5  负控（配置矛盾）：auth 与 pre_handler 同时给 ⇒ rc≠0 且 stderr 含「不能同时给」
# 退出码：0 全绿 / 1 有红 / 3 ENV
# ============================================================
set -uo pipefail
SELF_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=${REPO:-$(cd "$SELF_DIR/.." && pwd)}
RT_C="$REPO/runtime/runtime.c"
PX="$REPO/tools/px"
VERIFY="$REPO/examples/m456_server_hooks/verify.sh"

OUT=${M456_OUT:-}
CLEAN_OUT=0
if [ -z "$OUT" ]; then
  OUT=$(mktemp -d "${TMPDIR:-/tmp}/m456-hooks-gate.XXXXXX") || { echo "[m456] ENV：无法创建工作目录 ⇒ rc=3"; exit 3; }
  CLEAN_OUT=1
fi
trap '[ "$CLEAN_OUT" = 1 ] && rm -rf "$OUT"' EXIT

pass=0; fail=0
ck() { if [ "$2" = "$3" ]; then echo "✓ $1"; pass=$((pass+1)); else echo "✗ $1（want [$3] got [$2]）"; fail=$((fail+1)); fi; }
say() { echo "[m456] $*"; }

# ── P 前提 ──
[ -x "$PX" ]     || { say "ENV：缺 $PX ⇒ rc=3"; exit 3; }
[ -f "$RT_C" ]   || { say "ENV：缺 $RT_C ⇒ rc=3"; exit 3; }
[ -f "$VERIFY" ] || { say "ENV：缺 $VERIFY ⇒ rc=3"; exit 3; }

# ── C0 ──
mkdir -p "$OUT" 2>/dev/null || { say "ENV：工作目录不可创建（$OUT）⇒ rc=3"; exit 3; }
ck "C0 工作目录可写" "$([ -w "$OUT" ] && echo yes || echo no)" yes

# ── C1 行为面在独立门 m456_server_hooks_smoke（examples/m456_server_hooks/verify.sh）──
#   拆开的原因（同 M453 的 m453_builtin / m453_builtin_smoke）：行为面要编译 3 个判据体，
#   与静态判据混在一个单元里会让「静态锚点红了」和「行为红了」混在一条日志里，也拖长单个门。
#   本门只判「入口在位」；真正的 19 条断言 + 2 条负控在 smoke 门（registry 里单独登记）。
ck "C1 行为面入口可执行" "$([ -x "$VERIFY" ] && echo yes || echo no)" yes
ck "C1 行为面在 registry 有独立入口" "$(grep -c 'run m456_server_hooks_smoke bash examples/m456_server_hooks/verify.sh' "$REPO/selfhost/gates.registry.sh" || true)" 1

# ── C2 静态：钩子调用点必须先于静态段 ──
ck "C2 px_pre_hook_run 定义 1 处" "$(grep -c '^static int px_pre_hook_run(PxHttpOut\* pout' "$RT_C" || true)" 1
ck "C2 px_pre_hook_run 调用 1 处" "$(grep -c 'if (px_pre_hook_run(pout, req, method, path' "$RT_C" || true)" 1
call_ln=$(grep -n 'if (px_pre_hook_run(pout, req, method, path' "$RT_C" | head -1 | cut -d: -f1)
# ⚠️ M456（缺陷 1010 · 2026-12-01）：锚点**必须**用 ASCII 代码行，不能用中文注释当锚点。
#   原因（m284 O1）：判据串的 CJK 骨架必须在全仓有**生产者**，而注释行按 O1 规则只算「引用」
#   ⇒ `^    // 6. 路径映射 + 目录隔离` 的骨架「路径映射」只在注释里出现（runtime.c + 旧 Rust 源）
#   ⇒ m284 判「凭空判据串」红，整条链 NO-GO（M456 首次全量门实测）。
#   改成段首**代码行**作锚点：语义不变（仍是「该段起点」），且锚点消失时 C2 前提行会判红。
vhost_ln=$(grep -n 'LXValue root_v = px_get_global("__px_docroot");' "$RT_C" | head -1 | cut -d: -f1)
static_ln=$(grep -n '^    const char\* docroot = px_vhost_docroot();' "$RT_C" | head -1 | cut -d: -f1)
ck "C2 前提：三处行号可解析（call=${call_ln:-?} vhost=${vhost_ln:-?} static=${static_ln:-?}）" \
   "$([ -n "${call_ln:-}" ] && [ -n "${vhost_ln:-}" ] && [ -n "${static_ln:-}" ] && echo yes || echo no)" yes
ck "C2 钩子先于静态段（call < static）" \
   "$([ -n "${call_ln:-}" ] && [ -n "${static_ln:-}" ] && [ "$call_ln" -lt "$static_ln" ] && echo yes || echo no)" yes
ck "C2 钩子先于 vhost（call < vhost）" \
   "$([ -n "${call_ln:-}" ] && [ -n "${vhost_ln:-}" ] && [ "$call_ln" -lt "$vhost_ln" ] && echo yes || echo no)" yes

# ── C3 静态：client_ip 单一源 ──
ck "C3 client_ip 声明 1 处" "$(grep -c 'static LXValue bi_client_ip(LXValue\* args, int nargs, void\* ctx);' "$RT_C" || true)" 1
ck "C3 client_ip 注册 1 处" "$(grep -c 'px_set_global("client_ip"' "$RT_C" || true)" 1
ck "C3 px_client_ip_of 定义 1 处" "$(grep -c '^void px_client_ip_of(const LXValue\* req, char\* out, size_t n) {' "$RT_C" || true)" 1
ck "C3 限流块调用 px_client_ip_of" "$(grep -c 'px_client_ip_of(&req, ipbuf, sizeof(ipbuf));' "$RT_C" || true)" 1
# 旧的手剥 IP（限流块内 strrchr/snprintf+colon）必须清零 —— 它是「两张口径」的载体
ck "C3 旧手剥 IP 已清零" "$(grep -c 'char\* colon = strrchr(ipbuf' "$RT_C" || true)" 0
# 钩子和限流共用同一解析（pre_hook 的 auth 分支也走 px_client_ip_of）
ck "C3 pre_hook 日志走同一解析" "$(grep -c 'px_client_ip_of(&req, ipb, sizeof(ipb));' "$RT_C" || true)" 1
# per-route 限流（runtime_route.c）也必须走同一解析 —— 修前它自己手剥 ip:port（第二张口径）
RT_ROUTE="$REPO/runtime/runtime_route.c"
ck "C3 per-route 限流走同一解析" "$(grep -c 'px_client_ip_of(&req, ipbuf, sizeof(ipbuf));' "$RT_ROUTE" || true)" 1
ck "C3 per-route 旧手剥已清零" "$(grep -c 'char\* colon = strrchr(ipbuf' "$RT_ROUTE" || true)" 0

# ── C4 静态：opts 键表 + version 截断 ──
for k in pre_handler auth trusted_proxies; do
  ck "C4 opts 键表含 $k" "$(grep -c "\"$k\"," "$RT_C" || true)" 1
done
# M509-E（D1216，2026-12-12）后 ver 的**初值**从 "HTTP/1.1" 改成 ""：缺版本 400 / 非
#   1.0|1.1 → 505 由严格校验接管（http_serve 轨早已同口径）。判据真要守的是「截断到 token」，
#   不是初值字面 ⇒ 锚点换成「char[16] 缓冲 + 截断上界 sizeof(ver)-1 + 截断后置 0」三件，
#   宽度（16）与截断语义都在；负控：删掉上界那一行 ⇒ 本条必红（已实测，见交接单 §5）。
ck "C4 ver 缓冲仍为 char[16]" "$(grep -c 'char ver\[16\] = "";' "$RT_C" || true)" 1
ck "C4 ver 截断上界 sizeof(ver)-1" "$(grep -c 'vlen < (int)sizeof(ver) - 1' "$RT_C" || true)" 1
ck "C4 ver 截断后置 0 收尾" "$(grep -c 'ver\[vlen\] = 0;' "$RT_C" || true)" 1
ck "C4 旧的全长 ver 指针已清零" "$(grep -c 'const char\* ver = sp2 ? sp2 + 1' "$RT_C" || true)" 0

# ── C5 负控：auth + pre_handler 同时给 ⇒ R1002 ──
cat > "$OUT/conflict.px" <<'PXEOF'
def pre(req):
    return null

def serve():
    px_serve(28994, "/tmp", 10000, {"auth": "u:p", "pre_handler": pre})
spawn serve()
sleep(200)
print("SHOULD-NOT-REACH")
PXEOF
if ( cd "$REPO" && "$PX" build "$OUT/conflict.px" ) > "$OUT/conflict-build.log" 2>&1; then
  ( cd "$REPO" && "$OUT/build/conflict" ) > "$OUT/conflict-run.log" 2>&1
  rc_c=$?
  ck "C5 冲突配置非零退出" "$([ $rc_c -ne 0 ] && echo yes || echo no)" yes
  ck "C5 冲突配置点名「不能同时给」" "$(grep -c '不能同时给' "$OUT/conflict-run.log" || true)" 1
else
  echo "✗ C5 负控构建失败（负控本身坏了，不算通过）"; tail -8 "$OUT/conflict-build.log"; fail=$((fail+1))
fi

echo "── M456 服务端钩子门：${pass} 通过 / ${fail} 失败 ──"
if [ "$fail" -ne 0 ]; then
  echo "M456-SERVER-HOOKS-GATE=FAIL"
  exit 1
fi
echo "M456-SERVER-HOOKS-GATE=OK"
exit 0
