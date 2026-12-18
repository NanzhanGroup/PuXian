#!/usr/bin/env bash
# ============================================================
# 门（M523 · 缺陷 1084）· 改自立项草案 m472_error_code_reachability
#   规则：
#     R1 文档里承诺的错误码，实现里零命中，且不在例外表 ⇒ 红
#     R2 例外表里的码，实现里已有命中 ⇒ 红（STALE：防白名单烂账）
#   例外表：docs/ERROR_CODE_ALLOW.tsv（<码>\t<理由>\t<期限/owner>）
#   用法：verify.sh [--root <仓库根>] [--selftest]
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
SELFTEST=0
while [ $# -gt 0 ]; do
  case "$1" in
    --root) shift; ROOT=$1 ;;
    --selftest) SELFTEST=1 ;;
    *) echo "未知参数：$1" >&2; exit 2 ;;
  esac
  shift
done
WORK=$(mktemp -d /tmp/m523err.XXXXXX)
trap 'rm -rf "$WORK"' EXIT
fails=0; pass=0; nscan=0
ok(){ echo "  PASS  $*"; pass=$((pass+1)); }
bad(){ echo "  FAIL  $*"; fails=$((fails+1)); }
chk(){ nscan=$((nscan+1)); }
has(){ case "$1" in *"$2"*) return 0;; *) return 1;; esac; }

DOC_SRC="$ROOT/docs/spec.md"
DOC2_SRC="$ROOT/docs/ERROR_CODES.md"
ALLOW="$ROOT/docs/ERROR_CODE_ALLOW.tsv"
IMPL_DIRS="runtime src stdlib tools selfhost"

mask_selftest(){ # 负控：把一个假码塞进文档副本
  mkdir -p "$WORK/docs"
  cp "$DOC_SRC" "$WORK/docs/spec.md"
  cp "$DOC2_SRC" "$WORK/docs/ERROR_CODES.md" 2>/dev/null || : > "$WORK/docs/ERROR_CODES.md"
  printf '\nE9999 自测用假码\n' >> "$WORK/docs/spec.md"
  DOC_SRC="$WORK/docs/spec.md"; DOC2_SRC="$WORK/docs/ERROR_CODES.md"; ALLOW="$WORK/allow.tsv"
  : > "$ALLOW"
  echo "  （自测：文档副本已注入 E9999 ⇒ R1 必须报它）"
}

[ "$SELFTEST" = 1 ] && mask_selftest

[ -f "$DOC_SRC" ] || { echo "❌ 文档不存在：$DOC_SRC"; exit 3; }

# ── 取文档里的全部错误码（spec + ERROR_CODES，去重排序）──
grep -ohE '\b[ER][0-9]{4}\b' "$DOC_SRC" "$DOC2_SRC" 2>/dev/null | sort -u > "$WORK/codes.txt"
NC=$(wc -l < "$WORK/codes.txt")
chk; [ "$NC" -gt 0 ] && ok "扫描面：文档错误码 $NC 个" || { bad "扫描面为 0（文档没取到码）"; }

# ── 逐码查实现命中 ──
> "$WORK/zero.txt"
> "$WORK/stale.txt"
while read -r c; do
  [ -z "$c" ] && continue
  hits=0
  for d in $IMPL_DIRS; do
    [ -d "$ROOT/$d" ] || continue
    n=$(grep -rl "$c" "$ROOT/$d" 2>/dev/null | wc -l)
    hits=$((hits+n))
  done
  inallow=0
  [ -f "$ALLOW" ] && { inallow=$(grep -c "^$c"$'\t' "$ALLOW" 2>/dev/null || true); }
  chk
  if [ "$hits" -eq 0 ] && [ "${inallow:-0}" -eq 0 ]; then
    echo "$c" >> "$WORK/zero.txt"
  fi
  if [ "$hits" -gt 0 ] && [ "${inallow:-0}" -gt 0 ]; then
    echo "$c" >> "$WORK/stale.txt"
  fi
done < "$WORK/codes.txt"

NZ=$(wc -l < "$WORK/zero.txt")
NS=$(wc -l < "$WORK/stale.txt")
if [ "$NZ" -eq 0 ]; then ok "R1 全部错误码在实现里有命中（或已登记例外）"
else bad "R1 零实现且未登记例外 $NZ 个：$(tr '\n' ' ' < "$WORK/zero.txt")"; fi
if [ "$NS" -eq 0 ]; then ok "R2 例外表无烂账"
else bad "R2 例外表已过期（实现里已有命中）$NS 个：$(tr '\n' ' ' < "$WORK/stale.txt")"; fi

# 扫描面零值守卫（M410 R2）
if [ "$nscan" -eq 0 ]; then echo "❌ 扫描面为 0 ⇒ 判红"; exit 3; fi
echo "── 扫描面 nscan=$nscan（码 $NC）· 通过 $pass · 失败 $fails"
if [ "$SELFTEST" = 1 ]; then
  if [ "$NZ" -ge 1 ] && has "$(tr '\n' ' ' < "$WORK/zero.txt")" "E9999"; then
    echo "M523-ERRCODE-SELFTEST-OK（假码被抓）"; exit 0
  else
    echo "M523-ERRCODE-SELFTEST-FAIL（假码未被抓 ⇒ 判据没牙）"; exit 4
  fi
fi
[ "$fails" -eq 0 ] || exit 1
echo "M523-ERRCODE-OK nscan=$nscan codes=$NC"
