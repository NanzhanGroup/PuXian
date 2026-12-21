#!/usr/bin/env python3
# ============================================================
# examples/m529_hx_bigbody/starve_client.py —— D1253 门用「发送窗口饿死」客户端
#   发送 SETTINGS INITIAL_WINDOW_SIZE=0 且永不给 WINDOW_UPDATE ⇒ 服务端只能发 HEADERS、
#   发不出 DATA。服务端必须：① 不发 DATA；② 不在没发完 body 的情况下打 END_STREAM；
#   ③ pump 超时后 RST_STREAM（响亮失败）。
#   输出：STARVE headers=<0|1> data_bytes=<n> rst=<code|-1> end_stream=<0|1>
#   用法：python3 starve_client.py PORT [path]
# ============================================================
import socket, struct, sys

PREFACE = b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"
port = int(sys.argv[1])
path = sys.argv[2] if len(sys.argv) > 2 else "/big.bin"


def enc_int(v, bits, first=0):
    maxv = (1 << bits) - 1
    if v < maxv:
        return bytes([first | v])
    out = bytearray([first | maxv]); v -= maxv
    while v >= 128:
        out.append((v & 0x7F) | 0x80); v >>= 7
    out.append(v)
    return bytes(out)


def enc_str(s):
    b = s.encode() if isinstance(s, str) else s
    return enc_int(len(b), 7) + b


def frame(ty, flags, sid, payload=b""):
    return struct.pack(">I", len(payload))[1:] + bytes([ty, flags]) + struct.pack(">I", sid) + payload


def hdr_idx_name(idx, value):
    return enc_int(idx, 4, 0) + enc_str(value)


def read_exact(s, n):
    buf = b""
    while len(buf) < n:
        c = s.recv(n - len(buf))
        if not c:
            raise EOFError("eof")
        buf += c
    return buf


s = socket.create_connection(("127.0.0.1", port), timeout=10)
# SETTINGS: INITIAL_WINDOW_SIZE = 0
s.sendall(PREFACE + frame(4, 0, 0, struct.pack(">HI", 4, 0)))
# GET path（END_STREAM|END_HEADERS）
blk = b"\x82\x86" + hdr_idx_name(4, path) + hdr_idx_name(1, "localhost")
s.sendall(frame(1, 0x4 | 0x1, 1, blk))
s.settimeout(8)

headers = 0
data_bytes = 0
rst = -1
end_stream = 0
try:
    while True:
        hdr = read_exact(s, 9)
        ln = (hdr[0] << 16) | (hdr[1] << 8) | hdr[2]
        ty, fl = hdr[3], hdr[4]
        sid = struct.unpack(">I", hdr[5:9])[0] & 0x7FFFFFFF
        payload = read_exact(s, ln) if ln else b""
        if ty == 1 and sid == 1:
            headers = 1
            if fl & 0x1:
                end_stream = 1
        elif ty == 0 and sid == 1:
            data_bytes += ln
            if fl & 0x1:
                end_stream = 1
        elif ty == 3 and sid == 1:
            rst = struct.unpack(">I", payload)[0]
            break
except Exception:
    pass

print("STARVE headers=%d data_bytes=%d rst=%d end_stream=%d" % (headers, data_bytes, rst, end_stream))
