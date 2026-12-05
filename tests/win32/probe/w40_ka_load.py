#!/usr/bin/env python3
# W40 压测器：c 条并行 keep-alive 连接，每条顺序发 r 个请求（按 Content-Length 读体）。
#   输出一行：c= r= ok= connect_fail= bad= p50= p99= elapsed=
#   用途：run_w40_accept.sh 的「风暴—恢复」两轮 A/B；也可单独对任意 px_serve 打点。
# 用法：w40_ka_load.py <port> <c> <r> [req_timeout_s]
import asyncio, sys, time, collections

PORT = int(sys.argv[1]); C = int(sys.argv[2]); R = int(sys.argv[3])
TMO = float(sys.argv[4]) if len(sys.argv) > 4 else 10.0
HOST = "127.0.0.1"
REQ = b"GET /index.html HTTP/1.1\r\nHost: x\r\n\r\n"
cnt = collections.Counter(); lat = []

async def read_resp(reader):
    status = await asyncio.wait_for(reader.readline(), timeout=TMO)
    if not status:
        return False
    clen = 0; chunked = False
    while True:
        l = await asyncio.wait_for(reader.readline(), timeout=TMO)
        if not l or l in (b"\r\n", b"\n"):
            break
        low = l.lower()
        if low.startswith(b"content-length:"):
            clen = int(l.split(b":")[1].strip())
        elif low.startswith(b"transfer-encoding:") and b"chunked" in low:
            chunked = True
    if chunked:
        while True:
            ln = await asyncio.wait_for(reader.readline(), timeout=TMO)
            n = int(ln.strip() or b"0", 16)
            if n == 0:
                await asyncio.wait_for(reader.readline(), timeout=TMO)
                break
            await asyncio.wait_for(reader.readexactly(n), timeout=TMO)
            await asyncio.wait_for(reader.readline(), timeout=TMO)
    elif clen:
        await asyncio.wait_for(reader.readexactly(clen), timeout=TMO)
    return (b" 200 " in status)

async def one(i):
    try:
        reader, writer = await asyncio.wait_for(asyncio.open_connection(HOST, PORT), timeout=TMO)
    except Exception:
        cnt["connect_fail"] += 1
        return
    try:
        for _ in range(R):
            t = time.time()
            writer.write(REQ); await writer.drain()
            if not await read_resp(reader):
                cnt["bad"] += 1
                return
            cnt["ok"] += 1
            lat.append((time.time() - t) * 1000.0)
    except Exception:
        cnt["bad"] += 1
    finally:
        try: writer.close()
        except Exception: pass

async def main():
    t0 = time.time()
    await asyncio.gather(*[one(i) for i in range(C)])
    dt = time.time() - t0
    lat.sort()
    q = lambda p: (lat[min(len(lat)-1, int(len(lat)*p))] if lat else -1)
    print("c=%d r=%d ok=%d connect_fail=%d bad=%d p50=%.1f p99=%.1f elapsed=%.1fs" %
          (C, R, cnt["ok"], cnt["connect_fail"], cnt["bad"], q(0.5), q(0.99), dt))

asyncio.run(main())
