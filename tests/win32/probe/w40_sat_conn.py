#!/usr/bin/env python3
# W40 饱和器（M519 · 判据③ 改为确定性段）：
#   px_serve 的第三实参 timeout_ms=10000 —— 一条「连上但不发请求」的连接会让
#   g_pool 的一个 worker 阻塞在读请求上（最长 10s）。于是：
#     32 条  ⇒ 32 个 worker 全部被钉住
#     再 256 ⇒ 入队槽（PX_POOL_MAX）顶满
#     再多开 ⇒ accept 侧入队必须超时（默认预算 20ms）⇒ 日志 accept-reject-queue-full
#   不再靠 700 并发风暴去「碰」队列满（CI 上 ok=70000 一次都没顶满 ⇒ 假红）。
#   并发建连（gather）而不是串行：慢机器上也要在 worker 的 10s 读超时内全部连完。
# 用法：w40_sat_conn.py <port> <n_conns> [hold_sec]
# 输出一行：sat n= opened= connect_fail= hold=
import asyncio, sys

PORT = int(sys.argv[1])
N = int(sys.argv[2])
HOLD = float(sys.argv[3]) if len(sys.argv) > 3 else 3.0
HOST = "127.0.0.1"

writers = []
opened = 0
cfail = 0


async def one():
    global opened, cfail
    try:
        r, w = await asyncio.wait_for(asyncio.open_connection(HOST, PORT), timeout=5.0)
        writers.append(w)
        opened += 1
    except Exception:
        cfail += 1


async def main():
    await asyncio.gather(*[one() for _ in range(N)])
    await asyncio.sleep(HOLD)
    for w in writers:
        try:
            w.close()
        except Exception:
            pass
    await asyncio.sleep(0.05)
    print("sat n=%d opened=%d connect_fail=%d hold=%.1fs" % (N, opened, cfail, HOLD))


asyncio.run(main())
