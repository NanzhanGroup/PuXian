#!/bin/bash
# ============================================================
# dy-px-cache-gc.sh —— PuXian 编译缓存的**有界**回收（缺陷 866-2）
# ------------------------------------------------------------
# 为什么有它（2026-11-25 实测）：
#   <仓库>/.buildcache 4.9G / 1206 条（11-24 记录 2.3G / 588 —— 已翻倍）
#   全量门一轮 +25MB，从不回收 ⇒ 磁盘单增。原来只有一次性脚本（在 /tmp，早被清），
#   缺的是「常驻 + 有上限 + 自己不静默失败」的机制。
#
# 判据（不是「删了点东西」）：
#   P1 保护项必须仍在：.rtcache/bin · .rtcache/.semmap（显式 PX_KEEP_KEY 也要在）
#   P2 上限生效：回收后 buildcache ≤ MAX_BUILD_MB、rtcache ≤ MAX_RT_MB；否则 rc=4
#   P3 正在用的键不碰：mtime 在 YOUNG_MIN 分钟内的键跳过
#   P4 只删「目录形键」（32 位 / 16 位十六进制名）；bin、.semmap 等非键项一律不动
#   P5 有裕度：目标 = 上限 - HEADROOM_MB，且收工后**重新实测**；仍超上限时再收一趟（至多 3 趟）
#      （缺陷 1002 · 2026-11-29 23:24：旧口径「正好收到上限」⇒ 并发编译在回收期间写出的
#       增量不计入内部计数，收工实测 12017.7MB > 12000MB，只超 0.15% 就 rc=4 叫人工）
#   N1 负控：3 个过期键 + 1 个年轻键 ⇒ 只删过期键
#   N2 负控：上限不可达 ⇒ rc=4（不许「删不动当成功」）
#   N4 负控：收到「上限-裕度」而非「正好上限」
#
# 内部单位一律 KB（du -sm 对小于 1MB 的目录取整为 0，会把判据变哑）。
#
# 用法：dy-px-cache-gc.sh [--check] [--self-test] [--repo DIR]
# 退出码：0 成功 / 1 判据失败（保护项缺失等）/ 3 环境不成立 / 4 上限未达成
# ============================================================
set -uo pipefail

REPO=${PX_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}   # 按脚本位置推导（缺陷 300 / M317：不写死开发机路径）
MAX_BUILD_MB=${MAX_BUILD_MB:-6000}
MAX_RT_MB=${MAX_RT_MB:-5000}
YOUNG_MIN=${YOUNG_MIN:-120}
HEADROOM_MB=${HEADROOM_MB:-300}   # 裕度（缺陷 1002）：目标=上限-裕度，留给回收期间的并发增量
MODE=apply

while [ $# -gt 0 ]; do
  case "$1" in
    --check)     MODE=check; shift ;;
    --self-test) MODE=selftest; shift ;;
    --repo)      REPO="$2"; shift 2 ;;
    *) echo "❌ 未知参数：$1" >&2; exit 3 ;;
  esac
done

# ── M446（缺陷 944）：REPO 必须真的是 PuXian 仓 ──
#   部署副本住 /usr/local/sbin ⇒ 按脚本位置推导得到 /usr/local（不是仓）
#   ⇒ 旧口径会「什么都没找到、也什么都不报」地 rc=0 退出 = **静默空转**
#   （缺陷 866 家族：删不动当成功）。部署时由 systemd 单元给
#   PX_REPO=/data/code/puxian（见 dy-px-cache-gc.service 的 Environment=）。
if [ "$MODE" != selftest ] && [ ! -f "$REPO/selfhost/px_cache_gc.sh" ]; then
  echo "ENV: REPO=$REPO 不是 PuXian 仓（缺 selfhost/px_cache_gc.sh）；部署副本请由 systemd 单元提供 PX_REPO=<仓库路径>" >&2
  exit 3
fi

log()  { echo "[$(date '+%F %T')] $*"; }
dir_kb(){ du -sk "$1" 2>/dev/null | awk '{print $1}'; }
mb()   { awk -v k="$1" 'BEGIN{printf "%.1f", k/1024}'; }

# ── 自测（夹具在 /tmp，不碰真缓存）────────────────────────────
selftest() {
  local rc=0 old
  old=$(date -d '10 days ago' '+%Y%m%d%H%M' 2>/dev/null) || old=197001010000

  local T; T=$(mktemp -d /tmp/pxcachegc.XXXXXX) || return 3
  mkdir -p "$T/.rtcache/bin" "$T/.buildcache"; touch "$T/.rtcache/.semmap"
  local k
  for k in aaaa0000000000000000000000000001 bbbb0000000000000000000000000001 cccc0000000000000000000000000001; do
    mkdir -p "$T/.buildcache/$k"; dd if=/dev/zero of="$T/.buildcache/$k/o" bs=1M count=2 2>/dev/null
    touch -t "$old" "$T/.buildcache/$k" "$T/.buildcache/$k/o"
  done
  mkdir -p "$T/.buildcache/eeee0000000000000000000000000001"; dd if=/dev/zero of="$T/.buildcache/eeee0000000000000000000000000001/o" bs=1M count=2 2>/dev/null

  MAX_BUILD_MB=0 MAX_RT_MB=0 YOUNG_MIN=120 PX_KEEP_KEY= _run_gc "$T" quiet >/dev/null 2>&1
  local rc1=$?
  local left; left=$(ls -1 "$T/.buildcache" 2>/dev/null | grep -cE '^[0-9a-f]{32}$')
  if [ "$left" = 1 ] && [ -d "$T/.buildcache/eeee0000000000000000000000000001" ]; then
    echo "✅ N1 只删过期键（留年轻键 1 个）"
  else
    echo "❌ N1 期望留 1 个，实际 $left"; rc=2
  fi
  if [ -d "$T/.rtcache/bin" ] && [ -f "$T/.rtcache/.semmap" ]; then
    echo "✅ P1 保护项仍在"
  else
    echo "❌ P1 保护项被删"; rc=2
  fi
  if [ "$rc1" = 4 ]; then
    echo "✅ N2 上限不可达 ⇒ rc=4（响亮，不静默）"
  else
    echo "❌ N2 期望 rc=4，实际 rc=$rc1"; rc=2
  fi
  rm -rf "$T"

  # N3：显式保护键不许被删
  local T2; T2=$(mktemp -d /tmp/pxcachegc2.XXXXXX)
  mkdir -p "$T2/.rtcache/bin" "$T2/.buildcache"; touch "$T2/.rtcache/.semmap"
  mkdir -p "$T2/.rtcache/1111000000000001" "$T2/.rtcache/2222000000000002"
  dd if=/dev/zero of="$T2/.rtcache/1111000000000001/o" bs=1M count=2 2>/dev/null
  dd if=/dev/zero of="$T2/.rtcache/2222000000000002/o" bs=1M count=2 2>/dev/null
  touch -t "$old" "$T2/.rtcache/1111000000000001" "$T2/.rtcache/2222000000000002"
  MAX_BUILD_MB=9999 MAX_RT_MB=0 YOUNG_MIN=120 PX_KEEP_KEY=1111000000000001 _run_gc "$T2" quiet >/dev/null 2>&1
  local rc3=$?
  if [ "$rc3" = 4 ] && [ -d "$T2/.rtcache/1111000000000001" ] && [ ! -d "$T2/.rtcache/2222000000000002" ]; then
    echo "✅ N3 显式保护键保留、其余过期键回收"
  else
    echo "❌ N3 期望保 key1111 删 key2222 且 rc=4（实际 rc=$rc3）"; rc=2
  fi
  # N4（缺陷 1002）：有裕度 —— 收到「上限-裕度」而不是「正好等于上限」。
  #   期望：10 键×2MB=20MB，MAX=8MB、HEADROOM=4MB ⇒ 目标 4MB（留 2 键），rc=0。
  #   若裕度被忽略（旧口径）⇒ 停在 8MB（留 4 键）⇒ 本项判红。
  local T3; T3=$(mktemp -d /tmp/pxcachegc3.XXXXXX) || { echo "❌ N4 夹具创建失败"; rc=2; }
  if [ -n "${T3:-}" ]; then
    mkdir -p "$T3/.rtcache/bin" "$T3/.buildcache"; touch "$T3/.rtcache/.semmap"
    local kk i
    for i in 1 2 3 4 5 6 7 8 9 10; do
      kk=$(printf '%032x' "$i"); mkdir -p "$T3/.buildcache/$kk"
      dd if=/dev/zero of="$T3/.buildcache/$kk/o" bs=1M count=2 2>/dev/null
      touch -t "$old" "$T3/.buildcache/$kk" "$T3/.buildcache/$kk/o"
    done
    MAX_BUILD_MB=8 MAX_RT_MB=9999 YOUNG_MIN=120 HEADROOM_MB=4 PX_KEEP_KEY= _run_gc "$T3" quiet >/dev/null 2>&1
    local rc4=$?
    local sz3; sz3=$(( $(dir_kb "$T3/.buildcache") / 1024 ))
    if [ "$rc4" = 0 ] && [ "$sz3" -le 4 ]; then
      echo "✅ N4 裕度生效（收到 ${sz3}MB ≤ 目标 8-4=4MB，而非卡在 8MB）"
    else
      echo "❌ N4 期望 rc=0 且 ≤4MB，实际 rc=$rc4 size=${sz3}MB"; rc=2
    fi
    rm -rf "$T3"
  fi


  rm -rf "$T2"

  [ $rc = 0 ] && echo "SELFTEST-OK" || echo "SELFTEST-FAIL"
  return $rc
}

# ── 单趟回收（$1=目录 $2=键名十六进制位数 $3=目标KB $4=保护键）──
#    输出 "removed freed 最终KB"：最终KB 是**本趟结束时重新实测**的值（不信累计值）
_sweep() {
  local D="$1" HEXN="$2" target="$3" keep="$4"
  local cur; cur=$(dir_kb "$D")
  local removed=0 freed=0 kb d
  if [ "$cur" -gt "$target" ]; then
    while IFS= read -r d; do
      [ "$cur" -le "$target" ] && break
      [ -n "$keep" ] && [ "$(basename "$d")" = "$keep" ] && continue
      kb=$(dir_kb "$d")
      rm -rf "$d" && { cur=$((cur - kb)); removed=$((removed+1)); freed=$((freed+kb)); }
    done < <(find "$D" -maxdepth 1 -type d -regextype posix-extended -regex ".*/[0-9a-f]{$HEXN}" \
               -mmin +"$YOUNG_MIN" -printf '%T@ %p\n' 2>/dev/null | sort -n | cut -d' ' -f2- 2>/dev/null)
  fi
  echo "$removed $freed $cur"
}


# ── 真回收（$1=repo $2=quiet）────────────────────────────────
_run_gc() {
  local R="$1" Q="${2:-}"
  local B="$R/.buildcache" RT="$R/.rtcache"
  [ -d "$B" ] || { echo "ENV: 缺 $B"; return 3; }
  [ -d "$RT" ] || { echo "ENV: 缺 $RT"; return 3; }
  local keep="${PX_KEEP_KEY:-}"

  local bkb rkb; bkb=$(dir_kb "$B"); rkb=$(dir_kb "$RT")
  [ -z "$Q" ] && log "before: buildcache=$(mb "$bkb")MB rtcache=$(mb "$rkb")MB keep=${keep:-none} headroom=${HEADROOM_MB}MB"

  local max_b=$(( MAX_BUILD_MB * 1024 )) max_r=$(( MAX_RT_MB * 1024 ))
  local hr=$(( HEADROOM_MB * 1024 ))
  local tgt_b=$(( max_b - hr )); [ "$tgt_b" -lt 0 ] && tgt_b=0
  local tgt_r=$(( max_r - hr )); [ "$tgt_r" -lt 0 ] && tgt_r=0
  local removed=0 freed=0 pass=0 prev=-1 out r f rest

  # P5（缺陷 1002）：目标=上限-裕度；收工后**重新实测**，仍超上限⇒再收一趟（至多 3 趟，无进展即停）。
  #   旧口径「正好收到上限」把回收期间的并发增量漏在计数外 ⇒ 收工实测回到上限之上，
  #   误报「可删键不足，需人工」（2026-11-29 23:24 实况 12017.7/12000MB，只超 0.15%）。
  if [ "$MODE" != check ]; then
    while [ "$pass" -lt 3 ]; do
      pass=$((pass+1))
      if [ "$bkb" -gt "$tgt_b" ]; then
        out=$(_sweep "$B" 32 "$tgt_b" ""); r=${out%% *}; rest=${out#* }; f=${rest%% *}; bkb=${rest##* }
        removed=$((removed+r)); freed=$((freed+f))
      fi
      if [ "$rkb" -gt "$tgt_r" ]; then
        out=$(_sweep "$RT" 16 "$tgt_r" "$keep"); r=${out%% *}; rest=${out#* }; f=${rest%% *}; rkb=${rest##* }
        removed=$((removed+r)); freed=$((freed+f))
      fi
      bkb=$(dir_kb "$B"); rkb=$(dir_kb "$RT")        # 实测复核，不信累计值
      if [ "$bkb" -le "$max_b" ] && [ "$rkb" -le "$max_r" ]; then break; fi
      [ "$removed" = "$prev" ] && break               # 本趟无进展 ⇒ 可删键确实不足
      prev=$removed
    done
  fi


  local rc=0
  [ -d "$RT/bin" ]    || { echo "P1-FAIL: .rtcache/bin 缺失"; rc=1; }
  [ -f "$RT/.semmap" ]|| { echo "P1-FAIL: .rtcache/.semmap 缺失"; rc=1; }
  if [ -n "$keep" ] && [ ! -d "$RT/$keep" ]; then echo "P1-FAIL: 显式保护键 $keep 被删"; rc=1; fi

  bkb=$(dir_kb "$B"); rkb=$(dir_kb "$RT")
  if [ "$MODE" != check ]; then
    [ "$bkb" -gt "$max_b" ] && { echo "P2-FAIL: buildcache $(mb "$bkb")MB > ${MAX_BUILD_MB}MB（可删键不足，需人工）"; rc=4; }
    [ "$rkb" -gt "$max_r" ] && { echo "P2-FAIL: rtcache $(mb "$rkb")MB > ${MAX_RT_MB}MB（可删键不足，需人工）"; rc=4; }
  fi
  [ -z "$Q" ] && log "after: buildcache=$(mb "$bkb")MB rtcache=$(mb "$rkb")MB removed=$removed freed=$(mb "$freed")MB rc=$rc"
  return $rc
}

case "$MODE" in
  selftest) selftest; exit $? ;;
  check)    _run_gc "$REPO"; exit $? ;;
  apply)    _run_gc "$REPO"; exit $? ;;
esac
