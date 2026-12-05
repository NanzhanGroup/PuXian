#!/usr/bin/env python3
# W15 判据件：裸 TCP 并发（与 w15_tcp_cap 配对）
#   每条连接：连上 → 收一行 → 保持 1s → 断开。统计往返成功数。
import socket, sys, threading, time, collections

N = int(sys.argv[1]) if len(sys.argv) > 1 else 300
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 18092
res = collections.Counter(); lock = threading.Lock()

def worker(i):
    tag = "ok"
    try:
        s = socket.create_connection(("127.0.0.1", PORT), timeout=10)
        s.settimeout(20)
        s.sendall(b"ping\n")
        d = s.recv(16)
        if d.strip() != b"pong":
            tag = "no_pong"
        time.sleep(1.0)
        s.close()
    except Exception as e:
        tag = "err:" + type(e).__name__
    with lock:
        res[tag] += 1

t0 = time.time()
ths = [threading.Thread(target=worker, args=(i,)) for i in range(N)]
for t in ths: t.start()
for t in ths: t.join()
print("N=%d elapsed=%.1fs %s" % (N, time.time()-t0, dict(res)))
sys.exit(0 if res.get("ok", 0) == N else 1)
