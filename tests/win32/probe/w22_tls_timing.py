#!/usr/bin/env python3
# W22 TLS 版计时探针：W20 单线程 asyncio 口径 + TLS（自签，verify 关）
#   用途：px_serve over TLS keep-alive 的 r1/r2 时延 A/B（正控 vs PX_EV_OFF 负控）。
# 原头注：W20 计时探针（单线程 asyncio 版）：与 w17_timing.py 同口径，但不受 Python 线程 GIL 干扰。
#   为什么需要它：w17_timing.py 用 2000 个线程，GIL 让「同时发」退化成串行发送，
#   t_r2 的 p50 里混进客户端自身的排队 ⇒ 2000 档的池结论会被客户端假象污染。
#   本探针：N 条连接，一次事件循环全部发起；r1 全部发完后等到 T0+3s 再齐发 r2，
#   发送是单线程非阻塞 ⇒ 服务端看到的才是真正的「齐发第二波」。
# 输出与 w17 同格式（N=.. ok=.. / t_conn / t_r1 / t_r2 / tags），便于脚本复用解析。
import asyncio, ssl, sys, time, statistics

N = int(sys.argv[1]) if len(sys.argv) > 1 else 2000
HOST = "127.0.0.1"
SSLCTX = ssl.create_default_context()
SSLCTX.check_hostname = False
SSLCTX.verify_mode = ssl.CERT_NONE
PORT = int(sys.argv[2]) if len(sys.argv) > 2 else 18091     # W21：服务面其它 kind 复用本探针
PATH = sys.argv[3] if len(sys.argv) > 3 else "/"
REQ = ("GET %s HTTP/1.1\r\nHost: x\r\n\r\n" % PATH).encode()
T0 = time.time()

rows = [{"i": i, "t_conn": None, "t_r1": None, "t_r2": None, "tag": "ok"} for i in range(N)]


async def read_resp(reader):
    line = await reader.readline()
    if not line:
        return None, "closed"
    ok = b" 200 " in line
    cl = 0
    chunked = False
    while True:
        line = await reader.readline()
        if not line:
            return None, "closed"
        if line in (b"\r\n", b"\n"):
            break
        k, _, v = line.partition(b":")
        k = k.strip().lower()
        if k == b"content-length":
            try:
                cl = int(v.strip())
            except ValueError:
                cl = 0
        elif k == b"transfer-encoding" and b"chunked" in v.lower():
            chunked = True
    # W20-fix：**必须把 body 读干净**，否则下一个请求会读到上一个响应的 body
    #   （W15 的 body 是 b"ok" 无换行，恰好被 readline 与下一行粘在一起 ⇒ 侥幸通过；
    #    px_serve 的 body 自带换行 ⇒ 直接判成 r_bad_status/closed，属探针缺陷不是服务端缺陷）
    if chunked:
        while True:
            line = await reader.readline()
            if not line:
                return None, "closed"
            n = int(line.strip() or b"0", 16)
            if n == 0:
                await reader.readline()
                break
            await reader.readexactly(n)
            await reader.readline()
    elif cl > 0:
        await reader.readexactly(cl)
    return 1, ("r_ok" if ok else "r_bad_status")


async def one(i):
    row = rows[i]
    try:
        t = time.time()
        reader, writer = await asyncio.open_connection(HOST, PORT, ssl=SSLCTX)
        row["t_conn"] = (time.time() - t) * 1000.0
        t = time.time()
        writer.write(REQ)
        _, tag = await read_resp(reader)
        row["t_r1"] = (time.time() - t) * 1000.0
        if tag != "r_ok":
            row["tag"] = tag
            writer.close()
            return
        # 等到 T0+3s 齐发（sleep 到点即返回，剩余连接共用同一次唤醒）
        await asyncio.sleep(max(0.0, T0 + 3.0 - time.time()))
        t = time.time()
        writer.write(REQ)
        _, tag = await read_resp(reader)
        row["t_r2"] = (time.time() - t) * 1000.0
        if tag != "r_ok":
            row["tag"] = tag
        writer.close()
    except Exception as e:
        row["tag"] = "err:" + type(e).__name__


async def main():
    await asyncio.gather(*(one(i) for i in range(N)))


asyncio.run(main())


def pct(v, p):
    v = sorted(v)
    if not v:
        return "\u2014"
    k = min(len(v) - 1, int(len(v) * p / 100.0))
    return "%.0f" % v[k]


ok = [r for r in rows if r["tag"] == "ok"]
bad = [r for r in rows if r["tag"] != "ok"]
print("N=%d elapsed=%.1fs ok=%d bad=%d" % (N, time.time() - T0, len(ok), len(bad)))
for k in ("t_conn", "t_r1", "t_r2"):
    v = [r[k] for r in rows if r[k] is not None]
    print("%-7s n=%d p50=%s p90=%s p99=%s max=%s" % (k, len(v), pct(v, 50), pct(v, 90), pct(v, 99), pct(v, 100)))
from collections import Counter
print("tags:", dict(Counter(r["tag"] for r in rows)))
