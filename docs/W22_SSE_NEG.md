# W22 · SSE 负控两簇的定位：不是环境噪声，是量具测错了对象

> 注（2026-12-08）：`PuXianForWin` 仓库已归档（Archived），代码与 Windows 发行包一并并入 `NanzhanGroup/PuXian` main；本文为当时记录，仓库路径一律以 `docs/WIN_CROSS_ENV.md` 为准。

日期：2026-12-01 ｜ 前置：W21（服务面其它 kind 首次事件化 + accepted socket 非阻塞缺陷）
仓库：`PuXianForWin` ｜ 环境：podman + wine 8.0（`localhost/wine-px:8.0`）

---

## 1 问题

W21 §5.1 记录：SSE 300 长连接的 `PX_EV_OFF=1` 负控**不稳定** —— 同一构建、同一脚本，
`t_first` p50 实测两簇：6117ms（红，符合预期）/ 150~298ms（绿，等于正控）。
当时按「负控不稳定就不进 gate」降级为只记录。W22 首要任务就是把这簇说清楚。

## 2 结论（先说）

**两簇不是服务端的时序抖动，而是旧量具的盲区**：

M95-S4 之后，SSE 的 VM handler 被**协程化**（`sse_conn_worker` 段1 发完响应头就
`px_coro_spawn_ex` 并释放 fserve worker）。首帧由**协程线程**写出，而「空闲长连接占不占
worker」发生在**段2**（`sse_handler_done` → `fserve_push` → 重入 → `sse_conn_hold`）。
所以：

- **协程簇（绿）**：首帧全部在协程线程里秒发 ⇒ `t_first` 150~298ms，负控照样绿。
  池其实已被段2 的阻塞 hold 占满（诊断 `inflight_max=64`、`HOLD-BLOCK-EXIT cost≈5920ms`）。
- **同步簇（红）**：handler 走逃生舱同步直调（`hvm=0`）⇒ 首帧在 worker 内、hold 之前
  也要占 worker ⇒ 236 条后续连接排队 6s ⇒ `t_first` 6117ms。

一句话：**`t_first` 测的是「首帧」，而判据要的是「worker 是否被空闲长连接占住」；
协程化把这两件事解耦了。** 换成正确的量具后，负控同构建 **3/3 稳定红**，正控 **2/2 稳定绿**。

## 3 诊断证据（PX_SSE_DIAG=1，300 连接 / hold 6s / PX_EV_OFF=1）

```
[sse-dbg] STAGE1 fd=816 htype=8 hvm=1 vm_entry=... fn=... coro_spawn=...
[sse-dbg] HOLD-ENTER fd=676 tls=0 nonblock=0 ev_epfd=-1
[sse-dbg] HOLD-BLOCK-EXIT fd=472 cost=5919ms reads=0 closed=0
[sse-dbg] HOLD-BLOCK-EXIT fd=728 cost=4ms    reads=0 closed=0
[w17] ... inflight_max=64 ... wait_ms_max=166 job_ms_max=135
```

逐条读数：

- `hvm=1`：handler 全部走协程路径 ⇒ 首帧与 worker 解耦（盲区来源）。
- `nonblock=0`：进入 hold 时 fd **是阻塞的**，W21 的 `px_io_accepted_blocking` 覆盖到了 SSE。
- `ev_epfd=-1`：`PX_EV_OFF=1` 生效，事件循环未创建 ⇒ 正确走原阻塞保持路径。
- `cost≈5920ms` 的一批 = 真阻塞 hold 6s（池被占住）；`cost=4~28ms` 的一批是客户端
  hold 到期 `close()` 后服务端 `read` 立刻见 EOF（`reads=0`）⇒ **不是 hold 失效**，
  而是它们排到 worker 时对端已经关了。`inflight_max=64` = 池满，与上述一致。

> 探针本身也有一个坑（本轮踩到）：`w22_sse_hold_probe.py` 第一版把 `t_probe` 写成
> `main()` 局部变量，模块级打印时 `NameError`（探针崩了但 asyncio 已跑完，数据其实全在）。

## 4 新量具：`tests/win32/probe/w22_sse_hold_probe.py`

两阶段（**测「保持期新连接的首帧」而不是「首发连接的首帧」**）：

1. 建立 N 条 SSE 连接，读到首帧后**保持 HOLD 秒**（占住服务端连接）；
2. 前 min(N,64) 条首帧完成 + 0.5s（让段2 把 worker 占住）后，再发 1 条 probe 连接，
   测它的首帧时延 `t_probe`。

判读：
- 正控（事件循环接管空闲连接）：worker 已释放 ⇒ `t_probe` < 500ms；
- 负控（`PX_EV_OFF=1`，阻塞保持）：池 64 被空闲长连接占满 ⇒ probe 连段1（读请求头）
  都拿不到 worker ⇒ `t_probe` ≥ 剩余 hold 秒数（脚本 HOLD=20 ＞ TMO=8）⇒ **timeout**。

## 5 A/B 结果（N=200，HOLD=20s，TMO=8s）

| 条件 | 轮次 | t_first p50 | **t_probe** | 判读 |
|---|---|---|---|---|
| `PX_EV_OFF=1` | 1 | 119ms | **timeout** | 红 ✓ |
| `PX_EV_OFF=1` | 2 | 125ms | **timeout** | 红 ✓ |
| `PX_EV_OFF=1` | 3 | 182ms | **timeout** | 红 ✓ |
| 正控 | 1 | 143ms | **3ms** | 绿 ✓ |
| 正控 | 2 | 143ms | **8ms** | 绿 ✓ |

（`t_first` 在两列几乎一样 —— 这就是 W21 旧量具看不出差异的直接证明。）

## 6 gate 变更

`tests/win32/run_w21_kinds.sh` ④：SSE 负控从「仅记录」升级为**断言**：

- ④ sse 正控（新量具）：`t_probe` < 500ms，否则失败；
- ⑤ sse 负控（新量具，`PX_EV_OFF=1`）：`t_probe` 必须 `timeout` 或 ≥ 2000ms。

旧量具（`w21_sse_timing.py`）保留在 ③，作为「首帧时延」的历史口径。

## 7 TLS 长连接 A/B（下一步第 2 项）

`w22_tls_pxserve.px`（`tls_server` + `px_serve` 18095 over TLS），客户端 `w22_tls_timing.py`
（W20 口径 + `ssl` 自签 verify 关），N=100 keep-alive：

| 条件 | ok | t_conn p50 | t_r1 p50 | t_r1 p99 | t_r2 p50 |
|---|---|---|---|---|---|
| 正控（第1轮） | 100/100 | 781ms | 68ms | 716ms | 91ms |
| 正控（第2轮） | 100/100 | 844ms | 87ms | 437ms | 142ms |
| `PX_EV_OFF=1`（第1轮） | 100/100 | **3346ms** | 68ms | 421ms | 5ms |
| `PX_EV_OFF=1`（第2轮） | 100/100 | **3431ms** | — | — | — |

判据脚本：`tests/win32/run_w22_tls.sh`（正控 t_conn p50 < 2000ms；负控 ≥ max(2000ms, 1.5×正控)）。

判读：TLS keep-alive 的空闲连接在正控下交还 IDLE（worker 释放）⇒ 新连接 TLS 握手
p50 781ms；负控下 worker 被空闲 TLS 连接占住 ⇒ 新连接（握手都开始不了）排队到
**3346ms（4.3×）**。即 **TLS 的 keep-alive 事件化在 Windows 上生效**，与明文同族。
（注：t_r1 两列相同，因为已建连接的请求本来就在自己的 worker 里处理；判据取 t_conn。）

## 8 `px_serve` 的 route 分支（stage=1/2 拆段）回归

W21 的 px_serve 用例只打静态文件；本条覆盖「路由命中 → VM handler 协程化 →
完成回调投回续处理」这条拆段路径（`w22_pxserve_route.px`，18096，`/api/fast`）。

| 条件 | 轮次 | ok | t_r1 p50 | t_r1 p99 | t_r2 p50 |
|---|---|---|---|---|---|
| 正控 | 1 | 700/700 | 122ms | 256ms | 193ms |
| 正控 | 2 | 700/700 | 94ms | 214ms | 182ms |
| `PX_EV_OFF=1` | 1 | 700/700 | **2835ms** | 3625ms | 43ms |

结论：route 分支与静态文件同族 —— 正控 700 全绿（p99 ≤ 256ms），负控退回 2.8s。
判据脚本：`tests/win32/run_w22_route.sh`（正控 ok=700 且 p99<1500ms；负控 p50≥2000ms）。

## 9 未做 / 后续

- 真机验收包 0.3.1 重建（见 §10）。
- vhost / 中间件（rate_limit / CORS）配置分支尚未单列压测（route 与静态已覆盖主路径）。

## 10 真机验收包 0.3.1

`dist/PuXianWin-0.3.0` 早于 W21（accepted socket 非阻塞修复）⇒ 用
`tools/win32/make_wintool_pkg.sh --ver 0.3.1` 重打（含 W19/W20/W21/W22 的运行时对象），
并在 wine 里冒烟 doctor / build hello.px / run（日志 `W22_pkg031_smoke.log`）。**未发用户，等开口。**
