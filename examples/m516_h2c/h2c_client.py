#!/usr/bin/env python3
# M516 门用客户端：HTTP/2（h2c）真帧循环 → 公共管道
#   T1 prior-knowledge：GET /index.html ⇒ h2 200 + 真实内容
#   T2 h2c Upgrade：101 → 原请求作 stream 1 ⇒ 200 + 真实内容
#   T3 流控：SETTINGS_INITIAL_WINDOW_SIZE=0 ⇒ 不发 DATA；WINDOW_UPDATE 后补发
#   T4 多流：同连接 stream 1/3 并发 ⇒ 各自响应、不串流
#   T5 POST body（DATA 帧）⇒ 路由 handler 回显
#   T6 /ver ⇒ 协议版本自报 h2（req.version == "HTTP/2"）
#   T7 h1.1 回归：明文 HTTP/1.1 GET 仍 200 + 真实内容
import socket, struct, sys, time

PREFACE = b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
port = int(sys.argv[1])
fail = []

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
    b += hdr_idx_name(28, str(length))   # content-length
    b += hdr_idx_name(31, ctype)         # content-type
    return b


def frame(ty, flags, sid, payload=b""):
    return struct.pack(">I", len(payload))[1:] + bytes([ty, flags]) + struct.pack(">I", sid) + payload


def settings(init_window=None):
    p = b""
    if init_window is not None:
        p = struct.pack(">HI", 4, init_window)
    return frame(4, 0, 0, p)


def window_update(sid, inc):
    return frame(8, 0, sid, struct.pack(">I", inc))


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


def conn():
    return socket.create_connection(("127.0.0.1", port), timeout=5)


def t1_prior():
    s = conn()
    s.sendall(PREFACE + settings() + frame(1, 0x4 | 0x1, 1, block_get("/index.html")))
    fr = read_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r))
    s.close()
    body = body_of(fr, 1)
    ok = status200(fr, 1) and body == b"H2C-DOC-OK\n" and any(t == 4 for t, f, sid, p in fr)
    print("T1 prior-knowledge: %s body=%r" % ("OK" if ok else "FAIL", body))
    return ok


def t2_upgrade():
    s = conn()
    s.sendall(b"GET /index.html HTTP/1.1\r\nHost: localhost\r\nConnection: Upgrade, HTTP2-Settings\r\n"
              b"Upgrade: h2c\r\nHTTP2-Settings: AAMAAABkAAQCAAAAAAIAAAAA\r\n\r\n")
    s.settimeout(2)
    data = b""
    while b"\r\n\r\n" not in data:
        c = s.recv(4096)
        if not c:
            break
        data += c
    head = data.split(b"\r\n\r\n")[0].split(b"\r\n")[0].decode("latin1")
    ok101 = head.startswith("HTTP/1.1 101")
    s.sendall(PREFACE + settings())
    fr = read_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r))
    s.close()
    body = body_of(fr, 1)
    ok = ok101 and status200(fr, 1) and body == b"H2C-DOC-OK\n"
    print("T2 h2c upgrade: %s head=%s body=%r" % ("OK" if ok else "FAIL", head, body))
    return ok


def t3_flow():
    s = conn()
    s.sendall(PREFACE + settings(0) + frame(1, 0x4 | 0x1, 1, block_get("/index.html")))
    fr = read_frames(s, 0.6)
    early = [x for x in fr if x[0] == 0]
    hdr_seen = any(x[0] == 1 and x[2] == 1 for x in fr)
    ok1 = hdr_seen and not early
    print("T3a window=0: %s hdr_seen=%s early_data=%d" % ("OK" if ok1 else "FAIL", hdr_seen, len(early)))
    s.sendall(window_update(1, 1000))
    fr2 = read_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r))
    body = body_of(fr2, 1)
    ok2 = body == b"H2C-DOC-OK\n"
    print("T3b after WINDOW_UPDATE: %s body=%r" % ("OK" if ok2 else "FAIL", body))
    s.close()
    return ok1 and ok2


def t4_multi():
    s = conn()
    s.sendall(PREFACE + settings() +
              frame(1, 0x4 | 0x1, 1, block_get("/index.html")) +
              frame(1, 0x4, 3, block_get("/two.txt")) +
              frame(0, 0x1, 3, b""))
    fr = read_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r)
                     and any(t == 0 and sid == 3 for t, f, sid, p in r))
    s.close()
    b1 = body_of(fr, 1)
    b3 = body_of(fr, 3)
    ok = b1 == b"H2C-DOC-OK\n" and b3 == b"H2-TWO\n" and status200(fr, 3)
    print("T4 multi-stream: %s sid1=%r sid3=%r" % ("OK" if ok else "FAIL", b1, b3))
    return ok


def t5_post():
    body = b"hello-h2-body"
    s = conn()
    s.sendall(PREFACE + settings() +
              frame(1, 0x4, 1, block_post("/echo", len(body), "text/plain")) +
              frame(0, 0x1, 1, body))
    fr = read_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r))
    s.close()
    got = body_of(fr, 1)
    ok = status200(fr, 1) and got == b"echo:" + body
    print("T5 POST body: %s body=%r" % ("OK" if ok else "FAIL", got))
    return ok


def t6_ver():
    s = conn()
    s.sendall(PREFACE + settings() + frame(1, 0x4 | 0x1, 1, block_get("/ver")))
    fr = read_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r))
    s.close()
    got = body_of(fr, 1)
    ok = got == b"ver=HTTP/2"
    print("T6 version self-report: %s body=%r" % ("OK" if ok else "FAIL", got))
    return ok


def t7_h11():
    s = conn()
    s.sendall(b"GET /index.html HTTP/1.1\r\nHost: localhost\r\nConnection: close\r\n\r\n")
    s.settimeout(2)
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
    ok = d.startswith(b"HTTP/1.1 200") and b"H2C-DOC-OK" in d
    print("T7 h1.1 regression: %s head=%r" % ("OK" if ok else "FAIL", d.split(b"\r\n", 1)[0]))
    return ok


if __name__ == "__main__":
    res = [t1_prior(), t2_upgrade(), t3_flow(), t4_multi(), t5_post(), t6_ver(), t7_h11()]
    ok = all(res)
    print("M516-H2C-OK" if ok else "M516-H2C-FAIL")
    sys.exit(0 if ok else 1)
