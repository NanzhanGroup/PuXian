# W38：epoll 后端分派 + IOCP 后端（B1 + B2a）

> 一句话：**在垫片内部把完成端口还原成水平触发，调用点一行不用改。**
> 开关 `PX_WIN_IO=poll（默认）| iocp`，两档跑同一套判据。
> 本轮在 wine 上：poll 50/50、iocp 50/50、负控 23/50（如期变红）、4KB 缓冲 50/50。

## 1 为什么做这一轮

W34 的真机时延数据是直接的立项依据（同一台 Windows 11、同一份 exe）：

| c | ok | p50 | p90 | p99 | rps |
|---|---|---|---|---|---|
| 1 | 10 | 0.25 ms | 0.52 | 0.52 | 468 |
| 10 | 100 | 0.52 ms | 0.70 | 0.87 | 13 892 |
| 100 | 1000 | 1.63 ms | 3.01 | 23.64 | 16 912 |
| 300 | 3000 | 1.74 ms | 3.48 | 77.59 | 15 698 |
| 700 | 7000 | 1.71 ms | 5.79 | 192.05 | 16 067 |

**p50 恒定、p99 随并发近线性爬** —— 这是 `epoll_wait` 每次把登记表重建成
`WSAPoll` 数组并整体重扫的形状（O(n)），不是应用层的问题。
IOCP 正是用来消掉这一项的（完成包只报「有事件的连接」，不做全表重扫）。

## 2 设计取舍（为什么不是「把 epoll_* 换成 IOCP」）

`docs/IOCP_DESIGN.md §2` 已经把语义错位列清。B 方案的落地形态是「语义翻译层」：

| 问题 | 本轮做法 |
|---|---|
| 完成包取走即消费 ⇒ 事件丢失 | 取到包立刻把数据搬进每连接的预读缓冲（`rbuf`），不是只置标志位 |
| LT 语义 | `epoll_wait` 观察「缓冲非空 / eof / rerr ⇒ EPOLLIN」，可反复报，直到上层读空 |
| 背压 | 缓冲有未读数据就不再投递 `WSARecv`；上层 `recv` 吃空后才补投 |
| fd 复用串扰 | `close` 前 `CancelIoEx`，取消包到达后才释放连接对象（`dying` 标志） |
| 监听套接字 | **不能投 `WSARecv`**（见 §3.1），B2a 用 `WSAPoll(0ms)` 探测；`AcceptEx` 池留 B3 |
| 非阻塞语义 | `recv` 必须尊重 `fcntl` 记录的 `O_NONBLOCK`（见 §3.2） |

锁序纪律（写在代码注释里，防以后再踩）：**禁止 ep 锁 → io 锁 的嵌套**。
`epoll_wait` 在 ep 锁内只做「抄表」，释放后再取 io 锁判就绪。

## 3 本轮抓到的两个真缺陷（都是「wine 之前也看不见」的一类）

### 3.1 监听套接字被投递 WSARecv ⇒ epoll_wait 恒报 EPOLLIN|EPOLLERR

首跑判据：poll 50/50，**iocp 只有 12/50**。

根因：`epoll_ctl(ADD, listenfd, EPOLLIN)` 走 attach，attach 无差别地投
`WSARecv`。监听套接字没有「可读数据」这回事，`WSARecv` 返回 `WSAENOTCONN`
⇒ 被记成 `rerr` ⇒ 之后 `epoll_wait` 每次都对它报 `EPOLLIN|EPOLLERR`
⇒ 上层忙轮询 `accept`（非阻塞，每次 EAGAIN），CPU 空转，正常连接反而吃不到事件。

修法：attach 时 `getsockopt(SO_ACCEPTCONN)` 判定监听套接字，不投读；
`epoll_wait` 对监听套接字用 `WSAPoll(&pf, 1, 0)` 探测可读。
结果：12/50 → 50/50。

### 3.2 预读缓冲吃掉了「非阻塞」语义 ⇒ worker 被占住

第二个中间状态：**21/50**。

根因：服务面在非阻塞连接上「循环读到空」。此时缓冲为空，而
`px_io_fd_recv` 无条件等完成包（`SO_RCVTIMEO` 未设 ⇒ 无限等）
⇒ worker 线程被一条空闲 keep-alive 连接占住 ⇒ 后续请求全部排队超时。

这正是 W19 花了一整轮解决的「空闲连接占 worker」在 IOCP 后端里的
**镜像版本**：换了个后端，同一个病。

修法：`recv` 读 `fcntl` 维护的 `g_nonblock` 表；非阻塞时先 `reap(0)`
不等待地排一次包，仍无数据就返回 `EWOULDBLOCK`（POSIX 口径）。
结果：21/50 → 50/50。

> 教训：**换实现不能换语义**。IOCP 后端的验收判据必须包含
> 「非阻塞 / 阻塞 / 超时」这三条，而不是只看「请求成功没有」。

## 4 判据（`tests/win32/run_w38_iocp.sh`，已进 `run_all` ⑰）

| # | 档 | 期望 | 实测 |
|---|---|---|---|
| ① | `PX_WIN_IO=poll`（默认，回归） | 50/50 | **50/50 PASS** |
| ② | `PX_WIN_IO=iocp` | 50/50 | **50/50 PASS** |
| ③ | `PX_WIN_IO=iocp` + `PX_IOCP_NEG=1`（故意「一次性置位」） | 必须失败 | **23/50 ⇒ 红 PASS** |
| ④ | `PX_WIN_IO=iocp` + `PX_IOCP_BUF=4096`（4KB 缓冲，背压路径） | 50/50 | **50/50 PASS** |

③ 是这条判据的自证：如果负控还是绿的，说明 ② 根本没在测事件语义
（W25 那次审计的同一原则：**没有负控的判据不算判据**）。

## 5 边界（说清楚，不当成已完成）

- **只做了 B1 + B2a**：完成端口骨架、预读缓冲、LT 还原、取消语义、非阻塞语义。
- 监听面仍是 `WSAPoll(0ms)` 轮询（每个 accept 事件一次系统调用）——
  `AcceptEx` 预投递池是 B3，本轮**没有**做，也就**没有**宣称「accept 侧已消除 O(n)」。
- TLS 仍走 mbedtls 的原有阻塞/临时非阻塞路径，**没有**接到 IOCP 零拷贝路径（设计稿 §5 风险 4）。
- wine 上量不到收益：`wineserver` 是单线程分派器，IOCP 的完成包同样排在它一个线程上。
  **IOCP 相对 poll 的时延收益只能在真机取**（`baseline.cmd` 两档对比）。
- 默认档仍是 `poll`。IOCP 要成为默认，需要真机数据支撑，不是「代码写完了就切」。

## 6 复现

```bash
# wine 上两档 + 负控 + 背压
tests/win32/run_w38_iocp.sh

# 回归（默认档不许坏）
tests/win32/run_win32_tests.sh        # PASS 9 / FAIL 0

# 真机
set PX_WIN_IO=iocp
selfcheck.cmd
```

## 7 关联

- `docs/IOCP_DESIGN.md` §4（分阶段落地）、§5（风险清单）、§6（wine 的 IOCP 可用性更正）
- `docs/W34_REALBOX_LOADGEN.md`（真机时延基线，本轮的立项依据）
- `docs/W19_KEEPALIVE.md`（空闲连接占 worker —— 本轮 §3.2 是它的镜像）
- `docs/W25_GATE_AUDIT.md`（判据纪律：没有负控就不算判据）
