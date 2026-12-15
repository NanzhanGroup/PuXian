#!/usr/bin/env python3
# W5X（M516）h2c 对拍客户端：对任一服务端口跑同一组 h2 请求，输出**确定性**结果行
# （只含 status + body sha256 / 原始短 body；不含 X-Request-Id / Date 等易变头）
# 用法：w5x_h2_client.py <port>
import socket, struct, sys, hashlib

PREFACE = b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
port = int(sys.argv[1])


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


def hdr_idx(idx, value):
    return enc_int(idx, 4, 0) + enc_str(value)


def block_get(path):
    b = b"\x82\x86"
    if path == "/index.html":
        b += b"\x85"
    elif path == "/":
        b += b"\x84"
    else:
        b += hdr_idx(4, path)
    return b + hdr_idx(1, "localhost")


def block_post(path, ln, ct):
    return (b"\x83\x86" + hdr_idx(4, path) + hdr_idx(1, "localhost") +
            hdr_idx(28, str(ln)) + hdr_idx(31, ct))


def frame(ty, fl, sid, p=b""):
    return struct.pack(">I", len(p))[1:] + bytes([ty, fl]) + struct.pack(">I", sid) + p


def settings(w=None):
    p = b""
    if w is not None:
        p = struct.pack(">HI", 4, w)
    return frame(4, 0, 0, p)


def rx_frames(s, timeout=1.0, until=None):
    s.settimeout(timeout)
    res = []
    try:
        while True:
            hdr = b""
            while len(hdr) < 9:
                c = s.recv(9 - len(hdr))
                if not c:
                    return res
                hdr += c
            ln = (hdr[0] << 16) | (hdr[1] << 8) | hdr[2]
            ty, fl = hdr[3], hdr[4]
            sid = struct.unpack(">I", hdr[5:9])[0] & 0x7FFFFFFF
            pl = b""
            while len(pl) < ln:
                c = s.recv(ln - len(pl))
                if not c:
                    return res
                pl += c
            res.append((ty, fl, sid, pl))
            if until and until(res):
                break
    except Exception:
        pass
    return res


def sha(b):
    return hashlib.sha256(b).hexdigest()[:16]


def body(fr, sid):
    return b"".join(p for t, f, s, p in fr if t == 0 and s == sid)


def has200(fr, sid):
    return any(t == 1 and s == sid and b"\x88" in p for t, f, s, p in fr)


def conn():
    return socket.create_connection(("127.0.0.1", port), timeout=5)


def main():
    out = []
    # P1 prior-knowledge GET /index.html
    s = conn()
    s.sendall(PREFACE + settings() + frame(1, 0x5, 1, block_get("/index.html")))
    fr = rx_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r))
    s.close()
    b = body(fr, 1)
    out.append("prior /index.html 200=%s sha=%s" % (has200(fr, 1), sha(b)))

    # P2 h2c upgrade GET /index.html
    s = conn()
    s.sendall(b"GET /index.html HTTP/1.1\r\nHost: localhost\r\nConnection: Upgrade, HTTP2-Settings\r\n"
              b"Upgrade: h2c\r\nHTTP2-Settings: AAMAAABkAAQCAAAAAAIAAAAA\r\n\r\n")
    s.settimeout(2)
    d = b""
    while b"\r\n\r\n" not in d:
        c = s.recv(4096)
        if not c:
            break
        d += c
    head = d.split(b"\r\n", 1)[0].decode("latin1")
    s.sendall(PREFACE + settings())
    fr = rx_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r))
    s.close()
    b = body(fr, 1)
    out.append("upgrade /index.html 101=%s 200=%s sha=%s" % (head.startswith("HTTP/1.1 101"), has200(fr, 1), sha(b)))

    # P3 flow control: window=0 then WINDOW_UPDATE
    s = conn()
    s.sendall(PREFACE + settings(0) + frame(1, 0x5, 1, block_get("/index.html")))
    fr = rx_frames(s, 0.5)
    early = sum(1 for t, f, sid, p in fr if t == 0)
    s.sendall(frame(8, 0, 1, struct.pack(">I", 1000)))
    fr2 = rx_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r))
    s.close()
    out.append("flow early_data=%d after_sha=%s" % (early, sha(body(fr2, 1))))

    # P4 multi-stream
    s = conn()
    s.sendall(PREFACE + settings() +
              frame(1, 0x5, 1, block_get("/index.html")) +
              frame(1, 0x4, 3, block_get("/two.txt")) + frame(0, 0x1, 3, b""))
    fr = rx_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r)
                   and any(t == 0 and sid == 3 for t, f, sid, p in r))
    s.close()
    out.append("multi sid1=%s sid3=%s" % (sha(body(fr, 1)), sha(body(fr, 3))))

    # P5 POST /echo
    bodyreq = b"hello-h2-body"
    s = conn()
    s.sendall(PREFACE + settings() + frame(1, 0x4, 1, block_post("/echo", len(bodyreq), "text/plain")) +
              frame(0, 0x1, 1, bodyreq))
    fr = rx_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r))
    s.close()
    out.append("post echo=%r" % body(fr, 1).decode("latin1"))

    # P6 /ver
    s = conn()
    s.sendall(PREFACE + settings() + frame(1, 0x5, 1, block_get("/ver")))
    fr = rx_frames(s, 1.0, lambda r: any(t == 0 and sid == 1 for t, f, sid, p in r))
    s.close()
    out.append("ver %s" % body(fr, 1).decode("latin1"))

    print("\n".join(out))
    ok = (out[0].endswith("200=True sha=" + sha(b"H2C-DOC-OK\n")) or "200=True" in out[0]) and \
         "early_data=0" in out[2] and "echo='echo:hello-h2-body'" in out[4] and out[5] == "ver ver=HTTP/2"
    return 0 if ok else 1


sys.exit(main())
