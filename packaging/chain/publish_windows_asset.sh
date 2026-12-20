#!/usr/bin/env bash
# ============================================================
# packaging/chain/publish_windows_asset.sh —— 发布后给 Release 挂 Windows 发行包
#   （M524 · 缺陷 1235）
# ------------------------------------------------------------
# 病史（2026-12-17 17:3x · 20261217-D1235-winpkg-release-gap.md）：
#   v0.2.476 起 43 个版本 Release 都没有 PuXianWin-<ver>-x86_64.zip —— release.yml
#   只有主包 + aarch64；0.2.519 / 0.2.523 是人工补挂的（upload.sh 在 /data/autodrive）。
#   本脚本 = 那套人工步骤的**唯一实现**；publish_on_green.sh 的 7c 段调它。
#
# 步骤（幂等）：
#   1) 包不在 ⇒ tools/win32/make_wintool_pkg.sh --ver <ver> --skip-build
#   2) sha256sum → dist/PuXianWin-<ver>-x86_64.zip.sha256
#   3) 取 Release（tag v0.2.<N>）→ 现有 sha256sums.txt 追加 zip 行（已有不重复）
#   4) 删旧 sha256sums 资产 → 传 sha256sums.txt / zip / zip.sha256
#   5) 回验：重下全部资产 → packaging/check_release_assets.sh（含 A6）+ sha256sum -c
#
# 用法：publish_windows_asset.sh --ms N [--repo DIR] [--dist DIR] [--dry-run] [--verify-only] [--wait-sec N]
#   --wait-sec N（或环境变量 PX_WIN_ASSET_WAIT_SEC，默认 0）：轮询等 Release 就绪（含 sha256sums.txt），最多 N 秒（缺陷 1248）
#   token：环境变量 GH_TOKEN；没有则读 $DY_PAT_FILE（默认 /data/pat.md）
# 退出码：0 挂好且回验绿 / 1 失败 / 2 用法错 / 3 前提不成立
# ============================================================
set -uo pipefail

MS=""; REPO=""; DIST=""; DRY=0; VERIFY_ONLY=0; WAIT_SEC="${PX_WIN_ASSET_WAIT_SEC:-0}"
while [ $# -gt 0 ]; do
    case "$1" in
        --ms)          MS="${2:-}"; shift 2 ;;
        --repo)        REPO="${2:-}"; shift 2 ;;
        --dist)        DIST="${2:-}"; shift 2 ;;
        --dry-run)     DRY=1; shift ;;
        --verify-only) VERIFY_ONLY=1; shift ;;
        --wait-sec)    WAIT_SEC="${2:-0}"; shift 2 ;;
        -h|--help)     sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done
[ -n "$MS" ] || { echo "--ms 必填" >&2; exit 2; }
case "$MS" in *[!0-9]*) echo "--ms 必须纯数字：$MS" >&2; exit 2 ;; esac

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
[ -n "$REPO" ] || REPO="$(cd "$SELF_DIR/../.." && pwd)"
[ -n "$DIST" ] || DIST="$REPO/dist"
VER="0.2.$MS"; TAG="v0.2.$MS"
GHREPO="${PX_GH_REPO:-NanzhanGroup/PuXian}"
ZIP="PuXianWin-${VER}-x86_64.zip"
ZIPF="$DIST/$ZIP"
W="$(mktemp -d "${TMPDIR:-/tmp}/winasset.XXXXXX")"
trap 'rm -rf "$W"' EXIT

say() { printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }
die() { echo "❌ $*" >&2; exit 3; }
command -v curl >/dev/null 2>&1 || die "缺 curl"
command -v python3 >/dev/null 2>&1 || die "缺 python3"

PAT="${GH_TOKEN:-}"
if [ -z "$PAT" ]; then
    pfile="${DY_PAT_FILE:-/data/pat.md}"
    [ -r "$pfile" ] && PAT="$(tr -d '\n' < "$pfile")"
fi
[ -n "$PAT" ] || die "无 token（GH_TOKEN 或 $DY_PAT_FILE）"

api() {  # api <path>
    curl -sS --max-time 30 -H "Authorization: token $PAT" \
        -H "Accept: application/vnd.github+json" \
        "https://api.github.com/repos/$GHREPO$1"
}

# ── 0 verify-only：只回验（人排查用）───────────────────────────────────────
if [ "$VERIFY_ONLY" = "1" ]; then
    :
else
    # ── 1 打包含（缺才打）────────────────────────────────────────────────
    if [ ! -f "$ZIPF" ]; then
        if [ "$DRY" = "1" ]; then
            echo "[dry] 会跑 tools/win32/make_wintool_pkg.sh --ver $VER --skip-build"
        else
            say "缺包 ⇒ make_wintool_pkg.sh --ver $VER --skip-build"
            bash "$REPO/tools/win32/make_wintool_pkg.sh" --ver "$VER" --skip-build > "$W/pkg.log" 2>&1 \
                || { tail -5 "$W/pkg.log" >&2; die "打包失败（$W/pkg.log 尾已打）"; }
            tail -2 "$W/pkg.log" | sed 's/^/    /'
        fi
    fi
    [ "$DRY" = "1" ] || [ -f "$ZIPF" ] || die "包仍不在：$ZIPF"
fi

# ── 2 sha256 sidecar ──────────────────────────────────────────────────────
if [ "$DRY" != "1" ]; then
    ( cd "$DIST" && sha256sum "$ZIP" > "$ZIP.sha256" ) || die "sha256 失败"
fi
ZIP_SHA="（无包）"
[ -f "$ZIPF" ] && ZIP_SHA="$(sha256sum "$ZIPF" | awk '{print $1}')"

if [ "$DRY" = "1" ]; then
    echo "[dry] 将：取 Release $TAG → sha256sums.txt 追加 $ZIP（$ZIP_SHA）→ 删旧 sha256sums → 传 3 件 → 回验"
    exit 0
fi

# ── 2b 等 Release 就绪（缺陷 1248 · 2026-12-19 M525）────────────────────
#   make_tag 只是推 tag；GitHub Release 由 release.yml 异步建（历史 ~30min）。
#   M524/M525 两次 7c 段在 make_tag 后立刻取 /releases/tags/<tag> ⇒ 404（或清单未齐）⇒ rc=3。
#   --wait-sec N > 0：轮询直到 Release 存在且已带 sha256sums.txt 资产，最多 N 秒。
case "$WAIT_SEC" in ''|*[!0-9]*) echo "--wait-sec 必须非负整数：$WAIT_SEC" >&2; exit 2 ;; esac
if [ "$WAIT_SEC" -gt 0 ]; then
    _t0=$(date +%s)
    while :; do
        api "/releases/tags/$TAG" > "$W/rel.json"
        _st="$(python3 - "$W/rel.json" <<'PY'
import json, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    print("unparsable"); raise SystemExit
if "upload_url" not in d:
    print("release-missing"); raise SystemExit
names = {a.get("name") for a in d.get("assets", [])}
# 就绪判据（缺陷 1248 二段 · 2026-12-20 M525 实测）：光有 sha256sums.txt 不够 ——
#   release.yml 逐个上传，M525 23:53 时清单已在而 aarch64 引导包还没传完 ⇒ 回验 A4/A5 判红 rc=3。
#   必须「清单 + aarch64 引导包」都在（清单是工作流后段产物，aarch64 落后于它）。
print("ready" if ("sha256sums.txt" in names and any(n.startswith("puxian-bootstrap-aarch64-") for n in names)) else "assets-incomplete(%d,无sha256sums.txt或aarch64)" % len(names))
PY
)"
        [ "$_st" = "ready" ] && { say "Release $TAG 就绪（等了 $(( $(date +%s) - _t0 ))s）"; break; }
        if [ $(( $(date +%s) - _t0 )) -ge "$WAIT_SEC" ]; then
            die "等 Release $TAG 就绪超时 ${WAIT_SEC}s（state=$_st）"
        fi
        sleep 20
    done
fi

# ── 3 取 Release + 现有 sha256sums.txt ────────────────────────────────────
api "/releases/tags/$TAG" > "$W/rel.json"
python3 - "$W/rel.json" > "$W/rel.env" <<'PY' || exit 1
import json, sys
d = json.load(open(sys.argv[1]))
if 'upload_url' not in d:
    sys.exit('release json 无 upload_url：%s' % str(d)[:200])
print("UP_URL='%s'" % d['upload_url'].split('{')[0])
sid = ''; surl = ''
for a in d.get('assets', []):
    if a['name'] == 'sha256sums.txt':
        sid = a['id']; surl = a['browser_download_url']
print("SUM_ID='%s'" % sid)
print("SUM_URL='%s'" % surl)
print("NASSETS=%d" % len(d.get('assets', [])))
PY
. "$W/rel.env"
[ -n "${UP_URL:-}" ] || die "取不到 upload_url"
# 防卫（缺陷 1247）：Release 已有 tarball 却没有 sha256sums.txt ⇒ 绝不能凭空造一份只有 zip 行的清单顶上去
# （2026-12-19 v0.2.524 实际发生：资产名写成 sums.txt ⇒ 工作流的 sha256sums.txt 被删、aarch64 行丢失）
if [ -z "${SUM_URL:-}" ] && python3 -c 'import json,sys;d=json.load(open(sys.argv[1]));sys.exit(0 if any(a["name"].endswith(".tar.gz") for a in d.get("assets",[])) else 1)' "$W/rel.json"; then
    die "Release $TAG 有 tarball 但缺 sha256sums.txt 资产 —— 先等发布工作流产出清单，不凭空造"
fi
say "Release $TAG · 现有资产 $NASSETS 项"

if [ -n "${SUM_URL:-}" ]; then
    curl -sSL --max-time 60 -H "Authorization: token $PAT" -H "Accept: application/octet-stream" \
        "$SUM_URL" -o "$W/sha256sums.txt" || die "下载 sha256sums.txt 失败"
else
    : > "$W/sha256sums.txt"
fi
# 追加 zip 行（幂等）
if grep -q "$ZIP" "$W/sha256sums.txt" 2>/dev/null; then
    say "sha256sums.txt 已有 $ZIP 行"
else
    awk '{print $1"  "$2}' "$ZIPF.sha256" >> "$W/sha256sums.txt"
    say "sha256sums.txt 追加 $ZIP 行"
fi

# ── 4 删同名旧资产 → 传 3 件（缺陷 1252：逐件删同名 + 上传失败必检+重试）──────
delete_by_name() {  # delete_by_name <name>：删 Release 上所有同名资产（幂等）
    local nm="$1" ids id
    ids="$(api "/releases/tags/$TAG" | python3 -c 'import sys,json
d=json.load(sys.stdin)
print(" ".join(str(a["id"]) for a in d.get("assets",[]) if a.get("name")==sys.argv[1]))' "$nm" 2>/dev/null)"
    for id in $ids; do
        curl -sS --max-time 30 -X DELETE -H "Authorization: token $PAT" \
            "https://api.github.com/repos/$GHREPO/releases/assets/$id" -o /dev/null \
            -w "delete $nm($id) http=%{http_code}\n" || die "删旧 $nm 失败"
    done
}
upload() {  # upload <file> <content-type>；失败必须看得见（缺陷 1252：旧版只打印不判）
    local f="$1" ct="$2" name out i
    name="$(basename "$f")"
    for i in 1 2 3; do
        out="$(curl -sS --max-time 600 -X POST -H "Authorization: token $PAT" -H "Content-Type: $ct" \
            -H "Accept: application/vnd.github+json" --data-binary "@$f" "$UP_URL?name=$name")"
        if printf '%s' "$out" | python3 -c 'import sys,json
try: d=json.load(sys.stdin)
except Exception: print("uploaded <unparsable>"); raise SystemExit(1)
print("uploaded",d.get("name"),d.get("size"),d.get("message") or "")
raise SystemExit(0 if d.get("name") else 1)'; then
            return 0
        fi
        say "上传 $name 第 $i 次失败 ⇒ 清同名资产后重试"
        delete_by_name "$name"; sleep 3
    done
    die "上传 $name 失败（3 次）"
}
delete_by_name sha256sums.txt
upload "$W/sha256sums.txt" "text/plain"
delete_by_name "$ZIP"
upload "$ZIPF" "application/zip"
delete_by_name "$ZIP.sha256"
upload "$ZIPF.sha256" "text/plain"

# ── 5 回验：重下全部资产 → check_release_assets（含 A6）+ sha256sum -c ──────
api "/releases/tags/$TAG" > "$W/rel2.json"
python3 - "$W/rel2.json" > "$W/urls.txt" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
for a in d.get("assets", []):
    print(a["name"], a["browser_download_url"])
PY
D="$W/dl"; mkdir -p "$D"
while read -r name url; do
    [ -n "$name" ] || continue
    curl -sSL --max-time 600 -o "$D/$name" "$url" || die "下载 $name 失败"
done < "$W/urls.txt"
ls -l "$D" | sed 's/^/    /'
bash "$REPO/packaging/check_release_assets.sh" "$D" "$TAG" || die "check_release_assets FAIL"
( cd "$D" && sha256sum -c sha256sums.txt ) || die "sha256sum -c FAIL"
say "WIN-ASSET OK $TAG $ZIP $( [ -f "$ZIPF" ] && sha256sum "$ZIPF" | awk '{print substr($1,1,12)}' )"
exit 0
