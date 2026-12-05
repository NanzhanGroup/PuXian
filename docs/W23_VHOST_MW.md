# W23 · px_serve 的 vhost 分支与段1 中间件（CORS / 限流）并发回归

> 目标（T000900）：Windows 上的卡点清零。W19~W22 已证明「空闲 keep-alive 不占 worker」对
> **静态文件**（W19/W21）、**SSE**（W22 双阶段量具）、**路由分支**（W22 route）成立。
> 本轮补齐剩下的两条服务面分支：**vhost（Host 头路由）** 与 **段1 中间件（CORS 预检 / 内置限流）**。
> 判据纪律不变：正控 + `PX_EV_OFF=1` 负控 + **前提自证**（不是「返 200 就算绿」）。

## 1 为什么 vhost 是独立路径（不是 route 的复刻）

`px_http_dispatch`（runtime.c）的段1 里，vhost 命中 handler 后走的是**另一条拆段路径**：

| 阶段 | route（W22 已覆盖） | vhost（本轮） |
|---|---|---|
| 段1 登记 | `px_route_try_dispatch` → `px_pxserve_defer(kind=0)` | `px_vhost_resolve` 命中 handler → `px_pxserve_defer(kind=1)`（带 `vroot`） |
| 段2 完成 | `px_route_respond`（归一化 + 访问日志） | `kind=1` 且返回值非 null → `px_vhost_respond`（无访问日志 = 历史语义） |
| 段2 回退 | 无 | **返回值 null → `px_vhost_docroot_store(vroot)` + `px_http_dispatch(skip_pre=1)` 续管道**（跳过 CORS/限流/vhost 段1，直接 route + 静态） |

「NULL 回退续管道」这条**只有 vhost 有**，且 `skip_pre=1` 的重入语义（不重复计 CORS/限流）
是 W22 完全没碰过的代码。它一旦坏了，表现是「域名配了、请求也 200，但内容来自错的站点」——
**只判状态码的量具测不出来**，所以本轮量具必须断言 body。

## 2 量具

`probe/w23_mw_timing.py`（W20/W22 同口径的单线程 asyncio 探针，参数化 + 内容断言）：

- `N PORT PATH [--host H] [--method M] [--expect-status S] [--expect-body STR]`
- `[--header 'K: V']...`、`[--expect-header K]...`（响应头存在性）
- `--seq K --expect-seq "200x20,429x10"`：单连接顺序 K 次，校验状态码计数（限流精确性）
- 输出仍是 `N=.. ok=..` / `t_conn` / `t_r1` / `t_r2` 的 p50/p90/p99/max + `tags`（不符种类直方图）

**坑（本轮踩到，已写进脚本注释）**：`ok` 只在**状态码 + body + 期望头全对**时才计绿；
否则 `tags` 里给出 `status=…` / `body='…'` / `no_hdr:…`，防止「静默落到默认站点」被当绿。

## 3 vhost 判据（`tests/win32/run_w23_vhost.sh`）

探针 `probe/w23_pxserve_vhost.px`（端口 18097，默认 docroot `/work/w23_site_n`）：

| Host | 配置 | 期望 |
|---|---|---|
| `site.test` | docroot `/work/w23_site_a` | `SITE-A`（docroot 覆盖生效） |
| `h.test` | VM handler 返回 dict | `VHOST-HANDLER`（拆段 kind=1 → `px_vhost_respond`） |
| `n.test` | VM handler 返回 `null` | `SITE-N`（段2 回退 docroot + `skip_pre=1` 续管道） |
| `unknown.test` | 无匹配 | `SITE-N`（默认 docroot） |
| `stat.test` | handler 回显 `n.test` 的调用计数 | `n_calls=2` |

`stat.test` 是那条回退路径的**前提自证**：`n.test` 的 body 与 `unknown.test` 相同（都是默认
docroot），单看 body 分不清「回退续管道」与「压根没命中 vhost」。`n_calls=2`（探针每连接发
两波）证明 handler 真的被执行过 ⇒ 走的是「命中 handler → 返回 null → 回退」。

实测（2026-12-01，wine 8.0 / `localhost/wine-px:8.0`，日志 `W23_vhost.log`）：

| 场景 | 结果 |
|---|---|
| ① 前提自证 5 条 | 全部 ✓ |
| ② `h.test` 700 keep-alive | ok=700，t_r1 p50=103 / p99=253 ms |
| ③ `n.test` 700 keep-alive（NULL 回退） | ok=700，t_r1 p50=157 / p99=347 ms |
| ④ 负控 `PX_EV_OFF=1`：`h.test` | t_r1 p50=2862 ms（红）|
| ④ 负控 `PX_EV_OFF=1`：`n.test` | t_r1 p50=3480 ms（红）|

⇒ **vhost 两条分支（handler 拆段 / NULL 回退续管道）的空闲 keep-alive 均由事件循环释放 worker**；
负控同时证明量具与判据耦合（关掉事件循环后同一量具变红）。

## 4 段1 中间件判据（`tests/win32/run_w23_mw.sh`）

探针 `probe/w23_pxserve_mw.px`（`px_serve(port, "/work/w23_site", 10000, {rate_limit:{max,window_sec:60}})`，
端口与 `max` 由 env `W23_MW_PORT` / `W23_RATE_MAX` 注入）。

| 场景 | 判据 |
|---|---|
| ① CORS 正控（700 OPTIONS 预检） | 全部 204 **且带** `Access-Control-Allow-Origin`，t_r1 p99 < 1500ms |
| ② CORS 负控 `PX_EV_OFF=1` | ok=700 且 t_r1 p50 ≥ 2000ms |
| ③ 限流分支正控（700 GET，max 极大） | ok=700，p99 < 1500ms |
| ④ 限流分支负控 `PX_EV_OFF=1` | ok=700 且 p50 ≥ 2000ms |
| ⑤ 限流精确性（同 IP 单连接顺序 30 次，max=20/60s） | 严格 `200×20 + 429×10` |

⑤ 是「限流真的生效」的功能判据（M428 的教训：`window_sec` 越界时限流**静默不启用**，
6 次请求全 200 —— 只有计数判据能抓）。

实测（2026-12-01，wine 8.0，日志 `W23_mw.log`）：

| 场景 | 结果 |
|---|---|
| ① CORS 预检 700 OPTIONS | ok=700（204 + Allow-Origin），t_r1 p50=41 / p99=88 ms |
| ② CORS 负控 `PX_EV_OFF=1` | ok=700，t_r1 p50=2852 ms（红）|
| ③ 限流分支 700 GET（max 极大）| ok=700，t_r1 p50=146 / p99=392 ms |
| ④ 限流分支负控 `PX_EV_OFF=1` | ok=700，t_r1 p50=3004 ms（红）|
| ⑤ 限流精确性 max=20/60s 顺序 30 次 | `200×20 + 429×10`，SEQ PASS |

⇒ 段1 的两个同步短路分支（CORS 204 / 限流 429）之后，空闲 keep-alive 同样由事件循环释放 worker。
⑤ 的 30 次顺序请求耗时 27.1s（p50≈1002ms）恰好是 §5.1 那个缺陷的现场：每请求偶发 1 个 tick。

**脚本坑（本轮踩到，已修）**：两个场景复用同一端口时，`start_srv` 只 `podman rm -f` 同名容器
⇒ 旧容器仍占端口，新容器 bind 失败；而探针的 `READY` 打印在 `px_serve` 之前 ⇒ 就绪探测误判，
量到的是**旧配置**的服务（②④ 负控曾出现「没变红」的假绿/假红）。修法：起服务前清掉本脚本
所有容器 + 就绪条件改为「`READY` **且** `普贤应用服务器 docroot=` 行出现 **且** 容器仍在
Running」。这条已写进两个 W23 脚本。

## 5 本轮新发现的两个真缺陷（W24 候选，已复现、**未修**）

### 5.1 keep-alive 后续请求偶发 ~1×tick（1000ms）停顿

现象（`PX_EV_TICK_MS = 1000`）：同一条 keep-alive 连接上顺序发请求，绝大多数 1~5ms，
但**偶发** 900~1010ms 的单个请求延迟；一次连续 10 个请求里可能命中 1~4 个。

- 复现：`python3 tests/win32/probe/w23_seq_probe.py 18097 12`（先起 `w23_pxserve_vhost`）
- **Linux 原生同样复现**（不是 wine 特有）：native 构建 `w23_pxserve_vhost` 上实测
  `['2','1','1','1','581','2','2','2','995','2','2','998']`
- 影响：所有「p99 < N ms」判据都被它污染；700 档实测 p99 仍在 250~350ms（未越线），
  但它正是 W22 里「同配置两次跑数字不一样」的最可能噪声源 ⇒ **W24 必须先修它，再谈更严的阈值**。
- 待验假设（下一轮按序排除）：① `px_pxserve_idle_after_resp` 的
  `px_fd_readable_now`（poll）与 `epoll_ctl ADD`（EPOLLET）之间的窗口是否丢了边沿；
  ② 事件循环线程被谁短暂占住（如 `px_pool_push_bounded` 的有界入队等待、GC 协作式安全点）；
  ③ 阻塞 fd 上 `SO_RCVTIMEO` 的续读路径是否被误走一次（1s 正好是 recv 超时量级）。

### 5.2 HTTP/1.1 流水线（pipelining）的第二个请求被静默丢弃

现象：一个 `send` 里连发两个请求（RFC 9112 允许），第一个正常应答，**第二个永不应答**
（客户端 6s 超时）。Windows（wine）与 **Linux 原生都复现**，与 W23 分支无关（静态/vhost 同样）。

- 复现：`python3 tests/win32/probe/w23_pipeline_probe.py`（一次 send 两个请求 → `pipe r2` 超时）
- 机理初判：读头循环把内核里「第一个请求 + 后续字节」一起读进 `buf`，只解析第一个请求，
  **剩余字节随 worker 栈丢弃**；随后 `px_pxserve_inflight_data` 的 poll 看不到内核数据（已被读走）
  ⇒ 交 IDLE 等新数据 ⇒ 第二个请求永久悬挂（直到 15s 空闲超时关闭）。
  WS 轨有同类修复（M288 用 `px_conn_pushback` 把首帧交还连接），HTTP/1.1 轨**没有**。
- 影响：走流水线的代理/客户端（部分 CDN、HTTP 客户端库的 pipelining 模式）会看到请求超时；
  也可能与 5.1 的偶发停顿同源（都在「读头后剩余字节」这一带）。

> 纪律注记：本轮 W23 判据**没有**把这两条掩盖过去：判据只声明「分支由事件循环释放 worker」，
> 且 p99 阈值为 1500ms（远大于 1 个 tick），文档同时把 5.1/5.2 列为已知缺陷交下一轮。

## 6 回归与门

- `tests/win32/run_all.sh` 追加 ⑪ `run_w23_vhost.sh`、⑫ `run_w23_mw.sh`。
- 全量 `run_all.sh` 实测（`W23_run_all.log`）：①~⑫ 中 **⑪ W23-VHOST PASSED / ⑫ W23-MW PASSED**，
  ①~⑩ 与 W22 基线一致（W12/W18/W19/W20/W21/W22-TLS/W22-ROUTE 全 PASSED）。
  **唯一 FAIL 是 ③ W14 协作式安全点的 Windows 负控一次采样 `gc_ms=1`（期望 ≥4000）**：
  该负控依赖「这一次 GC 真的发生了长时间暂停」，采样不到就塌成 1ms ⇒ 判 FAIL（假红）。
  单独重跑 `w14_coop_check.sh --win` 得 `gc_ms 正控=21 / 负控=5000` **PASS**（`W23_w14_retry.log`）。
  ⇒ 与本轮改动无关（本轮未动 `runtime/*.c`）；已列为 W24 的小项：负控应自证「本轮 GC 真跑了」
  （如比较 GC 次数/暂停次数），而不是只看耗时。
- Linux 回归（hello / concurrent / p4_http_server，用 build+run）：**rc=0**（`W23_linux_regress.log`）。
- 日志：`/data/app/ws/data/autodrive/puxian-win/W23_vhost.log`、`W23_mw.log`、
  `W23_linux_regress.log`、`W23_run_all.log`、`W23_w14_retry.log`。
