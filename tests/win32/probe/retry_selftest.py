#!/usr/bin/env python3
# tests/win32/probe/retry_selftest.py —— W29 量具自证：w23_mw_timing.py 的「连接级重试」
# ------------------------------------------------------------
# 为什么要它：W29 给探针加了「r1 连接级失败重试 3 次」（理由见 w23_mw_timing.py 里 ATTEMPTS 处的注释）。
#   这个机制一旦写错，就会把「服务端真的拒连/真掉连接」重试成绿 —— 那等于把 ⑪⑫ 两门一起放空。
#   所以必须证明两件事：
#     ① 前 K 条连接**真的被重置**时，重试能把它们救回来（ok=N，且打印 conn_retried=K）；
#     ② 服务端**每次都**重置时，重试**不能**伪造成功（ok=0、exit=1）。
#   两个用例起在自己的假服务上（端口 18099/18100），不依赖 wine / px 服务。
# 用法：python3 tests/win32/probe/retry_selftest.py
import socket, socketserver, subprocess, sys, threading, os

HERE = os.path.dirname(os.path.abspath(__file__))
PROBE = os.path.join(HERE, "w23_mw_timing.py")

RESP = (b"HTTP/1.1 200 OK\r\nContent-Length: 6\r\nContent-Type: text/plain\r\n"
        b"Connection: keep-alive\r\n\r\nSITE-N")


class Fake(socketserver.ThreadingTCPServer):
    allow_reuse_address = True
    daemon_threads = True

    def __init__(self, addr, rst_first=0, always_rst=False):
        self.rst_first = rst_first
        self.always_rst = always_rst
        self.nconn = 0
        self.lock = threading.Lock()
        super().__init__(addr, Handler)

    def next_is_rst(self):
        with self.lock:
            self.nconn += 1
            if self.always_rst:
                return True
            return self.nconn <= self.rst_first


class Handler(socketserver.BaseRequestHandler):
    def handle(self):
        srv = self.server
        if srv.next_is_rst():
            # SO_LINGER 0 ⇒ close 发 RST（比 FIN 更接近 wine backlog 溢出时的表现）
            self.request.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER,
                                    b"\x01\x00\x00\x00\x00\x00\x00\x00")
            self.request.close()
            return
        buf = b""
        while True:
            while b"\r\n\r\n" not in buf:
                d = self.request.recv(4096)
                if not d:
                    return
                buf += d
            head, _, buf = buf.partition(b"\r\n\r\n")
            self.request.sendall(RESP)


def run(port, n):
    p = subprocess.run([sys.executable, PROBE, str(n), str(port), "/"],
                       capture_output=True, text=True, timeout=120)
    return p.returncode, p.stdout + p.stderr


def main():
    fail = 0
    print("── 用例 1：前 3 条连接被 RST ⇒ 重试必须救回来（ok=10, conn_retried=3）")
    srv = Fake(("127.0.0.1", 18099), rst_first=3)
    t = threading.Thread(target=srv.serve_forever, daemon=True); t.start()
    rc, out = run(18099, 10)
    srv.shutdown(); srv.server_close()
    print(out.rstrip())
    if "ok=10 bad=0" in out and "conn_retried=3（重试后成功 3 / 仍失败 0" in out and rc == 0:
        print("   ✅ 重试后全成功，且如实报告重试 3 条")
    else:
        print("   ✗ 期望 ok=10 / conn_retried=3 / rc=0"); fail = 1

    print("── 用例 2：服务端每次都 RST ⇒ 重试不得伪造成功（ok=0, rc=1）")
    srv = Fake(("127.0.0.1", 18100), always_rst=True)
    t = threading.Thread(target=srv.serve_forever, daemon=True); t.start()
    rc, out = run(18100, 10)
    srv.shutdown(); srv.server_close()
    print(out.rstrip())
    if "ok=0 bad=10" in out and "重试后成功 0 / 仍失败 10" in out and rc == 1:
        print("   ✅ 全失败仍判失败（重试不放水）")
    else:
        print("   ✗ 期望 ok=0 / 仍失败 10 / rc=1"); fail = 1

    print()
    print("retry_selftest: %s" % ("ALL PASS" if fail == 0 else "FAILED"))
    return fail


if __name__ == "__main__":
    sys.exit(main())
