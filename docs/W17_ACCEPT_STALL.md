# W17 · Windows 侧 HTTP 突发接入：从「接受不了」到「处理不过来」

> 状态：**已定位 + 已修（wine 8.0 下 500 突发全绿）**（2026-12-01）
> 结论一句话：W15 里那 32~34 条丢连接**不是** accept 侧收不进来（那是第二个独立缺陷，W17-a 已修），
> 而是 **wine 下 fserve worker 池规模超过临界点后单条 job 成本暴涨 400 倍**（W17-b）。
> Linux 侧无此问题（同一用例 job 均值 0.8ms、并发峰值 22），修法按平台分叉。

---

## 1 判据与工具

| 工具 | 作用 |
|---|---|
| `tests/win32/probe/w15_keepalive_server.px` | 500 条 keep-alive，每条两次请求（W15 原口径） |
| `tests/win32/probe/w15_load.py` | W15 口径：ok 必须 == N |
| `tests/win32/probe/w17_timing.py` | **新**：分段计时（connect / r1 / r2 的 p50·p90·p99·max）+ 失败明细 |
| `PX_SERVE_DIAG=1` | 服务端每秒一行分段计数（accept 侧 + worker 侧 + 队列水位） |

服务端计数含义（`g_w17_*`）：

```
accepted    accept() 已返回的连接数          started  worker 取走的 job 数（含 keep-alive 续处理）
qmax        队列高水位                       wait_ms  job 在队列里等待的累计/峰值 ms
acc_ms      accept 返回间隔累计/峰值         job_ms   worker 单条 job 的累计/峰值 ms
poll_to/poll_rdy  poll 超时次数 / 报可读次数  inflight_max 同时占用 worker 的 job 峰值
```

判据：`accepted < N` ⇒ 瓶颈在 accept 侧；`job_ms` 暴涨 ⇒ 瓶颈在 worker 侧。

## 2 W17-a：accept 侧 —— 真缺陷，已修（`px_io_accept` 排空模式）

分段计数第一版就给出了硬证据（500 突发，wine，旧代码）：

```
accepted=501  poll_rdy=147  acc_ms_max=16799ms   ← 每个连接一次 poll，poll 单次约 6ms（WSAPoll 走 wineserver）
```

拆开看有三处叠加：

1. **`poll()` 在 wine 上对 listen socket 有假阴性**：poll 超时返回 0（100ms 一个挡位）时，
   内核完成队列里其实已经有连接（兜底探测可拿到）。只信 poll ⇒ accept 循环空转挡位。
2. **一连接一次 poll**：poll 调用次数 = 连接数，wine 下每次约 6ms ⇒ 接入吞吐被钉在 ~160/s。
3. **队满唤醒广播**：`fserve_push` 等空位与 worker 等 job 共用 `g_fserve_cond`，worker 每取走
   一条 job 就 `broadcast` ⇒ 一次要叫醒 256 个线程。

修法（`runtime/runtime.c`）：

- `px_io_accept` 在 Windows 侧改「**一次 poll 唤醒 + 连续 accept 到 EAGAIN**」（`PX_ACCEPT_DRAIN`，
  默认开；=0 回旧行为做负控），poll 次数从「每连接一次」降到「每轮突发一次」；
- poll 超时后做**一次非阻塞探测**（`PX_ACCEPT_PROBE`，Windows 默认开 / Linux 默认关）；
- 生产者等空位改用独立 `pcond`，且只在真有生产者阻塞时 `signal`（O(1)，消灭唤醒风暴）。

修后同一用例（500 突发）：

```
accepted=501  poll_rdy=22~147   t_conn max 46ms（客户端侧）   ← accept 侧不再是瓶颈
```

## 3 W17-b：worker 侧 —— 池规模悬崖（这才是 34 条丢连接的根因）

accept 侧修好后，`accepted` 已经是 501/500，客户端 500 条全部 connect 成功，**但仍有 34 条
30s 拿不到第一个响应**。于是给 worker 单条 job 加计时（`job_ms`），扫池规模：

| `PX_SERVE_WORKERS` | w15_load.py 500 | w17_timing.py 500 | job 均值 | job 峰值 | inflight 峰值 | 全程 |
|---|---|---|---|---|---|---|
| **64** | **500 ok** | **500 ok** | **1.8 ms** | 57 ms | 64 | 3.5 s |
| 128 | 500 ok | 500 ok | 515 ms | 3213 ms | 128 | 4.6 s |
| 192 | 500 ok | 500 ok | 523 ms | 3617 ms | 192 | 4.2 s |
| 256（原默认） | **466 ok / 34 timeout** | **465 ok / 35 timeout** | 751 ms | 4062 ms | 256 | 25 s |
| Linux 默认 256 | 500 ok | 500 ok | 0.8 ms | 31 ms | 22 | 3.5 s |

同时段的宿主机采样：`us 3.3% / sy 6.0% / idle 63% / st 24%`，进程 72% CPU —— **CPU 全程空闲**，
说明那 751ms 不是算力，是**等 wineserver**（每次 socket 系统调用一次往返，线程越多排队越长）。
256 个线程同时压 wineserver ⇒ 单次往返从 µs 级劣化到数百 ms ⇒ 尾部连接在客户端 30s 预算内排不到。

排除项（都不成立时才落到「池规模」）：

| 实验 | 结果 | 排除了什么 |
|---|---|---|
| `PX_GC_TRIGGER_BYTES=0 PX_GC_MAX_INTERVAL_MS=0 PX_GC_THRESHOLD=1e8` | 465/500（不变） | **不是 GC 停止世界** |
| 队列容量 `FSERVE_QUEUE_CAP=16384`，qmax 仅 249 | 不排队 | **不是派发队列满** |
| backlog 1024（W16） | 466/500（不变） | 不是 listen 完成队列深度 |
| Linux 同池 256 | job 0.8ms | 不是引擎算法，是平台系统调用代价 |

### 修法

`FSERVE_DEFAULT_WORKERS_PLATFORM`：`_WIN32` 下默认 **64**，其它平台沿用 256；
`PX_SERVE_WORKERS` 仍可覆盖（负控用）。选 64 而不是 192 的理由：64 已全绿且 job 均值
比 128/192 好两个数量级（1.8ms vs 515ms），留足余量。

## 4 正控 / 负控（同一二进制，只改环境变量）

```
正控（默认，Windows 池 64）：
  w15_load.py 500  → N=500 elapsed=24.6s {'ok': 500}
  w17_timing.py 500→ ok=500 bad=0  t_conn max 46ms  t_r2 p90 383ms

负控（PX_SERVE_WORKERS=256，回到旧默认）：
  w15_load.py 500  → N=500 elapsed=25.4s {'ok': 466, 'err:timeout': 34}   ← 必须变红：红

Linux 回归（默认 256，不受本次改动影响）：
  w17_timing.py 500→ ok=500 bad=0  job 均值 0.8ms
```

## 5 残余（下一轮，别当已完成）

1. **r1 延迟 ~3.1s**：池 64 时 500 条的首响应全部集中在 ~3.1s 到达（p50 3079ms），
   总量仍是 4s 内完成。属「排队形态」问题，不影响正确性，但值得查（疑似 accept 排空批次
   与 worker 起跑的对齐）。
2. **700 突发仍红**：默认池下 700 → 576 ok / 124 timeout（W15 记录是 468/232，已改善但仍不绿）。
   嫌疑指向 `PX_EP_MAX_ITEM=256`（`runtime/win32/shim/win32_compat.c`，WSAPoll 模拟单实例 fd 上限）：
   空闲 keep-alive 连接登记超过 256 后拿不到事件 ⇒ 第二条请求等不到唤醒。
   下一步：把该项改成堆分配的分片 WSAPoll（或按连接数动态扩容），判据 700 全绿 + 负控（改回 256）变红。
3. **真机复核**：以上全部是 wine 8.0 数字。真 Windows 的 socket 不走 wineserver，池规模悬崖
   很可能不复现（但 64 也不会更差）；真机验收按用户要求再做。

## 6 复现

```bash
./tools/px build --target x86_64-windows tests/win32/probe/w15_keepalive_server.px
podman run -d --name w17srv --network host --entrypoint wine -e WINEDEBUG=-all -e LANG=C.UTF-8 \
  -e PX_SERVE_DIAG=1 -v $PWD/tests/win32/probe/build:/work --workdir /work \
  localhost/wine-px:8.0 w15_keepalive_server.exe
python3 tests/win32/probe/w17_timing.py 500
podman logs w17srv | grep '^\[w17\]' | tail -1     # 分段计数
# 负控：容器加 -e PX_SERVE_WORKERS=256 / -e PX_ACCEPT_DRAIN=0
```
