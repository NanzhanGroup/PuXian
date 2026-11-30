# W23 缺陷复现探针（**不是判据**，W24 取证用）：HTTP/1.1 流水线 —— 一次 send 两个请求，
#   第一个正常应答，第二个**永不应答**（客户端 6s 超时）。Windows(wine) 与 Linux 原生都复现。
#   初判：读头循环把后续字节一起读进 buf 后丢弃（无 pushback），之后 poll 看不到内核数据 ⇒ 交 IDLE 等新数据。
#   用法：先起 w23_pxserve_vhost（端口 18097），再 `python3 tests/win32/probe/w23_pipeline_probe.py`
import socket, time


class R:
    def __init__(self, s):
        self.s = s
        self.buf = b""

    def resp(self):
        while b"\r\n\r\n" not in self.buf:
            d = self.s.recv(65536)
            if not d:
                return b"<closed>"
            self.buf += d
        head, _, self.buf = self.buf.partition(b"\r\n\r\n")
        cl = 0
        for ln in head.split(b"\r\n"):
            if ln.lower().startswith(b"content-length:"):
                cl = int(ln.split(b":")[1])
        while len(self.buf) < cl:
            self.buf += self.s.recv(65536)
        body, self.buf = self.buf[:cl], self.buf[cl:]
        return body


s = socket.create_connection(("127.0.0.1", 18097)); s.settimeout(6)
r = R(s)
t = time.time()
s.sendall(b"GET /index.txt HTTP/1.1\r\nHost: h.test\r\n\r\n" * 2)
print("pipe r1 %.0fms" % ((time.time() - t) * 1000), r.resp())
t = time.time()
print("pipe r2 %.0fms" % ((time.time() - t) * 1000), r.resp())
for i in range(6):
    time.sleep(0.4)
    t = time.time()
    s.sendall(b"GET /index.txt HTTP/1.1\r\nHost: h.test\r\n\r\n")
    b = r.resp()
    print("gap req %d %s %.0fms" % (i + 1, b, (time.time() - t) * 1000))
s.close()
