#!/usr/bin/env python3
# W20 计时探针（单线程 asyncio 版）：与 w17_timing.py 同口径，但不受 Python 线程 GIL 干扰。
#   为什么需要它：w17_timing.py 用 2000 个线程，GIL 让「同时发」退化成串行发送，
#   t_r2 的 p50 里混进客户端自身的排队 ⇒ 2000 档的池结论会被客户端假象污染。
#   本探针：N 条连接，一次事件循环全部发起；r1 全部发完后等到 T0+3s 再齐发 r2，
#   发送是单线程非阻塞 ⇒ 服务端看到的才是真正的「齐发第二波」。
# 输出与 w17 同格式（N=.. ok=.. / t_conn / t_r1 / t_r2 / tags），便于脚本复用解析。
import asyncio, os, sys, time, statistics

N = int(sys.argv[1]) if len(sys.argv) > 1 else 2000
HOST = "127.0.0.1"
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
        reader, writer = await asyncio.open_connection(HOST, PORT)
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


# ── W25 修复：探针**没有任何超时**，一个连接卡住就永不返回 ──────────────
#   实测（2026-12-01 11:17）：池 256 / 2000 齐发那一档，单次采样跑了 229s 还没结束。
#   原因：`read_resp` / `open_connection` / 3s 对齐 sleep 之后的那次 read 全都没有
#   超时；服务端在突发下某些连接长时间得不到 worker ⇒ 该协程永远 await ⇒
#   asyncio.gather 永不返回 ⇒ 整个门禁挂死（看起来像「服务端死锁」，其实是量具挂死）。
#   修法：单连接 30s（PX_PROBE_TMO）+ 整体 120s（PX_PROBE_TOTAL）双保险；
#   超时的连接 tag 记为 timeout，**仍计入 bad** ⇒ 正确性判据（ok=N）照样能判红。
# ── M549（2027-01-01）定性：W21 里「偶发 timeout 2 例」不是服务端卡死 ──────────
#   证据（M546 轮 /data/autodrive/m546-w21-gate-after.log · N=700 带载）：
#     elapsed=30.0s（= CONN_TMO 的整点）· tags: ok=650 / err:ConnectionResetError=35 / timeout=2 / closed=13
#     t_conn max=1296ms · t_r1 max=19082ms · t_r2 max=7647ms ⇒ 三段极值相加 28025ms，
#     距 30s 守门只差 2.0s（带载下 t_r1 的 p99 已 18.7s，是空闲量级的一个数量级以上）。
#   ⇒ 这两条只是「三段耗时叠加撞上 30s 单连接守门」，不是挂死；守门 30s 离观测到的
#     最坏叠加 28.0s 太近（W25 立它时是防挂死，不是判据线）。
#   M549：① 默认守门 30 → 60s（2× 最坏叠加）· 整体 120s 不变；
#        ② 超时 tag 带阶段名 `timeout@conn|r1|r2`（下次一眼知卡在哪段；不是合法拒绝，判据照旧计入 bad）。
CONN_TMO = float(os.environ.get("PX_PROBE_TMO", "60"))
TOTAL_TMO = float(os.environ.get("PX_PROBE_TOTAL", "120"))


async def one_guarded(i):
    try:
        await asyncio.wait_for(one(i), timeout=CONN_TMO)
    except asyncio.TimeoutError:
        r = rows[i]
        if r["tag"] == "ok":
            ph = ("conn" if r["t_conn"] is None else
                  "r1" if r["t_r1"] is None else
                  "r2")
            r["tag"] = "timeout@" + ph


async def main():
    try:
        await asyncio.wait_for(
            asyncio.gather(*(one_guarded(i) for i in range(N))), timeout=TOTAL_TMO)
    except asyncio.TimeoutError:
        for r in rows:
            if r["tag"] == "ok" and r["t_r2"] is None:
                r["tag"] = "timeout_total"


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
