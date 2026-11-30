#!/usr/bin/env bash
# ============================================================
# packaging/check_bootstrap_manifest.sh —— 发布件清单齐全门（M454 · 缺陷 978）
# ------------------------------------------------------------
# 病象（2026-11-30 实测 · v0.2.443 起的每一个 aarch64 引导包）：
#   aarch64 包里只有 12 件，**缺 pxvm**，而没有任何门看得出来 ——
#   因为两道既有门都只验「包里存在的件」：
#     · selfhost/check_bin_portability.sh --arch aarch64 bootstrap/*  ⇒ 「包内 12 件全部…」✅
#     · packaging/check_release_assets.sh                             ⇒ 只核资产名 / sha256
#   ⇒ 「少了一件」在判据上等于「没这一件要验」。这是**缺件免检**。
#
# 判据（缺一不可）：
#   C0 规模锚点：清单本身 ≥ 13 件（防「空集 ⊇ 空集」的假绿）
#   C1 期望的每一件都在包里（缺 ⇒ 红，逐件点名；pxvm 单独点名并给修法）
#   C2 aarch64 档**不许**出现 VM 轨两件（pxc_vm / pxi_vm）—— 那是错架构陷阱
#   C3 不许有清单外的意外文件（红，逐件点名）
#   C4 清单来源可见：用了 git ls-files 还是内置清单，必须打印（不许静默）
#
# 用法：
#   packaging/check_bootstrap_manifest.sh --arch x86_64|aarch64 <目录或 .tar.gz>
#   packaging/check_bootstrap_manifest.sh --self-test
# 退出码：0 绿 / 1 有违例 / 2 用法错 / 3 前提不成立（路径不存在）
# ============================================================
set -uo pipefail

SELF_DIR=$(cd "$(dirname "$0")" && pwd)
REPO=${REPO:-$(cd "$SELF_DIR/.." && pwd)}

# 内置清单 = bootstrap/ 现有 15 件（git ls-files 不可用时兜底；顺序无关）
BUILTIN_ALL="pxbench pxc pxc_vm pxcheck pxdoc pxfmt pxi pxi_vm pxl pxlint pxlsp pxmcp pxpar pxtest pxvm"
VM_TRACK="pxc_vm pxi_vm"

usage() { sed -n '2,26p' "$0" | sed 's/^# \{0,1\}//'; }

# ---------- 期望清单 ----------
expected_list() {   # $1=arch → stdout 每行一件
    local arch="$1" src="" all=""
    if command -v git >/dev/null 2>&1 && git -C "$REPO" rev-parse --git-dir >/dev/null 2>&1; then
        src=$(git -C "$REPO" ls-files bootstrap/ 2>/dev/null | sed 's|^bootstrap/||' | grep -v '/')
    fi
    if [ -n "$src" ]; then
        echo "  清单来源：git ls-files bootstrap/（$REPO）" >&2
        all="$src"
    else
        echo "  清单来源：内置清单（git 不可用 —— 这是兜底，不是常态）" >&2
        all=$(printf '%s\n' $BUILTIN_ALL)
    fi
    if [ "$arch" = aarch64 ]; then
        # aarch64 包按设计不带 VM 轨两件（x86 机器码进 aarch64 包 = 错架构陷阱）
        printf '%s\n' "$all" | while read -r n; do
            [ -n "$n" ] || continue
            case " $VM_TRACK " in *" $n "*) continue ;; esac
            echo "$n"
        done
    else
        printf '%s\n' "$all"
    fi
}

# ---------- 包里实际有什么 ----------
collect_entries() {  # $1=路径 → stdout 每行一个件名（仅 bootstrap/ 这一层）
    local p="$1"
    if [ -d "$p" ]; then
        if [ -d "$p/bootstrap" ]; then
            find "$p/bootstrap" -maxdepth 1 -type f -printf '%f\n' 2>/dev/null | sort -u
        else
            find "$p" -maxdepth 1 -type f -printf '%f\n' 2>/dev/null | sort -u
        fi
    else
        tar -tzf "$p" 2>/dev/null | sed -nE 's|^(.*/)?bootstrap/([^/]+)$|\2|p' | grep -v '/$' | sort -u
    fi
}

check_one() {        # $1=arch $2=path → rc
    local arch="$1" p="$2" fails=0
    [ -e "$p" ] || { echo "ENV：路径不存在 $p" >&2; return 3; }
    local T; T=$(mktemp -d) || return 3
    expected_list "$arch" > "$T/exp.txt" 2> "$T/exp.err"
    cat "$T/exp.err" >&2
    collect_entries "$p" > "$T/got.txt"
    # comm 要求两边同一排序口径 —— 统一 LC_ALL=C（git ls-files 用 locale 排序，实测会"看起来缺件"）
    LC_ALL=C sort -u "$T/exp.txt" -o "$T/exp.txt"
    LC_ALL=C sort -u "$T/got.txt" -o "$T/got.txt"
    local ne ng
    ne=$(grep -c . "$T/exp.txt" || true); ng=$(grep -c . "$T/got.txt" || true)

    if [ "$ne" -lt 13 ]; then
        echo "  ❌ C0 规模锚点：期望清单只有 $ne 件（< 13）—— 清单来源坏了，判红"; fails=$((fails+1))
    fi
    if [ "$ng" -lt 1 ]; then
        echo "  ❌ 包里 bootstrap/ 一件都没有（$p）—— 路径或打包结构不对"; fails=$((fails+1))
    fi

    # comm 用自己的 locale 校序 —— 两边都按 LC_ALL=C 排，这里也必须按 C 比（否则"看起来缺件"）
    local miss; miss=$(LC_ALL=C comm -23 "$T/exp.txt" "$T/got.txt")
    if [ -n "$miss" ]; then
        while IFS= read -r n; do
            [ -n "$n" ] || continue
            if [ "$n" = pxvm ]; then
                echo "  ❌ C1 缺 pxvm（缺陷 978 的原始形态：aarch64 引导包长期缺这一件，而门只验存在的件）"
                echo "     修法：selfhost/build_pxvm.sh 现编（v0.2.454 起 aarch64 可用），或确认 --no-quic 对象过滤生效"
            else
                echo "  ❌ C1 缺 $n"
            fi
            fails=$((fails+1))
        done <<< "$miss"
    fi

    if [ "$arch" = aarch64 ]; then
        local vml; vml=$(printf '%s\n' "$VM_TRACK" | while read -r v; do grep -qx -- "$v" "$T/got.txt" && echo "$v"; done)
        if [ -n "$vml" ]; then
            for v in $vml; do echo "  ❌ C2 aarch64 包里出现 VM 轨件 $v（x86 机器码 → aarch64 用户 Exec format error）"; fails=$((fails+1)); done
        fi
    fi

    local extra; extra=$(LC_ALL=C comm -13 "$T/exp.txt" "$T/got.txt")
    if [ -n "$extra" ]; then
        while IFS= read -r n; do
            [ -n "$n" ] || continue
            echo "  ❌ C3 清单外的意外件：$n"
            fails=$((fails+1))
        done <<< "$extra"
    fi

    if [ "$fails" = 0 ]; then
        echo "  ✅ 清单齐全（$arch · 期望 $ne 件 · 实得 $ng 件 · $(basename "$p")）"
    fi
    rm -rf "$T"
    return $([ "$fails" = 0 ] && echo 0 || echo 1)
}

selftest() {
    local W; W=$(mktemp -d "${TMPDIR:-/tmp}/m454mf.XXXXXX") || { echo "ENV"; exit 3; }
    trap 'rm -rf "$W"' EXIT
    local p=0 f=0
    ok()  { p=$((p+1)); echo "  ✅ $*"; }
    bad() { f=$((f+1)); echo "  ❌ $*"; }
    mkdir -p "$W/x86/bootstrap" "$W/arm/bootstrap" "$W/arm_missing/bootstrap" "$W/arm_vm/bootstrap" "$W/empty/bootstrap"
    local n
    for n in $BUILTIN_ALL; do echo x > "$W/x86/bootstrap/$n"; done
    for n in $BUILTIN_ALL; do case " $VM_TRACK " in *" $n "*) continue ;; esac; echo x > "$W/arm/bootstrap/$n"; done
    cp -a "$W/arm/bootstrap/." "$W/arm_missing/bootstrap/"; rm -f "$W/arm_missing/bootstrap/pxvm"
    cp -a "$W/arm/bootstrap/." "$W/arm_vm/bootstrap/";      echo x > "$W/arm_vm/bootstrap/pxc_vm"

    local rc
    check_one x86_64 "$W/x86" >"$W/o1" 2>&1; rc=$?
    [ $rc -eq 0 ] && ok "S1 x86_64 全 15 件 ⇒ 绿" || bad "S1 应绿：$(grep '❌' "$W/o1" | head -1)"

    check_one aarch64 "$W/arm" >"$W/o2" 2>&1; rc=$?
    [ $rc -eq 0 ] && ok "S2 aarch64 13 件（无 VM 轨）⇒ 绿" || bad "S2 应绿：$(grep '❌' "$W/o2" | head -1)"

    check_one aarch64 "$W/arm_missing" >"$W/o3" 2>&1; rc=$?
    if [ $rc -ne 0 ] && grep -q '缺 pxvm' "$W/o3"; then ok "S3 aarch64 缺 pxvm ⇒ 红且点名 pxvm（缺陷 978 形态）"
    else bad "S3 缺 pxvm 应红并点名：$(head -2 "$W/o3" | tr '\n' ' ')"; fi

    check_one aarch64 "$W/arm_vm" >"$W/o4" 2>&1; rc=$?
    if [ $rc -ne 0 ] && grep -q 'pxc_vm' "$W/o4"; then ok "S4 aarch64 夹带 pxc_vm ⇒ 红且点名"
    else bad "S4 夹带 VM 轨件应红：$(head -2 "$W/o4" | tr '\n' ' ')"; fi

    check_one aarch64 "$W/empty" >"$W/o5" 2>&1; rc=$?
    [ $rc -ne 0 ] && ok "S5 空 bootstrap/ ⇒ 红（规模锚点）" || bad "S5 空包竟然判绿"

    # tarball 路径：证明 --arch 对 .tar.gz 同样有效（发布链的真实输入是 tarball）
    ( cd "$W" && tar czf arm.tgz arm ) 2>/dev/null
    check_one aarch64 "$W/arm.tgz" >"$W/o6" 2>&1; rc=$?
    [ $rc -eq 0 ] && ok "S6 tar.gz 输入：aarch64 13 件 ⇒ 绿" || bad "S6 tarball 应绿：$(grep '❌' "$W/o6" | head -1)"

    # N1 前提自证：S3 的样本确实比 S2 少一件
    local c2 c3; c2=$(find "$W/arm/bootstrap" -type f | wc -l); c3=$(find "$W/arm_missing/bootstrap" -type f | wc -l)
    if [ "$c3" -eq $((c2-1)) ]; then ok "N1 前提自证：缺件样本确实少 1 件（$c2 → $c3）"
    else bad "N1 前提不成立：样本差 $((c2-c3)) 件"; fi

    echo "MANIFEST-GATE-SELFTEST pass=$p fail=$f"
    [ "$f" = 0 ] && exit 0 || exit 1
}

[ "${1:-}" = "--self-test" ] && { selftest; exit $?; }

ARCH=""; TARGET=""
while [ $# -gt 0 ]; do
    case "$1" in
        --arch) ARCH="${2:-}"; shift 2 ;;
        -h|--help) usage; exit 0 ;;
        *) TARGET="$1"; shift ;;
    esac
done
[ -n "$ARCH" ] && [ -n "$TARGET" ] || { usage >&2; exit 2; }
case "$ARCH" in x86_64|aarch64) ;; *) echo "usage: --arch 只支持 x86_64 / aarch64" >&2; exit 2 ;; esac

check_one "$ARCH" "$TARGET"
rc=$?
if [ $rc -eq 0 ]; then echo "✅ 发布件清单齐全门：$ARCH · $(basename "$TARGET")"; fi
exit $rc
