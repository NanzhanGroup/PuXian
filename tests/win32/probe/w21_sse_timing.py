#!/usr/bin/env python3
# W21 探针：sse_serve 长连接「首帧时延」（单线程 asyncio）。
#   为什么测首帧：SSE 无请求-响应循环，连接建立后 handler 立刻发首帧就必须把 worker 交还；
#   若 worker 被空闲长连接占住，超出池大小的连接**永远拿不到首帧**（t_first 超时）。
# 判据输入：N / 超时秒数。输出：ok=<拿到首帧数> timeout=<超时数> t_first p50/p90/p99/max。
import asyncio, sys, time

N = int(sys.argv[1]) if len(sys.argv) > 1 else 300
TMO = float(sys.argv[2]) if len(sys.argv) > 2 else 8.0
HOLD = float(sys.argv[3]) if len(sys.argv) > 3 else 6.0   # 拿到首帧后**保持连接**的秒数
HOST, PORT = "127.0.0.1", 18094
REQ = b"GET /events HTTP/1.1\r\nHost: x\r\nAccept: text/event-stream\r\n\r\n"
T0 = time.time()
res = [None] * N          # (ms, tag)


async def one(i):
    t = time.time()
    try:
        reader, writer = await asyncio.open_connection(HOST, PORT)
        writer.write(REQ)
        # 首帧 = 一条以 data:/event: 开头、以空行结束的事件
        while True:
            line = await asyncio.wait_for(reader.readline(), timeout=TMO)
            if not line:
                res[i] = (None, "closed")
                break
            if line.startswith(b"data:") or line.startswith(b"event:"):
                res[i] = ((time.time() - t) * 1000.0, "ok")
                # 关键：**保持连接**（SSE 是长连接）。若客户端拿到首帧就 close，
                #   服务端「空闲长连接是否占住 worker」这条就测不出来：阻塞保持路径会因为
                #   对端 FIN 立即返回，worker 立刻被释放 ⇒ 正负控都变绿（实测过这个坑）。
                await asyncio.sleep(HOLD)
                break
        writer.close()
    except asyncio.TimeoutError:
        res[i] = (None, "timeout")
    except Exception as e:
        res[i] = (None, "err:" + type(e).__name__)


async def main():
    await asyncio.gather(*(one(i) for i in range(N)))


asyncio.run(main())


def pct(v, p):
    v = sorted(v)
    if not v:
        return "\u2014"
    k = min(len(v) - 1, int(len(v) * p / 100.0))
    return "%.0f" % v[k]


ok = [r[0] for r in res if r and r[1] == "ok"]
tf = [r for r in res if r and r[1] == "timeout"]
print("N=%d elapsed=%.1fs ok=%d timeout=%d other=%d"
      % (N, time.time() - T0, len(ok), len(tf), N - len(ok) - len(tf)))
print("t_first n=%d p50=%s p90=%s p99=%s max=%s"
      % (len(ok), pct(ok, 50), pct(ok, 90), pct(ok, 99), pct(ok, 100)))
