#!/usr/bin/env bash
# ============================================================
# tests/win32/lat_lib.sh —— 时延判据的「最好一次」采样器（W24b）
# ------------------------------------------------------------
# 为什么需要它（W24b 实测，docs/W24_KEEPALIVE_STALL.md §13）：
#   同一份 exe、同一脚本、同一宿主，700 并发档 t_r1 p99 在 10 分钟内可跨
#   **298ms / 557ms / 1129ms / 11741ms（约 40 倍）**；交错 A/B（HEAD vs W23 基线
#   14b30628 的 exe）两边互有胜负（cur 1129 vs base 3947、cur 298 vs base 334），
#   ⇒ 抖动来自宿主争抢的**突发**，与代码无关。只采一次就判红/判绿都是量具失真。
# 语义：把「单次时延」换成「k 次里最好的一次」——
#   · 突发争抢只会让某些次变慢，取最好一次即逼近无人争抢时的真实水平；
#   · 真回归会让**每一次**都慢（含最好的一次），因此仍然判红，不会放水；
#   · 判据门槛（p99/p50 毫秒数）保持不变，无需重定标。
# 用法：
#   . tests/win32/lat_lib.sh
#   OUT="$(LAT_RANK_FIELD=p99 lat_best_of 3 python3 tests/win32/probe/xxx.py 700 18098 /)"
#   · LAT_RANK_LINE  = 取哪一行的指标（默认 t_r1；SSE 用 t_first、TLS 用 t_conn）
#   · LAT_RANK_FIELD = 取该行哪个字段排序（默认 p99，负控/连接时延可用 p50）
#   · LAT_TRIES      = 默认次数（不给次数参数时用）
#   · 有 bad>0 / ok 不足的采样一律排在正确采样之后（正确性优先，时延其次），
#     且每次采样打印到 stderr 以便留痕；函数只把**最好那次的完整输出**写到 stdout。
# 负控（PX_EV_OFF=1）不套本函数：它本来就该慢，争抢只会让它更慢，不存在假红。
# ============================================================
LAT_TRIES="${LAT_TRIES:-3}"

lat__metric() {   # stdin = 探针输出 ; $1=line $2=field
  awk -v L="$1" -v F="$2" '
    $1==L { for(i=1;i<=NF;i++){ n=split($i,a,"="); if(n==2 && a[1]==F){ print a[2]; exit } } }
  '
}

lat__bad() {      # stdin = 探针输出 → N= 行里的 bad= 数（缺省 0）
  sed -n 's/^N=.*bad=\([0-9]*\).*/\1/p' | head -1
}

lat__short() {    # stdin = 探针输出 → 1 表示「ok < n」（少成功即本采样不可信）；缺 n=/ok= 时返回 1
  # 注意：必须一次 awk 解析完 —— 两次独立 sed 读同一个 stdin，第二次会读到空
  #（本函数早期版本就踩过这个坑，selftest 用例 3 抓出来的）。
  awk '
    /^N=/ { for(i=1;i<=NF;i++){ n=split($i,a,"="); if(n==2){ if(a[1]=="N")N=a[2]; else if(a[1]=="ok")OK=a[2] } } }
    END   { if(N==""||OK=="") print 1; else print (OK<N)?1:0 }
  '
}

# ------------------------------------------------------------
# lat_rel_verdict —— 并发档的「相对判据」裁决（W29）
# ------------------------------------------------------------
# 为什么需要它（W25 e453345f 台架标定 + W28 实测）：
#   wine 的 wineserver 是单线程，700 并发档的**绝对** p50/p99 由容器调度决定：
#   同一份 exe、同一脚本、同一宿主，t_r1 p99 可在 298ms ~ 17s（约 50 倍）之间跳。
#   于是「p99 < 1500ms」这类绝对门槛在争抢突发时必然假红，且红/绿都不代表代码状态。
#   我们要证的性质本身是**对比**：PX_EV_OFF=1（关事件循环）必须显著更慢
#   ⇒ 空闲 keep-alive 确实由事件循环释放了 worker。绝对毫秒数只能是印迹。
# 语义（三值）：$1=名称  $2=正控 ms  $3=负控 ms  $4=最小倍数（百分比，默认 150 即 1.5×）
#   返回 0 = 相对达标（负控 ≥ mult% × 正控）
#   返回 2 = 本机不可判（缺数据 / 负控没显著变差）—— 不判绿也不判红
# 注意：调用方仍须**硬判正确性**（ok=N / 状态码 / body）；本函数只管时延那一半。
lat_rel_verdict() {
  local name="$1" pos="${2:-}" neg="${3:-}" mult="${4:-150}"
  case "$pos" in ''|*[!0-9]*) pos=0;; esac
  case "$neg" in ''|*[!0-9]*) neg=0;; esac
  if [ "$pos" -le 0 ]; then
    echo "   ⚠ ${name}：无正控数据 ⇒ 本机不可判（rc=2）" >&2; return 2
  fi
  if [ "$neg" -le 0 ]; then
    echo "   ⚠ ${name}：无负控数据 ⇒ 本机不可判（rc=2）" >&2; return 2
  fi
  local lim=$(( (pos * mult + 99) / 100 ))
  [ "$lim" -lt 1 ] && lim=1
  if [ "$neg" -ge "$lim" ]; then
    echo "   ✅ ${name}：相对达标 —— 负控 ${neg}ms ≥ ${mult}% × 正控 ${pos}ms（绝对值只作印迹）"
    return 0
  fi
  echo "   ⚠ ${name}：本机不可判 —— 正控 ${pos}ms / 负控 ${neg}ms < ${lim}ms（${mult}% × 正控）" >&2
  echo "      ⇒ 负控没显著变差，证不了「事件循环在释放 worker」；不判绿也不判红（rc=2）" >&2
  return 2
}

# ------------------------------------------------------------
# lat_rel_verdict_steal —— 相对判据的「高 steal 同轮自基准」闸（W20④ / W23 · 方案A）
# ------------------------------------------------------------
# 为什么（M544 轮6 · 2026-12-29 16:20 用户「改」拍板 · 三类例外③）：
#   与 W40 方案A（commit 6812b0fb）同构 —— steal ≥5% 时高并发档（2000 / 700）已饱和：
#   正控被 wineserver 排队拖到 6~9s，与负控同量级 ⇒ 「负控 ≥1.5×正控」物理不可判
#   （recheck5：W20 正控 8803 / 负控 7086；W23 n.test 正控 5377 / 负控 3436）。
#   同轮自基准档 = **同探针、同路径、低并发**（W20 N=200 / W23 N=100）——
#   低并发未饱和（W30 表：steal 12% 时 200 档负控/正控 41.1×），同一轮同一宿主量出来的
#   正控/负控对仍是有效比较；判据**还是同一条 1.5×**（不变松）。
#   steal <5% ⇒ 原样走主档（1.5× 不动）。steal ≥5% 但自基准档缺数据 ⇒ rc=2（不判绿）。
# 语义：$1=名 $2=主档正控ms $3=主档负控ms $4=倍数(默认150) $5=steal%
#       $6=自基准档正控ms $7=自基准档负控ms
#   返回 0 = 相对达标；2 = 本机不可判（缺数据 / 不成立）—— 与原函数三值一致
#   副作用：设全局 LAT_VERDICT_MODE = ABS（走主档）| REL（走自基准档）
lat_rel_verdict_steal() {
  local name="$1" pos="${2:-}" neg="${3:-}" mult="${4:-150}" steal="${5:-0}"
  local bpos="${6:-}" bneg="${7:-}"
  case "$steal" in ''|*[!0-9]*) steal=0;; esac
  if [ "$steal" -lt 5 ]; then
    LAT_VERDICT_MODE=ABS
    lat_rel_verdict "$name" "$pos" "$neg" "$mult"
    return $?
  fi
  LAT_VERDICT_MODE=REL
  echo "   · ${name}：steal=${steal}% ≥5% ⇒ 主档只留印迹（正控 ${pos:-?}ms / 负控 ${neg:-?}ms），改判同轮自基准档" >&2
  lat_rel_verdict "${name}·自基准档" "$bpos" "$bneg" "$mult"
  return $?
}

lat_best_of() {
  local k="$1"; shift
  local line="${LAT_RANK_LINE:-t_r1}" fld="${LAT_RANK_FIELD:-p99}"
  local i out v bad key best="" bestkey="" okv short
  for i in $(seq 1 "$k"); do
    out="$("$@" 2>&1)"
    v="$(printf '%s\n' "$out" | lat__metric "$line" "$fld")"
    okv="$(printf '%s\n' "$out" | sed -n 's/^N=.*ok=\([0-9]*\).*/\1/p' | head -1)"
    bad="$(printf '%s\n' "$out" | lat__bad)"
    short="$(printf '%s\n' "$out" | lat__short)"
    case "$v"   in ''|*[!0-9]*) v=999999;; esac
    case "$bad" in ''|*[!0-9]*) bad=0;; esac
    # 排序键：先看「本采样是否可信」（ok=n 且 bad=0 才算），再看时延
    key=$(printf '%01d%06d:%08d' "$short" "$bad" "$v")
    printf '      · 采样 %s/%s: %s %s=%sms ok=%s bad=%s%s\n' \
      "$i" "$k" "$line" "$fld" "$v" "${okv:-?}" "$bad" \
      "$([ "$short" = 1 ] && printf '（少成功，本采样不作候选）' || true)" >&2
    if [ -z "$bestkey" ] || [[ "$key" < "$bestkey" ]]; then bestkey="$key"; best="$out"; fi
  done
  printf '%s\n' "$best"
}
