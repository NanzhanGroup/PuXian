# IOCP 改造设计稿（W09）

> 结论先说：**本轮不改。** 现在 Windows 服务面靠「WSAPoll 模拟 epoll」已经真跑通
> （`p4_http_server` 全绿、`w08_afunix` 全绿、TCP 双向收发实测通过）。
> IOCP 是**上限更高但代价也高一个量级**的路线，本文给出：为什么不能直接换、
> 三档方案对比、推荐方案的分阶段落地、判据纪律，以及**今天在 wine 上实测到的
> IOCP 缺口**（这条决定了它不能在本环境闭环验收）。
>
> 文档状态：设计完成，**未立项**（对应 `docs/PORTING_WINDOWS.md` §4 的 P2，1–2 个月量级）。

---

## 1 现状：runtime 的事件模型是「水平触发 + 轮询」

| 事实 | 位置 | 数量 |
|---|---|---|
| `poll(` 调用点 | `runtime.c` 34 / `runtime_h3.c` 4 / `runtime_quic.c` 7 / `runtime_ws.c` 3 | **48** |
| `epoll_*` 调用点 | `runtime.c` | **25** |
| accept 循环（`px_io_accept`） | `runtime.c` | **8** 处 |
| 用户面 `poll(fds, n, timeout)` | `runtime.c`（`bi_poll`） | 暴露给 `.px` |

典型形状（`px_io_accept`，M376 修过）：

```c
for (;;) {
    struct pollfd p = { .fd = fd, .events = POLLIN };
    int pr = poll(&p, 1, 100);          // ← LT：可读就一直可读
    if (pr < 0) { if (errno == EINTR && !g_px_stop) continue; return -1; }
    int r = accept(fd, sa, sl);
    ...
}
```

**要点**：这一整套代码的语义是「**问一次，内核告诉我现在谁就绪**」，可以反复问、
漏掉一次不要紧（下次还在）。IOCP 的语义是「**你投递一次，我完成一次，完成包取走
就没了**」——这是两套模型，不是在同一个名字下换个实现。

## 2 为什么不能「直接把 epoll_* 换成 IOCP」

1. **语义错位**：LT 允许「这次不处理，下次还能看到」；完成端口**取走即消费**。
   直接替换 ⇒ 取到完成包但调用方这一轮没准备好（比如它只看一部分 fd）就会**丢事件**，
   表现为「连接偶尔永远不再被处理」（最难查的一类 bug）。
2. **读语义错位**：IOCP 的读是「你给缓冲区，我填满/填一部分再告诉你」。
   而 runtime 大量地方是「先 poll 看可读 → 再 recv」。用 IOCP 就必须**提前投递读**，
   于是每个连接都要常驻一个读缓冲（read-ahead），并且要处理「已收到但上层还没要」的背压。
3. **取消/关闭语义**：POSIX `close(fd)` 后 epoll 自动摘除；IOCP 下必须先
   `CancelIoEx` 再关句柄，且完成包仍会到达（`ERROR_OPERATION_ABORTED`），
   必须能认出这类包并忽略 —— 否则 fd 复用会串数据。
4. **调用点太多**：48 个 `poll` + 25 个 `epoll` + 8 个 accept 循环，
   一次性改会同时动 HTTP/1.1、HTTP/2、HTTP/3、WS、SSE、QUIC、用户面 `poll`。
   `docs/PORTING_WINDOWS.md` §4 的原则就是「每阶段必须能独立交付、能被机器判据守住」。

## 3 三档方案

| 档 | 做法 | 优点 | 代价 | 结论 |
|---|---|---|---|---|
| **A** | 保持现状：`epoll` → WSAPoll 模拟（LT） | 零改动、已在 wine 上验证、语义与 Linux 同形 | 每次 `epoll_wait` 都是 **O(n) 重扫**；万级连接 CPU 会先撞墙；单实例 fd ≤256（`WSAPoll` 上限） | **当前默认**，够用到「单进程数百连接」 |
| **B（推荐）** | **IOCP 适配层**：新增 `px_iocp_*`，在**垫片内部**把完成语义还原成 LT（每 fd 常驻读缓冲 + 就绪位图），`epoll_*` 对外语义不变 | 调用点零改动；能突破 256 fd 与 O(n) 重扫；失败可一键退回 A | 需要一个「完成包 → 就绪位」的转换层（约 800–1500 行）；缓冲区内存要记账 | 立项后按 §4 分三步走 |
| **C** | 把 runtime 改成完成驱动（重写 serve 循环） | 理论最优（零拷贝、真异步） | 动 48+25+8 个调用点，**跨平台语义分叉**（Linux 用 epoll、Windows 用 IOCP，两套行为要各自守判据） | **不建议**（等于把一条正确路线拆成两条要对拍的路线，`PORTING_WINDOWS` §7 明确禁止） |

## 4 推荐方案（B）的分阶段落地

> 原则：**对外语义不变、每阶段自带判据、任何阶段失败都能退回 A**。

### 阶段 B1 · 完成端口骨架（不改任何调用点）

- 新增 `runtime/win32/iocp.h` / `iocp.c`：`px_iocp_init/epoll_backend_ready`
- 只做「一个线程一个完成端口」+ `GetQueuedCompletionStatus` 抽包
- 判据：`tests/win32/iocp_probe.c` 全绿（wine 8.0 已可全绿，见 §6）

### 阶段 B2 · 就绪位图（把完成包翻译成 LT）

- 每 fd：`read_buf[64K]` + `read_len/read_off` + `ready_events` 位
- `epoll_wait` 实现改为：先查位图 → 没有就 `GetQueuedCompletionStatus(timeout)`
  → 收到包就置位、补充投递 → 再查位图
- **关键约束**：`EPOLLIN` 只要「缓冲区非空」就持续置位（真正的 LT）；
  上层 `recv` 先把缓冲区吃空，才重新投递 `WSARecv`
- 判据：
  - 正控：`p4_http_server` 全部断言 + `w08_afunix` 7 条
  - 负控 ①：把「缓冲区非空 ⟹ EPOLLIN」改成「一次性置位」⇒ 长连接稳定性用例必须红
  - 负控 ②：去掉 `CancelIoEx` ⇒ 端口复用压测必须红（串包/错包）

### 阶段 B3 · 接入 listen/accept 与 TLS

- `AcceptEx` 预投递（每监听 socket 一个池），`SO_UPDATE_ACCEPT_CONTEXT`
- TLS 仍走 mbedtls（**不要**把 TLS 放到 IOCP 的零拷贝路径上，见 §5 风险 4）
- 判据：`curl` 1000 并发 × 10k 请求零失败；与 Linux 吞吐对拍 **±20%**

**回退开关**：`PX_WIN_IO=poll(默认)|iocp`，两档都必须能跑同一套判据。

## 5 风险清单（按危险度）

1. **事件丢失（最高危）**：完成包取走了但上层还没要 → 必须「取走即入缓冲」，不能只置标志位。
2. **fd 复用串扰**：关闭前不 `CancelIoEx`，旧连接的完成包会落到新 fd 上。
3. **背压**：每个连接常驻 64K 读缓冲 ⇒ 1 万连接 = 640MB。需要 `PX_IOCP_BUF` 可调 + 上限告警。
4. **TLS 层**：mbedtls 的 `ssl_read` 会「读不够就再读」，与 IOCP 的「一次完成」错位；
   建议 TLS 走「完成包 → 明文缓冲 → mbedtls 从内存 BIO 读」，不要动 mbedtls 内部。
5. **超时语义**：IOCP 没有 `SO_RCVTIMEO` 的等价位（`WSARecv` 无超时），
   必须靠 `GetQueuedCompletionStatus(timeout)` 的空转计数实现；
   `http_unix` 的 `timeout_ms` 口径要重新对拍（本轮已在 W08 修好 `SO_RCVTIMEO` 单位，别在 B2 破掉）。
6. **台架可闭环**（见 §6，2026-12-01 更正）：v2 探针在 wine 上 nfail=0，三面均可验证；

## 6 实测：wine 8.0 的 IOCP **完全可用**（v1 结论已作废，2026-12-01 W32 更正）

> ⚠️ 本节此前写的是「wine 的 IOCP 是部分实现，AcceptEx 不投完成包」。
> **那个结论是错的**，错在探针自身，不在平台。更正记录见
> `docs/W32_REALBOX_RESULTS.md §3`。

v1 探针的三个缺陷：
1. **监听套接字没有关联到完成端口** —— `AcceptEx` 的完成包投递给「监听套接字
   所关联的完成端口」，`ls` 不关联就无处可投，`GetQueuedCompletionStatus`
   超时 258，看起来像「平台不支持」。真机会一模一样。
2. 取消测试打在未连接的套接字上，且客户端刚发过数据 ⇒ 完成状态本就是
   `SUCCESS`，判据不成立。
3. 未排空队列：`WSASend` 同步完成时完成包仍入队（Windows 默认语义），
   残留包被下一个 `GQCS` 读走。

v2 探针在 wine 8.0：

```
CreateIoCompletionPort(listen socket)          PASS  key=1 (AcceptEx completions)
GetQueuedCompletionStatus(AcceptEx) x2         PASS  expect 2 packets
GetQueuedCompletionStatus(WSARecv)             PASS
WSASend completion / client got reply          PASS
CancelIoEx cancels pending recv                PASS  ERROR_OPERATION_ABORTED(995)
IOCP RESULT: nfail=0
```

含义（与上面 v1 的说法相反）：

- **建立面（AcceptEx）**、**数据面（WSARecv/WSASend）**、**取消面（CancelIoEx →
  995 + `ov->Internal=0xC0000120`）三面在台架上都可闭环验证**。
- 因此「本轮不改」的理由只剩 **A 档够用 + 工时**，**不再有「本环境无法验收」**。
  这条改动直接降低了 B 档的启动成本。

## 7 何时该启动（触发条件）

满足任一条再立项：

1. 单进程连接数常态 **> 200**（`WSAPoll` 的 256 上限已在视线内）；
2. `epoll_wait` 的 O(n) 重扫在压力下 `CPU% > 60%` 且 `poll` 占比可观测；
3. 出现「wine 上过、真机上偶发连接不被处理」的抖动（说明 LT 模拟在某条路径上漏事件）。

当前实测：`p4_http_server` + `w08_afunix` + TCP 双向 全绿，**未触达上述任一条件**。

## 8 工作量

| 阶段 | 内容 | 估时 | 备注 |
|---|---|---|---|
| B1 | 完成端口骨架 + 探针 | 3–5 天 | 可与现有 WSAPoll 并存 |
| B2 | 就绪位图（LT 还原）+ 三组判据 | 2–3 周 | 主要工作量在「事件不丢」的证明 |
| B3 | AcceptEx 池 + TLS 内存 BIO + 对拍 | 3–4 周 | 需要一台真实 Windows 做验收 |
| 合计 | | **1.5–2 个月** | 与 `PORTING_WINDOWS` §4 的 P2 估时一致 |

---

**关联**：`docs/WIN32_SHIM.md` §2「C 档」说明了当前 WSAPoll 模拟 epoll 的实现与限制；
`docs/PORTING_WINDOWS.md` §3.2 把 `epoll_*` 列为「必须换 IOCP，是改造不是替换」——
本文就是那次「改造」的设计稿与准入门槛。
