#!/usr/bin/env python3
# W15 复现/判据：N 条 keep-alive 连接，每条先发一次请求，全部建立后再发第二次。
#   判据：全部 ok；任何 r1/r2 失败都说明服务端在 N 条连接时守不住。
import socket, sys, threading, time, collections

N = int(sys.argv[1]) if len(sys.argv) > 1 else 300
HOST, PORT = "127.0.0.1", 18091
REQ = b"GET / HTTP/1.1\r\nHost: x\r\n\r\n"

res = collections.Counter()
lock = threading.Lock()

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
        s = socket.create_connection((HOST, PORT), timeout=10)
        s.settimeout(25)
        f = s.makefile("rb")
        s.sendall(REQ)
        if not read_resp(f):
            tag = "r1_fail"
        else:
            time.sleep(3.0)          # 等其它连接都登记完
            s.sendall(REQ)
            if not read_resp(f):
                tag = "r2_fail"
        s.close()
    except Exception as e:
        tag = "err:" + type(e).__name__
    with lock:
        res[tag] += 1

ths = [threading.Thread(target=worker, args=(i,)) for i in range(N)]
t0 = time.time()
for t in ths:
    t.start()
for t in ths:
    t.join()
dt = time.time() - t0
print("N=%d  elapsed=%.1fs  %s" % (N, dt, dict(res)))
sys.exit(0 if res.get("ok", 0) == N else 1)
