#!/usr/bin/env python3
# W15：区分「并发上限」与「突发接入抖动」
#   与 w15_load.py 同一负载，但建立连接的间隔可调（stagger 毫秒）。
#   判据：若 stagger 变大后 ok 变满 ⇒ 上限不在「并发」，而在「突发 accept 吞吐/backlog」。
import socket, sys, threading, time, collections

N = int(sys.argv[1]) if len(sys.argv) > 1 else 300
STAGGER = float(sys.argv[2]) / 1000.0 if len(sys.argv) > 2 else 0.0
HOST, PORT = "127.0.0.1", 18091
REQ = b"GET / HTTP/1.1\r\nHost: x\r\n\r\n"
res = collections.Counter(); lock = threading.Lock()

def read_resp(f):
    line = f.readline()
    if not line:
        return False
    ok = b" 200 " in line
    while True:
        l = f.readline()
        if not l:
            return False
        if l in (b"\r\n", b"\n"):
            break
    return ok

def worker(i):
    tag = "ok"
    try:
        time.sleep(i * STAGGER)
        s = socket.create_connection((HOST, PORT), timeout=10)
        s.settimeout(25)
        f = s.makefile("rb")
        s.sendall(REQ)
        if not read_resp(f):
            tag = "r1_fail"
        else:
            time.sleep(1.0)
            s.sendall(REQ)
            if not read_resp(f):
                tag = "r2_fail"
        s.close()
    except Exception as e:
        tag = "err:" + type(e).__name__
    with lock:
        res[tag] += 1

t0 = time.time()
ths = [threading.Thread(target=worker, args=(i,)) for i in range(N)]
for t in ths: t.start()
for t in ths: t.join()
print("N=%d stagger=%.0fms elapsed=%.1fs %s" % (N, STAGGER*1000, time.time()-t0, dict(res)))
sys.exit(0 if res.get("ok", 0) == N else 1)
