#!/usr/bin/env bash
# ============================================================
# examples/m288_ws_handshake_residual/verify.sh
# ------------------------------------------------------------
# M288（缺陷 501）：WS 握手「残余字节」被丢弃 ⇒ 首帧静默丢失
#
# 形状（一行）：握手读头的函数在找到 `\r\n\r\n` 之后，把**同一次读入**的其余字节整块丢掉
#   （`buf[header_end]=0; *out_len=header_end`）。而 RFC 6455 允许两种「同段到达」：
#     ① 服务端把 101 与首帧合并发出；② 客户端在升级请求之后**不等 101** 就发首帧。
#   两种情形都会让**首帧**与头部落在同一次读里 ⇒ 静默丢弃 ⇒ 帧流从第一个字节就错位。
#
# 三个丢弃点（本轮一并收口）：
#   A. `ws_read_http_header(PxConn*)`    —— 客户端（明文/TLS）+ `ws_serve` 服务端
#   B. `ws_read_http_header_fd(int fd)`  —— 客户端明文（**重复实现**，本轮删除）
#   C. `px_pxpend` worker 的读头循环      —— `px_serve` 的 WS 接管点（残余落在 `buf` 里）
#
# 为什么本门用 python 裸 socket 对端（而不用 .px 对端）：
#   「两次 send 会不会被内核合成一段」不由应用层决定（Nagle/发送队列/接收方调度）——
#   .px 的 `ws_send` 无法保证「同段」。裸 socket 的 `sendall(101 + frame)` 才固定了这个
#   变量 ⇒ 本门**与负载无关**（负载档实测 7.5% 复现；本夹具 100%）。
#
# 判据层次：
#   [1] 静态：三个收口点在位 + 重复实现已删 + 残余在 free_res 释放
#   [2] 客户端面（三模式对照 × 三轨）：split / combined / partial（+ big 大帧）
#   [3] 服务端面（两模式对照）：together（同段）/ after（分开）
#   [4] 负载档：服务端「紧接 101 就 ws_send」× N 次，首帧丢失必须为 0
#   [5] 负控 3 道（A 撤头部交还 / B 撤通用余留交还 / C 判据自伤）；源逐字节还原
# ⚠ M319s1（分片档 shard-20261022-051954 红）：**端口与就绪前提修正**。原写法
#   `$((18950 + RANDOM % 40))` 有三个前提缺陷：
#     ① 18950–18989 与 m317（18982/18983）、m318（18984/18985）**撞号** —— 同分片
#        GATE_JOBS=2 并发时对方占着端口 ⇒ 本门 mock bind 失败 ⇒ 假红；
#     ② 本门内部 10 次取号只从 40 个孔里随机取 ⇒ 重复率约 70%；
#     ③ 只用固定 sleep 就假定服务已就绪（违反 M283 P2 强就绪）。
#   修法：专用带 18500/18650/19250/19350 + 带内单调取号（不重复）+ `wait_listen`
#   主动探 LISTEN（不发起连接 ⇒ 不打扰对端状态机）。探不到 ⇒ **rc=3 前提不成立**（不算产品红）。

#   [6] 覆盖边界登记
#
# 用法：verify.sh [--neg-skip]
# ============================================================
. "$(dirname "$0")/../../selfhost/gate_lock.sh" || { echo "❌ [M276] 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
set -uo pipefail

ROOT="${ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
HERE="$ROOT/examples/m288_ws_handshake_residual"
W="${M288_GATE_W:-/tmp/m288_gate}"
NEG_SKIP=0
while [ $# -gt 0 ]; do
    case "$1" in
        --neg-skip) NEG_SKIP=1 ;;
        *) echo "未知参数: $1"; exit 2 ;;
    esac
    shift
done

PASS=0; FAIL=0
ok()   { echo "  ✅ $1"; PASS=$((PASS+1)); }
bad()  { echo "  ❌ $1"; FAIL=$((FAIL+1)); }
chk()  { if [ "$2" = "$3" ]; then ok "$1（$2）"; else bad "$1：期望 $3，实际 $2"; fi; }

LEFT="$W/pids"
cleanup_all() {
    [ -f "$LEFT" ] || return 0
    local p
    while read -r p; do
        [ -n "$p" ] || continue
        kill "$p" 2>/dev/null; kill -9 "$p" 2>/dev/null
    done < "$LEFT"
}
# ⚠ 绝不用 pkill -f（命令串含模式时会把工具调用自己打掉 —— 本仓记过多次）
trap 'cleanup_all' EXIT

# ── M319s1：端口 = 专用带 + 带内单调取号（不随机、不重复、不撞别的门）
#   ⚠ 计数器走**文件**而不是 shell 变量：调用点是 $(port_take cli)（命令替换 = 子 shell），
#     变量自增会丢，只剩常量端口 ⇒ 又变成「同一个孔反复用」。文件侧效不受子 shell 影响。
port_take() {
    local fam="$1" base f n
    case "$fam" in
        cli)  base=18500 ;;
        srv)  base=18650 ;;
        nega) base=19250 ;;
        negb) base=19350 ;;
        *)    echo "port_take: 未知族 $fam" >&2; exit 2 ;;
    esac
    f="$W/.portseq_$fam"
    n=$(cat "$f" 2>/dev/null || echo 0)
    printf '%s\n' "$((n + 1))" > "$f"
    printf '%s\n' "$((base + n))"
}

# ── M319s1：强就绪（M283 P2）—— 探 /proc/net/tcp 的 LISTEN，不发连接
wait_listen() {   # $1=port $2=上限秒（默认 30）
    local port="$1" tmo="${2:-30}" hex i=0
    hex=$(printf '%04X' "$port")
    while [ "$i" -lt $((tmo * 10)) ]; do
        awk -v h=":$hex" 'NR>1 { split($2,a,":"); if (":" a[2] == h && $4 == "0A") { found=1; exit } } END { exit !found }' /proc/net/tcp 2>/dev/null && return 0
        sleep 0.1
        i=$((i + 1))
    done
    return 1
}
premise_fail() { echo "❌ 前提不成立：$*" >&2; exit 3; }

echo "=== M288 门 · WS 握手残余字节（首帧静默丢失）==="
echo "ROOT=$ROOT  W=$W"
rm -rf "$W"; mkdir -p "$W"; : > "$LEFT"

RS="$ROOT/runtime/runtime_ws.c"
RC="$ROOT/runtime/runtime.c"
RHDR="$ROOT/runtime/runtime.h"

# ------------------------------------------------------------
echo "[1] 静态：三个收口点在位 + 重复实现已删"
# ------------------------------------------------------------
S=0
grep -q 'void px_conn_pushback(PxConn\* c, const void\* data, size_t n)' "$RC" && S=$((S+1))
grep -q 'void px_conn_pushback(PxConn\* c, const void\* data, size_t n);' "$RHDR" && S=$((S+1))
grep -q 'char\* pb;                // 残余字节' "$RHDR" && S=$((S+1))
grep -q 'if (c->pb && c->pb_off < c->pb_len) {' "$RC" && S=$((S+1))
grep -q 'if (c->pb) { xfree(c->pb); c->pb = NULL;' "$RC" && S=$((S+1))
chk '静态 · px_conn_pushback 定义/声明/字段/消费/释放（5 处）' "$S" "5"

# 三个收口点：按**形状**计数（不绑变量名 —— M242 缺陷 407 的教训）
N1=$(grep -c 'px_conn_pushback(c, buf + rest_off, (size_t)rest_len)' "$RS")
chk "静态 · 收口 A：ws_read_http_header 交还残余" "$N1" "1"
# ── M375 改后拓扑：5 个调用点 → `ws_client_handshake_bounded`（有界套 fd 超时）→ 1 个 PxConn 版
#   原判据数的是「`ws_client_handshake_px` 出现次数 == 6（1 定义 + 5 调用）」。
#   M375 把 5 处调用包了一层有界版 ⇒ 该文本计数必然变 3（定义 + 注释 + 有界版内那一处），
#   但**门的意图（所有客户端握手都走 PxConn 收口）没有被削弱，反而多了一道**。
#   ⇒ 判据改为按**调用形状**数，并且拆成两条互相独立的事实：
#     ① 有界版 = 1 处定义 + 5 处调用（少一处 = 有调用点没套超时）
#     ② 有界版体内仍走 PxConn 版（否则 = 用「超时改造」把残余收口绕过去了）
#   ⚠ M288 的教训（判据绑文本形状会随重构漂移）：因此两条都配**静态负控**，
#     证明「扰动源文本后判据真的会变」——纯文本，不需重编，`--neg-skip` 下也照跑。
topo_bounded() { grep -c 'ws_client_handshake_bounded(' "$1"; }
topo_body_px() { grep -c 'int r = ws_client_handshake_px(c, host, port, path);' "$1"; }
N2=$(topo_bounded "$RS")
chk "静态 · 客户端握手点全部走有界版（1 处定义 + 5 处调用）" "$N2" "6"
N2I=$(topo_body_px "$RS")
chk "静态 · 有界版体内仍走 PxConn 版（超时改造没把残余收口绕开）" "$N2I" "1"
NSF="$W/negS-topo.c"
if cp "$RS" "$NSF" && python3 - "$NSF" <<'PY'
import io, sys
p = sys.argv[1]
s = io.open(p, encoding='utf-8').read()
old = 'ws_client_handshake_bounded(cc, host, port, path)'
if old not in s:
    print('NEG-S1 anchor miss'); sys.exit(1)
io.open(p, 'w', encoding='utf-8').write(s.replace(old, 'ws_client_handshake_px(cc, host, port, path)', 1))
print('NEG-S1 patch ok')
PY
then
    chk "负控 S1 · 撤一处有界调用（直连 PxConn）⇒ 上一判据必须不再成立" "$(topo_bounded "$NSF")" "5"
else
    bad "负控 S1 · 打桩锚点丢失（拓扑判据失去自证能力）"
fi
if cp "$RS" "$NSF" && python3 - "$NSF" <<'PY'
import io, sys
p = sys.argv[1]
s = io.open(p, encoding='utf-8').read()
old = 'int r = ws_client_handshake_px(c, host, port, path);'
if old not in s:
    print('NEG-S2 anchor miss'); sys.exit(1)
io.open(p, 'w', encoding='utf-8').write(s.replace(old, 'int r = 0;   /* NEG-S2 */', 1))
print('NEG-S2 patch ok')
PY
then
    chk "负控 S2 · 有界版体内不调 PxConn ⇒ 上一判据必须不再成立" "$(topo_body_px "$NSF")" "0"
else
    bad "负控 S2 · 打桩锚点丢失（拓扑判据失去自证能力）"
fi
rm -f "$NSF"
grep -q 'ws_client_handshake(' "$RS" && N3=1 || N3=0
chk "静态 · 重复实现 ws_client_handshake（fd 版）已删除" "$N3" "0"
grep -q 'ws_read_http_header_fd' "$RS" && N4=1 || N4=0
chk "静态 · 重复实现 ws_read_http_header_fd 已删除" "$N4" "0"
N5=$(grep -c 'if (lo < len) px_conn_pushback(conn, buf + lo, (size_t)(len - lo));' "$RC")
chk "静态 · 收口 C：px_serve 读头之后交还余留（W24 通用点，接管/流水线共用）" "$N5" "1"
N5b=$(grep -c 'px_conn_pushback(ws_c,' "$RC")
chk "静态 · 收口 C2：WS 接管点不再二次交还（同段字节 pushback 两次 = 重复帧）" "$N5b" "0"
# 静态负控（纯文本，不重编）：撤通用交还 ⇒ N5=0；注入接管点交还 ⇒ N5b=1
cp -f "$RC" "$W/rc.neg1"
python3 - "$W/rc.neg1" <<'PY'
import sys
p = sys.argv[1]; s = open(p, encoding='utf-8').read()
old = '            if (lo < len) px_conn_pushback(conn, buf + lo, (size_t)(len - lo));'
assert s.count(old) == 1, 'anchor miss'
open(p, 'w', encoding='utf-8').write(s.replace(old, '            /* NEG：撤通用余留交还 */', 1))
PY
chk "静态负控 C1：撤通用交还 ⇒ 必须数到 0（有牙）" "$(grep -c 'if (lo < len) px_conn_pushback(conn, buf + lo, (size_t)(len - lo));' "$W/rc.neg1")" "0"
cp -f "$RC" "$W/rc.neg2"
printf '\nstatic void m288_neg_dup(PxConn* w) { px_conn_pushback(ws_c, 0, 0); }\n' >> "$W/rc.neg2"
chk "静态负控 C2：注入接管点二次交还 ⇒ 必须数到 1（有牙）" "$(grep -c 'px_conn_pushback(ws_c,' "$W/rc.neg2")" "1"
grep -q 'if (c->pb && c->pb_off < c->pb_len) return 1;' "$RS"
chk "静态 · has_buffered 把 pb 也算「已就绪」（否则被 poll 挡住）" "$?" "0"

# ------------------------------------------------------------
echo "[2] 客户端面（三模式对照 × 三轨）—— 与负载无关的确定性判据"
# ------------------------------------------------------------
build_probe() {   # $1=engine  $2=dir  $3=file
    local eng="$1" d="$2" f="$3"
    if [ "$eng" = "c" ]; then
        PX_PXC_BIN="$ROOT/bootstrap/pxc" PX_BUILD_ENGINE=c "$ROOT/tools/px" build "$d/$f" >"$d/build_$f.log" 2>&1
    else
        PXC_VM_BIN="$ROOT/bootstrap/pxc_vm" PX_BUILD_ENGINE=vm "$ROOT/tools/px" build "$d/$f" >"$d/build_$f.log" 2>&1
    fi
}

cli_run() {   # $1=engine  $2=mockmode  $3=port  $4=dirtag   → $d/cli.out
    local eng="$1" mm="$2" port="$3" tag="$4"
    local d="$W/$tag"
    rm -rf "$d"; mkdir -p "$d"
    cp "$HERE/cli.px" "$d/"
    build_probe "$eng" "$d" cli.px || { echo "BUILDFAIL cli($eng)" > "$d/cli.out"; tail -3 "$d/build_cli.px.log" >> "$d/cli.out"; return 9; }
    python3 "$HERE/mock_ws.py" "$port" "$mm" > "$d/mock.log" 2>&1 &
    local mpid=$!
    echo "$mpid" >> "$LEFT"
    wait_listen "$port" 30 || { grep -q 'listening' "$d/mock.log" 2>/dev/null || premise_fail "mock_ws.py 未在 127.0.0.1:$port 监听（端口被占/进程未起）"; }
    if [ "$eng" = "i" ]; then
        ( cd "$d" && timeout 25 "$ROOT/bootstrap/pxi" "$port" "$mm" "$d/cli.px" > cli.out 2>&1 )
    else
        ( cd "$d" && timeout 25 "./build/cli" "$port" "$mm" > cli.out 2>&1 )
    fi
    sleep 0.3
    kill "$mpid" 2>/dev/null; kill -9 "$mpid" 2>/dev/null
    wait "$mpid" 2>/dev/null   # 消费作业状态 ⇒ 不再打印 "Killed"
    return 0
}

# WEAK=1 时判决恒真（仅负控 C 用：证明「红」确实来自该判决）
WEAK=0
R1_CHK() {   # $1=标签  $2=cli.out路径  $3=期望(键=值 串)
    local tag="$1" f="$2" want="$3" got
    got=$(grep -E '^R1NULL =|^R1LEN =|^R1EQ =' "$f" 2>/dev/null | tr '\n' ' ')
    if [ "$WEAK" = "1" ]; then ok "$tag（弱判据·恒真）"; return 0; fi
    case "$got" in
        *"$want"*) ok "$tag（$got）" ;;
        *) bad "$tag：期望含 [$want]，实际 [$got]" ;;
    esac
}

for eng in c vm i; do
    cli_run "$eng" split    "$(port_take cli)" "$eng-split"
    cli_run "$eng" combined "$(port_take cli)" "$eng-combined"
    cli_run "$eng" partial  "$(port_take cli)" "$eng-partial"
    R1_CHK "$eng · split（101 与首帧分开）"    "$W/$eng-split/cli.out"    "R1EQ = true"
    R1_CHK "$eng · combined（101+首帧同段）"   "$W/$eng-combined/cli.out" "R1EQ = true"
    R1_CHK "$eng · partial（101+半帧同段）"    "$W/$eng-partial/cli.out"  "R1EQ = true"
done
cli_run c big "$(port_take cli)" "c-big"
R1_CHK "c · big（3000 字节首帧同段）" "$W/c-big/cli.out" "R1LEN = 3000"

# ------------------------------------------------------------
echo "[3] 服务端面（together=同段 / after=分开）"
# ------------------------------------------------------------
pair_raw() {   # $1=engine  $2=mode  $3=port  $4=dirtag   → $d/${mode}.srv.out
    local eng="$1" mode="$2" port="$3" tag="$4"
    local d="$W/$tag"
    rm -rf "$d"; mkdir -p "$d"
    cp "$HERE/srv.px" "$d/"
    build_probe "$eng" "$d" srv.px || { echo "BUILDFAIL srv($eng)"; tail -3 "$d/build_srv.px.log"; return 9; }
    if [ "$eng" = "i" ]; then
        ( cd "$d" && exec "$ROOT/bootstrap/pxi" "$port" "$d/srv.px" ) > "$d/$mode.srv.out" 2>&1 &
    else
        ( cd "$d" && exec ./build/srv "$port" ) > "$d/$mode.srv.out" 2>&1 &
    fi
    local spid=$!
    echo "$spid" >> "$LEFT"
    wait_listen "$port" 30 || premise_fail "srv 未在 127.0.0.1:$port 监听（启动失败/端口被占）"
    timeout 20 python3 "$HERE/client_raw.py" "$port" "$mode" > "$d/$mode.cli.out" 2>&1
    sleep 0.4
    kill "$spid" 2>/dev/null; kill -9 "$spid" 2>/dev/null
    wait "$spid" 2>/dev/null   # 消费作业状态 ⇒ 不再打印 "Killed"
    return 0
}
SRV_CHK() {   # $1=标签  $2=srv.out路径  $3=期望
    local tag="$1" f="$2" want="$3" got
    got=$(grep -E '^SRVNULL =|^SRVLEN =|^SRVEQ =' "$f" 2>/dev/null | tr '\n' ' ')
    if [ "$WEAK" = "1" ]; then ok "$tag（弱判据·恒真）"; return 0; fi
    case "$got" in
        *"$want"*) ok "$tag（$got）" ;;
        *) bad "$tag：期望含 [$want]，实际 [$got]" ;;
    esac
}
for eng in c vm; do
    pair_raw "$eng" together "$(port_take srv)" "$eng-srv"
    pair_raw "$eng" after    "$(port_take srv)" "$eng-srv2"
    SRV_CHK "$eng · together（请求+首帧同段 ⇒ 首帧必须收到）" "$W/$eng-srv/together.srv.out"  "SRVEQ = true"
    SRV_CHK "$eng · after（分开发 ⇒ 对照，修前也必须正常）"   "$W/$eng-srv2/after.srv.out"   "SRVEQ = true"
done

# ------------------------------------------------------------
echo "[4] 负载档：服务端「紧接 101 就 ws_send」× 20 次（原症状 7.5%）"
# ------------------------------------------------------------
LOAD_N="${M288_LOAD_N:-20}"
d="$W/load"; rm -rf "$d"; mkdir -p "$d"
cp "$HERE/cli.px" "$d/"; cp "$HERE/srv.px" "$d/"
if build_probe c "$d" srv.px && build_probe c "$d" cli.px; then
    for k in 1 2 3 4; do ( while :; do :; done ) & echo $! >> "$LEFT"; done
    sleep 1
    connn=0; eqn=0; nuln=0
    for i in $(seq 1 "$LOAD_N"); do
        port=$((19100 + i))
        ( cd "$d" && exec ./build/srv "$port" ) > "$d/srv_$i.out" 2>&1 &
        spid=$!; echo "$spid" >> "$LEFT"
        wait_listen "$port" 30 || premise_fail "负载档 srv 未在 127.0.0.1:$port 监听"
        ( cd "$d" && timeout 25 ./build/cli "$port" load > "cli_$i.out" 2>&1 )
        sleep 0.2
        kill "$spid" 2>/dev/null; sleep 0.1; kill -9 "$spid" 2>/dev/null; wait "$spid" 2>/dev/null
        grep -q 'CONN = true' "$d/cli_$i.out" && connn=$((connn+1))
        grep -q 'R1EQ = false' "$d/cli_$i.out" && nuln=$((nuln+1))
        grep -q 'R1EQ = true' "$d/cli_$i.out" && eqn=$((eqn+1))
    done
    chk "负载档 · 建链成功 $LOAD_N/$LOAD_N（否则计数无意义）" "$connn" "$LOAD_N"
    chk "负载档 · 首帧丢失次数" "$nuln" "0"
    chk "负载档 · 首帧正确次数" "$eqn" "$LOAD_N"
else
    bad "负载档 · 构建失败"
fi

# ------------------------------------------------------------
echo "[5] 负控（各自独立判红；源逐字节还原）"
# ------------------------------------------------------------
if [ "$NEG_SKIP" = "1" ]; then
    echo "  ⏭ 负控跳过（--neg-skip，CI 用）"
else
    SNAP="$W/neg_snap"; mkdir -p "$SNAP"
    cp "$RS" "$SNAP/runtime_ws.c"; cp "$RC" "$SNAP/runtime.c"
    restore_neg() { cp "$SNAP/runtime_ws.c" "$RS"; cp "$SNAP/runtime.c" "$RC"; }
    trap 'restore_neg 2>/dev/null; cleanup_all' EXIT

    # ── 负控 A：撤「收口 A」（ws_read_http_header 不交还残余）
    #   期望：combined / partial 必红（首帧丢），split **仍绿** ⇒ 红色的来源精确
    python3 - "$RS" <<'PYEOF'
import io, sys
p = sys.argv[1]
s = io.open(p, encoding='utf-8').read()
old = '        if (rest_len > 0) px_conn_pushback(c, buf + rest_off, (size_t)rest_len);'
if s.count(old) != 1:
    print('NEG-A anchor miss'); sys.exit(1)
io.open(p, 'w', encoding='utf-8').write(s.replace(old, '        (void)rest_len;   /* NEG-A：不交还残余 */', 1))
print('NEG-A patch ok')
PYEOF
    cli_run c combined "$(port_take nega)" "negA-combined"
    cli_run c partial  "$(port_take nega)" "negA-partial"
    cli_run c split    "$(port_take nega)" "negA-split"
    na_c=$(grep -c 'R1EQ = true' "$W/negA-combined/cli.out" 2>/dev/null); na_c=${na_c:-0}
    na_p=$(grep -c 'R1EQ = true' "$W/negA-partial/cli.out" 2>/dev/null); na_p=${na_p:-0}
    na_s=$(grep -c 'R1EQ = true' "$W/negA-split/cli.out" 2>/dev/null); na_s=${na_s:-0}
    if [ "$na_c" = "0" ] && [ "$na_p" = "0" ] && [ "$na_s" = "1" ]; then
        ok "负控 A · 撤头部交还 ⇒ 同段两模式必红、分开发仍绿（来源精确）"
    else
        bad "负控 A · 期望 combined=0 partial=0 split=1，实际 $na_c/$na_p/$na_s"
    fi
    # ── 负控 C：判据自伤 —— 同一份「已打桩」的产物，判决一放宽 ⇒ A 的红必须消失
    WEAK=1
    cli_run c combined "$(port_take nega)" "negC-combined"
    R1_CHK "负控 C · 弱判据下同一产物" "$W/negC-combined/cli.out" "R1EQ = true"   # 恒真 ⇒ 必 ok
    WEAK=0
    restore_neg
    # ⚠ 还原后必须复跑：证明「弱判据下绿」确由判据造成（否则红可能来自别的变化）
    cli_run c combined "$(port_take nega)" "negC2-combined"
    R1_CHK "负控 C · 还原并复跑（真判据下必须回到绿）" "$W/negC2-combined/cli.out" "R1EQ = true"

    # ── 负控 B：撤「收口 C」（px_serve 读头之后的通用余留交还）
    #   期望：together 必红（首帧丢），after **仍绿** ⇒ 与 A 相互独立
    #   M465：交还点已上移到 W24 通用余留（接管点不再二次交还），锚点随之改到这里
    python3 - "$RC" <<'PYEOF'
import io, sys
p = sys.argv[1]
s = io.open(p, encoding='utf-8').read()
old = '            if (lo < len) px_conn_pushback(conn, buf + lo, (size_t)(len - lo));'
if s.count(old) != 1:
    print('NEG-B anchor miss'); sys.exit(1)
io.open(p, 'w', encoding='utf-8').write(s.replace(old, '            /* NEG-B：不交还余留 */', 1))
print('NEG-B patch ok')
PYEOF
    pair_raw c together "$(port_take negb)" "negB-srv"
    pair_raw c after    "$(port_take negb)" "negB-srv2"
    nb_t=$(grep -c 'SRVEQ = true' "$W/negB-srv/together.srv.out" 2>/dev/null); nb_t=${nb_t:-0}
    nb_a=$(grep -c 'SRVEQ = true' "$W/negB-srv2/after.srv.out" 2>/dev/null); nb_a=${nb_a:-0}
    if [ "$nb_t" = "0" ] && [ "$nb_a" = "1" ]; then
        ok "负控 B · 撤接管点交还 ⇒ together 必红、after 仍绿（与 A 独立）"
    else
        bad "负控 B · 期望 together=0 after=1，实际 $nb_t/$nb_a"
    fi
    restore_neg
    cmp -s "$SNAP/runtime_ws.c" "$RS" && cmp -s "$SNAP/runtime.c" "$RC"
    chk "负控 · 源已逐字节还原" "$?" "0"
fi

# ------------------------------------------------------------
echo "[6] 覆盖边界（如实登记）"
# ------------------------------------------------------------
cat <<'EOF'
  · TLS 面的「握手残余」走同一条 `px_conn_read`（本门用明文覆盖；TLS 未单独压）
  · `ws_serve`（独立 bind 的服务端）走 `ws_server_handshake` ⇒ 与收口 A 同一条路径，
    本门未单独起 `ws_serve` 进程验证（同一函数的同一处修改）
  · `http_serve` 轨的 WS 接管复用 http_conn_worker 的读头循环 —— M144（缺陷 124）
    已为该轨引入 fd 级 `px_conn_pend_*` 余留机制；本轮未改动该轨
  · `px_serve` 的 **HTTP 管道化**（同一段里的下一个请求）走的是另一条余留路径，
    不在本门面内（缺陷 124 修的是 http_serve 轨）
  · 残余缓冲的容量上界 = 一次读入量（读头循环单次 ≤ 64KB）；超大首帧会被拆成多次读，
    由 `ws_read_exact` 的循环天然覆盖（本门 big 用例 3000 字节为抽样）
EOF

echo "══ 汇总：通过 $PASS / 失败 $FAIL ══"
[ "$FAIL" = "0" ] && echo "M288-VERIFY-OK" || echo "M288-VERIFY-FAIL"
exit $([ "$FAIL" = "0" ] && echo 0 || echo 1)
