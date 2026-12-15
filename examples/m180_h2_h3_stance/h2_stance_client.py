#!/usr/bin/env python3
# M180 门用客户端（M516 起口径 v2）：h2 已实现 —— 两条入口都走真帧层 + 公共管道
#   A: `Upgrade: h2c` 的 h1.1 请求 ⇒ 101 Switching Protocols + h2 帧响应
#      （HEADERS :status 200 + DATA = 真实 docroot 内容；无演示页）
#   B: h2 prior-knowledge 前导 ⇒ h2 帧响应 200 + 真实 docroot 内容（不再是 505）
#   用法：h2_stance_client.py <port> [--noh2]
#     --noh2：对 --no-h2 构建的产物跑同样两条 → 期望旧行为（A 按 h1.1 忽略升级 200；B 505）
import socket, sys, time, struct

port = int(sys.argv[1])
noh2 = "--noh2" in sys.argv[2:]
fail = []

PREFACE = b"PRI * HTTP/2.0\r\n\r\nSM\r\n\r\n"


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


def block_get(path):
    # :method GET(2) :scheme http(6) :path /index.html(5) :authority literal
    return b"\x82\x86\x85" + enc_int(1, 4) + enc_str("localhost")


def frame(ty, flags, sid, payload=b""):
    return struct.pack(">I", len(payload))[1:] + bytes([ty, flags]) + struct.pack(">I", sid) + payload


def rx(s, timeout=0.8):
    """读原始字节直到超时/EOF"""
    s.settimeout(timeout)
    data = b""
    t0 = time.time()
    try:
        while True:
            c = s.recv(4096)
            if not c:
                break
            data += c
            if time.time() - t0 > timeout:
                break
    except Exception:
        pass
    return data


def rx_frames(s, timeout=1.0, want_data_sid=None):
    s.settimeout(timeout)
    frames = []
    t0 = time.time()
    try:
        while True:
            hdr = b""
            while len(hdr) < 9:
                c = s.recv(9 - len(hdr))
                if not c:
                    return frames
                hdr += c
            ln = (hdr[0] << 16) | (hdr[1] << 8) | hdr[2]
            ty, fl = hdr[3], hdr[4]
            sid = struct.unpack(">I", hdr[5:9])[0] & 0x7FFFFFFF
            pl = b""
            while len(pl) < ln:
                c = s.recv(ln - len(pl))
                if not c:
                    return frames
                pl += c
            frames.append((ty, fl, sid, pl))
            if want_data_sid is not None and ty == 0 and sid == want_data_sid:
                return frames
            if time.time() - t0 > timeout:
                return frames
    except Exception:
        return frames


def body_of(frames, sid):
    return b"".join(pl for ty, fl, s, pl in frames if ty == 0 and s == sid)


def has_200(frames, sid):
    return any(ty == 1 and s == sid and (b"\x88" in pl) for ty, fl, s, pl in frames)


# ── A：h2c 升级请求 → 101 + h2 帧 200 + 真实 docroot 内容
try:
    s = socket.create_connection(("127.0.0.1", port), timeout=5)
    s.sendall(
        b"GET /index.html HTTP/1.1\r\nHost: localhost\r\n"
        b"Connection: Upgrade, HTTP2-Settings\r\nUpgrade: h2c\r\n"
        b"HTTP2-Settings: AAMAAABkAAQCAAAAAAIAAAAA\r\n\r\n"
    )
    s.settimeout(2)
    head_data = b""
    while b"\r\n\r\n" not in head_data:
        c = s.recv(4096)
        if not c:
            break
        head_data += c
    head = head_data.split(b"\r\n\r\n")[0].split(b"\r\n")[0].decode("latin1")
    if noh2:
        # --no-h2：忽略升级，按 HTTP/1.1 服务
        rest = head_data.split(b"\r\n\r\n", 1)[1] if b"\r\n\r\n" in head_data else b""
        body = rest + rx(s, 0.5)
        a_ok = head.startswith("HTTP/1.1 200") and b"STANCE-DOC-OK" in body and b"PuXian HTTP/2" not in body
        print("A_h2c_upgrade_noh2: %s  head=%s" % ("OK" if a_ok else "FAIL", head))
    else:
        ok101 = head.startswith("HTTP/1.1 101")
        s.sendall(PREFACE + frame(4, 0, 0, b""))
        frames = rx_frames(s, 1.0, want_data_sid=1)
        body = body_of(frames, 1)
        a_ok = ok101 and has_200(frames, 1) and b"STANCE-DOC-OK" in body and b"PuXian HTTP/2" not in body
        print("A_h2c_upgrade: %s  head=%s body=%r nframes=%d" % ("OK" if a_ok else "FAIL", head, body, len(frames)))
    s.close()
    if not a_ok:
        fail.append("A")
except Exception as e:
    print("A_h2c_upgrade: FAIL 异常 %s" % e)
    fail.append("A")

# ── B：h2 prior-knowledge 前导
try:
    s = socket.create_connection(("127.0.0.1", port), timeout=5)
    s.sendall(PREFACE + frame(4, 0, 0, b"") + frame(1, 0x5, 1, block_get("/index.html")))
    if noh2:
        data = rx(s, 0.8)
        head = data.split(b"\r\n", 1)[0].decode("latin1")
        b_ok = head.startswith("HTTP/1.1 505") and "HTTP/2 未支持".encode() in data
        print("B_prior_knowledge_noh2: %s  head=%s" % ("OK" if b_ok else "FAIL", head))
    else:
        frames = rx_frames(s, 1.0, want_data_sid=1)
        body = body_of(frames, 1)
        b_ok = has_200(frames, 1) and b"STANCE-DOC-OK" in body and b"PuXian HTTP/2" not in body
        print("B_prior_knowledge: %s  body=%r nframes=%d" % ("OK" if b_ok else "FAIL", body, len(frames)))
        if b_ok and not any(ty == 4 for ty, fl, s2, pl in frames):
            b_ok = False
            print("B_protocol: FAIL 无 SETTINGS 帧（非真 h2 帧层）")
    s.close()
    if not b_ok:
        fail.append("B")
except Exception as e:
    print("B_prior_knowledge: FAIL 异常 %s" % e)
    fail.append("B")

print("M180-H2STANCE-OK" if not fail else ("M180-H2STANCE-FAIL " + ",".join(fail)))
sys.exit(0 if not fail else 1)
