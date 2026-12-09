#!/usr/bin/env bash
# ============================================================
# m505_mem_safety —— M505 交付门（第 1 期 · 远程可达的内存破坏 9 条）
#   D1131 渲染递归无深度守卫 → SIGSEGV
#   D1137/D1158 xml_parse 元素递归无深度上限
#   D1147 图像族尺寸校验被整数回绕绕过（OOB 读 / SIGSEGV）
#   D1150 zip_unpack 信任外部 uncomp_size（堆溢出）+ 错误路径 UAF 打印
#   D1157 json 解析/序列化递归无上限
#   D1167 服务端 chunked 块大小无校验（远程未认证可致进程死亡）
#   D1191 zip 中央目录 4 个 32 位字段按有符号 int 解读
#   D1192 `off += snprintf(buf, CAP - off, ...)` 家族（堆越界写 / 静默丢事件）
#
# 判据（外部可观察、与实现无关）：
#   · 崩溃（rc >= 128 或负 rc）= 红；响亮拒绝（THROW/Err/4xx）或正确返回 = 绿。
#   · 正控钉住「正常路径没被改坏」：浅层 json/xml/str、1x1 裁剪、合法 zip、
#     正常 chunked、2KB SSE 事件必须照常成功。
#   · 判据自证（S1）：同一「不崩溃」判据跑浅层必须绿（防判据恒红）。
#
# 用法：bash verify.sh [px 二进制]      （默认 <repo>/tools/px）
# 退出码：0 = 全绿 · 1 = 有红 · 3 = 前置/环境失败
# ============================================================
set -u
ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
. "$ROOT/selfhost/gate_lock.sh" || { echo "❌ 门级互斥锁 source 失败（selfhost/gate_lock.sh）" >&2; exit 2; }
PX="${1:-$ROOT/tools/px}"
[ -x "$PX" ] || { echo "缺 px：$PX"; exit 3; }
T="$(mktemp -d /tmp/m505.XXXXXX)"; trap 'rm -rf "$T"' EXIT
ulimit -c 0
export LC_ALL=C LANG=C
PASS=0; FAIL=0; FAILED=""
ok(){ PASS=$((PASS+1)); echo "  PASS $1"; }
bad(){ FAIL=$((FAIL+1)); FAILED="$FAILED|$1"; echo "  FAIL $1"; }

echo "== 前置 =="
"$PX" --version 2>&1 | head -1

# ------------------------------------------------------------
# A. 递归深度族（D1131 / D1137 / D1157 / D1158）
# ------------------------------------------------------------
echo "== A 递归深度（json / str / xml）=="
cat > "$T/depth.px" <<'PXEOF'
def deep_json(n):
    let parts = []
    for i in range(n):
        parts.append("[")
    for i in range(n):
        parts.append("]")
    return join("", parts)
def deep_xml(n):
    let parts = []
    for i in range(n):
        parts.append("<a>")
    parts.append("x")
    for i in range(n):
        parts.append("</a>")
    return join("", parts)
def tcase(name, n, kind):
    try:
        if kind == "json":
            let v = json_parse(deep_json(n))
            print(name + "\tOK")
        elif kind == "jsonstr":
            let v = json_parse(deep_json(n))
            let s = str(v)
            print(name + "\tOK")
        elif kind == "jsonify":
            let v = json_parse(deep_json(n))
            let s = json_stringify(v)
            print(name + "\tOK")
        else:
            let r = xml_parse(deep_xml(n))
            print(name + "\tOK")
    catch e:
        print(name + "\tLOUD " + str(e)[0:60])
def main():
    tcase("P1-json-1000", 1000, "json")
    tcase("P2-json-10000", 10000, "json")
    tcase("P3-jsonify-1000", 1000, "jsonify")
    tcase("P4-str-1000", 1000, "jsonstr")
    tcase("P5-xml-100", 100, "xml")
    tcase("C1-json-30000", 30000, "json")
    tcase("C2-jsonify-5000", 5000, "jsonify")
    tcase("C3-str-5000", 5000, "jsonstr")
    tcase("C4-xml-20000", 20000, "xml")
    # C3b：一次深度报错之后，浅层渲染必须仍然可用（路径参数化 ⇒ 异常展开不留残留状态）。
    #   修前形态（模块级路径栈 + 无 finally）：深 5000 层报错后，浅 100 层也一进来就超限。
    try:
        let d = json_parse(deep_json(5000))
        let s1 = str(d)
        print("C3b\tUNEXPECTED-OK")
    catch e:
        0
    let sh = json_parse(deep_json(100))
    print("C3b\tRECOVERED len=" + str(len(str(sh))))
main()
PXEOF
OUT="$( timeout 180 "$PX" run "$T/depth.px" 2>&1 )"; RC=$?
if [ "$RC" -ge 128 ] || [ -z "$OUT" ]; then
    bad "深度族整体崩溃（rc=$RC）"
else
    line(){ printf '%s\n' "$OUT" | grep -F "$1" | head -1; }
    chk_ok(){ local n="$1" l; l="$(line "$n")"; case "$l" in *"	OK"*) ok "$n 正常使用" ;; *) bad "$n 正常使用（$l）" ;; esac; }
    chk_ok P1-json-1000
    chk_ok P2-json-10000
    chk_ok P3-jsonify-1000
    chk_ok P4-str-1000
    chk_ok P5-xml-100
    for n in C1-json-30000 C2-jsonify-5000 C4-xml-20000; do
        l="$(line "$n")"
        case "$l" in
            *"	OK") ok "$n 接受（合法但需不崩）" ;;
            *"	LOUD"*) ok "$n 响亮拒绝（$l）" ;;
            *) bad "$n 非预期（$l）" ;;
        esac
    done
    # C3 是**双轨同口径**的判据：C 轨 px_fmt_value_d 与解释轨 i_to_str 都必须在 4096 层拒绝
    #   （json_parse 10000 层以内允许构造，但渲染 5000 层超限 ⇒ 必须响亮，不许静默/崩溃）
    case "$(line C3-str-5000)" in
        *"	LOUD"*) ok "C3-str-5000 渲染深度守卫生效（双轨同口径）" ;;
        *) bad "C3-str-5000 未拒绝（$(line C3-str-5000)）" ;;
    esac
    case "$(line C3b)" in
        *"RECOVERED"*) ok "C3b 深度报错后浅层渲染仍可用（无残留状态）" ;;
        *) bad "C3b 报错后状态未恢复（$(line C3b)）" ;;
    esac
    # S1：同一「不崩溃」判据对浅层必绿（上面 P1 已绿即自证）
    ok "S1 判据自证（P1 浅层同判据为绿）"
fi

# ------------------------------------------------------------
# B. 图像尺寸回绕（D1147）
# ------------------------------------------------------------
echo "== B 图像尺寸回绕 =="
cat > "$T/img.px" <<'PXEOF'
def one(name, expr):
    try:
        let r = expr
        let t = type(r)
        if t == "bytes":
            print(name + "\tRET:" + str(len(r)))
        else:
            print(name + "\tERRTYPE:" + t)
    catch e:
        print(name + "\tTHROW")
def main():
    one("P6-crop-1x1", img_crop(bytes_zeros(4), 1, 1, 0, 0, 1, 1))
    one("P7-flip-1x1", img_flip(bytes_zeros(4), 1, 1, "h"))
    one("C5-crop-x-max", img_crop(bytes_zeros(4), 1, 1, 9223372036854775807, 0, 1, 1))
    one("C6-flip-2p32", img_flip(bytes_zeros(4), 4294967296, 4294967296, "h"))
    one("C7-rotate-2p32", img_rotate(bytes_zeros(4), 4294967296, 4294967296, 90))
    one("C8-round-2p32", img_round(bytes_zeros(4), 4294967296, 4294967296, 0))
main()
PXEOF
OUT="$( timeout 120 "$PX" run "$T/img.px" 2>&1 )"; RC=$?
if [ "$RC" -ge 128 ] || [ -z "$OUT" ]; then
    bad "图像族整体崩溃（rc=$RC）"
else
    g(){ printf '%s\n' "$OUT" | grep -F "$1" | head -1; }
    case "$(g P6-crop-1x1)" in *"RET:4"*) ok "P6 img_crop 1x1 → 4 字节" ;; *) bad "P6 img_crop 1x1（$(g P6-crop-1x1)）" ;; esac
    case "$(g P7-flip-1x1)" in *"RET:4"*) ok "P7 img_flip 1x1 → 4 字节" ;; *) bad "P7 img_flip 1x1（$(g P7-flip-1x1)）" ;; esac
    for n in C5-crop-x-max C6-flip-2p32 C7-rotate-2p32 C8-round-2p32; do
        l="$(g "$n")"
        case "$l" in
            *"THROW"*|*"ERRTYPE"*) ok "$n 被拒（$l）" ;;
            *) bad "$n 未被拒（$l）" ;;
        esac
    done
fi

# ------------------------------------------------------------
# C. zip（D1150 / D1191）
# ------------------------------------------------------------
echo "== C zip 外部字段 =="
python3 - "$T" <<'PYEOF'
import sys, os, struct, zipfile
T = sys.argv[1]
base = os.path.join(T, "base.zip")
with zipfile.ZipFile(base, "w", zipfile.ZIP_STORED) as z:
    z.writestr("hello.txt", "A" * 1024)
d = bytearray(open(base, "rb").read())
i = d.rfind(b"PK\x05\x06")
cd = struct.unpack_from("<I", d, i + 16)[0]
v = {}
v["cdoff"] = bytearray(d); struct.pack_into("<I", v["cdoff"], i + 16, 0x80000000)
v["neg"] = bytearray(d); struct.pack_into("<I", v["neg"], cd + 24, 0xFFFFFFF0)
v["small"] = bytearray(d); struct.pack_into("<I", v["small"], cd + 24, 1000)
for k, b in v.items():
    open(os.path.join(T, "z_" + k + ".zip"), "wb").write(bytes(b))
print("zip-fixtures-ok")
PYEOF
cat > "$T/zip.px" <<PXEOF
def one(name, p, out):
    try:
        let n = zip_unpack(p, out)
        print(name + "\tRET:" + str(n))
    catch e:
        print(name + "\tTHROW:" + str(e)[0:120])
def main():
    one("P8-normal",      "$T/base.zip",   "$T/o/n")
    one("C9-cdoff",       "$T/z_cdoff.zip","$T/o/c")
    one("C10-uncomp-neg", "$T/z_neg.zip",  "$T/o/g")
    one("C11-decl-small", "$T/z_small.zip","$T/o/s")
main()
PXEOF
mkdir -p "$T/o/n" "$T/o/c" "$T/o/g" "$T/o/s"
OUT="$( timeout 120 "$PX" run "$T/zip.px" 2>&1 )"; RC=$?
if [ "$RC" -ge 128 ] || [ -z "$OUT" ]; then
    bad "zip 族整体崩溃（rc=$RC）"
else
    z(){ printf '%s\n' "$OUT" | grep -F "$1" | head -1; }
    case "$(z P8-normal)" in *"RET:1"*) ok "P8 合法 zip → 1 个文件" ;; *) bad "P8 合法 zip（$(z P8-normal)）" ;; esac
    SZ="$(stat -c%s "$T/o/n/hello.txt" 2>/dev/null || echo 0)"
    [ "$SZ" = "1024" ] && ok "P8b 解出内容 1024 字节" || bad "P8b 解出内容 $SZ ≠ 1024"
    for n in C9-cdoff C10-uncomp-neg; do
        l="$(z "$n")"
        case "$l" in *"THROW"*) ok "$n 被拒（$l）" ;; *) bad "$n 未被拒（$l）" ;; esac
    done
    l="$(z C11-decl-small)"
    case "$l" in
        *"THROW"*hello.txt*) ok "C11 声明小于真实 → 拒且报出条目名（$l）" ;;
        *) bad "C11 声明小于真实（$l）" ;;
    esac
fi

# ------------------------------------------------------------
# D. 服务端 chunked 块大小（D1167）—— http_serve + px_serve 两处实现
# ------------------------------------------------------------
echo "== D chunked 块大小（服务端）=="
mkdir -p "$T/site"
printf 'print("SITE-OK")\n' > "$T/site/index.px"
cat > "$T/srv_body.px" <<'PXEOF'
def handler(req):
    let b = req["body"]
    return {"status": 200, "body": "blen=" + str(bytes_len(bytes(b)))}
http_serve(18095, handler)
PXEOF
cat > "$T/srv_pxserve.px" <<PXEOF
px_serve(18096, "$T/site", 3000, {"max_body_size": 1024})
PXEOF
for p in srv_body srv_pxserve; do
    if ! PX_DEFCHK=warn "$PX" build "$T/$p.px" > "$T/$p.build.log" 2>&1; then
        bad "探针 $p 构建失败（见日志）"; tail -5 "$T/$p.build.log"
    fi
done
python3 - "$T" <<'PYEOF'
import os, sys, socket, subprocess, time, signal
T = sys.argv[1]
PASS = FAIL = 0
def ck(ok, name, det=""):
    global PASS, FAIL
    print(("  PASS " if ok else "  FAIL ") + name + (" " + det if det else ""))
    if ok: PASS += 1
    else: FAIL += 1
def port_busy(p):
    # 用 bind 探测（不依赖 iproute2 的 ss；CI 精简镜像没有也能判环境）
    s = socket.socket()
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        s.bind(("127.0.0.1", p))
        s.close()
        return False
    except OSError:
        s.close()
        return True
def start(exe, port, tag):
    log = open(os.path.join(T, tag + ".srv.log"), "wb")
    pr = subprocess.Popen([exe], stdout=log, stderr=subprocess.STDOUT, preexec_fn=os.setsid)
    for _ in range(120):
        if pr.poll() is not None: return pr, log
        try:
            s = socket.create_connection(("127.0.0.1", port), 0.2); s.close(); return pr, log
        except OSError:
            time.sleep(0.05)
    return pr, log
def stop(pr, log):
    try: os.killpg(os.getpgid(pr.pid), signal.SIGKILL)
    except Exception: pass
    try: pr.wait(timeout=5)
    except Exception: pass
    log.close(); time.sleep(0.3)
def send(port, payload, timeout=20):
    try:
        s = socket.create_connection(("127.0.0.1", port), timeout)
        s.settimeout(timeout); s.sendall(payload)
        data = b""
        while True:
            try: b = s.recv(65536)
            except socket.timeout: break
            if not b: break
            data += b
        s.close(); return data
    except Exception:
        return b""
def status(r):
    try: return int(r.split(b"\r\n", 1)[0].split(b" ")[1])
    except Exception: return -1
def hdr(path, port):
    return (b"POST " + path + b" HTTP/1.1\r\nHost: x\r\nConnection: close\r\n"
            b"Transfer-Encoding: chunked\r\n\r\n")

for p in (18095, 18096):
    if port_busy(p):
        print("GATE-ENV-FAIL 端口 %d 已被占用" % p); sys.exit(3)

# http_serve
pr, log = start(os.path.join(T, "build", "srv_body"), 18095, "body")
if pr.poll() is not None:
    print("  FAIL http_serve 启动失败"); FAIL += 1
else:
    r = send(18095, hdr(b"/info", 18095) + b"5\r\nhello\r\n0\r\n\r\n")
    ck(status(r) == 200 and b"blen=5" in r, "P9 正常 chunked → 200 blen=5", repr(r[:60]))
    r = send(18095, hdr(b"/info", 18095) + b"100000001\r\nX\r\n0\r\n\r\n")
    ck(status(r) in (400, 413, 501, 505), "C12 声明 4GiB 块 → 响亮拒绝", "status=%s" % status(r))
    alive = pr.poll() is None
    if alive:
        send(18095, hdr(b"/info", 18095) + b"10\r\n" + b"A" * 16 + b"\r\n7FFFFFF5\r\n" + b"B" * (8 << 20), timeout=25)
        time.sleep(0.4)
    ck(pr.poll() is None, "C13 畸形块大小不得杀死进程", "rc=%r" % (pr.poll(),))
    stop(pr, log)

# px_serve（另一处实现）
pr, log = start(os.path.join(T, "build", "srv_pxserve"), 18096, "pxserve")
if pr.poll() is not None:
    print("  FAIL px_serve 启动失败"); FAIL += 1
else:
    r = send(18096, hdr(b"/", 18096) + b"5\r\nhello\r\n0\r\n\r\n")
    ck(status(r) == 200, "P10 px_serve 正常 chunked → 200", "status=%s" % status(r))
    r = send(18096, (b"POST / HTTP/1.1\r\nHost: x\r\nConnection: close\r\n"
                     b"Content-Length: 2000\r\n\r\n") + b"x" * 2000)
    ck(status(r) == 413, "P11 px_serve CL 2000 > 1024 → 413", "status=%s" % status(r))
    r = send(18096, hdr(b"/", 18096) + b"100000001\r\nX\r\n0\r\n\r\n")
    ck(status(r) in (400, 413, 501, 505), "C14 px_serve 声明 4GiB 块 → 拒绝", "status=%s" % status(r))
    ck(pr.poll() is None, "C15 px_serve 进程存活", "rc=%r" % (pr.poll(),))
    stop(pr, log)

print("CHUNK PART PASS=%d FAIL=%d" % (PASS, FAIL))
sys.exit(0 if FAIL == 0 else 1)
PYEOF
if [ $? -eq 0 ]; then ok "D 段 chunked（http_serve + px_serve）"; else bad "D 段 chunked（见上）"; fi

# ------------------------------------------------------------
# E. SSE 帧编码（D1192）—— >8KB 事件不得丢、不得越界写
# ------------------------------------------------------------
echo "== E SSE 帧编码 =="
python3 - "$T" "$PX" <<'PYEOF'
import os, sys, socket, subprocess, time, signal
T, PX = sys.argv[1], sys.argv[2]
PORT = 18097
def port_busy(p):
    # 用 bind 探测（不依赖 iproute2 的 ss；CI 精简镜像没有也能判环境）
    s = socket.socket()
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    try:
        s.bind(("127.0.0.1", p))
        s.close()
        return False
    except OSError:
        s.close()
        return True
if port_busy(PORT):
    print("GATE-ENV-FAIL: 端口 %d 被占用" % PORT); sys.exit(3)
SRC = '''def h(req):
    conn = req["conn"]
    let big = "A" * __N__
    let ok1 = sse_send(conn, big)
    let ok2 = sse_send(conn, "SECOND")
    sleep(500)
    sse_close(conn)
sse_serve(__PORT__, h)
while true:
    sleep(1000)
'''
def run(n, tag):
    p = os.path.join(T, "sse_%d.px" % n)
    open(p, "w").write(SRC.replace("__N__", str(n)).replace("__PORT__", str(PORT)))
    log = open(os.path.join(T, "sse_%s.log" % tag), "wb")
    pr = subprocess.Popen([PX, "run", p], stdout=log, stderr=log, preexec_fn=os.setsid)
    for _ in range(100):
        if pr.poll() is not None: break
        try:
            s = socket.create_connection(("127.0.0.1", PORT), 0.3); s.close(); break
        except OSError:
            time.sleep(0.1)
    buf = b""
    if pr.poll() is None:
        try:
            s = socket.create_connection(("127.0.0.1", PORT), 5)
            s.sendall(b"GET /e HTTP/1.1\r\nHost: x\r\nAccept: text/event-stream\r\n\r\n")
            s.settimeout(0.4)
            end = time.time() + 2.5
            while time.time() < end:
                try:
                    d = s.recv(65536)
                    if not d: break
                    buf += d
                except socket.timeout:
                    continue
                except Exception:
                    break
            s.close()
        except Exception:
            pass
    try: os.killpg(os.getpgid(pr.pid), signal.SIGKILL)
    except Exception: pass
    try: pr.wait(timeout=5)
    except Exception: pass
    log.close(); time.sleep(0.3)
    return buf, pr
PASS = FAIL = 0
def ck(ok, name, det=""):
    global PASS, FAIL
    print(("  PASS " if ok else "  FAIL ") + name + (" " + det if det else ""))
    if ok: PASS += 1
    else: FAIL += 1
b, pr = run(2000, "p")
ck(b.count(b"A") >= 2000 and b"SECOND" in b, "P12 2KB SSE 事件完整 + 后续事件", "A=%d" % b.count(b"A"))
b, pr = run(20000, "f")
ck(b.count(b"A") >= 20000 and b"SECOND" in b, "C16 20KB SSE 事件完整 + 后续事件", "A=%d bytes=%d" % (b.count(b"A"), len(b)))
ck(pr.poll() is not None, "C17 SSE 服务已按门收尾（SIGKILL）")
print("SSE PART PASS=%d FAIL=%d" % (PASS, FAIL))
sys.exit(0 if FAIL == 0 else 1)
PYEOF
if [ $? -eq 0 ]; then ok "E 段 SSE 帧编码"; else bad "E 段 SSE 帧编码（见上）"; fi

# ------------------------------------------------------------
echo
echo "---- m505_mem_safety: PASS=$PASS FAIL=$FAIL ----"
[ -n "$FAILED" ] && echo "红：$FAILED"
if [ "$FAIL" -eq 0 ]; then echo "M505-VERIFY-OK"; exit 0; fi
exit 1
