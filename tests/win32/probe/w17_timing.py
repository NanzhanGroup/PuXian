#!/usr/bin/env python3
# W17 计时探针：把「500 突发掉连接」拆成可判定的三段时延
#   t_conn : connect 完成耗时（阻塞在 SYN/accept 队列）
#   t_r1   : 第一次请求 → 首字节响应
#   t_r2   : 第二次请求（等 3s 后）→ 首字节响应
# 判据：给出各段 p50/p90/max 与失败清单，定位瓶颈在 accept / 派发 / 处理 / 写回
import socket, sys, threading, time, statistics

N = int(sys.argv[1]) if len(sys.argv) > 1 else 500
HOST, PORT = "127.0.0.1", 18091
REQ = b"GET / HTTP/1.1\r\nHost: x\r\n\r\n"
T0 = time.time()

rows = []
lock = threading.Lock()

def req(f, s):
    t = time.time()
    try:
        s.sendall(REQ)
        line = f.readline()
        if not line:
            return None, "closed"
        ok = b" 200 " in line
        while True:
            l = f.readline()
            if not l:
                return None, "closed"
            if l in (b"\r\n", b"\n"):
                break
        return (time.time() - t) * 1000.0, ("r_ok" if ok else "r_bad_status")
    except Exception as e:
        return None, "err:" + type(e).__name__

def worker(i):
    row = {"i": i, "t_conn": None, "t_r1": None, "t_r2": None, "tag": "ok"}
    try:
        t = time.time()
        s = socket.create_connection((HOST, PORT), timeout=15)
        f = s.makefile("rb")
        s.settimeout(30)
        row["t_conn"] = (time.time() - t) * 1000.0
        d1, tag1 = req(f, s)
        row["t_r1"] = d1
        if tag1 != "r_ok":
            row["tag"] = tag1
        else:
            time.sleep(max(0.0, T0 + 3.0 - time.time()))
            d2, tag2 = req(f, s)
            row["t_r2"] = d2
            if tag2 != "r_ok":
                row["tag"] = tag2
        s.close()
    except Exception as e:
        row["tag"] = "err:" + type(e).__name__
    with lock:
        rows.append(row)

def pct(v, p):
    v = sorted(v)
    if not v:
        return "—"
    k = min(len(v) - 1, int(len(v) * p / 100.0))
    return "%.0f" % v[k]

ths = [threading.Thread(target=worker, args=(i,)) for i in range(N)]
for t in ths:
    t.start()
for t in ths:
    t.join()

ok = [r for r in rows if r["tag"] == "ok"]
bad = [r for r in rows if r["tag"] != "ok"]
print("N=%d elapsed=%.1fs ok=%d bad=%d" % (N, time.time() - T0, len(ok), len(bad)))
for k in ("t_conn", "t_r1", "t_r2"):
    v = [r[k] for r in rows if r[k] is not None]
    print("%-7s n=%d p50=%s p90=%s p99=%s max=%s" % (k, len(v), pct(v, 50), pct(v, 90), pct(v, 99), pct(v, 100)))
from collections import Counter
print("tags:", dict(Counter(r["tag"] for r in rows)))
if bad:
    for r in bad[:10]:
        print("  bad:", r)
sys.exit(0 if len(ok) == N else 1)
