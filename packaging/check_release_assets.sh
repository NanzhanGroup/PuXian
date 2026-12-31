#!/usr/bin/env bash
# ============================================================
# packaging/check_release_assets.sh —— 发布资产 ⇄ 校验清单 **双向核对**（M311 · C1/C2）
# ------------------------------------------------------------
# 为什么有它（M310 D5 实测）：
#   发布物里有两个 tarball（主包 + aarch64 引导包），而 `sha256sums.txt` 由
#   `tools/make_release.sh` 只写**主包**一行；aarch64 包只有同名 sidecar `.sha256`。
#   ⇒ 下载者用「一个清单核全部资产」时**核不到 aarch64 包**，而两套口径并存时，
#     「某个资产到底有没有被校验」这件事**没有任何判据看得见**（M277 的同族：
#     当时是 aarch64 包根本没进镜像，也无人告警）。
#
# 判据（双向，缺一不可）：
#   A1 目录里**每个** `*.tar.gz` 都必须在 `sha256sums.txt` 里，且**重算的 sha256 与清单一致**；
#   A2 清单里**每一行**都必须对应目录里存在的文件（悬空条目 ⇒ 红）；
#   A3 若存在同名 sidecar（`<tarball>.sha256`），其哈希必须与清单条目**一致**（两套口径不许互相矛盾）；
#   A4 aarch64 引导包**必须存在**（M277：它曾长期没进镜像而无人知）；
#   A5 规模锚点：tarball ≥2 · 清单行 ≥2（防「空集 ⊇ 空集」的假绿）。
#   A6 Windows 发行包 puxian-<ver>-windows-x86_64.zip 必须在位 + 在 sha256sums.txt + 哈希一致
#      （M524 · 缺陷 1235：v0.2.476 起 43 版都没挂 zip，发布链从来不产/不挂）。
#   A7 macOS 发行包 puxian-<ver>-macos-x86_64.tar.gz 必须在位 + 在 sha256sums.txt + 哈希一致
#      （M536 判据 5 · 2026-12-23 用户追问后补：M535 只做到 CI 能跑，没有可下载的 Mac 包）。
#   A8 macOS arm64 发行包 puxian-<ver>-macos-arm64.tar.gz 必须在位 + 在 sha256sums.txt + 哈希一致
#      （M540 · 2026-12-25：Apple Silicon 可下载包；与 A7 同口径）。
#      ⏸ M548（2026-12-31 11:14 用户令）：macOS 版发行**暂停** ⇒ A7/A8 降级为
#         「在位就校哈希 · 不在位打 ⏭ 不判红」（MACOS_PAUSED=1 为默认）。恢复见 docs/PORTING_MACOS.md §0。
#
# 用法：
#   packaging/check_release_assets.sh <含发布资产的目录> <tag>
#   packaging/check_release_assets.sh --self-test      # 离线自证（5 条，含负控）
# 退出码：0 绿 / 1 有违例 / 2 用法错 / 3 前提不成立（目录不存在 / 无清单）
# ============================================================
set -uo pipefail

usage() { sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; }

selftest() {
    local W; W="$(mktemp -d /tmp/m311ra.XXXXXX)" || exit 3
    local p=0 f=0
    sok(){ p=$((p+1)); echo "  ✅ $*"; }
    sno(){ f=$((f+1)); echo "  ❌ $*"; }

    mkdir -p "$W/good"
    printf 'main content\n' > "$W/good/puxian-1.0.0-linux-x86_64.tar.gz"
    printf 'arm content\n'  > "$W/good/puxian-1.0.0-linux-aarch64-bootstrap.tar.gz"
    printf 'win content\n'  > "$W/good/puxian-1.0.0-windows-x86_64.zip"
    printf 'mac content\n'  > "$W/good/puxian-1.0.0-macos-x86_64.tar.gz"
    printf 'macarm content\n' > "$W/good/puxian-1.0.0-macos-arm64.tar.gz"
    ( cd "$W/good" && sha256sum puxian-1.0.0-linux-x86_64.tar.gz puxian-1.0.0-linux-aarch64-bootstrap.tar.gz puxian-1.0.0-windows-x86_64.zip puxian-1.0.0-macos-x86_64.tar.gz puxian-1.0.0-macos-arm64.tar.gz > sha256sums.txt )
    sha256sum "$W/good/puxian-1.0.0-linux-aarch64-bootstrap.tar.gz" | awk '{print $1"  puxian-1.0.0-linux-aarch64-bootstrap.tar.gz"}' > "$W/good/puxian-1.0.0-linux-aarch64-bootstrap.tar.gz.sha256"

    if bash "$0" "$W/good" v1.0.0 > "$W/s1.log" 2>&1; then sok "S1 完整资产 ⇒ 绿"
    else sno "S1 完整资产应绿：$(grep '❌' "$W/s1.log" | head -1)"; fi

    # S2 资产不在清单里（= 本轮 C1 的缺陷形态）
    cp -r "$W/good" "$W/miss"
    printf 'extra\n' > "$W/miss/puxian-1.0.1-linux-aarch64-bootstrap.tar.gz"
    if bash "$0" "$W/miss" v1.0.0 > "$W/s2.log" 2>&1; then sno "S2 清单漏资产应判红"
    else grep -q '不在 sha256sums.txt' "$W/s2.log" && sok "S2 清单漏资产判红且指名" || sno "S2 红但没指名"; fi

    # S3 清单哈希与实际不符
    cp -r "$W/good" "$W/badhash"
    printf 'tampered\n' >> "$W/badhash/puxian-1.0.0-linux-x86_64.tar.gz"
    if bash "$0" "$W/badhash" v1.0.0 > "$W/s3.log" 2>&1; then sno "S3 哈希不符应判红"
    else grep -q 'sha256 与清单不一致' "$W/s3.log" && sok "S3 哈希不符判红且指名" || sno "S3 红但没指名"; fi

    # S4 sidecar 与清单矛盾
    cp -r "$W/good" "$W/badside"
    printf 'deadbeef  puxian-1.0.0-linux-aarch64-bootstrap.tar.gz\n' > "$W/badside/puxian-1.0.0-linux-aarch64-bootstrap.tar.gz.sha256"
    if bash "$0" "$W/badside" v1.0.0 > "$W/s4.log" 2>&1; then sno "S4 sidecar 矛盾应判红"
    else grep -q 'sidecar' "$W/s4.log" && sok "S4 sidecar 与清单矛盾判红" || sno "S4 红但没提 sidecar"; fi

    # S5 缺 aarch64 引导包（M277 形态）+ 判据自伤：拿掉该判据后必须绿吗？不 —— 这里只证它会红
    cp -r "$W/good" "$W/noarm"
    rm -f "$W/noarm"/puxian-*-linux-aarch64-bootstrap.tar.gz*
    ( cd "$W/noarm" && sha256sum puxian-1.0.0-linux-x86_64.tar.gz > sha256sums.txt )
    if bash "$0" "$W/noarm" v1.0.0 > "$W/s5.log" 2>&1; then sno "S5 缺 aarch64 包应判红"
    else grep -q '缺 aarch64 引导包' "$W/s5.log" && sok "S5 缺 aarch64 引导包判红" || sno "S5 红但没指名 aarch64"; fi

    # S6 缺 Windows 发行包（M524 · 缺陷 1235 形态：v0.2.476 起 43 版都没挂 zip）
    cp -r "$W/good" "$W/nowin"
    rm -f "$W/nowin"/puxian-1.0.0-windows-x86_64.zip
    ( cd "$W/nowin" && sha256sum puxian-1.0.0-linux-x86_64.tar.gz puxian-1.0.0-linux-aarch64-bootstrap.tar.gz > sha256sums.txt )
    if bash "$0" "$W/nowin" v1.0.0 > "$W/s6.log" 2>&1; then sno "S6 缺 Windows zip 应判红"
    else grep -q 'Windows' "$W/s6.log" && sok "S6 缺 Windows 发行包判红且指名（A6）" || sno "S6 红但没指名 Windows"; fi

    # S7 zip 在位但不在 sha256sums.txt 里
    cp -r "$W/good" "$W/winnosum"
    ( cd "$W/winnosum" && sha256sum puxian-1.0.0-linux-x86_64.tar.gz puxian-1.0.0-linux-aarch64-bootstrap.tar.gz > sha256sums.txt )
    if bash "$0" "$W/winnosum" v1.0.0 > "$W/s7.log" 2>&1; then sno "S7 zip 不在清单里应判红"
    else grep -q 'puxian-1.0.0-windows-x86_64.zip 不在 sha256sums.txt' "$W/s7.log" && sok "S7 zip 不在清单判红且指名（A6/A1）" || sno "S7 红但没指名清单"; fi

    # S8 缺 macOS 发行包（M536 判据 5：再漏，assets-verify 自己红；M548 起暂停态放行）
    #    两段都证：PX_MACOS_PAUSED=0（恢复口径）⇒ 红且指名 A7；默认（暂停）⇒ 绿且印 ⏭
    cp -r "$W/good" "$W/nomac"
    rm -f "$W/nomac"/puxian-1.0.0-macos-x86_64.tar.gz "$W/nomac"/puxian-1.0.0-macos-arm64.tar.gz
    ( cd "$W/nomac" && sha256sum puxian-1.0.0-linux-x86_64.tar.gz puxian-1.0.0-linux-aarch64-bootstrap.tar.gz puxian-1.0.0-windows-x86_64.zip > sha256sums.txt )
    if PX_MACOS_PAUSED=0 bash "$0" "$W/nomac" v1.0.0 > "$W/s8.log" 2>&1; then sno "S8 缺 macOS 包（恢复口径）应判红"
    elif ! grep -q 'macOS' "$W/s8.log"; then sno "S8 红但没指名 macOS"
    elif ! bash "$0" "$W/nomac" v1.0.0 > "$W/s8p.log" 2>&1; then sno "S8 暂停态（默认）缺 macOS 包应绿"
    elif ! grep -q '⏭' "$W/s8p.log"; then sno "S8 暂停态绿但没印 ⏭（无声放行）"
    else sok "S8 缺 macOS x86_64 包：恢复口径判红且指名（A7）· 暂停态 ⏭ 绿"; fi

    # S9 缺 macOS arm64 发行包（M540：arm64 可下载包漏挂 ⇒ 自己红；M548 起同 S8 暂停态放行）
    #   ⚠️ 夹具目录改用 noarm64：旧版复用 S5 的 $W/noarm ⇒ cp -r 把 good 塞进子目录，
    #      sha256sum 找不到文件、清单空 ⇒ 旧 S9 是「因夹具坏而红」的假负控（M548 现出原形）。
    cp -r "$W/good" "$W/noarm64"
    rm -f "$W/noarm64"/puxian-1.0.0-macos-arm64.tar.gz
    ( cd "$W/noarm64" && sha256sum puxian-1.0.0-linux-x86_64.tar.gz puxian-1.0.0-linux-aarch64-bootstrap.tar.gz puxian-1.0.0-windows-x86_64.zip puxian-1.0.0-macos-x86_64.tar.gz > sha256sums.txt )
    if PX_MACOS_PAUSED=0 bash "$0" "$W/noarm64" v1.0.0 > "$W/s9.log" 2>&1; then sno "S9 缺 macOS arm64 包（恢复口径）应判红"
    elif ! grep -q 'macos-arm64' "$W/s9.log"; then sno "S9 红但没指名 macos-arm64"
    elif ! bash "$0" "$W/noarm64" v1.0.0 > "$W/s9p.log" 2>&1; then sno "S9 暂停态（默认）缺 macOS arm64 包应绿"
    else sok "S9 缺 macOS arm64 包：恢复口径判红且指名（A8）· 暂停态 ⏭ 绿"; fi

    echo "══ 自证：$p 通过 / $f 失败 ══"
    rm -rf "$W"
    [ "$f" = 0 ] || exit 1
    exit 0
}

# ── M548（2026-12-31 11:14 用户令）：macOS 发行包暂停开关 ──────────────────
#   1 = 暂停（默认）：A7/A8 降级为「在位就校哈希 · 不在位打 ⏭ 不判红」
#   0 = 恢复（或临时 PX_MACOS_PAUSED=0）：A7/A8 按原口径，缺包必红
#   ⚠️ packaging/chain/publish_windows_asset.sh 的 req_for_tag 靠下面这行字面
#      「PX_MACOS_PAUSED:-1」判该 tag 是否暂停（改这行 → 改那边的判据）。
MACOS_PAUSED="${PX_MACOS_PAUSED:-1}"

[ "${1:-}" = "--self-test" ] && selftest
[ $# -ge 2 ] || { usage; exit 2; }
DIR="$1"; TAG="$2"
[ -d "$DIR" ] || { echo "❌ 资产目录不存在：$DIR" >&2; exit 3; }
SUMS="$DIR/sha256sums.txt"
[ -f "$SUMS" ] || { echo "❌ 缺 sha256sums.txt（$SUMS）—— 没有清单就无从核对" >&2; exit 3; }

PASS=0; FAILN=0
ok(){ PASS=$((PASS+1)); echo "  ✅ $*"; }
bad(){ FAILN=$((FAILN+1)); echo "  ❌ $*"; }

echo "══ 发布资产核对（$TAG · $DIR）══"
NT=$(find "$DIR" -maxdepth 1 -name '*.tar.gz' | wc -l)
NL=$(grep -c . "$SUMS" || true)
echo "  目录 tarball=$NT · 清单行=$NL"

# A5 规模锚点
if [ "$NT" -ge 2 ] && [ "$NL" -ge 2 ]; then ok "规模锚点（tarball ≥2 · 清单行 ≥2）"
else bad "规模锚点不成立（tarball=$NT · 清单行=$NL）—— 提取器坏了或资产确实不全"; fi

# A1 每个 tarball 必须在清单里且哈希一致
while IFS= read -r f; do
    b="$(basename "$f")"
    exp="$(awk -v n="$b" '$2 == n || $2 == "*"n {print $1}' "$SUMS" | head -1)"
    if [ -z "$exp" ]; then
        bad "**$b** 不在 sha256sums.txt 里（下载者用清单核不到它）"
        continue
    fi
    got="$(sha256sum "$f" | awk '{print $1}')"
    if [ "$got" = "$exp" ]; then ok "$b 哈希与清单一致"
    else bad "**$b** sha256 与清单不一致（清单 $exp ⇄ 实际 $got）"; fi

    # A3 sidecar 与清单不许矛盾
    sc="$f.sha256"
    if [ -f "$sc" ]; then
        se="$(awk '{print $1}' "$sc" | head -1)"
        if [ "$se" = "$exp" ]; then ok "$b 的 sidecar 与清单一致"
        else bad "**$b** 的 sidecar（$se）与清单（$exp）不一致 —— 两套口径互相矛盾"; fi
    fi
done < <(find "$DIR" -maxdepth 1 -name '*.tar.gz' | sort)

# A2 清单每行都要有对应文件
while IFS= read -r line; do
    [ -n "$line" ] || continue
    n="$(printf '%s' "$line" | awk '{print $2}')"
    if [ ! -f "$DIR/$n" ]; then bad "清单条目**悬空**：$n 不存在于资产目录"; fi
done < "$SUMS"

# A4 aarch64 引导包必须存在
#   ⚠️ 不用 `find … | grep -q` 形态（M283 P3 判据：pipefail 下可因 SIGPIPE 恒假）；
#      `-print -quit` 找到第一个就停，天然有界。
if [ -n "$(find "$DIR" -maxdepth 1 -name 'puxian-*-linux-aarch64-bootstrap.tar.gz' -print -quit)" ]; then
    ok "aarch64 引导包在位（M277：它曾长期没进镜像而无人知）"
else
    bad "缺 aarch64 引导包（puxian-*-linux-aarch64-bootstrap.tar.gz）"
fi

# ── A6（M524 · 缺陷 1235）：Windows 发行包必须在位 + 在清单里 + 哈希一致 ────────
#   病史：v0.2.476 起 43 个版本 Release 都没挂 PuXianWin zip（发布链从来不产/不挂；
#   0.2.519 / 0.2.523 靠人工补挂）。缺它就判红，防「又忘了」。
VER="${TAG#v}"
WZIP="puxian-${VER}-windows-x86_64.zip"   # M532 统一命名
if [ -f "$DIR/$WZIP" ]; then
    ok "Windows 发行包在位（$WZIP）"
    wexp="$(awk -v n="$WZIP" '$2 == n || $2 == "*"n {print $1}' "$SUMS" | head -1)"
    if [ -z "$wexp" ]; then
        bad "$WZIP 不在 sha256sums.txt 里（下载者用清单核不到它）"
    elif [ "$(sha256sum "$DIR/$WZIP" | awk '{print $1}')" = "$wexp" ]; then
        ok "$WZIP 哈希与清单一致"
    else
        bad "$WZIP sha256 与清单不一致（清单 ${wexp:0:12}… ⇄ 实际）"
    fi
else
    bad "缺 Windows 发行包 $WZIP（发布链没产/没挂 —— 缺陷 1235）"
fi

# ── A7（M536 · 判据 5）：macOS x86_64 发行包必须在位 + 在清单里 + 哈希一致 ────────
MZIP="puxian-${VER}-macos-x86_64.tar.gz"
if [ -f "$DIR/$MZIP" ]; then
    ok "macOS 发行包在位（$MZIP）"
    mexp="$(awk -v n="$MZIP" '$2 == n || $2 == "*"n {print $1}' "$SUMS" | head -1)"
    if [ -z "$mexp" ]; then
        bad "$MZIP 不在 sha256sums.txt 里（下载者用清单核不到它）"
    elif [ "$(sha256sum "$DIR/$MZIP" | awk '{print $1}')" = "$mexp" ]; then
        ok "$MZIP 哈希与清单一致"
    else
        bad "$MZIP sha256 与清单不一致（清单 ${mexp:0:12}… ⇄ 实际）"
    fi
elif [ "$MACOS_PAUSED" = "1" ]; then
    echo "  ⏭ A7 macOS x86_64 发行包暂停发布（M548 用户令）—— 不要求 $MZIP"
else
    bad "缺 macOS 发行包 $MZIP（M536 判据 5：M535 只做到 CI 能跑，没有可下载的 Mac 包）"
fi

# ── A8（M540）：macOS arm64 发行包必须在位 + 在清单里 + 哈希一致 ────────
MARM="puxian-${VER}-macos-arm64.tar.gz"
if [ -f "$DIR/$MARM" ]; then
    ok "macOS arm64 发行包在位（$MARM）"
    maexp="$(awk -v n="$MARM" '$2 == n || $2 == "*"n {print $1}' "$SUMS" | head -1)"
    if [ -z "$maexp" ]; then
        bad "$MARM 不在 sha256sums.txt 里（下载者用清单核不到它）"
    elif [ "$(sha256sum "$DIR/$MARM" | awk '{print $1}')" = "$maexp" ]; then
        ok "$MARM 哈希与清单一致"
    else
        bad "$MARM sha256 与清单不一致（清单 ${maexp:0:12}… ⇄ 实际）"
    fi
elif [ "$MACOS_PAUSED" = "1" ]; then
    echo "  ⏭ A8 macOS arm64 发行包暂停发布（M548 用户令）—— 不要求 $MARM"
else
    bad "缺 macOS arm64 发行包 $MARM（M540：arm64 可下载包漏挂）"
fi

echo ""
echo "══ 汇总：$PASS 通过 / $FAILN 失败 ══"
[ "$FAILN" = 0 ] && { echo "RELEASE-ASSETS-OK"; exit 0; } || { echo "RELEASE-ASSETS-FAIL"; exit 1; }
