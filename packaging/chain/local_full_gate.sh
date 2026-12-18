#!/usr/bin/env bash
# ============================================================
# packaging/chain/local_full_gate.sh —— 本机全量门的**唯一入口**（M461 · 缺陷 1038）
# ------------------------------------------------------------
# 病史（2026-12-03 实测）：手工 `setsid nohup shard_run.sh > log` 起全量门，
#   21:16 判红后**无人知晓**，直到 00:27 用户来问 —— 静默 3h11m。
#   根因：判红只写进日志；没有 PIPELINE-EXIT 标记、没有 park、没有 p1
#   ⇒ dy-ops-watch 的三条探针（pipeline-fail / idle-unpushed / stuck-unit）全部抓不到。
# 判据：任何全量门跑完都必须留下**机械可见**的收口：
#   rc=0 ⇒ $OPS/M<N>-PIPELINE-EXIT=OK + p0
#   rc≠0 ⇒ $OPS/M<N>-PIPELINE-EXIT=fullgate-FAIL rc=<n> red=<门名…> + p1（带日志与红门清单）
# ------------------------------------------------------------
# R2（M461-R4 · 缺陷 1040 · 2026-12-04 15:4x）：
#   上一版的通知调用**全是哑的**，且哑得看不出来：
#     p0 少给正文（dy-notify p0 要求 $#≥3）、p1 少给 key+正文（要求 $#≥4 或 $#=3 派生 key）
#     ⇒ 两个分支都走 usage + exit 2，而调用点写着 `>/dev/null 2>&1` ⇒ 一声不响。
#     实测：12-04 14:44 M461 判红，inbox.log 里**一条都没有**，靠看门狗 15:24 才叫。
#   教训与缺陷 800-b 同一族：**调用点静默吞掉通知失败 = 判红叫醒这条路全哑**。
#   ⇒ 现在 ① 参数按 dy-notify 的真实签名给全；② **验回执**（不看 rc 就完事的判据没用）：
#        p1 ⇒ rc=0 **且** /var/log/dy-ops/pending/<key> 落盘；
#        p0 ⇒ rc=0 **且** inbox.log 新增行的标题片段命中；
#      ③ 回执不成立 ⇒ 写 M<N>-NOTIFY-FAIL 标记 + 走 `dy-notify user` 直投兜底（链路断了自己才是事故）；
#      ④ `--selftest` 四例：正控 2 + 负控 2（回执不写 ⇒ 必须判失败；旧 2 参调用 ⇒ 必须判失败并兜底）。
# 用法：
#   bash packaging/chain/local_full_gate.sh --ms 461 [--log DIR] [--no-notify] [-- shard_run 额外参数]
#   bash packaging/chain/local_full_gate.sh --selftest
# 退出码：0 全绿 · 非 0 = shard_run 的 rc（原样透传）· selftest：0 全过 / 1 有例失败
# ============================================================
set -uo pipefail

MS=""; LOGDIR="/data/gatevm"; NOTIFY=1; SELFTEST=0; EXTRA=()
while [ $# -gt 0 ]; do
  case "$1" in
    --ms)        MS="${2:-}"; shift 2 ;;
    --log)       LOGDIR="${2:-}"; shift 2 ;;
    --no-notify) NOTIFY=0; shift ;;
    --selftest)  SELFTEST=1; MS=0; shift ;;
    --)          shift; EXTRA=("$@"); break ;;
    *)           echo "用法: $0 --ms <NNN> [--log DIR] [--no-notify] [--selftest] [-- shard_run 参数]" >&2; exit 2 ;;
  esac
done

if [ "$SELFTEST" = 0 ]; then
  [ -n "$MS" ] || { echo "❌ 缺 --ms <NNN>（里程碑号，用于 PIPELINE-EXIT 与通知）" >&2; exit 2; }
fi

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
OPS="${DY_OPS_DIR:-/data/autodrive}"
# dy-notify 自己的台账根（待办 pending / inbox）—— 回执判据读这里，别和 PIPELINE-EXIT 的 OPS 混。
NE_OPS="${DY_NOTIFY_OPS:-/var/log/dy-ops}"
NOTIFY_BIN="${DY_NOTIFY_BIN:-/usr/local/sbin/dy-notify.sh}"
if [ "$SELFTEST" = 0 ]; then
  cd "$ROOT" || exit 9
  mkdir -p "$LOGDIR" "$OPS"
  TS="$(date +%Y%m%d-%H%M%S)"
  LOG="$LOGDIR/m${MS}-fullgate-$TS.log"
  HEAD="$(git rev-parse --short HEAD)"
  EXIT_MARK="$OPS/M${MS}-PIPELINE-EXIT"
else
  TS="selftest"; LOG=/dev/null; HEAD=selftest; EXIT_MARK=/dev/null
fi
KEY="m${MS}-pipeline-fullgate"

# ── 缺陷 1060：门跑期间冻结工作树（复用 848 的 chain-freeze 闸）──────────────
#   病史：848 的闸只有 run_release_chain.sh 会落标记，本入口（本机全量门唯一入口）
#   不落 ⇒ 钩子看不见门在跑 ⇒ 提交照过。12-04 两次实测代价 4h28m 白跑：
#     17:58 提交 bc355f03 ⇒ 第三轮 4 红全被 M411 拒跑（分类全丢）
#     22:31 9250c515 / 23:30 67fb29b9 ⇒ 第四轮 2h13m 被测树仍是 PIN
#   判据：脏树检查通过之后、shard_run 之前落标记；任何退出路径摘掉**自己落的**那个；
#        ★ 已有标记（发布链在跑 / 上次不洁退出残留）⇒ 沿用，退出也不摘（谁落谁摘）。
PX_FREEZE_OWNED=0
freeze_acquire() {
  local gd fz
  gd=$(git rev-parse --git-dir 2>/dev/null) || return 0
  [ -n "$gd" ] && [ -d "$gd" ] || return 0
  fz="$gd/chain-freeze"
  if [ -f "$fz" ]; then
    echo "ℹ 已有 chain-freeze（发布链在跑 / 或残留）：$(head -1 "$fz" 2>/dev/null) —— 沿用，不覆盖"
    return 0
  fi
  printf 'local_full_gate --ms %s pid=%s head=%s ts=%s\n' \
    "${MS:-?}" "$$" "$(git rev-parse --short HEAD 2>/dev/null)" "$(date -Is)" > "$fz" || return 0
  PX_FREEZE_OWNED=1
  trap 'if [ "${PX_FREEZE_OWNED:-0}" = 1 ]; then rm -f "$(git rev-parse --git-dir 2>/dev/null)/chain-freeze"; fi' EXIT INT TERM
}

# ── 通知 + 回执校验 ────────────────────────────────────────────
# notify_gate <p0|p1> <标题> <正文>
#   0 = 回执成立（真的落账/真的投出去） · 1 = 不成立（调用出错 / 台账没动）
notify_gate() {
  local prio="$1" title="$2" body="$3" out rc2 before after tmark
  tmark="$(printf '%s' "$title" | cut -c1-20)"
  case "$prio" in
    p1)
      # 档位必须是 publish：判红后的处置必然含「重烘/复跑/再发布」，local 档醒来 push 不了，
      # 每次都要人手提档（M461 12-04 的实测死结）。立项+发通知＝长期授权，见此调用点。
      out=$(DY_NOTIFY_MUTATE=publish "$NOTIFY_BIN" p1 "$KEY" "$title" "$body" 2>&1); rc2=$?
      [ -n "$out" ] && printf '%s\n' "$out" >> "$LOG"
      [ "$rc2" -eq 0 ] && [ -f "$NE_OPS/pending/$KEY" ] && return 0
      return 1 ;;
    p0)
      before=$(wc -l < "$NE_OPS/inbox.log" 2>/dev/null || echo 0)
      out=$("$NOTIFY_BIN" p0 "$title" "$body" 2>&1); rc2=$?
      [ -n "$out" ] && printf '%s\n' "$out" >> "$LOG"
      after=$(wc -l < "$NE_OPS/inbox.log" 2>/dev/null || echo 0)
      # 注：不写成 `tail … | grep -qF` —— grep -q 命中即退出 ⇒ 上游 tail 撞 SIGPIPE，
      #     在 pipefail 下整条判据随机假红（pkg_pipe_grep 度量口径）。用临时文件承接。
      tail -n "$((after-before))" "$NE_OPS/inbox.log" > "$OPS/.notify-tail.$$" 2>/dev/null
      if [ "$rc2" -eq 0 ] && [ "$after" -gt "$before" ] && \
         grep -qF "$tmark" "$OPS/.notify-tail.$$"; then
        rm -f "$OPS/.notify-tail.$$"
        return 0
      fi
      rm -f "$OPS/.notify-tail.$$"
      return 1 ;;
    *) return 1 ;;
  esac
}

# notify_or_fallback <p0|p1> <标题> <正文>
#   通知失败 ⇒ ① 落 M<N>-NOTIFY-FAIL 标记（机械可见）② user 直投兜底（能自己叫到人就不算事故）
notify_or_fallback() {
  local prio="$1" title="$2" body="$3" out
  if notify_gate "$prio" "$title" "$body"; then
    echo "NOTIFY-OK($prio)" >> "$LOG"; return 0
  fi
  echo "NOTIFY-FAIL($prio)：dy-notify $prio 的 rc 或台账回执不成立 ⇒ 走 user 直投兜底" >> "$LOG"
  printf 'M%s-NOTIFY-FAIL prio=%s ts=%s\n' "$MS" "$prio" "$(date '+%F %T')" > "$OPS/M${MS}-NOTIFY-FAIL"
  out=$("$NOTIFY_BIN" user "$title" "[通知链路自检失败·$prio] $body" 2>&1)
  [ -n "$out" ] && printf '%s\n' "$out" >> "$LOG"
  if grep -qE 'USER-NOTIFY-OK|DEV-PUSH-OK' <<< "$out"; then
    echo "NOTIFY-FALLBACK-OK(user)" >> "$LOG"
  else
    echo "NOTIFY-FALLBACK-FAIL：连 user 直投都没回执" >> "$LOG"
    printf 'M%s-NOTIFY-FAIL-TOTAL ts=%s\n' "$MS" "$(date '+%F %T')" >> "$OPS/M${MS}-NOTIFY-FAIL"
  fi
  return 1
}

# ── 自测：证明回执判据有牙（正控 2 + 负控 2）────────────────────────
if [ "$SELFTEST" = 1 ]; then
  T="$(mktemp -d)"; ok_n=0; bad_n=0
  ok()  { echo "✅ $*"; ok_n=$((ok_n+1)); }
  bad() { echo "❌ $*"; bad_n=$((bad_n+1)); }
  mk_stub() {  # $1=路径 $2=good|noledger|oldarity
    cat > "$1" <<'STUB'
#!/usr/bin/env bash
case "${STUB_MODE:-good}" in
  good)
    case "$1" in
      p1)   [ $# -ge 4 ] || { echo USAGE >&2; exit 2; }
            mkdir -p "$NE_OPS/pending"; echo PENDING > "$NE_OPS/pending/$2"
            printf 'P1\t%s\n' "$3" >> "$NE_OPS/inbox.log"; exit 0 ;;
      p0)   [ $# -ge 3 ] || { echo USAGE >&2; exit 2; }
            printf 'P0\t%s\n' "$2" >> "$NE_OPS/inbox.log"; exit 0 ;;
      user) [ $# -ge 3 ] || exit 2; echo USER-NOTIFY-OK; exit 0 ;;
    esac ;;
  noledger)
    case "$1" in
      p1)   exit 0 ;;                       # 回 rc=0 但**不落台账** ⇒ 必须被判失败
      user) echo USER-NOTIFY-OK; exit 0 ;;
    esac ;;
  oldarity)
    case "$1" in
      p1)   [ $# -ge 4 ] || { echo USAGE >&2; exit 2; } ;;   # 模拟真实现的 arity 闸
      user) echo USER-NOTIFY-OK; exit 0 ;;
    esac ;;
esac
exit 2
STUB
    chmod +x "$1"
  }
  mk_stub "$T/stub"
  run_case() {  # $1=stubmode $2=prio $3=期望(0/1)
    NE_OPS="$T/ne_$1_$2"; OPS="$T/ops_$1_$2"; MS=99; KEY="m99-pipeline-fullgate"; LOG="$T/log.$1.$2"
    export NE_OPS STUB_MODE="$1"
    : > "$LOG"; mkdir -p "$NE_OPS" "$OPS"; : > "$NE_OPS/inbox.log"
    NOTIFY_BIN="$T/stub" notify_or_fallback "$2" "M99 自测标题abc" "正文"
    return $?
  }
  # S1 正控：p1 正常落账 ⇒ 回执成立
  rm -rf "$T/ne_good_p1"; if run_case good p1 0 && [ -f "$T/ne_good_p1/pending/m99-pipeline-fullgate" ]; then
    ok "S1 正控：p1 落台账 ⇒ 回执成立"; else bad "S1 p1 正常却被判失败"; fi
  # S2 正控：p0 正常写 inbox ⇒ 回执成立
  rm -rf "$T/ne_good_p0"; if run_case good p0 0 && grep -q "M99 自测标题abc" "$T/ne_good_p0/inbox.log" 2>/dev/null; then
    ok "S2 正控：p0 inbox 命中 ⇒ 回执成立"; else bad "S2 p0 正常却被判失败"; fi
  # S3 负控：rc=0 但台账没动 ⇒ 必须判失败，且走 user 兜底 + 落 NOTIFY-FAIL 标记
  rm -rf "$T/ne_noledger_p1"; run_case noledger p1 1; rc=$?
  if [ "$rc" -eq 1 ] && [ -f "$T/ops_noledger_p1/M99-NOTIFY-FAIL" ] && grep -q "NOTIFY-FALLBACK-OK" "$T/log.noledger.p1"; then
    ok "S3 负控：rc=0 但台账没动 ⇒ 判失败 + user 兜底（判据有牙）"; else bad "S3 回执判据没牙（rc=0 就放行）"; fi
  # S4 负控：旧的 2 参调用形态（少 key/正文）⇒ 真实现的 arity 闸会 exit 2 ⇒ 必须判失败
  rm -rf "$T/ne_oldarity_p1"
  NE_OPS="$T/ne_oldarity_p1"; OPS="$T/ops_oldarity_p1"; MS=99; LOG="$T/log.oldarity.p1"
  mkdir -p "$NE_OPS" "$OPS"; : > "$NE_OPS/inbox.log"; : > "$LOG"
  STUB_MODE=oldarity NOTIFY_BIN="$T/stub" "$T/stub" p1 "旧形态只有一个标题" >/dev/null 2>&1
  stub_rc=$?
  if [ "$stub_rc" -eq 2 ]; then ok "S4 前提自证：stub 的 arity 闸真的拒了 2 参调用（rc=2）"; else bad "S4 前提不成立（stub 没拒）"; fi
  if ! grep -q 'p1 "\$KEY"' "$0"; then bad "S4 本脚本仍存在 2 参 p1 调用（缺陷 1040 回流）"; else ok "S4 正控：本脚本 p1 调用带 key（4 参）"; fi
  # ── S5–S8 · 缺陷 1060：冻树闸有牙（真跑 git 仓库，不看代码猜）────────────
  T6="$T/repo1060"; mkdir -p "$T6"
  ( cd "$T6" && git init -q . && git -c user.email=a@b -c user.name=a commit -q --allow-empty -m x ) >/dev/null 2>&1
  # S5 正控：起门 ⇒ chain-freeze 落盘（非空）
  ( cd "$T6" && MS=1060; freeze_acquire; [ -s .git/chain-freeze ] ) \
    && ok "S5 正控：freeze_acquire 落了 chain-freeze" || bad "S5 正控：冻树标记没落（闸是哑的）"
  # S6 负控：子 shell 退出（EXIT trap）⇒ 自己落的标记必须被摘
  [ ! -f "$T6/.git/chain-freeze" ] \
    && ok "S6 负控：退出即摘（trap 生效，不留残留）" || bad "S6 退出后标记残留（下一轮会被误拦）"
  # S7 负控：已有标记（发布链在跑）⇒ 不覆盖、退出也不摘
  printf 'milestone=M999 守护=run_release_chain.sh\n' > "$T6/.git/chain-freeze"
  ( cd "$T6" && MS=1060; freeze_acquire ) >/dev/null
  grep -q 'milestone=M999' "$T6/.git/chain-freeze" 2>/dev/null \
    && ok "S7 负控：已有标记不被覆盖也不被摘（不抢发布链）" || bad "S7 覆盖/摘除了别人的 chain-freeze（会解开正在跑的发布链）"
  rm -f "$T6/.git/chain-freeze"
  # S8 前提自证：钩子确实读这个路径（判据路径没漂）
  grep -q 'chain-freeze' "$ROOT/.githooks/pre-commit" 2>/dev/null \
    && ok "S8 前提自证：pre-commit 读 chain-freeze" || bad "S8 前提不成立：钩子判据路径变了"
  echo "SELFTEST pass=$ok_n fail=$bad_n"
  rm -rf "$T"
  [ "$bad_n" -eq 0 ] && exit 0 || exit 1
fi

echo "M${MS}-FULLGATE-START ts=$TS head=$HEAD engine=shard_run" | tee "$LOG"
# D1085：负控哨兵在 ⇒ 上一次就地改源码的负控门没还原（或被 SIGKILL 打断）
if [ -d "$(git rev-parse --git-dir)/negctl-inflight" ] && [ -n "$(ls -A "$(git rev-parse --git-dir)/negctl-inflight" 2>/dev/null)" ]; then
  echo "❌ 负控哨兵在（$(git rev-parse --git-dir)/negctl-inflight 非空）—— 上次负控未还原，拒绝起全量门" | tee -a "$LOG"
  printf 'M%s-PIPELINE-EXIT=fullgate-FAIL rc=3 red=NEGCTL-INFLIGHT ts=%s\n' "$MS" "$(date '+%F %T')" > "$EXIT_MARK"
  [ "$NOTIFY" = 1 ] && notify_or_fallback p1 \
    "M${MS} 全量门未起：负控哨兵在" "上一次负控门就地注入后没还原（.git/negctl-inflight 非空）⇒ 判据会读到打桩源码，已拒绝起门。"
  exit 3
fi

# 树脏 ⇒ 判据读到的不是提交内容（门内负控还会 snapshot/restore 覆盖未提交改动）
if [ -n "$(git status --porcelain)" ]; then
  echo "❌ 工作树不干净，拒绝起全量门（先提交）" | tee -a "$LOG"
  printf 'M%s-PIPELINE-EXIT=fullgate-FAIL rc=3 red=DIRTY-TREE ts=%s\n' "$MS" "$(date '+%F %T')" > "$EXIT_MARK"
  [ "$NOTIFY" = 1 ] && notify_or_fallback p1 \
    "M${MS} 全量门未起：工作树脏" "判据会读到未提交改动，已拒绝起门。先提交再起。"
  exit 3
fi

# 缺陷 1060：门跑起来就把树冻上（否则门跑期间的提交会让整轮判据作废）
freeze_acquire
if [ "$PX_FREEZE_OWNED" = 1 ]; then
  echo "🔒 已冻结工作树（缺陷 1060）：$(git rev-parse --git-dir)/chain-freeze（本脚本退出即摘）" | tee -a "$LOG"
fi

packaging/chain/shard_run.sh ${EXTRA[@]+"${EXTRA[@]}"} >> "$LOG" 2>&1
RC=$?
RED=$(grep -oP '^  ❌ \K[^（]+' "$LOG" 2>/dev/null | tr '\n' ' ')
GREEN=$(grep -oP '^  合计：绿 \K[0-9]+' "$LOG" 2>/dev/null | tail -1)
# 扫描面（M410 R1 要求）：本脚本的判据输入就是「日志里抽到的红门名」——
#   打印 nscan=<红门个数>，并带零值守卫：rc≠0 却抽不到任何红门名 ⇒ 扫描面为空，
#   不许当「无红」放行（判据读不到 = 判据失效，不是绿）。
NRED=$(printf '%s' "$RED" | wc -w); NRED=${NRED:-0}
nscan=$NRED
echo "nscan=$nscan" | tee -a "$LOG"
if [ "$RC" -ne 0 ] && [ "$nscan" -le 0 ]; then
  echo "SCAN-FACE-EMPTY（rc=$RC 但日志里抽不到红门名 ⇒ 判据失效，按红处理）" | tee -a "$LOG"
  RED="SCAN-FACE-EMPTY"
fi
echo "M${MS}-FULLGATE-END rc=$RC ts=$(date '+%F %T') green=${GREEN:-?} red=${RED:-none}" | tee -a "$LOG"

if [ "$RC" -eq 0 ]; then
  printf 'M%s-PIPELINE-EXIT=OK ts=%s green=%s head=%s log=%s\n' \
    "$MS" "$(date '+%F %T')" "${GREEN:-?}" "$HEAD" "$LOG" > "$EXIT_MARK"
  [ "$NOTIFY" = 1 ] && notify_or_fallback p0 \
    "M${MS} 全量门全绿 · ${GREEN:-?} 门 · head=$HEAD" "日志 $LOG"
  # ── M461-R5 · 缺陷 1042：判绿后必须有人接力发布 ──────────────────────
  #   病史（2026-12-04）：全量门入口判绿只发 p0 给用户，**不立项** ⇒ 「绿」与「发布」
  #   之间没有机械接力；而判红时挂的任务档位是 local ⇒ 醒来也 push 不了。
  #   两个缺口叠起来 = 每轮都要人手提档，用户被迫当调度。
  #   ⇒ 判绿的当场挂一条 **publish 档**的发布任务，交接单里写明机械段入口。
  if [ "$NOTIFY" = 1 ]; then
    RELKEY="m${MS}-release"
    RELBODY="全量门已判绿（green=${GREEN:-?} head=$HEAD log=$LOG）。
发布机械段：bash /data/autodrive/m${MS}-postgate.sh（等标记→判绿才动→make_tag --push→镜像核验→本机升级→p0）。
若 postgate 缺失：bash packaging/make_tag.sh --milestone ${MS} --push 后跑 packaging/chain/release_watch.sh --ms ${MS} + release_postupgrade.sh --ms ${MS}。"
    if DY_NOTIFY_MUTATE=publish "$NOTIFY_BIN" p1 "$RELKEY" \
         "M${MS} 全量门全绿，待发布 v0.2.${MS}" "$RELBODY" >> "$LOG" 2>&1 \
       && [ -f "$NE_OPS/pending/$RELKEY" ]; then
      echo "RELEASE-TASK-OK($RELKEY)" >> "$LOG"
    else
      echo "RELEASE-TASK-FAIL($RELKEY)：p1 未落账 ⇒ 判绿后没人接力发布" >> "$LOG"
      printf 'M%s-RELEASE-TASK-FAIL ts=%s\n' "$MS" "$(date '+%F %T')" > "$OPS/M${MS}-RELEASE-TASK-FAIL"
    fi
  fi
else
  printf 'M%s-PIPELINE-EXIT=fullgate-FAIL rc=%s red=%s ts=%s log=%s\n' \
    "$MS" "$RC" "${RED:-未解析}" "$(date '+%F %T')" "$LOG" > "$EXIT_MARK"
  [ "$NOTIFY" = 1 ] && notify_or_fallback p1 \
    "M${MS} 全量门判红 rc=$RC" "红门: ${RED:-未解析} · 日志 $LOG · 复跑 8 红请先看 M411 台账（脏树会毒死复跑）"
fi
exit "$RC"
