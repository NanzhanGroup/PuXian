#!/usr/bin/env bash
# ============================================================
# packaging/chain/publish_windows_asset.sh —— 发布后给 Release 挂 Windows 发行包
#   （M524 · 缺陷 1235）
# ------------------------------------------------------------
# 病史（2026-12-17 17:3x · 20261217-D1235-winpkg-release-gap.md）：
#   v0.2.476 起 43 个版本 Release 都没有 Windows 发行包 —— release.yml
#   只有主包 + aarch64；0.2.519 / 0.2.523 是人工补挂的（upload.sh 在 /data/autodrive）。
#   本脚本 = 那套人工步骤的**唯一实现**；publish_on_green.sh 的 7c 段调它。
#
# 步骤（幂等）：
#   1) 包不在 ⇒ tools/win32/make_wintool_pkg.sh --ver <ver> --skip-build
#   2) （M532 起不再产单件 .sha256 sidecar）
#   3) 取 Release（tag v0.2.<N>）→ 现有 sha256sums.txt 追加 zip 行（已有不重复）
#   4) 删旧 sha256sums 资产 → 传 sha256sums.txt / zip
#   5) 回验：重下全部资产 → packaging/check_release_assets.sh（含 A6）+ sha256sum -c
#
# 用法：publish_windows_asset.sh --ms N [--repo DIR] [--dist DIR] [--dry-run] [--verify-only] [--wait-sec N]
#   --wait-sec N（或环境变量 PX_WIN_ASSET_WAIT_SEC，默认 0）：轮询等 Release 就绪（含 sha256sums.txt），最多 N 秒（缺陷 1248）
#   --selftest：离线自证（清单校验器 正控1+负控4 · 就绪判据按 tag 自适应 4 条）
#   缺陷 1256（M535）：下载 sha256sums.txt 得到 "Not Found" 文本时旧版会直接追加 zip 行再覆盖上传
#     ⇒ 清单只剩 1 行（tarball 行全丢）。现：验 http + 清单形状 + 重试，取不回就 die（rc=3）。
#   token：环境变量 GH_TOKEN；没有则读 $DY_PAT_FILE（默认 /data/pat.md）
# 退出码：0 挂好且回验绿 / 1 失败 / 2 用法错 / 3 前提不成立
# ============================================================
set -uo pipefail

MS=""; REPO=""; DIST=""; DRY=0; VERIFY_ONLY=0; SELFTEST=0; WAIT_SEC="${PX_WIN_ASSET_WAIT_SEC:-0}"
while [ $# -gt 0 ]; do
    case "$1" in
        --ms)          MS="${2:-}"; shift 2 ;;
        --repo)        REPO="${2:-}"; shift 2 ;;
        --dist)        DIST="${2:-}"; shift 2 ;;
        --dry-run)     DRY=1; shift ;;
        --verify-only) VERIFY_ONLY=1; shift ;;
        --selftest)    SELFTEST=1; shift ;;
        --wait-sec)    WAIT_SEC="${2:-0}"; shift 2 ;;
        -h|--help)     sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "未知参数: $1" >&2; exit 2 ;;
    esac
done
# ── 清单校验器（缺陷 1256 · M535：下载 sha256sums.txt 拿到 9 字节 "Not Found" 文本，
#    脚本不看 http/内容就往后追加 zip 行 ⇒ 覆盖上传 109 字节坏清单，两条 tarball 行全丢，
#    check_release_assets A1/A2/A5/A6 全红）。判据：每行 "<64hex>  <名字>"，且
#    Release 上每个 *.tar.gz 资产都必须在清单里（给了资产 json 时才查）。
#    用法：validate_sums <sums 文件> [release json]；rc=0 合法 / 1 不合法（stdout 打原因）
validate_sums() {
    python3 - "$1" "${2:-}" <<'PY'
import json, os, re, sys
path = sys.argv[1]; rel = sys.argv[2] if len(sys.argv) > 2 else ""
try:
    raw = open(path, "rb").read().decode("utf-8", "replace")
except Exception as e:
    print("读不到清单: %s" % e); raise SystemExit(1)
lines = [l for l in raw.splitlines() if l.strip()]
if not lines:
    print("空清单"); raise SystemExit(1)
names = set()
for l in lines:
    m = re.match(r'^([0-9a-f]{64})[ ]+[ *]?(\S+)$', l)
    if not m:
        print("非清单行: %r" % l[:80]); raise SystemExit(1)
    names.add(m.group(2))
if rel and os.path.isfile(rel):
    try:
        d = json.load(open(rel))
    except Exception:
        d = {}
    for a in d.get("assets", []):
        n = a.get("name", "")
        if n.endswith(".tar.gz") and n not in names:
            print("清单缺 tarball 行: %s" % n); raise SystemExit(1)
raise SystemExit(0)
PY
}
# ── 就绪判据（M540 后补 · 2026-12-25）：按 tag 树自适应 ─────────────────────
#   病史：M540（7b0b52c6）把 ready 判据硬编码成必须要有 macos-arm64 包 ⇒ 给 M539 及更早
#   Release 补挂 Windows 时永等不到（12-25 11:53 实录 assets-incomplete，只能改用 tag 树脚本）。
#   现在：读 tag 树的 packaging/check_release_assets.sh 判该 tag 是否要求 macOS 包
#   （判据里有 macos-x86_64 / macos-arm64 字样 ⇒ 要求）。读不到 tag 树 ⇒ 保守全要求。
#   输出两行 shell 赋值：REQ_MACOS_X64=0|1 / REQ_MACOS_ARM64=0|1
req_for_tag() {  # req_for_tag <repo> <tag>
    local chk rx=1 ra=1
    if chk="$(git -C "$1" show "$2:packaging/check_release_assets.sh" 2>/dev/null)"; then
        grep -q 'macos-x86_64' <<< "$chk" || rx=0
        grep -q 'macos-arm64'   <<< "$chk" || ra=0
        # M548（2026-12-31 11:14 用户令）：macOS 发行暂停 —— tag 树里带暂停开关
        #   （check_release_assets.sh 的 PX_MACOS_PAUSED:-1）⇒ 两个 macOS 包都不要求；
        #   否则补挂 Windows 时会永等 macOS 包（assets-incomplete 死循环）。
        if grep -q 'PX_MACOS_PAUSED:-1' <<< "$chk"; then rx=0; ra=0; fi
    fi
    printf 'REQ_MACOS_X64=%s\nREQ_MACOS_ARM64=%s\n' "$rx" "$ra"
}

# ready_state <rel.json>：stdout = ready | assets-incomplete(<n>,缺<清单>)
#   环境 REQ_MACOS_X64 / REQ_MACOS_ARM64（默认 1）控制是否要求 macOS 包。
ready_state() {
    REQ_MACOS_X64="${REQ_MACOS_X64:-1}" REQ_MACOS_ARM64="${REQ_MACOS_ARM64:-1}" python3 - "$1" <<'PY'
import json, os, sys
try:
    d = json.load(open(sys.argv[1]))
except Exception:
    print("unparsable"); raise SystemExit
if "upload_url" not in d:
    print("release-missing"); raise SystemExit
names = {a.get("name") for a in d.get("assets", [])}
req_x = os.environ.get("REQ_MACOS_X64", "1") == "1"
req_a = os.environ.get("REQ_MACOS_ARM64", "1") == "1"
need = ["sha256sums.txt", "-linux-aarch64-bootstrap.tar.gz"]
if req_x: need.append("-macos-x86_64.tar.gz")
if req_a: need.append("-macos-arm64.tar.gz")
miss = [s for s in need if not (s in names if s == "sha256sums.txt" else any(n.endswith(s) for n in names))]
print("ready" if not miss else "assets-incomplete(%d,缺%s)" % (len(names), "/".join(m.lstrip("-") for m in miss)))
PY
}
selftest() {  # 离线自证：正控 1 条 + 负控 4 条 + 就绪判据自适应 4 条
    local W p=0 f=0; W="$(mktemp -d "${TMPDIR:-/tmp}/pwas.XXXXXX")" || exit 3
    _a="$(printf '%064d' 1)"; _b="$(printf '%064d' 2)"
    printf '%s  a-linux-x86_64.tar.gz\n%s  a-linux-aarch64-bootstrap.tar.gz\n' "$_a" "$_b" > "$W/good.txt"
    printf '{"assets":[{"name":"a-linux-x86_64.tar.gz"},{"name":"a-linux-aarch64-bootstrap.tar.gz"}]}' > "$W/rel.json"
    if validate_sums "$W/good.txt" "$W/rel.json" >/dev/null; then p=$((p+1)); echo "  ✅ S1 合法清单 ⇒ 通过"; else f=$((f+1)); echo "  ❌ S1 合法清单被拒"; fi
    printf 'Not Found\n' > "$W/notfound.txt"
    if validate_sums "$W/notfound.txt" "$W/rel.json" >/dev/null; then f=$((f+1)); echo "  ❌ S2 'Not Found' 文本应判非法"; else p=$((p+1)); echo "  ✅ S2 'Not Found' 文本判非法（M535 形态）"; fi
    printf '%s  a-linux-x86_64.tar.gz\nDEADBEEF  x.tar.gz\n' "$_a" > "$W/badhash.txt"
    if validate_sums "$W/badhash.txt" "$W/rel.json" >/dev/null; then f=$((f+1)); echo "  ❌ S3 坏行应判非法"; else p=$((p+1)); echo "  ✅ S3 坏行（非 64hex）判非法"; fi
    printf '%s  a-linux-x86_64.tar.gz\n' "$_a" > "$W/missarm.txt"
    if validate_sums "$W/missarm.txt" "$W/rel.json" >/dev/null; then f=$((f+1)); echo "  ❌ S4 缺 aarch64 行应判非法"; else p=$((p+1)); echo "  ✅ S4 清单缺 tarball 行判非法"; fi
    : > "$W/empty.txt"
    if validate_sums "$W/empty.txt" "$W/rel.json" >/dev/null; then f=$((f+1)); echo "  ❌ S5 空清单应判非法"; else p=$((p+1)); echo "  ✅ S5 空清单判非法"; fi
    # S6/S7 就绪判据自适应（2026-12-25 M540 事故后补）：M539 型 Release（无 arm64 包）
    printf '{"upload_url":"u","assets":[{"name":"sha256sums.txt"},{"name":"a-linux-aarch64-bootstrap.tar.gz"},{"name":"a-macos-x86_64.tar.gz"}]}' > "$W/rel539.json"
    if [ "$(REQ_MACOS_ARM64=0 ready_state "$W/rel539.json")" = "ready" ]; then p=$((p+1)); echo "  ✅ S6 REQ_MACOS_ARM64=0（M539 型 tag）⇒ 判就绪"; else f=$((f+1)); echo "  ❌ S6 自适应不应要求 arm64 时应判就绪"; fi
    if [ "$(REQ_MACOS_ARM64=1 ready_state "$W/rel539.json")" != "ready" ]; then p=$((p+1)); echo "  ✅ S7 REQ_MACOS_ARM64=1（M540 起）⇒ 判未就绪"; else f=$((f+1)); echo "  ❌ S7 要求 arm64 时不该判就绪"; fi
    # S8/S9 req_for_tag：临时 git 仓库造两个 tag（判据有/无 macos-arm64 字样）
    mkdir -p "$W/rg/packaging"
    ( cd "$W/rg" && git init -q . && git config user.email t@t && git config user.name t \
        && printf 'A7 macos-x86_64\nA8 macos-arm64\n' > packaging/check_release_assets.sh && git add . && git commit -qm a && git tag v-arm \
        && printf 'A7 macos-x86_64\n' > packaging/check_release_assets.sh && git commit -qam b && git tag v-noarm ) >/dev/null 2>&1
    _ra="$(req_for_tag "$W/rg" v-arm)"; _rb="$(req_for_tag "$W/rg" v-noarm)"; _rc="$(req_for_tag "$W/rg" v-missing)"
    if [ "$_ra" = "$(printf 'REQ_MACOS_X64=1\nREQ_MACOS_ARM64=1')" ]; then p=$((p+1)); echo "  ✅ S8 req_for_tag(M540 型 tag) ⇒ 1/1"; else f=$((f+1)); echo "  ❌ S8 req_for_tag(M540 型) 不对：$_ra"; fi
    if [ "$_rb" = "$(printf 'REQ_MACOS_X64=1\nREQ_MACOS_ARM64=0')" ] && [ "$_rc" = "$(printf 'REQ_MACOS_X64=1\nREQ_MACOS_ARM64=1')" ]; then p=$((p+1)); echo "  ✅ S9 req_for_tag(M539 型 ⇒ 只要 x64；无此 tag ⇒ 保守 1/1）"; else f=$((f+1)); echo "  ❌ S9 req_for_tag(M539 型/缺 tag) 不对：$_rb / $_rc"; fi
    # S10（M548）：tag 树带暂停开关 ⇒ 两个 macOS 包都不要求（否则补挂 Windows 永等）
    ( cd "$W/rg" && printf 'MACOS_PAUSED="${PX_MACOS_PAUSED:-1}"\n' > packaging/check_release_assets.sh && git commit -qam c && git tag v-paused ) >/dev/null 2>&1
    _rd="$(req_for_tag "$W/rg" v-paused)"
    if [ "$_rd" = "$(printf 'REQ_MACOS_X64=0\nREQ_MACOS_ARM64=0')" ]; then p=$((p+1)); echo "  ✅ S10 req_for_tag(M548 暂停型 tag) ⇒ 0/0"; else f=$((f+1)); echo "  ❌ S10 req_for_tag(暂停型) 不对：$_rd"; fi
    echo "══ 自证：$p 通过 / $f 失败 ══"; rm -rf "$W"; [ "$f" = 0 ] || exit 1; exit 0
}
[ "$SELFTEST" = "1" ] && selftest
[ -n "$MS" ] || { echo "--ms 必填" >&2; exit 2; }
case "$MS" in *[!0-9]*) echo "--ms 必须纯数字：$MS" >&2; exit 2 ;; esac

SELF_DIR="$(cd "$(dirname "$0")" && pwd)"
[ -n "$REPO" ] || REPO="$(cd "$SELF_DIR/../.." && pwd)"
[ -n "$DIST" ] || DIST="$REPO/dist"
VER="0.2.$MS"; TAG="v0.2.$MS"
GHREPO="${PX_GH_REPO:-NanzhanGroup/PuXian}"
ZIP="puxian-${VER}-windows-x86_64.zip"   # M532 统一命名 puxian-<ver>-<os>-<arch>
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

# ── 2 包哈希（M532：不再产单件 .sha256 sidecar —— 清单 sha256sums.txt 是唯一权威）──
ZIP_SHA="（无包）"
[ -f "$ZIPF" ] && ZIP_SHA="$(sha256sum "$ZIPF" | awk '{print $1}')"

if [ "$DRY" = "1" ]; then
    echo "[dry] 将：取 Release $TAG → sha256sums.txt 追加 $ZIP（$ZIP_SHA）→ 删旧 sha256sums → 传 2 件（清单 + zip）→ 回验"
    exit 0
fi

# ── 2b 等 Release 就绪（缺陷 1248 · 2026-12-19 M525）────────────────────
#   make_tag 只是推 tag；GitHub Release 由 release.yml 异步建（历史 ~30min）。
#   M524/M525 两次 7c 段在 make_tag 后立刻取 /releases/tags/<tag> ⇒ 404（或清单未齐）⇒ rc=3。
#   --wait-sec N > 0：轮询直到 Release 存在且已带 sha256sums.txt 资产，最多 N 秒。
case "$WAIT_SEC" in ''|*[!0-9]*) echo "--wait-sec 必须非负整数：$WAIT_SEC" >&2; exit 2 ;; esac
if [ "$WAIT_SEC" -gt 0 ]; then
    _t0=$(date +%s)
    # 就绪要求按 tag 树自适应（2026-12-25）：M540 型 tag 要求 macos-arm64（A8），M539 及更早不要求
    eval "$(req_for_tag "$REPO" "$TAG")"
    say "就绪要求（按 $TAG 树自适应）：REQ_MACOS_X64=$REQ_MACOS_X64 REQ_MACOS_ARM64=$REQ_MACOS_ARM64"
    while :; do
        api "/releases/tags/$TAG" > "$W/rel.json"
        _st="$(ready_state "$W/rel.json")"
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
    # 缺陷 1256（M535）：刚出的 Release 资产可能取回 "Not Found" 文本（http 200 也算）⇒
    # 必须验 http + 内容形状 + 重试；取不回合法清单就 die，绝不拿坏底稿追加/覆盖。
    _sum_ok=0; _code=000; _why=""
    for _i in 1 2 3 4 5 6; do
        _code="$(curl -sSL --max-time 60 -H "Authorization: token $PAT" -H "Accept: application/octet-stream" \
            "$SUM_URL" -o "$W/sha256sums.txt" -w '%{http_code}' 2>/dev/null || echo 000)"
        if [ "$_code" = "200" ] && _why="$(validate_sums "$W/sha256sums.txt" "$W/rel.json")"; then
            _sum_ok=1; break
        fi
        say "sha256sums.txt 取回无效（第 $_i 次：http=$_code ${_why:-}）⇒ 10s 后重试"
        sleep 10
    done
    [ "$_sum_ok" = "1" ] || die "sha256sums.txt 取回无效（6 次）—— 拒绝在坏清单上追加/覆盖"
else
    : > "$W/sha256sums.txt"
fi
# 追加 zip 行（幂等）
if grep -q "$ZIP" "$W/sha256sums.txt" 2>/dev/null; then
    say "sha256sums.txt 已有 $ZIP 行"
else
    printf '%s  %s\n' "$ZIP_SHA" "$ZIP" >> "$W/sha256sums.txt"
    say "sha256sums.txt 追加 $ZIP 行"
fi

# ── 4 删同名旧资产 → 传 2 件（缺陷 1252：逐件删同名 + 上传失败必检+重试）──────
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
