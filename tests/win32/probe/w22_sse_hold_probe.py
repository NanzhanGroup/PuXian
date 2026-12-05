#!/usr/bin/env python3
# W22 探针：SSE 长连接「保持期新连接首帧时延」——测 worker 是否被空闲长连接占住。
#   为什么换量具（W21 的 t_first 有盲区）：M95-S4 把 VM handler 协程化后，**首帧由协程线程发**，
#   fserve worker 在发完响应头后就释放了；「首帧时延」不再反映 worker 占用。旧负控的两簇
#   （6117ms / 150~298ms）就来自这里：协程簇首帧全快，同步簇首帧排队。
#   本探针：① 建立 N 条 SSE 连接（读到首帧后**保持** HOLD 秒，占住服务端连接）；
#          ② 等前 min(N,64) 条首帧完成 + 0.5s 后，发 1 条 probe 连接，测 t_probe。
#   正控（事件循环接管空闲连接）：worker 已释放 ⇒ t_probe < 500ms。
#   负控（PX_EV_OFF=1，阻塞保持路径）：池（64）被空闲长连接占满 ⇒ probe 拿不到 worker
#     ⇒ t_probe ≥ 剩余 hold 秒数（本脚本 HOLD=20 远超 TMO=8）⇒ timeout。
# 用法：w22_sse_hold_probe.py [N=200] [HOLD=20] [TMO=8]
import asyncio, sys, time

N = int(sys.argv[1]) if len(sys.argv) > 1 else 200
HOLD = float(sys.argv[2]) if len(sys.argv) > 2 else 20.0
TMO = float(sys.argv[3]) if len(sys.argv) > 3 else 8.0
HOST, PORT = "127.0.0.1", 18094
REQ = b"GET /events HTTP/1.1\r\nHost: x\r\nAccept: text/event-stream\r\n\r\n"
T0 = time.time()
first = [None] * N
gate_n = min(N, 64)          # 池大小（默认 64）：前 64 条首帧完成即视为「池已可能被占」
gate = None
gate_cnt = [0]
t_probe = [None]


async def read_first(reader, t):
    while True:
        line = await reader.readline()
        if not line:
            return None
        if line.startswith(b"data:") or line.startswith(b"event:"):
            return (time.time() - t) * 1000.0


async def hold_one(i):
    t = time.time()
    try:
        reader, writer = await asyncio.open_connection(HOST, PORT)
        writer.write(REQ)
        try:
            ms = await asyncio.wait_for(read_first(reader, t), timeout=TMO)
        except asyncio.TimeoutError:
            ms = None
        first[i] = ms
        gate_cnt[0] += 1
        if gate_cnt[0] >= gate_n:
            gate.set()
        if ms is None:
            writer.close()
            return
        await asyncio.sleep(HOLD)      # 保持连接（占住服务端）
        writer.close()
    except Exception:
        first[i] = None
        gate_cnt[0] += 1
        if gate_cnt[0] >= gate_n:
            gate.set()


async def main():
    global gate
    gate = asyncio.Event()
    tasks = [asyncio.ensure_future(hold_one(i)) for i in range(N)]
    await gate.wait()
    await asyncio.sleep(0.5)           # 让段2（sse_conn_hold）把 worker 占住
    t = time.time()
    try:
        reader, writer = await asyncio.open_connection(HOST, PORT)
        writer.write(REQ)
        t_probe[0] = await asyncio.wait_for(read_first(reader, t), timeout=TMO)
        writer.close()
    except asyncio.TimeoutError:
        t_probe[0] = None
    await asyncio.gather(*tasks, return_exceptions=True)


asyncio.run(main())


def pct(v, p):
    v = sorted(v)
    if not v:
        return "—"
    return "%.0f" % v[min(len(v) - 1, int(len(v) * p / 100.0))]


ok = [x for x in first if x is not None]
tp = t_probe[0]
print("N=%d elapsed=%.1fs first_ok=%d first_timeout=%d gate_n=%d" % (N, time.time() - T0, len(ok), N - len(ok), gate_n))
print("t_first n=%d p50=%s p90=%s p99=%s max=%s" % (len(ok), pct(ok, 50), pct(ok, 90), pct(ok, 99), pct(ok, 100)))
print("t_probe=%s" % ("timeout" if tp is None else "%.0f" % tp))
