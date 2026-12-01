#!/usr/bin/env python3
# W23 计时探针：px_serve 的 vhost / 中间件分支（CORS 预检 204、内置限流 429、vhost handler 拆段）
#   —— keep-alive 并发 A/B（正控 vs PX_EV_OFF=1 负控）。
# 口径与 w20_async_timing.py 一致（单线程 asyncio；N 条连接，r1 全部发完后 T0+3s 齐发 r2），
# 只是把「请求」参数化，并**校验状态码/响应体/响应头**（W20 只判 200）。
#   为什么必须校验内容：vhost 分支的价值就在「Host 头路由到不同 docroot/handler」与
#   「回退续管道」——只判 200 会把「静默落到默认站点」当成绿（M31 的历史坑）。
#
# 用法：
#   w23_mw_timing.py N PORT PATH [--host H] [--method M] [--expect-status 200]
#                    [--expect-body STR] [--header 'K: V']... [--expect-header K]...
#   w23_mw_timing.py --seq K PORT PATH ... --expect-seq "200x20,429x10"   # 单连接顺序 K 次
#
# 输出：N=.. ok=.. bad=.. / t_conn / t_r1 / t_r2（p50/p90/p99/max）/ tags
# 退出码：0 全绿 / 1 有连接不符 / 2 参数错
import asyncio, sys, time, argparse
from collections import Counter

ap = argparse.ArgumentParser()
ap.add_argument("n", type=int)                 # 连接数（seq 模式下忽略）
ap.add_argument("port", type=int)
ap.add_argument("path", nargs="?", default="/")
ap.add_argument("--host", default="x")
ap.add_argument("--method", default="GET")
ap.add_argument("--expect-status", type=int, default=200)
ap.add_argument("--expect-body", default=None)
ap.add_argument("--header", action="append", default=[])
ap.add_argument("--expect-header", action="append", default=[])
ap.add_argument("--seq", type=int, default=0)
ap.add_argument("--expect-seq", default=None)   # "200x20,429x10"
ap.add_argument("--no-retry", action="store_true")  # W29：关闭连接级重试（排查用）
args = ap.parse_args()

HOST, PORT, PATH = "127.0.0.1", args.port, args.path


def build_req():
    lines = ["%s %s HTTP/1.1" % (args.method, PATH), "Host: " + args.host]
    for h in args.header:
        lines.append(h)
    lines += ["Connection: keep-alive", ""]
    return ("\r\n".join(lines) + "\r\n").encode()


REQ = build_req()


async def read_resp(reader):
    line = await reader.readline()
    if not line:
        return None, "closed"
    parts = line.split()
    if len(parts) < 2:
        return None, "bad_status_line"
    try:
        status = int(parts[1])
    except ValueError:
        return None, "bad_status_line"
    hdrs = {}
    cl = 0
    chunked = False
    while True:
        line = await reader.readline()
        if not line:
            return None, "closed"
        if line in (b"\r\n", b"\n"):
            break
        k, _, v = line.partition(b":")
        k = k.strip().lower().decode("latin-1")   # 键统一为 str（check 里按 str 查）
        val = v.strip()
        hdrs[k] = val.decode("latin-1")
        if k == "content-length":
            try:
                cl = int(val)
            except ValueError:
                cl = 0
        elif k == "transfer-encoding" and b"chunked" in val.lower():
            chunked = True
    body = b""
    if chunked:
        while True:
            line = await reader.readline()
            if not line:
                return None, "closed"
            n = int(line.strip() or b"0", 16)
            if n == 0:
                await reader.readline()
                break
            body += await reader.readexactly(n)
            await reader.readline()
    elif cl > 0:
        body += await reader.readexactly(cl)
    return (status, hdrs, body), "r_ok"


def check(status, hdrs, body):
    """返回 None（符合）或失败标签。"""
    if status != args.expect_status:
        return "status=%d" % status
    if args.expect_body is not None:
        got = body.decode("utf-8", "replace")
        if got != args.expect_body:
            return "body=%r" % got[:40]
    for k in args.expect_header:
        if k.lower() not in hdrs:
            return "no_hdr:" + k
    return None


if args.seq:
    async def seq_main():
        reader, writer = await asyncio.open_connection(HOST, PORT)
        counts = Counter()
        bad = []
        t_first = None
        lats = []
        t0 = time.time()
        for i in range(args.seq):
            writer.write(REQ)
            t = time.time()
            r, tag = await read_resp(reader)
            lats.append((time.time() - t) * 1000.0)
            if t_first is None:
                t_first = lats[-1]
            if r is None:
                bad.append((i, tag))
                counts[tag] += 1
                continue
            status, hdrs, body = r
            counts[str(status)] += 1
            # 顺序模式通常混合状态码（200/429）⇒ 状态由 --expect-seq 校验，
            # 这里只校验显式给出的 body/header 期望（未给出则跳过）。
            e = None
            if args.expect_seq is None or args.expect_body is not None or args.expect_header:
                e = check(status, hdrs, body)
            if e:
                bad.append((i + 1, e))
        writer.close()
        return counts, bad, t_first, (time.time() - t0), lats

    counts, bad, t_first, el, lats = asyncio.run(seq_main())
    got = ",".join("%sx%d" % (k, v) for k, v in sorted(counts.items()))
    print("seq n=%d elapsed=%.1fs first=%.0fms counts=%s" % (args.seq, el, t_first or -1, got))
    lats_s = sorted(lats)
    print("seq t p50=%.0fms p90=%.0fms max=%.0fms" % (
        lats_s[len(lats_s) // 2], lats_s[int(len(lats_s) * 0.9)], lats_s[-1]))
    okflag = True
    if args.expect_seq:
        want = Counter()
        for part in args.expect_seq.split(","):
            k, _, n = part.partition("x")
            want[k] = int(n)
        # 只比较 200/429 这类数字键；异常标签另计
        num = Counter({k: v for k, v in counts.items() if k.isdigit()})
        if num != want:
            print("   ✗ 期望 counts=%s 实收 %s" % (args.expect_seq, got))
            okflag = False
    if bad:
        print("   ✗ 不符 %d 条，前 5：%s" % (len(bad), bad[:5]))
        okflag = False
    print("SEQ %s" % ("PASS" if okflag else "FAIL"))
    sys.exit(0 if okflag else 1)

T0 = time.time()
rows = [{"i": i, "t_conn": None, "t_r1": None, "t_r2": None, "tag": "ok"} for i in range(args.n)]


# W29：连接级重试 —— 只重试「**一条请求都还没成功**」的连接失败（建连被拒/建连后立刻被重置）。
#   为什么：700 条连接同时 open 会在 wineserver 单线程下打爆 listen backlog，wine 侧 accept 跟不上
#   就 RST 一部分连接（实测 ok=592~698/700），这与「服务是否正确/事件循环是否释放 worker」无关，
#   却让整次采样「少成功」而不可判（W28 ⑪ / W29 ×）。重试的是一条**新连接**，不伪造任何成功响应。
#   明确**不重试**的：
#     · r2（3s idle 后的 keep-alive 第二请求）失败 —— 「空闲连接被服务端提前关掉」是正确性问题，
#       重试会把它掩盖掉；
#     · 状态码/body/header 不符 —— 真回归，重试只会用更长的时间重复同一个错误。
RETRYABLE = ("closed", "err:ConnectionResetError", "err:ConnectionAbortedError",
             "err:BrokenPipeError", "err:ConnectionRefusedError", "err:OSError",
             "err:TimeoutError")
ATTEMPTS = 1 if args.no_retry else 3


async def one(i):
    row = rows[i]
    for attempt in range(ATTEMPTS):
        row["t_conn"] = row["t_r1"] = row["t_r2"] = None
        row["tag"] = "ok"
        retry = False
        writer = None
        try:
            t = time.time()
            reader, writer = await asyncio.open_connection(HOST, PORT)
            row["t_conn"] = (time.time() - t) * 1000.0
            for ph in ("t_r1", "t_r2"):
                if ph == "t_r2":
                    await asyncio.sleep(max(0.0, T0 + 3.0 - time.time()))
                t = time.time()
                writer.write(REQ)
                r, tag = await read_resp(reader)
                row[ph] = (time.time() - t) * 1000.0
                if r is None:
                    row["tag"] = tag
                    # 只有 r1（新连接上的第一条请求）的连接级失败才重试
                    retry = (ph == "t_r1" and tag in RETRYABLE)
                    break
                e = check(*r)
                if e:
                    row["tag"] = e
                    break
            writer.close()
        except Exception as e:
            row["tag"] = "err:" + type(e).__name__
            retry = row["tag"] in RETRYABLE
        finally:
            if writer is not None:
                try:
                    writer.close()
                except Exception:
                    pass
        if not retry or attempt == ATTEMPTS - 1:
            if attempt:
                row["tries"] = attempt + 1      # 重试过的行：最后是成功还是失败由 tag 决定
            return
        await asyncio.sleep(0.2)


async def main():
    # Python 3.9：gather() 必须在循环内创建（wait_for 的 future 要属于同一 loop）
    await asyncio.wait_for(asyncio.gather(*(one(i) for i in range(args.n))), 180)


asyncio.run(main())


def pct(v, p):
    v = sorted(v)
    if not v:
        return "\u2014"
    k = min(len(v) - 1, int(len(v) * p / 100.0))
    return "%.0f" % v[k]


ok = [r for r in rows if r["tag"] == "ok"]
bad = [r for r in rows if r["tag"] != "ok"]
print("N=%d elapsed=%.1fs ok=%d bad=%d" % (args.n, time.time() - T0, len(ok), len(bad)))
for k in ("t_conn", "t_r1", "t_r2"):
    v = [r[k] for r in rows if r[k] is not None]
    print("%-7s n=%d p50=%s p90=%s p99=%s max=%s" % (k, len(v), pct(v, 50), pct(v, 90), pct(v, 99), pct(v, 100)))
print("tags:", dict(Counter(r["tag"] for r in rows)))
rtr = [r for r in rows if r.get("tries")]
if rtr:
    okr = sum(1 for r in rtr if r["tag"] == "ok")
    print("conn_retried=%d（重试后成功 %d / 仍失败 %d；r2/内容不符不重试）" % (len(rtr), okr, len(rtr) - okr))
sys.exit(0 if not bad else 1)
