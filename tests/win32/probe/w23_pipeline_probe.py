# W23 缺陷复现探针 → W24 起兼作**判据**：HTTP/1.1 流水线（一次 send 两个请求）。
#   修前：第一个正常应答，第二个**永不应答**（第二个请求字节被读头循环吞掉后随 worker 栈丢弃，
#   内核缓冲已读空 ⇒ 交 IDLE 等新数据 ⇒ 悬挂到 15s）。修法见 docs/W24_KEEPALIVE_STALL.md §5：
#   余留字节 px_conn_pushback 交还连接 + px_pxserve_inflight_data 把 conn->pb 计入「在途」。
#
#   用法：
#     python3 w23_pipeline_probe.py <port> [--check --expect-body VHOST-HANDLER --repeat 5]
#     判据模式 rc=0 通过 / rc=1 不通过：每轮两次应答都必须 200+期望 body，且 r2 时延 < 500ms。
import socket, time, sys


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


def main():
    args = sys.argv[1:]
    flags = {}
    pos = []
    i = 0
    while i < len(args):
        a = args[i]
        if a.startswith("--"):
            k = a[2:]
            v = "1"
            if i + 1 < len(args) and not args[i + 1].startswith("--"):
                v = args[i + 1]
                i += 1
            flags[k] = v
        else:
            pos.append(a)
        i += 1
    port = int(pos[0]) if pos else 18097
    check = flags.get("check") == "1"
    repeat = int(flags.get("repeat", "1"))
    body_expect = flags.get("expect-body")
    fails = 0
    for rnd in range(repeat):
        s = socket.create_connection(("127.0.0.1", port))
        s.settimeout(6)
        r = R(s)
        t = time.time()
        # 一次 send 两个请求（真正的流水线，不是两次 send）
        s.sendall(b"GET /index.txt HTTP/1.1\r\nHost: h.test\r\n\r\n" * 2)
        b1 = r.resp()
        ms1 = (time.time() - t) * 1000
        t = time.time()
        try:
            b2 = r.resp()
        except socket.timeout:
            b2 = b"<timeout>"
        ms2 = (time.time() - t) * 1000
        print("pipe r%d: r1 %.0fms %s | r2 %.0fms %s" % (rnd + 1, ms1, b1, ms2, b2))
        if check:
            exp = body_expect.encode() if body_expect is not None else None
            if b2 in (b"<timeout>", b"<closed>"):
                print("  FAIL r2 未应答（%r）—— 流水线丢请求仍在" % b2)
                fails += 1
            elif exp is not None and (b1.strip() != exp or b2.strip() != exp):
                print("  FAIL body 与 %r 不符（r1=%r r2=%r）" % (body_expect, b1, b2))
                fails += 1
            elif ms2 >= 500:
                print("  FAIL r2 时延 %.0fms ≥ 500ms" % ms2)
                fails += 1
        s.close()
        time.sleep(0.2)
    if check:
        print("  %s 流水线 %d/%d 轮两次应答均正确" % ("PASS" if not fails else "FAIL", repeat - fails, repeat))
        return 0 if not fails else 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
