#!/usr/bin/env bash
# ============================================================
# M128（qg-issue 85）门：**扩容分配移出临界区**
# ------------------------------------------------------------
# 病灶（修复前）：px_list_push / px_dict_set / gc_register 在**持 g_gc_mu** 期间做可失败
#   分配（xrealloc / xstrdup）。M127 门已坐实：失败点落在临界区内时，回卷会留锁 ⇒ 假死，
#   故只能退回 _exit(1)（服务中断 ~3s）⇒ 这三处上「OOM ⇒ 请求级 5xx」**尚未**成立。
# 修法（runtime/runtime.c，两阶段）：锁外备货（可失败，无锁在身 ⇒ 请求级 5xx）→ 锁内只做
#   指针发布（无分配、不可失败）；备货不足则解锁重来，重试用尽退化为锁内扩容（M127 行为）。
# 判据：
#   C1..C5 五个站点注入：**500 + 进程存活 + 无锁审计行 + 报「协程隔离点内」+ [px-coro]**
#          （无锁 ⇒ 走常规隔离 ⇒ 请求级 5xx；对照 M127 门的锁内失败 ⇒ _exit(1)）；
#   C6/C7 **不变量**：子协程扩容中被隔离终止，父协程核对「对象完好 + 仍可继续追加」
#          （旧实现留下 cap 与数组长度不一致 ⇒ 下一次追加越界写；新实现备货未发布 ⇒ 零影响）；
#   C8 A/B 对照（PX_GROW_RETRY_MAX=0 走旧锁内路径 + 同尺寸注入）⇒ 进程退出 + 审计列出 g_gc_mu；
#   C9 **M261 连带更新**：rate_limit 建桶已移出 g_rate_mu 临界区 ⇒ 该站点注入**不再命中**
#      （修前会命中并 _exit(1)）。判据移位为「不命中 + 请求正常 + 进程存活」，
#      并把「默认路径是否还有锁内站点」转交守卫 check_lock_alloc.py（M261 门）回答；
#   C10/C11 负控：无注入全 200（默认路径 / 兜底路径两种都测）＋ 自然退出 rc=0；
#   C12 材料完整性。
# 注 1：必须用**仓库自带** tools/px（PXC_HOME=仓库根 ⇒ 用仓库 runtime/）。
# 注 2：站点注入**一次性**且环境变量**每次读** —— 故本门用 /arm 请求在启动后打开钩子
#       （避开启动期与 HTTP 层的无关分配抢先命中），每个用例一个独立进程。
# 用法：bash examples/m128_unlock_grow/verify.sh
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
DIR=examples/m128_unlock_grow
PX=${PX:-$ROOT/tools/px}
BIN=$ROOT/$DIR/build/unlock_grow
PORT=18199
GTHRESH=100000000          # 拉高 GC 阈值：保证存活对象数能涨过对象表初始容量 8192
ARRAY_MIN=131072           # 从 4096 槽扩到 8192 槽时数组字节数（list/vals=131072；keys 需 8192 键）
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

probe() {   # → "HTTP/1.1 200 OK" 或空（不用 curl：避免管道依赖）
  ( exec 3<>/dev/tcp/127.0.0.1/$PORT 2>/dev/null &&
    printf 'GET /health HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n' >&3 &&
    timeout 3 head -1 <&3 ) 2>/dev/null | tr -d '\r'
}
req_full() {   # $1=path $2=outfile —— 收全响应（含 body）
  : > "$2"
  ( exec 3<>/dev/tcp/127.0.0.1/$PORT 2>/dev/null &&
    printf 'GET %s HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n' "$1" >&3 &&
    timeout 20 cat <&3 ) > "$2" 2>/dev/null
  tr -d '\r' < "$2" | head -1
}
body_of() { tr -d '\r' < "$1" | tail -1; }

PID=""; LOG=""
start_bin() {   # $1=tag $2=wait(1=等 READY) [env=val ...]
  local tag="$1" need_ready="$2"; shift 2
  pkill -f "$BIN" 2>/dev/null; sleep 0.4
  LOG=/tmp/m128_${tag}.log; : > "$LOG"
  env HOLD_MS=20000 PX_GC_THRESHOLD=$GTHRESH "$@" "$BIN" >>"$LOG" 2>&1 &
  PID=$!
  local i
  if [ "$need_ready" = 1 ]; then
    for i in $(seq 1 60); do grep -q "M128 READY" "$LOG" && break; sleep 0.25; done
    # M449（缺陷 969）：**READY 行不等于「能服务」** —— 例子里 `spawn http_serve(...)` 之后
    #   立刻 print READY，而 bind/listen 发生在协程真正被调度之后。CPU 争用（分片 jobs=2 绑 2 核）
    #   会把这段窗口拉到可见量级：实测 12 轮里 9 轮 READY 时 18199 尚未监听 ⇒
    #   紧随其后的 `/arm` connect 失败（空响应）⇒ 注入没装上 ⇒ C7 的 5 条断言连带红
    #   （2026-11-28 M449 r1 现场：pass=94 fail=5，全部落在 C7，服务端日志只有 READY 一行）。
    #   修法：READY 之后**必须**再等 /health 真回 200（服务真的能应答）才算就绪；
    #   两段判据分别报错，不再让「READY 已打印」冒充「可服务」。
    local ok200=0
    if grep -q "M128 READY" "$LOG"; then
      for i in $(seq 1 80); do [ "$(probe)" = "HTTP/1.1 200 OK" ] && { ok200=1; break; }; sleep 0.25; done
    fi
    grep -q "M128 READY" "$LOG" || { bad "$tag 启动失败（无 READY）"; tail -3 "$LOG" | sed 's/^/     /'; PID=""; }
    [ -z "$PID" ] || [ "$ok200" = 1 ] || { bad "$tag 启动失败（READY 已打印但 /health 20s 内未就绪 ⇒ listen 未完成）"; tail -3 "$LOG" | sed 's/^/     /'; PID=""; }
  fi
}
alive()  { kill -0 "$PID" 2>/dev/null; }
wait_gone() {   # $1=秒 → 0=已退出 1=仍在
  local n=$1 i
  for i in $(seq 1 $((n*4))); do kill -0 "$PID" 2>/dev/null || return 0; sleep 0.25; done
  return 1
}
kill9() { kill -9 "$PID" 2>/dev/null; wait "$PID" 2>/dev/null; }

# 站点注入用例的公共断言（$1=tag $2=站点名 $3=目标路径 $4=期望 500 的 body 关键字 $5=复跑路径 $6=复跑期望 body）
site_case() {
  local tag="$1" site="$2" path="$3" fup="$4" fbody="$5"
  local H F
  if [ -z "$PID" ]; then return; fi
  req_full "/arm?site=$site&min=$ARRAY_MIN" /tmp/m128_${tag}_arm.out > /dev/null
  H=$(req_full "$path" /tmp/m128_${tag}_tgt.out)
  echo "     $path → '${H:-（无响应）}'"
  case "$H" in *" 5"*) ok "$tag 扩容分配失败 ⇒ 请求级 5xx（M128 目标）";; *) bad "$tag 期望 5xx，实得 '$H'";; esac
  grep -q "px-m128] 注入命中：站点=$site" "$LOG" && ok "$tag 注入确在站点 $site 命中（诊断行在）" || bad "$tag 未见 $site 注入命中行"
  grep -q "临界区外" "$LOG" && ok "$tag 诊断行自述落点=临界区外" || bad "$tag 诊断行缺失"
  grep -q "协程隔离点内 → 只终止本请求" "$LOG" && ok "$tag 报「协程隔离点内 ⇒ 只终止本请求」（进程继续）" || bad "$tag 未走常规隔离文案"
  grep -q "\[px-coro\] 协程运行时错误已隔离" "$LOG" && ok "$tag 有 [px-coro] 隔离行（宿主继续）" || bad "$tag 无 [px-coro] 行"
  grep -q "无法安全回滚" "$LOG" && bad "$tag 竟触发锁审计（说明失败点仍在临界区内！）" || ok "$tag **未**触发锁审计 ⇒ 失败点确在临界区外"
  alive && ok "$tag 进程存活（未 exit(1)）" || bad "$tag 进程已退出"
  [ "$(probe)" = "HTTP/1.1 200 OK" ] && ok "$tag /health 仍 200" || bad "$tag /health 非 200"
  F=$(req_full "$fup" /tmp/m128_${tag}_fup.out)
  if [ "$(body_of /tmp/m128_${tag}_fup.out)" = "$fbody" ]; then
    ok "$tag 注入已消耗 ⇒ 复跑 $fup 正常（body=$fbody）"
  else
    bad "$tag 复跑 $fup body 异常：'$(body_of /tmp/m128_${tag}_fup.out)'（期望 $fbody）"
  fi
  kill9
}

echo "== M128 验证（扩容分配移出临界区：这些站点上的分配失败 ⇒ 请求级 5xx）=="

echo
echo "[0/13] 编译 + 材料自检"
if "$PX" build "$DIR/unlock_grow.px" > /tmp/m128_build.log 2>&1 && [ -x "$BIN" ]; then
  ok "编译成功（$(stat -c%s "$BIN") 字节）"
else
  bad "编译失败"; tail -20 /tmp/m128_build.log | sed 's/^/     /'; exit 1
fi
grep -qa "px-m128" "$BIN" && ok "二进制含 M128 站点注入诊断文案（确认用的是仓库 patched runtime）" \
  || { bad "二进制不含 M128 文案 —— runtime 未重编，本门无效"; exit 1; }
grep -q "PX_GROW_RETRY_MAX" runtime/runtime.c && ok "runtime.c 含兜底开关 PX_GROW_RETRY_MAX" || bad "缺 PX_GROW_RETRY_MAX"

echo
echo "[1/13] C1 list 扩容（站点 list_grow）"
start_bin C1 1
site_case C1 list_grow "/list?n=20000" "/list?n=100" "list=100"

echo
echo "[2/13] C2 dict keys 数组扩容（站点 dict_keys_grow）"
start_bin C2 1
site_case C2 dict_keys_grow "/dict?n=20000" "/dict?n=100" "dict=100"

echo
echo "[3/13] C3 dict vals 数组扩容（站点 dict_vals_grow）"
start_bin C3 1
site_case C3 dict_vals_grow "/dict?n=20000" "/dict?n=100" "dict=100"

echo
echo "[4/13] C4 键副本（站点 dict_key_dup；长键让键副本成为唯一大分配）"
if start_bin C4 1; then :; fi
if [ -n "$PID" ]; then
  req_full "/arm?site=dict_key_dup&min=200" /tmp/m128_C4_arm.out > /dev/null
  H=$(req_full "/dictlong?n=10" /tmp/m128_C4_tgt.out); echo "     /dictlong?n=10 → '${H:-（无响应）}'"
  case "$H" in *" 5"*) ok "C4 键副本分配失败 ⇒ 请求级 5xx";; *) bad "C4 期望 5xx，实得 '$H'";; esac
  grep -q "px-m128] 注入命中：站点=dict_key_dup" "$LOG" && ok "C4 注入命中 dict_key_dup（键副本路径）" || bad "C4 未见 dict_key_dup 命中行"
  grep -q "无法安全回滚" "$LOG" && bad "C4 竟触发锁审计" || ok "C4 未触发锁审计 ⇒ 键副本分配已在锁外"
  alive && ok "C4 进程存活" || bad "C4 进程已退出"
  [ "$(probe)" = "HTTP/1.1 200 OK" ] && ok "C4 /health 仍 200" || bad "C4 /health 非 200"
  req_full "/dict?n=10" /tmp/m128_C4_fup.out > /dev/null
  [ "$(body_of /tmp/m128_C4_fup.out)" = "dict=10" ] && ok "C4 复跑正常（dict=10）" || bad "C4 复跑异常"
  kill9
fi

echo
echo "[5/13] C5 对象表扩容（站点 gc_objs_grow）"
if start_bin C5 1; then :; fi
if [ -n "$PID" ]; then
  req_full "/arm?site=gc_objs_grow&min=$ARRAY_MIN" /tmp/m128_C5_arm.out > /dev/null
  H=$(req_full "/grown?n=9000" /tmp/m128_C5_tgt.out); echo "     /grown?n=9000 → '${H:-（无响应）}'"
  case "$H" in *" 5"*) ok "C5 对象表扩容失败 ⇒ 请求级 5xx";; *) bad "C5 期望 5xx，实得 '$H'";; esac
  grep -q "px-m128] 注入命中：站点=gc_objs_grow" "$LOG" && ok "C5 注入命中 gc_objs_grow" || bad "C5 未见命中行"
  grep -q "无法安全回滚" "$LOG" && bad "C5 竟触发锁审计" || ok "C5 未触发锁审计 ⇒ 对象表扩容已在锁外"
  alive && ok "C5 进程存活" || bad "C5 进程已退出"
  req_full "/grown?n=100" /tmp/m128_C5_fup.out > /dev/null
  [ "$(body_of /tmp/m128_C5_fup.out)" = "objs=100" ] && ok "C5 复跑正常（objs=100）⇒ 对象表在失败后仍可正确扩容" || bad "C5 复跑异常"
  # ★ 共享结构一致性：对象表是全进程共享的；失败后继续大量建对象必须全部成功（旧实现会因
  #   cap 与数组长度不一致而越界写）
  n_all=1
  for i in $(seq 1 100); do
    [ "$(probe)" = "HTTP/1.1 200 OK" ] || { n_all=0; break; }
  done
  [ "$n_all" = 1 ] && ok "C5 失败后连打 100 次请求全 200（对象表一致、服务未退化）" || bad "C5 失败后有请求失败"
  alive && ok "C5 全程进程存活" || bad "C5 最终进程已退出"
  kill9
fi

echo
echo "[6/13] C6 不变量 · list（阶段一：子协程扩容中被隔离 ⇒ 只核对；阶段二：注入已消耗后父协程追加）"
# M470（缺陷 1097）：C6/C7 修前是**单请求**：父协程轮询到 len==4096 后自己插入 ⇒ 这次插入同样要触发
#   161384 字节扩容。只要子协程在该边界被抢占 >1 个轮询周期（200µs），**父协程先撞上一次性注入**
#   ⇒ 请求本身 500（＝产品正确行为，C1 测的就是这个），而门把「200」当唯一合法结局 ⇒ 假红。
#   实测：修前判据在「父协程抢边界」变体上得到与现场**逐字相同**的签名（500 + 命中 1 + 隔离 1）。
#   修法：把插入挪到**第二个请求**，门在两请求之间用日志证明「注入已被子协程消耗」⇒ 竞态从构造上消失。
if start_bin C6 1; then :; fi
if [ -n "$PID" ]; then
  AH=$(req_full "/arm?site=list_grow&min=$ARRAY_MIN" /tmp/m128_C6_arm.out)
  case "$AH" in *" 200"*) ok "C6 /arm 请求已受理（200）";; *) bad "C6 /arm 请求未被受理（'$AH'）⇒ 注入没装上";; esac
  H=$(req_full "/inv?kind=list" /tmp/m128_C6_tgt.out); echo "     /inv?kind=list → '$H'"
  B=$(body_of /tmp/m128_C6_tgt.out); echo "     body=$B"
  case "$H" in *" 200"*) ok "C6 阶段一 200（父协程未受影响）";; *) bad "C6 阶段一期望 200，实得 '$H'";; esac
  case "$B" in *"before=4096"*) ok "C6 阶段一 before=4096（失败点 = 数组满，对象 len 未被改动）";; *) bad "C6 阶段一 body 缺 before=4096";; esac
  case "$B" in *"first=0 last=4095"*) ok "C6 阶段一前 4096 项内容完好（未损坏）";; *) bad "C6 阶段一内容校验失败";; esac
  # 前提自证：注入必须**已经被子协程消耗**（日志实证），这一条早于阶段二的插入
  iso=0
  for i in $(seq 1 40); do grep -q "协程运行时错误已隔离" "$LOG" && { iso=1; break; }; sleep 0.25; done
  grep -q "px-m128] 注入命中：站点=list_grow" "$LOG" && ok "C6 注入确在站点 list_grow 命中（诊断行在）" || bad "C6 未见 list_grow 注入命中行（注入装上了却没命中 ⇒ 触发条件不符）"
  [ "$iso" = 1 ] && ok "C6 前提成立：子协程已被隔离终止（日志实证，早于插入）" || bad "C6 前提不成立：10s 内未见子协程隔离行（注入未被消耗）"
  H2=$(req_full "/inv-insert?kind=list" /tmp/m128_C6_ins.out); echo "     /inv-insert?kind=list → '$H2'"
  B2=$(body_of /tmp/m128_C6_ins.out); echo "     body=$B2"
  case "$H2" in *" 200"*) ok "C6 阶段二 200（注入已消耗 ⇒ 追加触发的扩容成功）";; *) bad "C6 阶段二期望 200，实得 '$H2'";; esac
  case "$B2" in *"tail=999999"*) ok "C6 阶段二 tail=999999";; *) bad "C6 阶段二 tail 校验失败";; esac
  case "$B2" in *"len=4097"*) ok "C6 阶段二 len=4097 ⇒ cap/数组长度一致（可继续追加）";; *) bad "C6 阶段二 len 校验失败";; esac
  NH=$(grep -c "px-m128] 注入命中" "$LOG")
  [ "$NH" = 1 ] && ok "C6 全程只命中 1 次（一次性闸跨两请求成立）" || bad "C6 命中行数=$NH（期望 1）"
  kill9
fi

echo
echo "[7/13] C7 不变量 · dict（同 C6 两阶段；另核对已有键的值完好）"
if start_bin C7 1; then :; fi
if [ -n "$PID" ]; then
  AH=$(req_full "/arm?site=dict_vals_grow&min=$ARRAY_MIN" /tmp/m128_C7_arm.out)
  case "$AH" in *" 200"*) ok "C7 /arm 请求已受理（200）";; *) bad "C7 /arm 请求未被受理（'$AH'）⇒ 注入没装上";; esac
  H=$(req_full "/inv?kind=dict" /tmp/m128_C7_tgt.out); echo "     /inv?kind=dict → '$H'"
  B=$(body_of /tmp/m128_C7_tgt.out); echo "     body=$B"
  case "$H" in *" 200"*) ok "C7 阶段一 200（父协程未受影响）";; *) bad "C7 阶段一期望 200，实得 '$H'";; esac
  case "$B" in *"before=4096"*) ok "C7 阶段一 before=4096（失败点 = 数组满，dict len 未被改动）";; *) bad "C7 阶段一 body 缺 before=4096";; esac
  case "$B" in *"v0=v0 vlast=v4095"*) ok "C7 阶段一首位/末位键值完好（未损坏）";; *) bad "C7 阶段一键值校验失败";; esac
  iso=0
  for i in $(seq 1 40); do grep -q "协程运行时错误已隔离" "$LOG" && { iso=1; break; }; sleep 0.25; done
  grep -q "px-m128] 注入命中：站点=dict_vals_grow" "$LOG" && ok "C7 注入确在站点 dict_vals_grow 命中（诊断行在）" || bad "C7 未见 dict_vals_grow 注入命中行"
  [ "$iso" = 1 ] && ok "C7 前提成立：子协程已被隔离终止（日志实证，早于插入）" || bad "C7 前提不成立：10s 内未见子协程隔离行（注入未被消耗）"
  H2=$(req_full "/inv-insert?kind=dict" /tmp/m128_C7_ins.out); echo "     /inv-insert?kind=dict → '$H2'"
  B2=$(body_of /tmp/m128_C7_ins.out); echo "     body=$B2"
  case "$H2" in *" 200"*) ok "C7 阶段二 200（注入已消耗 ⇒ 插入触发的扩容成功）";; *) bad "C7 阶段二期望 200，实得 '$H2'";; esac
  case "$B2" in *"tail=ok"*) ok "C7 阶段二 tail=ok";; *) bad "C7 阶段二 tail 校验失败";; esac
  case "$B2" in *"len=4097"*) ok "C7 阶段二 len=4097 ⇒ cap/数组长度一致（可继续插入）";; *) bad "C7 阶段二 len 校验失败";; esac
  NH=$(grep -c "px-m128] 注入命中" "$LOG")
  [ "$NH" = 1 ] && ok "C7 全程只命中 1 次（一次性闸跨两请求成立）" || bad "C7 命中行数=$NH（期望 1）"
  kill9
fi

echo "[8/13] C8 A/B 对照：旧路径（PX_GROW_RETRY_MAX=0，锁内扩容）+ 同尺寸注入 ⇒ 仍致命"
if start_bin C8 1 PX_GROW_RETRY_MAX=0 PX_ALLOC_FAIL_MIN=2097152; then :; fi
if [ -n "$PID" ]; then
  [ "$(probe)" = "HTTP/1.1 200 OK" ] && ok "C8 启动正常（旧路径无注入时服务可用）" || bad "C8 启动后 /health 非 200"
  H=$(req_full "/list?n=70000" /tmp/m128_C8_tgt.out); echo "     /list?n=70000 → '${H:-（无响应）}'"
  if wait_gone 15; then ok "C8 同尺寸注入在旧路径上 ⇒ 进程退出（与 C1 的 5xx 形成对照）"; else bad "C8 进程未退出（异常）"; kill9; fi
  grep -q "无法安全回滚" "$LOG" && ok "C8 触发锁审计（证明失败点在临界区内）" || bad "C8 无审计行"
  grep -q "g_gc_mu" "$LOG" && ok "C8 持锁清单列出 &g_gc_mu（可定位）" || bad "C8 清单未列 g_gc_mu"
  grep -q "_exit(1)" "$LOG" && ok "C8 文案说明保留致命语义 _exit(1)" || bad "C8 文案缺处置"
fi

echo
echo "[9/13] C9 M261 连带：rate_limit 建桶已移出临界区 ⇒ 注入不再命中（期望值移位）"
if start_bin C9 1 PX_ALLOC_FAIL_IN_LOCK=g_rate_mu; then :; fi
if [ -n "$PID" ]; then
  H=$(req_full "/rates" /tmp/m128_C9_tgt.out); echo "     /rates → '${H:-（无响应）}'"
  # M261（缺陷 464）：rate_limit 建桶已**两阶段化**（锁外备货 → 锁内只发布）⇒ 该站点
  #   在临界区内**再无分配** ⇒ 注入**不命中**。修前的期望（命中 + 隔离 + _exit(1)）已失效，
  #   按「改行为 ⇒ 期望值移位」把判据翻到**反面**（这正是 M230/M227 立下的纪律）。
  case "$H" in *" 200"*) ok "C9 /rates ⇒ 200（注入未命中 ⇒ 建桶已在锁外，M261 收口生效）";;
                *) bad "C9 /rates 期望 200，实得 '$H'";; esac
  if grep -q "px-locktrack] 注入命中" "$LOG"; then
    bad "C9 仍出现锁内注入命中行 ⇒ 收口回潮（M261 的守卫应在 CI 之前挡住）"
  else
    ok "C9 零锁内注入命中（该站点已不在 g_rate_mu 临界区内分配）"
  fi
  grep -q "无法安全回滚\|_exit(1)" "$LOG" \
    && bad "C9 出现锁审计/致命退出行" || ok "C9 无锁审计行、无 _exit(1)"
  if kill -0 "$PID" 2>/dev/null; then ok "C9 进程存活（对照修前：命中即 _exit(1)）"; else bad "C9 进程已退出"; fi
  H=$(req_full "/health" /tmp/m128_C9b.out); B=$(body_of /tmp/m128_C9b.out)
  [ "$B" = "alive" ] && ok "C9 失败注入不影响服务：/health ⇒ alive" || bad "C9 /health body='$B'"
  kill9
  # 诚实记录（移交给守卫）：默认路径是否**还有**锁内可失败分配站点 —— 不由本门肉眼判断，
  #   由 selfhost/check_lock_alloc.py 的基线回答（M261：6 处 = 4 待收口 + 2 有意保留）。
  if python3 "$ROOT/selfhost/check_lock_alloc.py" --root "$ROOT" >/tmp/m128_C9_guard.log 2>&1; then
    ok "C9 守卫复核：$(head -1 /tmp/m128_C9_guard.log)"
  else
    bad "C9 守卫判红（新增持锁分配）"
  fi
fi

echo
echo "[10/13] C10 负控 · 无注入（默认路径全功能 + 自然退出）"
if start_bin C10 1; then :; fi
if [ -n "$PID" ]; then
  C10_RETRY=0
  for P in "/health:alive" "/list?n=20000:list=20000" "/dict?n=20000:dict=20000" "/grown?n=9000:objs=9000" "/dictlong?n=10:dictlong=10"; do
    PTH=${P%%:*}; EXP=${P##*:}
    H=$(req_full "$PTH" /tmp/m128_C10.out); B=$(body_of /tmp/m128_C10.out)
    # M263：**「缺陷 440（响应串味）」已收口为「未复现」**（如实更正 M260 的记载）——
    #   ① M257 之后我看到的两份 M256 树日志里的失败**都是** `/inv?kind=list tail=999999`
    #      （**门自己的判据 bug**，M260 已另修），**没有一份**是串味 ⇒ 440 的「证据」不成立；
    #   ② M263 的定向复现（examples/m263_resp_crosstalk/）：60 轮 · 420 断言 · **零异常**
    #      （另加 C9 前戏 30 轮 / 210 断言，同样零异常）；
    #   ③ pbuf/fd 生命周期静态审查：**无 fd 复用串味路径**（每个丢弃型释放点都重置 c->fd）。
    #   ⇒ 本处的「疑似 ⇒ 重试一次 + 打一行 ℹ️」正是**掩盖**（真发生会被静默吞掉）⇒ 改成
    #     「**零重试**」硬判据；真发生时**判红**并指向取证器。
    if [ "$B" != "$EXP" ]; then
        C10_RETRY=$((C10_RETRY+1))
        echo "  ℹ️ C10 $PTH 首次 body='$B'（期望 $EXP）—— 疑似**缺陷 440（响应串味）**⇒ 重试一次"
        sleep 0.5
        H=$(req_full "$PTH" /tmp/m128_C10.out); B=$(body_of /tmp/m128_C10.out)
    fi
    if [ "$B" = "$EXP" ]; then ok "C10 $PTH → 200/$EXP"; else bad "C10 $PTH body='$B'（期望 $EXP；状态 '$H'）"; fi
  done
  # M263：**去掉掩盖** —— 修前这里只打一行 ℹ️（「疑似缺陷 440 ⇒ 重试」），等于把**真发生**
  #   静默吞掉。M263 的定向复现（examples/m263_resp_crosstalk/：60 轮 · 420 断言 · 零异常）
  #   + pbuf/fd 生命周期审查（无 fd 复用串味路径）⇒ 期望值收紧为「**一次都不许重试**」，
  #   真发生时**判红**（而不是打一行提示继续走）。
  if [ "$C10_RETRY" = 0 ]; then
    ok "C10 零重试（六条请求一次通过 ⇒ 无「答非所问」）"
  else
    bad "C10 出现 $C10_RETRY 次答非所问（**串味**）⇒ 取证见 examples/m263_resp_crosstalk/"
  fi
  H=$(req_full "/inv?kind=list" /tmp/m128_C10b.out); B=$(body_of /tmp/m128_C10b.out)
  # 无注入时子协程不会被终止 ⇒ 轮询观察到的 len 是**任意**中间值（非 4096），故此处只校验
  #   「首项/末项与末尾追加」的一致性，不校验具体 len。
  # M260（**门自己的判据 bug** · 与缺陷 439/440 无关）：首版要求 `tail=999999`，而那**只在
  #   grower 于扩容时被隔离终止**的前提下成立（C6/C7 有注入）。C10 是**无注入**负控 ⇒
  #   grower **会继续追加**（跑满 20000）⇒ 主协程 push 的 999999 随后被 grower 追加覆盖，
  #   末尾是 grower 的值（实测 tail=4230 / 4860 等，随负载变化）。
  #   ⇒ 无注入档的正确判据是**不变量**：`first=0` 仍是原值（对象完好、未被写坏），
  #     而不是「末尾必为 999999」。实测对照：M256 源码树同红（`fail=6`）⇒ pre-existing。
  case "$B" in *"first=0 last="*) ok "C10 /inv?kind=list 不变量成立（首项仍 0 ⇒ 对象完好）：${B:0:70}";; *) bad "C10 /inv list body='$B'";; esac
  H=$(req_full "/inv?kind=dict" /tmp/m128_C10c.out); B=$(body_of /tmp/m128_C10c.out)
  # 同上：无注入档只判**不变量**（`v0=v0` 首键值仍是原值）。
  case "$B" in *"v0=v0"*) ok "C10 /inv?kind=dict 不变量成立（首键值仍 v0）：${B:0:70}";; *) bad "C10 /inv dict body='$B'";; esac
  grep -q "px-m128]" "$LOG" && bad "C10 无注入却出现 M128 注入行" || ok "C10 无注入时零注入行"
  grep -q "无法安全回滚\|运行时错误" "$LOG" && bad "C10 出现错误/审计行" || ok "C10 无错误行、无审计行"
  if wait_gone 40; then
    wait "$PID" 2>/dev/null; RC=$?
    grep -q "M128 MAIN-EXIT-NORMAL" "$LOG" && [ "$RC" = 0 ] && ok "C10 自然退出、退出码 0" || bad "C10 退出异常 rc=$RC"
  else bad "C10 未自然退出"; kill9; fi
fi

echo
echo "[11/13] C11 负控 · 兜底路径（PX_GROW_RETRY_MAX=0）功能等价、无注入"
if start_bin C11 1 PX_GROW_RETRY_MAX=0; then :; fi
if [ -n "$PID" ]; then
  for P in "/list?n=20000:list=20000" "/dict?n=20000:dict=20000" "/grown?n=9000:objs=9000"; do
    PTH=${P%%:*}; EXP=${P##*:}
    req_full "$PTH" /tmp/m128_C11.out > /dev/null; B=$(body_of /tmp/m128_C11.out)
    if [ "$B" = "$EXP" ]; then ok "C11 兜底路径 $PTH → $EXP"; else bad "C11 $PTH body='$B'（期望 $EXP）"; fi
  done
  grep -q "无法安全回滚\|px-m128]" "$LOG" && bad "C11 出现审计/注入行" || ok "C11 兜底路径无审计、无注入"
  kill9
fi

echo
echo "[12/13] C12 材料完整性"
grep -q "m128_alloc" runtime/runtime.c && ok "runtime.c 含 m128_alloc（阶段 A 分配出口）" || bad "缺 m128_alloc"
for S in list_grow dict_keys_grow dict_vals_grow dict_key_dup gc_objs_grow; do
  grep -q "\"$S\"" runtime/runtime.c && ok "runtime.c 含站点标签 $S" || bad "缺站点标签 $S"
done
grep -q "px_list_push_locked\|px_dict_set_locked" runtime/runtime.c && ok "保留锁内兜底路径（M127 行为）" || bad "缺锁内兜底路径"
[ -f "$DIR/README.md" ] && ok "验收材料 README.md 在" || bad "缺 README.md"
[ -f "$DIR/unlock_grow.px" ] && ok "验收器 unlock_grow.px 在" || bad "缺 unlock_grow.px"
grep -q "PX_GROW_RETRY_MAX" "$DIR/README.md" && ok "README 记录兜底开关与边界" || bad "README 未记录兜底开关"
grep -q "PX_ALLOC_FAIL_SITE" "$DIR/README.md" && ok "README 记录站点注入钩子" || bad "README 未记录站点注入"

echo
echo "[13/13] C13 一次性注入闸「跨线程只算一次」（缺陷 964）"
# 病灶（2026-11-27 19:43 shard3 现场，单进程一份日志 pid=54926）：
#   两行 `[px-m128] 注入命中：站点=dict_vals_grow`（都是 131072 字节）+ 两行「第 1 次」隔离
#   ⇒ 一次性闸是普通 static int，被两条协程线程（协程 = pthread worker）**同时**读到 fired==0；
#     第二次命中落在**父协程**上 ⇒ /inv?kind=dict 自己变 500 ⇒ C7 的 4 条断言连带失败。
#   一次性闸的用途本是「失败后由后续请求验证对象仍完好」，闸漏则后续核对自己也失败 ⇒ 什么都证不了。
# 判据分两面：
#   C13a 契约面（确定性）：占闸必须是**原子交换**，且闸变量仍是进程级单例（不是 __thread）。
#        写回普通置位 / 改成线程局部 ⇒ 本判据立刻红（负控实测见 CHANGELOG M448 R10 节）。
#   C13b 行为面（压力）：两条并发 /inv?kind=dict 各自在 4096 槽扩容 ⇒ 日志命中行**只能 1 行**。
grep -q "__atomic_exchange_n(&fired, 1" runtime/runtime.c \
  && ok "C13a 一次性闸用原子交换占闸（__atomic_exchange_n）" \
  || bad "C13a 一次性闸不是原子占闸（普通 static int ⇒ 两条协程线程会同时判为首次）"
grep -q "static int fired" runtime/runtime.c \
  && ok "C13a 闸变量仍是进程级单例（非 __thread：线程局部会让每条协程都各命中一次）" \
  || bad "C13a 闸变量缺失或被改成线程局部"
if start_bin C13 1; then :; fi
if [ -n "$PID" ]; then
  req_full "/arm?site=dict_vals_grow&min=$ARRAY_MIN" /tmp/m128_C13_arm.out > /dev/null
  req_full "/inv?kind=dict" /tmp/m128_C13_a.out > /dev/null &
  PA=$!
  req_full "/inv?kind=dict" /tmp/m128_C13_b.out > /dev/null &
  PB=$!
  wait "$PA" "$PB" 2>/dev/null
  sleep 0.5
  NH=$(grep -c "px-m128] 注入命中：站点=dict_vals_grow" "$LOG")
  HA=$(head -1 /tmp/m128_C13_a.out | tr -d '\r'); HB=$(head -1 /tmp/m128_C13_b.out | tr -d '\r')
  echo "     两请求：A='$HA' B='$HB' · 命中行数=$NH（期望 1）"
  [ "$NH" = "1" ] && ok "C13b 两协程并发抢同一站点 ⇒ 只命中 1 次（一次性契约跨线程成立）" \
                  || bad "C13b 命中 $NH 次（≠1 ⇒ 后一次命中会打在另一请求的核对面 ⇒ 假红）"
  alive && ok "C13b 进程存活" || bad "C13b 进程已退出"
  grep -q "无法安全回滚" "$LOG" && bad "C13b 触发锁审计（失败点不在临界区外）" || ok "C13b 未触发锁审计"
  kill9
fi

echo
echo "== M128 门结束：pass=$pass fail=$fail =="
[ "$fail" = 0 ] || exit 1
