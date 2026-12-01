# W23 缺陷复现探针 → W24 起兼作**判据**：keep-alive 顺序请求偶发 ~1×PX_EV_TICK_MS(1000ms) 停顿。
#   症状：绝大多数 1~5ms，偶发成片 900~1010ms。根因（docs/W24_KEEPALIVE_STALL.md §4）：px_ev_wake()
#   走裸 write()，Windows CRT _write 不认套接字句柄 ⇒ 唤醒字节没进 socketpair ⇒ epoll_wait 的 fd
#   快照停在本轮进入等待前，新 ADD 的 fd 要等整轮 tick(1000ms) 才被纳入。
#
#   用法：
#     python3 w23_seq_probe.py <port> [N]                 # 人看的原始输出（W23 口径）
#     python3 w23_seq_probe.py <port> [N] --check \
#         --expect-body VHOST-HANDLER --window 900,1100 --max-ms 600 [--trials 3]
#                                                        # 判据模式：rc=0 通过 / rc=1 不通过
#     python3 w23_seq_probe.py <port> 20 --check ... --expect-spikes 1
#                                                        # 负控：必须复现 ≥1 个窗口内样本
#                                                          （复现不出 ⇒ 量具没测到缺陷 ⇒ rc=1）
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
    args = [a for a in sys.argv[1:]]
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

    port = int(pos[0]) if len(pos) > 0 else 18097
    n = int(pos[1]) if len(pos) > 1 else 12
    check = flags.get("check") == "1"
    trials = int(flags.get("trials", "3"))
    body_expect = flags.get("expect-body")
    max_ms = float(flags.get("max-ms", "600"))
    win = flags.get("window", "900,1100")
    wlo, whi = [float(x) for x in win.split(",")]
    expect_spikes = int(flags.get("expect-spikes", "0"))

    all_lats = []       # (trial, idx, ms, body)
    bad_body = 0
    for trial in range(trials):
        s = socket.create_connection(("127.0.0.1", port))
        s.settimeout(6)
        r = R(s)
        lats = []
        for i in range(n):
            t = time.time()
            s.sendall(b"GET /index.txt HTTP/1.1\r\nHost: h.test\r\n\r\n")
            b = r.resp()
            ms = (time.time() - t) * 1000
            lats.append("%.0f" % ms)
            all_lats.append((trial, i, ms, b))
            if body_expect is not None and b.decode("utf-8", "replace").strip() != body_expect:
                bad_body += 1
        print("trial %d:" % trial, lats)
        s.close()
        time.sleep(0.5)

    spikes = [(tr, i, ms) for (tr, i, ms, _) in all_lats if wlo <= ms <= whi]
    mx = max(ms for (_, _, ms, _) in all_lats)
    tot = len(all_lats)
    print("seq_probe: n=%d max=%.0fms spikes[%.0f,%.0f]=%d bad_body=%d"
          % (tot, mx, wlo, whi, len(spikes), bad_body))
    if check:
        if expect_spikes > 0:
            ok = len(spikes) >= expect_spikes
            print("  %s 负控：窗口内样本 %d 个（要求 ≥%d）⇒ %s"
                  % ("PASS" if ok else "FAIL", len(spikes), expect_spikes,
                     "缺陷被量具抓到" if ok else "量具没测到缺陷（判据无效）"))
            return 0 if ok else 1
        reasons = []
        if bad_body:
            reasons.append("body 与 %r 不符 ×%d（量具自证失败：请求没打到位）" % (body_expect, bad_body))
        if spikes:
            reasons.append("窗口 [%.0f,%.0f]ms 内有 %d 个样本（tick 停顿仍在）: %s"
                           % (wlo, whi, len(spikes), ", ".join("%.0f" % ms for (_, _, ms) in spikes[:8])))
        if mx >= max_ms:
            reasons.append("max=%.0fms ≥ %.0fms" % (mx, max_ms))
        if reasons:
            for x in reasons:
                print("  FAIL " + x)
            return 1
        print("  PASS 无 tick 停顿（max=%.0fms < %.0fms，窗口内 0 样本）" % (mx, max_ms))
    return 0


if __name__ == "__main__":
    sys.exit(main())
