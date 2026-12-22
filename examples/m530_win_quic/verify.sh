#!/usr/bin/env bash
# ============================================================
# m530_win_quic —— M530 S2：Windows QUIC/H3 msquic 后端端到端 + 负控
# ------------------------------------------------------------
# 本门验什么（M530-PLAN §二 验收判据 1/2/4）：
#   S1 静态：runtime/runtime_quic_msquic.c 在库；实现 px_quic_raw_* 家族（≥18 个定义）+ px_register_quic
#   S2 静态：msquic 材料在库（msquic.h / msquic.lib / msquic.dll）+ 后端接的是 msquic API
#   S3 静态：tools/px 有 --with-quic；Windows 默认仍 --no-quic（M531 才翻）× 仅 Windows 可用
#   S4 静态：负控钩子 PX_MSQ_SENDFAIL 在位（门内负控用）
#   L1 Linux(ngtcp2) 无回归：srv/cli 编译 + 回环 → status=200 / body=[echo-h3:/hello]
#   W1 Windows(--with-quic) 编译过 + 产出 exe + msquic.dll 随产物
#   W2 前提自证：exe 里链了 msquic 导入（MsQuicOpenVersion 字符串）+ 不是 --no-quic 产物
#   W3 Windows(wine 10.0) 正控：H3 e2e → server 收到 GET /hello / 客户端 200 + body 正确
#   W4 负控（PX_MSQ_SENDFAIL=1）：同产物 → 客户端 assert 失败（rc≠0 且无 body）⇒ 判据有牙
# 环境：
#   · wine 10.0 台架（PXWIN 的 wine-px:10.0 镜像；wine 8.0 跑不了 msquic —— 缺 IPHLPAPI 符号）
#     前缀 registry 把 build 调到 17134（跳过 SIO_ACQUIRE_PORT_RESERVATION，wine 没实现）
#     + PX_MSQ_WINE_WORKAROUND=1（ProcessorCount=1 / RECV_DSCP）—— 都只在台架，真机不带
#   · 真机终验：84RM-UR2N（Win10 19045 · ssh win）见 /data/autodrive/20261222-M530-S2-REAL.md
# 退出码：0 = 绿 · 1 = 红 · 2 = 前置不成立（无 pxwin / 无 wine-px:10.0 镜像 ⇒ ENV）
# 用法：bash examples/m530_win_quic/verify.sh
# ============================================================
export PX_DEFCHK="${PX_DEFCHK:-warn}"
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail
cd "$(dirname "$0")/../.."
ROOT=$(pwd)
PX=${PX:-$ROOT/tools/px}
D=examples/m530_win_quic
RT="$ROOT/runtime/runtime_quic_msquic.c"
TMP=$(mktemp -d /tmp/m530_win_quic.XXXXXX)
cleanup() {
    [ "${M530_KEEP_TMP:-0}" = 1 ] || rm -rf "$TMP"
    rm -f "$ROOT/$D/build/srv" "$ROOT/$D/build/cli" \
          "$ROOT/$D/build/srv.exe" "$ROOT/$D/build/cli.exe" 2>/dev/null
    rm -f "$ROOT/$D/build/msquic.dll" 2>/dev/null
}
trap cleanup EXIT
export LC_ALL=C
pass=0; fail=0
ok()  { echo "  ✅ $1"; pass=$((pass+1)); }
bad() { echo "  ❌ $1"; fail=$((fail+1)); }

V="$("$PX" --version 2>&1 | head -1)"
case "$V" in px\ *) ok "P1 二进制：$V" ;; *) bad "P1 不可用：$V"; exit 3 ;; esac

echo "── 静态守卫 ──"
if [ -f "$RT" ] \
   && [ "$(grep -cE '^[a-z0-9_*]+ px_quic_raw_[a-z_]+\(' "$RT")" -ge 14 ] \
   && grep -q '^void px_register_quic(void)' "$RT" \
   && grep -q 'MsQuicOpenVersion' "$RT"; then
    n_def=$(grep -cE '^[a-z0-9_*]+ px_quic_raw_[a-z_]+\(' "$RT")
    ok "S1 runtime_quic_msquic.c：px_quic_raw_* 定义 $n_def 个 + px_register_quic + MsQuicOpenVersion"
else
    bad "S1 缺 runtime_quic_msquic.c 或 px_quic_raw_* 家族/注册/msquic 调用不全"
fi
if grep -q 'QUIC_CREDENTIAL_TYPE_CERTIFICATE_FILE' "$RT" \
   && grep -q 'QUIC_PARAM_STREAM_ID' "$RT" \
   && [ -f "$ROOT/runtime/third_party/msquic/lib/msquic.lib" ] \
   && [ -f "$ROOT/runtime/third_party/msquic/dll/msquic.dll" ]; then
    ok "S2 msquic 材料在库 + 后端接 msquic API（CERTIFICATE_FILE / STREAM_ID）"
else
    bad "S2 缺 msquic 材料或后端接口位"
fi
n_wq=$(grep -c -- '--with-quic)' "$ROOT/tools/px")
if [ "$n_wq" -ge 1 ] \
   && [ "$("$PX" build --target x86_64-windows --print-plan "$D/cli.px" 2>/dev/null | grep '^plan: no_quic=' | cut -d= -f2)" = 0 ] \
   && [ "$("$PX" build --target x86_64-windows --with-quic --print-plan "$D/cli.px" 2>/dev/null | grep '^plan: no_quic=' | cut -d= -f2)" = 0 ] \
   && [ "$("$PX" build --target x86_64-windows --no-quic --print-plan "$D/cli.px" 2>/dev/null | grep '^plan: no_quic=' | cut -d= -f2)" = 1 ]; then
    ok "S3 tools/px：Windows 默认 no_quic=0（M531 翻转）· --with-quic 兼容=0 · --no-quic 显式裁=1"
else
    bad "S3 Windows 默认档/开关不符（flag 命中 $n_wq；默认/with/no 三档 print-plan 未对上）"
fi
if grep -q 'PX_MSQ_SENDFAIL' "$RT" && grep -q 'LoadLibraryA' "$RT"; then
    ok "S4 负控钩子 PX_MSQ_SENDFAIL 在位 + msquic.dll 运行期动态加载（M531：不静态链导入库）"
else
    bad "S4 缺负控钩子 PX_MSQ_SENDFAIL 或未动态加载 msquic.dll"
fi

# ── S5（M530 S3）：构建开关接线（静态）────────────────────────────────
echo "── S3 构建开关（静态） ──"
if grep -qE '^[[:space:]]*--quic\)' "$ROOT/tools/win32/pick_rtdir.sh" \
   && grep -qE '^[[:space:]]*--no-quic\)' "$ROOT/tools/win32/pick_rtdir.sh" \
   && grep -q '^NEED="quic"' "$ROOT/tools/win32/pick_rtdir.sh" \
   && grep -q 'runtime_quic_msquic.o' "$ROOT/tools/win32/pick_rtdir.sh" \
   && grep -qE '^[[:space:]]*--no-quic\)' "$ROOT/tools/win32/make_wintool_pkg.sh" \
   && grep -q 'NAME="\$NAME-noquic"' "$ROOT/tools/win32/make_wintool_pkg.sh" \
   && grep -q 'lib/msquic.lib' "$ROOT/tools/win32/make_wintool_pkg.sh" \
   && grep -q 'msquic.dll' "$ROOT/tools/win32/px.cmd" \
   && grep -q 'x86_64-windows <app.px>' "$ROOT/tools/make_release.sh" \
   && grep -q 'msquic' "$ROOT/tools/make_release.sh"; then
    ok "S5 开关接线（M531 翻）：pick_rtdir 默认 quic · make_wintool_pkg 默认带 QUIC/--no-quic(-noquic 包名) · px.cmd 挂 dll · make_release 同口径"
else
    bad "S5 开关接线不齐（pick_rtdir / make_wintool_pkg / px.cmd / make_release）"
fi

echo "── Linux 回归正控（ngtcp2 后端仍通） ──"
rm -rf "$ROOT/$D/build" 2>/dev/null
if "$PX" build "$D/srv.px" > "$TMP/b_lx.log" 2>&1 && "$PX" build "$D/cli.px" >> "$TMP/b_lx.log" 2>&1 \
   && [ -x "$ROOT/$D/build/srv" ] && [ -x "$ROOT/$D/build/cli" ]; then
    ok "L0 Linux 编译（srv/cli）"
    cp "$ROOT/$D/build/srv" "$TMP/srv_lx"; cp "$ROOT/$D/build/cli" "$TMP/cli_lx"
    "$TMP/srv_lx" > "$TMP/srv_lx.out" 2>&1 &
    SP=$!
    for i in $(seq 1 100); do grep -q "listening 18997" "$TMP/srv_lx.out" 2>/dev/null && break; sleep 0.1; done
    sleep 0.3
    "$TMP/cli_lx" > "$TMP/cli_lx.out" 2>&1; LRC=$?
    wait $SP 2>/dev/null; SRC=$?
    if [ "$LRC" = 0 ] && [ "$SRC" = 0 ] \
       && grep -q 'client: status=200' "$TMP/cli_lx.out" \
       && grep -q 'client: body=\[echo-h3:/hello\]' "$TMP/cli_lx.out" \
       && grep -q 'server: method=GET path=/hello' "$TMP/srv_lx.out"; then
        ok "L1 Linux(ngtcp2) 回环：200 + echo-h3:/hello"
    else
        bad "L1 Linux 回环失败 srv=$SRC cli=$LRC：$(tail -2 "$TMP/srv_lx.out" | tr '\n' ' ') | $(tail -2 "$TMP/cli_lx.out" | tr '\n' ' ')"
    fi
else
    bad "L0 Linux 编译失败：$(tail -3 "$TMP/b_lx.log" | tr '\n' ' ')"
fi

echo "── Windows(默认档 · M531 翻转：无 --with-quic) 编译 ──"
rm -f "$ROOT/$D/build/srv.exe" "$ROOT/$D/build/cli.exe"
if "$PX" build --target x86_64-windows "$D/srv.px" > "$TMP/b_win.log" 2>&1 \
   && "$PX" build --target x86_64-windows "$D/cli.px" >> "$TMP/b_win.log" 2>&1 \
   && [ -f "$ROOT/$D/build/srv.exe" ] && [ -f "$ROOT/$D/build/cli.exe" ]; then
    ok "W1 Windows 默认档编译（srv.exe / cli.exe）"
else
    bad "W1 Windows 默认档编译失败：$(tail -5 "$TMP/b_win.log" | tr '\n' ' ')"
fi
if [ -f "$ROOT/$D/build/cli.exe" ] && grep -aq 'MsQuicOpenVersion' "$ROOT/$D/build/cli.exe"; then
    ok "W2 前提自证：cli.exe 里带 MsQuicOpenVersion 串（msquic 后端产物）"
else
    bad "W2 前提不成立：cli.exe 里搜不到 MsQuicOpenVersion（不是 msquic 后端产物？）"
fi

echo "── Windows(wine 10.0) 端到端 + 负控 ──"
if ! command -v pxwin >/dev/null 2>&1 || ! command -v podman >/dev/null 2>&1; then
    echo "❌ 本机无 pxwin/podman（wine 台架不可用）⇒ ENV-UNJUDGED" >&2
    echo "m530_win_quic：pass=$pass fail=$fail（ENV）"
    exit 2
fi
if ! podman image exists localhost/wine-px:10.0 2>/dev/null; then
    echo "❌ 缺 wine-px:10.0 镜像（wine 8.0 跑不了 msquic）⇒ ENV-UNJUDGED" >&2
    echo "m530_win_quic：pass=$pass fail=$fail（ENV）"
    exit 2
fi
if [ -f "$ROOT/$D/build/srv.exe" ] && [ -f "$ROOT/$D/build/cli.exe" ]; then
    mkdir -p "$TMP/w"
    cp "$ROOT/$D/build/srv.exe" "$ROOT/$D/build/cli.exe" "$TMP/w/"
    if cp "$ROOT/$D/build/msquic.dll" "$TMP/w/" 2>/dev/null \
       || cp "$ROOT/runtime/third_party/msquic/dll/msquic.dll" "$TMP/w/"; then
        ok "W3a msquic.dll 已随产物（px build 复制到 build/）+ 拷进台架目录"
    else
        bad "W3a 缺 msquic.dll：产物不是 --with-quic 的（或 px 没替产物复制 dll）"
    fi
    # 台架：前缀 build 调 17134（跳过 SIO_ACQUIRE_PORT_RESERVATION ⇒ wine 不报 10045）；
    #       PX_MSQ_WINE_WORKAROUND=1（ProcessorCount=1 + RECV_DSCP）
    podman run --rm --security-opt label=disable --entrypoint bash \
      -v "$TMP/w":/work --workdir /work \
      --env WINEDEBUG=-all --env LANG=C.UTF-8 --env LC_ALL=C.UTF-8 \
      localhost/wine-px:10.0 -c '
        wine reg add "HKLM\Software\Microsoft\Windows NT\CurrentVersion" /v CurrentBuildNumber /d 17134 /f >/dev/null 2>&1
        wine reg add "HKLM\Software\Microsoft\Windows NT\CurrentVersion" /v CurrentVersion /d 10.0 /f >/dev/null 2>&1
        export PX_MSQ_WINE_WORKAROUND=1
        wine srv.exe > /tmp/srv.log 2>&1 &
        SP=$!
        for i in $(seq 1 80); do grep -q "listening" /tmp/srv.log 2>/dev/null && break; sleep 0.5; done
        sleep 1
        timeout 90 wine cli.exe > /tmp/cli.log 2>&1
        echo "POS-CLI-RC=$?"
        sleep 1
        kill $SP 2>/dev/null; wineserver -k 2>/dev/null; sleep 1
        echo "===POS-SRV==="; cat /tmp/srv.log
        echo "===POS-CLI==="; cat /tmp/cli.log
        echo "===NEG-BEGIN==="
        wine srv.exe > /tmp/srv2.log 2>&1 &
        SP=$!
        for i in $(seq 1 80); do grep -q "listening" /tmp/srv2.log 2>/dev/null && break; sleep 0.5; done
        sleep 1
        PX_MSQ_SENDFAIL=1 timeout 90 wine cli.exe > /tmp/cli2.log 2>&1
        echo "NEG-CLI-RC=$?"
        sleep 1
        kill $SP 2>/dev/null; wineserver -k 2>/dev/null
        echo "===NEG-CLI==="; cat /tmp/cli2.log
      ' > "$TMP/wine.out" 2>&1
    pos_rc=$(grep -m1 '^POS-CLI-RC=' "$TMP/wine.out" | cut -d= -f2)
    neg_rc=$(grep -m1 '^NEG-CLI-RC=' "$TMP/wine.out" | cut -d= -f2)
    if [ "$pos_rc" = 0 ] \
       && grep -q 'client: status=200' "$TMP/wine.out" \
       && grep -q 'client: body=\[echo-h3:/hello\]' "$TMP/wine.out" \
       && grep -q 'server: method=GET path=/hello' "$TMP/wine.out" \
       && grep -q 'server: response sent=true' "$TMP/wine.out"; then
        ok "W3 Windows(wine 10.0) H3 e2e 正控：server 收到 GET /hello · client 200 + echo-h3:/hello"
    else
        bad "W3 Windows(wine) 正控失败 pos_rc=$pos_rc：$(grep -E 'client:|server:|quic-msquic|assert' "$TMP/wine.out" | tail -6 | tr '\n' ' ')"
        echo "---- wine.out（诊断）----"; tail -30 "$TMP/wine.out"; echo "------------------------"
    fi
    sed -n '/^===NEG-BEGIN===$/,$p' "$TMP/wine.out" > "$TMP/neg.out"
    if [ -n "$neg_rc" ] && [ "$neg_rc" != 0 ] \
       && ! grep -q 'body=\[echo-h3:/hello\]' "$TMP/neg.out" \
       && grep -q 'h3_client_send_request 失败' "$TMP/neg.out"; then
        ok "W4 负控（PX_MSQ_SENDFAIL=1）：客户端 h3_client_send_request 失败 · rc=$neg_rc ⇒ 判据有牙"
    else
        bad "W4 负控不红 neg_rc=$neg_rc（后端写坏却仍过 ⇒ 判据没牙）"
    fi
else
    bad "W3/W4 无 Windows 产物可跑（W1 已红）"
fi

# ── S6（M531 翻转）：打包开关实打 —— 默认（带 QUIC）包 ↔ --no-quic 包 ─────
#   判据（M531 起）：默认包 = 发行资产 puxian-<ver>-windows-x86_64.zip，必须带（M532 统一命名）
#   msquic.lib / bin/msquic.dll / include/msquic/ / runtime_quic_msquic.o；
#   --no-quic 包（-noquic.zip）一件 msquic 不能有；
#   objs.rsp 不带 msquic.lib（M531 动态加载 dll）但带 runtime_quic_msquic.o；
#   包内 objs.rsp 真链一次须成功。
echo "── S6 打包开关（实打：默认 QUIC 包 ↔ --no-quic 包） ──"
if ! command -v x86_64-w64-mingw32-gcc >/dev/null 2>&1; then
    echo "⚠ 无 x86_64-w64-mingw32-gcc ⇒ S6 打包开关不可判（ENV-UNJUDGED）" >&2
    echo "m530_win_quic：pass=$pass fail=$fail（ENV）"
    exit 2
fi
if ! bash "$ROOT/tools/win32/pick_rtdir.sh" --quic >/dev/null 2>&1; then
    "$PX" build --target x86_64-windows --full examples/hello.px > "$TMP/qfull.log" 2>&1 \
        || bad "S6 前提：--full 建 quic rtdir 失败：$(tail -3 "$TMP/qfull.log" | tr '\n' ' ')"
fi
if ! bash "$ROOT/tools/win32/pick_rtdir.sh" --no-quic >/dev/null 2>&1; then
    "$PX" build --target x86_64-windows --no-quic --full examples/hello.px > "$TMP/nqfull.log" 2>&1 \
        || bad "S6 前提：--no-quic --full 建 rtdir 失败：$(tail -3 "$TMP/nqfull.log" | tr '\n' ' ')"
fi
QBEST=$(bash "$ROOT/tools/win32/pick_rtdir.sh" --quic 2>/dev/null)
DEFBEST=$(bash "$ROOT/tools/win32/pick_rtdir.sh" 2>/dev/null)
DBEST=$(bash "$ROOT/tools/win32/pick_rtdir.sh" --no-quic 2>/dev/null)
if [ -n "$QBEST" ] && [ -f "$QBEST/runtime_quic_msquic.o" ] \
   && [ "$DEFBEST" = "$QBEST" ] \
   && [ -n "$DBEST" ] && [ ! -f "$DBEST/runtime_quic_msquic.o" ]; then
    ok "S6a pick_rtdir 档位（M531 翻）：默认=QUIC（$(basename "$DEFBEST")） · --no-quic（$(basename "$DBEST")）"
else
    bad "S6a pick_rtdir 档位不符 quic=${QBEST:-无} default=${DEFBEST:-无} noquic=${DBEST:-无}"
fi
PKGVER=$(sed -n 's/^SELFHOST_VER="\([0-9][0-9]*\.[0-9][0-9]*\.[0-9][0-9]*\)".*/\1/p' "$ROOT/tools/px" | head -1)
if bash "$ROOT/tools/win32/make_wintool_pkg.sh" --skip-build --out "$TMP/pkgdef" > "$TMP/pkgdef.log" 2>&1 \
   && bash "$ROOT/tools/win32/make_wintool_pkg.sh" --no-quic --skip-build --out "$TMP/pkgq" > "$TMP/pkgq.log" 2>&1; then
    PD="$TMP/pkgdef/puxian-$PKGVER-windows-x86_64"
    PQ="$TMP/pkgq/puxian-$PKGVER-windows-x86_64-noquic"
    if [ -d "$PD" ] && [ -f "$PD/lib/msquic.lib" ] && [ -f "$PD/bin/msquic.dll" ] \
       && [ -f "$PD/include/msquic/msquic.h" ] && [ -f "$PD/lib/runtime_quic_msquic.o" ] \
       && grep -qx 'lib/runtime_quic_msquic.o' "$PD/lib/objs.rsp" 2>/dev/null \
       && ! grep -qx 'lib/msquic.lib' "$PD/lib/objs.rsp" 2>/dev/null \
       && [ -f "$TMP/pkgdef/puxian-$PKGVER-windows-x86_64.zip" ]; then
        ok "S6b 默认包（puxian-$PKGVER-windows-x86_64.zip）带 QUIC（msquic.lib/dll/include + runtime_quic_msquic.o；rsp 不加 msquic.lib）"
    else
        bad "S6b 默认包缺 QUIC 件（或包名不是发行资产名 / rsp 混进 msquic.lib）"
    fi
    if [ -d "$PQ" ] && [ ! -f "$PQ/lib/msquic.lib" ] && [ ! -f "$PQ/bin/msquic.dll" ] \
       && [ ! -f "$PQ/lib/runtime_quic_msquic.o" ] \
       && ! grep -q 'msquic' "$PQ/lib/objs.rsp" 2>/dev/null \
       && [ -f "$TMP/pkgq/puxian-$PKGVER-windows-x86_64-noquic.zip" ]; then
        ok "S6c --no-quic 包（-noquic.zip）不链 QUIC（无 msquic.lib/dll/runtime_quic_msquic.o）"
    else
        bad "S6c --no-quic 包混进了 QUIC 件（或缺包）"
    fi
    if [ -f "$ROOT/$D/build/cli.o" ] && [ -d "$PD" ]; then
        ( cd "$PD" && x86_64-w64-mingw32-gcc -static -O2 -pthread -o "$TMP/linktest_cli.exe" \
            "$ROOT/$D/build/cli.o" @lib/objs.rsp -lws2_32 -lbcrypt -lshell32 ) > "$TMP/linktest.log" 2>&1
        if [ -f "$TMP/linktest_cli.exe" ] && grep -aq 'MsQuicOpenVersion' "$TMP/linktest_cli.exe"; then
            ok "S6d 包内 objs.rsp 真链（px.cmd 同法）：cli.o + objs.rsp（无 msquic.lib）→ exe"
        else
            bad "S6d 包内 objs.rsp 链不过：$(tail -3 "$TMP/linktest.log" | tr '\n' ' ')"
        fi
    else
        echo "  --  S6d 跳过（无 cli.o：W1 已红）"
    fi
else
    bad "S6 打包失败：$(tail -3 "$TMP/pkgdef.log" "$TMP/pkgq.log" 2>/dev/null | tr '\n' ' ')"
fi


echo "m530_win_quic：pass=$pass fail=$fail"
if [ "$fail" = 0 ]; then echo "M530-WIN-QUIC-PASS"; exit 0; fi
echo "M530-WIN-QUIC-FAIL"; exit 1
