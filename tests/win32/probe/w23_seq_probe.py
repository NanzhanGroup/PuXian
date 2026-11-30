# W23 缺陷复现探针（**不是判据**，W24 取证用）：keep-alive 顺序请求偶发 ~1×PX_EV_TICK_MS
#   （1000ms）停顿。绝大多数 1~5ms，但成片出现 900~1010ms（一次连续 12 个里 1~4 个）。
#   Windows(wine) 与 Linux 原生都复现 ⇒ 非 wine 特有。
#   用法：起 w23_pxserve_vhost（18097），`python3 tests/win32/probe/w23_seq_probe.py 18097 12`
#   （对 mw 探针同理：端口 18098/18099）
import socket, time, sys

PORT = int(sys.argv[1]) if len(sys.argv) > 1 else 18097
N = int(sys.argv[2]) if len(sys.argv) > 2 else 12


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


for trial in range(3):
    s = socket.create_connection(("127.0.0.1", PORT)); s.settimeout(6)
    r = R(s)
    lats = []
    for i in range(N):
        t = time.time()
        s.sendall(b"GET /index.txt HTTP/1.1\r\nHost: h.test\r\n\r\n")
        b = r.resp()
        lats.append("%.0f" % ((time.time() - t) * 1000))
    print("trial %d:" % trial, lats)
    s.close()
    time.sleep(0.5)
