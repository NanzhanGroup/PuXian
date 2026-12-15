#!/usr/bin/env python3
# M517 门用客户端：h2 over TLS（ALPN h2 → 真帧循环 → 公共管道）
#   T1 ALPN 声明 h2,http/1.1 ⇒ 协商 h2 → 前导 + 帧 ⇒ 200 + 真实 docroot 内容
#   T2 ALPN 只声明 http/1.1 ⇒ 协商 http/1.1 → h1.1 GET 200 + 真实内容（回退不回归）
#   T3 ALPN 只声明 h2 ⇒ 协商 h2 → 帧循环 /ver ⇒ ver=HTTP/2（协议版本自报）
#   T4 ALPN 协商 h2 却发 h1.1 文本 ⇒ 服务端 GOAWAY(PROTOCOL_ERROR)（不按 h1.1 服务）
#   T5 TLS h2 多流：同连接 stream 1/3 ⇒ 各自响应、不串流
#   T6 TLS h2 POST body（DATA 帧）⇒ 路由 handler 回显
#   T7 TLS h1.1 回归：协商 http/1.1 的连接 /index.html 仍 200 + 真实内容
import socket, ssl, struct, sys, time

PREFACE = b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
port = int(sys.argv[1])

STATIC = [
    (":authority", ""), (":method", "GET"), (":method", "POST"), (":path", "/"),
    (":path", "/index.html"), (":scheme", "http"), (":scheme", "https"), (":status", "200"),
    (":status", "204"), (":status", "206"), (":status", "304"), (":status", "400"),
    (":status", "404"), (":status", "500"), ("accept-charset", ""), ("accept-encoding", "gzip, deflate"),
    ("accept-language", ""), ("accept-ranges", ""), ("accept", ""), ("access-control-allow-origin", ""),
    ("age", ""), ("allow", ""), ("authorization", ""), ("cache-control", ""), ("content-disposition", ""),
    ("content-encoding", ""), ("content-language", ""), ("content-length", ""), ("content-location", ""),
    ("content-range", ""), ("content-type", ""), ("cookie", ""), ("date", ""), ("etag", ""),
    ("expect", ""), ("expires", ""), ("from", ""), ("host", ""), ("if-match", ""),
    ("if-modified-since", ""), ("if-none-match", ""), ("if-range", ""), ("if-unmodified-since", ""),
    ("last-modified", ""), ("link", ""), ("location", ""), ("max-forwards", ""),
    ("proxy-authenticate", ""), ("proxy-authorization", ""), ("range", ""), ("referer", ""),
    ("refresh", ""), ("retry-after", ""), ("server", ""), ("set-cookie", ""),
    ("strict-transport-security", ""), ("transfer-encoding", ""), ("user-agent", ""), ("vary", ""),
    ("via", ""), ("www-authenticate", ""),
]


def enc_int(v, bits, first=0):
    maxv = (1 << bits) - 1
    if v < maxv:
        return bytes([first | v])
    out = bytearray([first | maxv])
    v -= maxv
    while v >= 128:
        out.append((v & 0x7F) | 0x80)
        v >>= 7
    out.append(v)
    return bytes(out)


def enc_str(s):
    b = s.encode() if isinstance(s, str) else s
    return enc_int(len(b), 7) + b


def hdr_idx_name(idx, value):
    return enc_int(idx, 4, 0) + enc_str(value)


def block_get(path, authority="localhost"):
    b = b"\x82" + b"\x86"
    if path == "/":
        b += b"\x84"
    elif path == "/index.html":
        b += b"\x85"
    else:
        b += hdr_idx_name(4, path)
    b += hdr_idx_name(1, authority)
    return b


def block_post(path, length, ctype, authority="localhost"):
    b = b"\x83" + b"\x86" + hdr_idx_name(4, path) + hdr_idx_name(1, authority)
    b += hdr_idx_name(28, str(length))
    b += hdr_idx_name(31, ctype)
    return b


def frame(ty, flags, sid, payload=b""):
    return struct.pack(">I", len(payload))[1:] + bytes([ty, flags]) + struct.pack(">I", sid) + payload


def settings(init_window=None):
    p = b""
    if init_window is not None:
        p = struct.pack(">HI", 4, init_window)
    return frame(4, 0, 0, p)


def read_exact(s, n):
    buf = b""
    while len(buf) < n:
        c = s.recv(n - len(buf))
        if not c:
            raise EOFError("eof")
        buf += c
    return buf


def read_frames(s, timeout=1.0, until=None):
    s.settimeout(timeout)
    res = []
    try:
        while True:
            hdr = read_exact(s, 9)
            ln = (hdr[0] << 16) | (hdr[1] << 8) | hdr[2]
            ty, fl = hdr[3], hdr[4]
            sid = struct.unpack(">I", hdr[5:9])[0] & 0x7FFFFFFF
            payload = read_exact(s, ln) if ln else b""
            res.append((ty, fl, sid, payload))
            if until and until(res):
                break
    except (socket.timeout, TimeoutError, EOFError):
        pass
    return res


def decode_hblock(b):
    out = []
    i = 0
    while i < len(b):
        x = b[i]
        if x & 0x80:
            idx = x & 0x7F
            i += 1
            out.append(STATIC[idx - 1] if 1 <= idx <= len(STATIC) else ("?", "?"))
        elif x == 0x00:
            i += 1
            ln = b[i]
            i += 1
            name = b[i:i + ln].decode()
            i += ln
            ln = b[i]
            i += 1
            val = b[i:i + ln].decode()
            i += ln
            out.append((name, val))
        else:
            raise ValueError("unsupported hpack byte %02x" % x)
    return out


def status200(frames, sid):
    for ty, fl, s, pl in frames:
        if ty == 1 and s == sid:
            try:
                hs = decode_hblock(pl)
            except Exception:
                return False
            if (":status", "200") in hs:
                return True
    return False


def body_of(frames, sid):
    return b"".join(pl for ty, fl, s, pl in frames if ty == 0 and s == sid)


def tls_conn(alpn):
    ctx = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    ctx.check_hostname = False
    ctx.verify_mode = ssl.CERT_NONE
    ctx.set_alpn_protocols(alpn)
    raw = socket.create_connection(("127.0.0.1", port), timeout=5)
    t = ctx.wrap_socket(raw, server_hostname="localhost")
    t.settimeout(5)
    return t


def t1_h2():
    s = tls_conn(["h2", "http/1.1"])
    alpn = s.selected_alpn_protocol()
    s.sendall(PREFACE + settings() + frame(1, 0x4 | 0x1, 1, block_get("/index.html")))
    fr = read_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r))
    s.close()
    body = body_of(fr, 1)
    ok = alpn == "h2" and status200(fr, 1) and body == b"ALPN-DOC-OK\n"
    print("T1 alpn h2: %s alpn=%s body=%r" % ("OK" if ok else "FAIL", alpn, body))
    return ok


def t2_h11_only():
    s = tls_conn(["http/1.1"])
    alpn = s.selected_alpn_protocol()
    s.sendall(b"GET /index.html HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
    d = b""
    try:
        while True:
            c = s.recv(4096)
            if not c:
                break
            d += c
    except Exception:
        pass
    s.close()
    ok = alpn == "http/1.1" and d.startswith(b"HTTP/1.1 200") and b"ALPN-DOC-OK" in d
    print("T2 alpn http/1.1 only: %s alpn=%s head=%r" % ("OK" if ok else "FAIL", alpn, d.split(b"\r\n", 1)[0]))
    return ok


def t3_h2_only():
    s = tls_conn(["h2"])
    alpn = s.selected_alpn_protocol()
    s.sendall(PREFACE + settings() + frame(1, 0x4 | 0x1, 1, block_get("/ver")))
    fr = read_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r))
    s.close()
    got = body_of(fr, 1)
    ok = alpn == "h2" and got == b"ver=HTTP/2"
    print("T3 alpn h2 only: %s alpn=%s body=%r" % ("OK" if ok else "FAIL", alpn, got))
    return ok


def t4_h2_with_h11_text():
    s = tls_conn(["h2", "http/1.1"])
    alpn = s.selected_alpn_protocol()
    s.sendall(b"GET /index.html HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
    got = None
    try:
        hdr = read_exact(s, 9)
        ln = (hdr[0] << 16) | (hdr[1] << 8) | hdr[2]
        ty = hdr[3]
        sid = struct.unpack(">I", hdr[5:9])[0]
        pl = read_exact(s, ln) if ln else b""
        got = (ty, sid, pl)
    except Exception as e:
        got = ("err", str(e), b"")
    s.close()
    ok = (alpn == "h2" and got[0] == 7 and got[1] == 0 and len(got[2]) == 8
          and struct.unpack(">I", got[2][4:8])[0] == 1)
    print("T4 h1.1 text on alpn-h2 conn: %s alpn=%s got=%r" % ("OK" if ok else "FAIL", alpn, got))
    return ok


def t5_multi():
    s = tls_conn(["h2", "http/1.1"])
    alpn = s.selected_alpn_protocol()
    s.sendall(PREFACE + settings() +
              frame(1, 0x4 | 0x1, 1, block_get("/index.html")) +
              frame(1, 0x4, 3, block_get("/two.txt")) +
              frame(0, 0x1, 3, b""))
    fr = read_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r)
                     and any(t == 0 and sid == 3 for t, f, sid, p in r))
    s.close()
    b1 = body_of(fr, 1)
    b3 = body_of(fr, 3)
    ok = alpn == "h2" and b1 == b"ALPN-DOC-OK\n" and b3 == b"ALPN-TWO\n" and status200(fr, 3)
    print("T5 tls h2 multi-stream: %s sid1=%r sid3=%r" % ("OK" if ok else "FAIL", b1, b3))
    return ok


def t6_post():
    body = b"hello-alpn-body"
    s = tls_conn(["h2", "http/1.1"])
    alpn = s.selected_alpn_protocol()
    s.sendall(PREFACE + settings() +
              frame(1, 0x4, 1, block_post("/echo", len(body), "text/plain")) +
              frame(0, 0x1, 1, body))
    fr = read_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r))
    s.close()
    got = body_of(fr, 1)
    ok = alpn == "h2" and status200(fr, 1) and got == b"echo:" + body
    print("T6 tls h2 POST body: %s body=%r" % ("OK" if ok else "FAIL", got))
    return ok


def t7_h11():
    s = tls_conn(["http/1.1"])
    s.sendall(b"GET /index.html HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
    d = b""
    try:
        while True:
            c = s.recv(4096)
            if not c:
                break
            d += c
    except Exception:
        pass
    s.close()
    ok = d.startswith(b"HTTP/1.1 200") and b"ALPN-DOC-OK" in d
    print("T7 tls h1.1 regression: %s head=%r" % ("OK" if ok else "FAIL", d.split(b"\r\n", 1)[0]))
    return ok


def nc_probe():
    """--no-h2 构建：客户端声明 h2,http/1.1 ⇒ 服务端只协商 http/1.1 + h1.1 200"""
    s = tls_conn(["h2", "http/1.1"])
    alpn = s.selected_alpn_protocol()
    s.sendall(b"GET /index.html HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
    d = b""
    try:
        while True:
            c = s.recv(4096)
            if not c:
                break
            d += c
    except Exception:
        pass
    s.close()
    ok = alpn == "http/1.1" and d.startswith(b"HTTP/1.1 200") and b"ALPN-DOC-OK" in d
    print("NC alpn http/1.1: %s alpn=%s head=%r" % ("OK" if ok else "FAIL", alpn, d.split(b"\r\n", 1)[0]))
    return ok


def run_safe(label, fn):
    try:
        return fn()
    except Exception as e:
        print("%s: FAIL exc=%s" % (label, e))
        return False


if __name__ == "__main__":
    if len(sys.argv) > 2 and sys.argv[2] == "nc":
        sys.exit(0 if nc_probe() else 1)
    res = [run_safe("T1 alpn h2", t1_h2),
           run_safe("T2 alpn http/1.1 only", t2_h11_only),
           run_safe("T3 alpn h2 only", t3_h2_only),
           run_safe("T4 h1.1 text on alpn-h2 conn", t4_h2_with_h11_text),
           run_safe("T5 tls h2 multi-stream", t5_multi),
           run_safe("T6 tls h2 POST body", t6_post),
           run_safe("T7 tls h1.1 regression", t7_h11)]
    ok = all(res)
    print("M517-H2-ALPN-OK" if ok else "M517-H2-ALPN-FAIL")
    sys.exit(0 if ok else 1)
