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
# M538（· 866-2 收尾）新增三件事（原来只有「超上限才删」）：
#   P6 自动保护**当前 sem 键**：没有显式 PX_KEEP_KEY 时，调 tools/px rtkey 取当前 rtkey，
#      从 .rtcache 的候选里排除（原来只有环境变量口，服务单元没给 ⇒ 等于没保护）
#   P7 超龄淘汰：MAX_AGE_DAYS（默认 30 天，0 = 关）—— 即使没超上限，长期不用的键也清掉
#   P8 清完冒烟（--smoke）：真跑一次 px build 小探针，耗时 ≤ SMOKE_MAX_MS（默认 8000ms）才算过
#      ⇒ 「清缓存没把当前 sem 键清没」由**实测命中**证明，不靠「目录大小看着没事」
#
# 用法：dy-px-cache-gc.sh [--check] [--self-test] [--smoke] [--repo DIR]
# 退出码：0 成功 / 1 判据失败（保护项缺失等）/ 3 环境不成立 / 4 上限未达成 / 5 冒烟失败（冷编译）
# ============================================================
set -uo pipefail

REPO=${PX_REPO:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}   # 按脚本位置推导（缺陷 300 / M317：不写死开发机路径）
MAX_BUILD_MB=${MAX_BUILD_MB:-6000}
MAX_RT_MB=${MAX_RT_MB:-5000}
YOUNG_MIN=${YOUNG_MIN:-120}
HEADROOM_MB=${HEADROOM_MB:-300}   # 裕度（缺陷 1002）：目标=上限-裕度，留给回收期间的并发增量
MAX_AGE_DAYS=${MAX_AGE_DAYS:-30}  # M538：超龄即删（0=关）
SMOKE_MAX_MS=${SMOKE_MAX_MS:-8000} # M538：冒烟 build 上限（热命中 ~0.3–1.6s；冷编译 30s+）
SMOKE=0
MODE=apply

while [ $# -gt 0 ]; do
  case "$1" in
    --check)     MODE=check; shift ;;
    --smoke)     SMOKE=1; shift ;;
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

  # ── M538 · N5 超龄淘汰（MAX_AGE_DAYS）──
  local old45; old45=$(date -d '45 days ago' '+%Y%m%d%H%M' 2>/dev/null) || old45=197001010000
  local T5; T5=$(mktemp -d /tmp/pxcachegc5.XXXXXX) || { echo "❌ N5 夹具创建失败"; rc=2; }
  if [ -n "${T5:-}" ]; then
    mkdir -p "$T5/.rtcache/bin" "$T5/.buildcache"; touch "$T5/.rtcache/.semmap"
    local i5 k5
    for i5 in 51000000000000000000000000000001 51000000000000000000000000000002; do
      mkdir -p "$T5/.buildcache/$i5"; dd if=/dev/zero of="$T5/.buildcache/$i5/o" bs=1M count=1 2>/dev/null
      touch -t "$old45" "$T5/.buildcache/$i5" "$T5/.buildcache/$i5/o"
    done
    mkdir -p "$T5/.buildcache/51000000000000000000000000000003"; dd if=/dev/zero of="$T5/.buildcache/51000000000000000000000000000003/o" bs=1M count=1 2>/dev/null
    MAX_BUILD_MB=9999 MAX_RT_MB=9999 YOUNG_MIN=120 MAX_AGE_DAYS=30 PX_KEEP_KEY= _run_gc "$T5" quiet >/dev/null 2>&1
    local rc5=$?
    local left5; left5=$(ls -1 "$T5/.buildcache" 2>/dev/null | grep -cE '^[0-9a-f]{32}$')
    if [ "$rc5" = 0 ] && [ "$left5" = 1 ] && [ -d "$T5/.buildcache/51000000000000000000000000000003" ]; then
      echo "✅ N5 超龄键（45d）被清、新键保留（额度没超也清）"
    else
      echo "❌ N5 期望 rc=0 且只剩新键，实际 rc=$rc5 left=$left5"; rc=2
    fi
    rm -rf "$T5"
  fi

  # ── M538 · N6 自动保护当前 sem 键（没有 PX_KEEP_KEY，问 tools/px rtkey）──
  local T6; T6=$(mktemp -d /tmp/pxcachegc6.XXXXXX) || { echo "❌ N6 夹具创建失败"; rc=2; }
  if [ -n "${T6:-}" ]; then
    mkdir -p "$T6/.rtcache/bin" "$T6/.buildcache" "$T6/tools"; touch "$T6/.rtcache/.semmap"
    printf '#!/bin/bash\n[ "$1" = rtkey ] && echo 1111000000000001\nexit 0\n' > "$T6/tools/px"; chmod +x "$T6/tools/px"
    mkdir -p "$T6/.rtcache/1111000000000001" "$T6/.rtcache/2222000000000002"
    dd if=/dev/zero of="$T6/.rtcache/1111000000000001/o" bs=1M count=1 2>/dev/null
    dd if=/dev/zero of="$T6/.rtcache/2222000000000002/o" bs=1M count=1 2>/dev/null
    touch -t "$old" "$T6/.rtcache/1111000000000001" "$T6/.rtcache/2222000000000002"
    MAX_BUILD_MB=9999 MAX_RT_MB=0 YOUNG_MIN=120 MAX_AGE_DAYS=0 PX_KEEP_KEY= _run_gc "$T6" quiet >/dev/null 2>&1
    local rc6=$?
    if [ -d "$T6/.rtcache/1111000000000001" ] && [ ! -d "$T6/.rtcache/2222000000000002" ]; then
      echo "✅ N6 没给 PX_KEEP_KEY 时自动保护当前 sem 键（rtkey 1111 留、2222 删）"
    else
      echo "❌ N6 自动保护没生效（rc=$rc6）"; rc=2
    fi
    rm -rf "$T6"
  fi

  # ── M538 · N7 清完冒烟：热命中过 / 慢就是冷（负控）──
  local T7; T7=$(mktemp -d /tmp/pxcachegc7.XXXXXX) || { echo "❌ N7 夹具创建失败"; rc=2; }
  if [ -n "${T7:-}" ]; then
    mkdir -p "$T7/tools"
    printf '#!/bin/bash\necho "[px build] 缓存命中 key=x"\nexit 0\n' > "$T7/tools/px"; chmod +x "$T7/tools/px"
    smoke_build "$T7" >/dev/null 2>&1; local rc7a=$?
    printf '#!/bin/bash\nsleep 0.5\necho "[px build] 缓存命中 key=x"\nexit 0\n' > "$T7/tools/px"
    SMOKE_MAX_MS=200 smoke_build "$T7" >/dev/null 2>&1; local rc7b=$?
    if [ "$rc7a" = 0 ] && [ "$rc7b" = 5 ]; then
      echo "✅ N7 冒烟有牙：快（命中）rc=0 · 慢（>上限=冷编译）rc=5"
    else
      echo "❌ N7 冒烟判据不对（快=$rc7a 期望 0 · 慢=$rc7b 期望 5）"; rc=2
    fi
    rm -rf "$T7"
  fi

  # ── N8 热身：慢构建不判红（冷编译落在热身）；构建真失败才 rc=5 ──
  local T8; T8=$(mktemp -d /tmp/pxcachegc8.XXXXXX) || { echo "❌ N8 夹具创建失败"; rc=2; }
  if [ -n "${T8:-}" ]; then
    mkdir -p "$T8/tools"
    printf '#!/bin/bash\nsleep 0.5\nexit 0\n' > "$T8/tools/px"; chmod +x "$T8/tools/px"
    SMOKE_MAX_MS=200 smoke_warm "$T8" >/dev/null 2>&1; local rc8a=$?
    printf '#!/bin/bash\nexit 7\n' > "$T8/tools/px"
    smoke_warm "$T8" >/dev/null 2>&1; local rc8b=$?
    if [ "$rc8a" = 0 ] && [ "$rc8b" = 5 ]; then
      echo "✅ N8 热身：慢构建不判红（冷编译落在这里）· 构建真失败才 rc=5"
    else
      echo "❌ N8 热身判据不对（慢=$rc8a 期望 0 · 失败=$rc8b 期望 5）"; rc=2
    fi
    rm -rf "$T8"
  fi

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


# ── M538 · P7：超龄淘汰（$1=目录 $2=键名十六进制位数 $3=天数 $4=保护键）→ "removed freed" ──
#    即使没超上限，mtime 早于 N 天的键也清（长期不用的键不占额度）。
_sweep_age() {
  local D="$1" HEXN="$2" days="$3" keep="$4"
  local removed=0 freed=0 kb d
  while IFS= read -r d; do
    [ -n "$d" ] || continue
    [ -n "$keep" ] && [ "$(basename "$d")" = "$keep" ] && continue
    kb=$(dir_kb "$d")
    rm -rf "$d" && { removed=$((removed+1)); freed=$((freed+kb)); }
  done < <(find "$D" -maxdepth 1 -type d -regextype posix-extended -regex ".*/[0-9a-f]{$HEXN}" \
              -mtime +"$days" -printf '%T@ %p\n' 2>/dev/null | sort -n | cut -d' ' -f2- 2>/dev/null)
  echo "$removed $freed"
}

# ── M538 · P6：当前 sem 键（显式 PX_KEEP_KEY 优先；否则问 tools/px rtkey）──
#    原来只有环境变量口而服务单元没给 ⇒ 等于没保护。rtkey 算一次 ~90ms；失败返回空（不拦回收）。
_cur_keep_key() {
  local R="$1"
  if [ -n "${PX_KEEP_KEY:-}" ]; then printf '%s' "$PX_KEEP_KEY"; return 0; fi
  [ -f "$R/tools/px" ] || return 0
  local k
  k="$(timeout 30 bash "$R/tools/px" rtkey 2>/dev/null | head -1 | tr -dc '0-9a-f' | cut -c1-16 || true)"
  case "$k" in [0-9a-f][0-9a-f]*) printf '%s' "$k" ;; esac
}

# ── M538 · P8：清完冒烟（真跑一次 px build 小探针）──
#    判据是**耗时**（热命中 0.3–1.6s vs 冷编译 30s+）：≤ SMOKE_MAX_MS 才算「当前 sem 键还命中」。
#    $1=repo → 0 通过 / 5 冒烟失败（冷编译或 build 失败）
smoke_build() {
  local R="$1" T t0 t1 ms rc hit=no
  [ -f "$R/tools/px" ] || { echo "SMOKE-SKIP: $R/tools/px 不存在（夹具/CI）"; return 0; }
  T="$(mktemp -d /tmp/pxgc-smoke.XXXXXX)" || { echo "SMOKE-FAIL: mktemp 失败"; return 5; }
  printf 'print("px-gc-smoke")\n' > "$T/pxgc_smoke.px"
  t0=$(date +%s%N)
  ( cd "$T" && PX_BUILD_VERBOSE=1 timeout 120 bash "$R/tools/px" build pxgc_smoke.px ) > "$T/out.log" 2>&1
  rc=$?
  t1=$(date +%s%N)
  ms=$(( (t1 - t0) / 1000000 ))
  if grep -q '缓存命中' "$T/out.log" 2>/dev/null; then hit=yes; fi
  rm -rf "$T"
  log "smoke: build_ms=$ms hit=$hit rc=$rc max_ms=$SMOKE_MAX_MS keep=$(_cur_keep_key "$R")"
  if [ "$rc" != 0 ]; then echo "SMOKE-FAIL: px build rc=$rc"; return 5; fi
  if [ "$ms" -gt "$SMOKE_MAX_MS" ]; then
    echo "SMOKE-FAIL: build_ms=$ms > ${SMOKE_MAX_MS}ms（冷编译 ⇒ 当前 sem 键没命中）"; return 5
  fi
  return 0
}

# ── 冒烟热身（M542 后补 · dy-px-cache-gc 冒烟误报）──────────────────────
# 病根（2026-12-25 20:12 实测 rc=5）：冒烟的耗时判据只在「探针自己的缓存条目本来就在」时才有意义。
#   重烘 / 改 runtime 源 ⇒ rtkey 换代 ⇒ 探针（pxgc_smoke.px 会被自动裁剪）的 cuts 键是**全新**的
#   .rtcache 键（≠ P6 保护的 bare rtkey）⇒ 第一次构建必须整编 runtime（实测 42304ms）
#   ⇒ 超过 SMOKE_MAX_MS 假红。这不是「GC 把 sem 键清了」。
# 口径：清缓存**之前**先构建一次探针（热身 —— 冷就冷在这里，顺带把它写进缓存），
#   清完之后再测耗时：这时慢才真的是 GC 造成的。热身构建本身失败才报红（rc=5）。
smoke_warm() {
  local R="$1" T t0 t1 ms rc hit=no
  [ -f "$R/tools/px" ] || return 0
  T="$(mktemp -d /tmp/pxgc-warm.XXXXXX)" || { echo "SMOKE-FAIL: warm mktemp 失败"; return 5; }
  printf 'print("px-gc-smoke")\n' > "$T/pxgc_smoke.px"
  t0=$(date +%s%N)
  ( cd "$T" && PX_BUILD_VERBOSE=1 timeout 180 bash "$R/tools/px" build pxgc_smoke.px ) > "$T/out.log" 2>&1
  rc=$?
  t1=$(date +%s%N)
  ms=$(( (t1 - t0) / 1000000 ))
  if grep -q '缓存命中' "$T/out.log" 2>/dev/null; then hit=yes; fi
  rm -rf "$T"
  log "smoke-warm: build_ms=$ms hit=$hit rc=$rc（清前热身；慢=冷编译，不计判据）"
  if [ "$rc" != 0 ]; then echo "SMOKE-FAIL: 热身 px build rc=$rc"; return 5; fi
  return 0
}


# ── 真回收（$1=repo $2=quiet）────────────────────────────────
_run_gc() {
  local R="$1" Q="${2:-}"
  local B="$R/.buildcache" RT="$R/.rtcache"
  [ -d "$B" ] || { echo "ENV: 缺 $B"; return 3; }
  [ -d "$RT" ] || { echo "ENV: 缺 $RT"; return 3; }
  local keep; keep="$(_cur_keep_key "$R")"
  local _KEEP_WAS_PRESENT=0
  if [ -n "$keep" ] && [ -d "$RT/$keep" ]; then _KEEP_WAS_PRESENT=1; fi

  local bkb rkb; bkb=$(dir_kb "$B"); rkb=$(dir_kb "$RT")
  [ -z "$Q" ] && log "before: buildcache=$(mb "$bkb")MB rtcache=$(mb "$rkb")MB keep=${keep:-none} headroom=${HEADROOM_MB}MB age_days=${MAX_AGE_DAYS}"

  local max_b=$(( MAX_BUILD_MB * 1024 )) max_r=$(( MAX_RT_MB * 1024 ))
  local hr=$(( HEADROOM_MB * 1024 ))
  local tgt_b=$(( max_b - hr )); [ "$tgt_b" -lt 0 ] && tgt_b=0
  local tgt_r=$(( max_r - hr )); [ "$tgt_r" -lt 0 ] && tgt_r=0
  local removed=0 freed=0 pass=0 prev=-1 out r f rest

  # P7（M538）：超龄淘汰（先做，免得额度被旧键占着）
  if [ "$MODE" != check ] && [ "${MAX_AGE_DAYS:-0}" -gt 0 ]; then
    out=$(_sweep_age "$B" 32 "$MAX_AGE_DAYS" ""); r=${out%% *}; f=${out##* }; removed=$((removed+r)); freed=$((freed+f))
    out=$(_sweep_age "$RT" 16 "$MAX_AGE_DAYS" "$keep"); r=${out%% *}; f=${out##* }; removed=$((removed+r)); freed=$((freed+f))
    bkb=$(dir_kb "$B"); rkb=$(dir_kb "$RT")
  fi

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
  # P6 判据：当前 sem 键若在回收前在场，回收后必须仍在（不在场=本来就冷，不判红）
  if [ -n "$keep" ] && [ "${_KEEP_WAS_PRESENT:-0}" = 1 ] && [ ! -d "$RT/$keep" ]; then
    echo "P1-FAIL: 当前 sem 键 $keep 被删"; rc=1
  fi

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
  apply)
    # 清前热身：把探针的缓存条目先备好（新 rtkey 换代后的第一次冷编译落在这里，不算 GC 的账）
    if [ "$SMOKE" = 1 ]; then
      smoke_warm "$REPO" || exit 5
    fi
    _run_gc "$REPO"; rc=$?
    # M538 · P8：清完冒烟（--smoke）—— 真跑一次 px build，热命中 ≤ SMOKE_MAX_MS 才算过
    if [ "$SMOKE" = 1 ] && [ "$rc" = 0 ]; then
      smoke_build "$REPO" || rc=5
    fi
    exit "$rc" ;;
esac
