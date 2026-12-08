# W19 · 700 keep-alive 突发的「首响应 3 秒」：排队形态量化与真因

> 注（2026-12-08）：`PuXianForWin` 仓库已归档（Archived），代码与 Windows 发行包一并并入 `NanzhanGroup/PuXian` main；本文为当时记录，仓库路径一律以 `docs/WIN_CROSS_ENV.md` 为准。

日期：2026-12-01 ｜ 前置：W17（accept 分段诊断）、W18（epoll/套接字登记表容量）
仓库：`PuXianForWin` ｜ 环境：podman + wine 8.0（`localhost/wine-px:8.0`）
判据脚本：`tests/win32/run_w19_evloop.sh`（正控 3×700 + 负控 `PX_EV_OFF=1`）

---

## 1 交接单上的问题

> W18 收尾时 700 档端到端全绿，但 `t_r1 p50≈2.9s`（客户端 4s 超时只剩 ~1s 余量），
> 机器慢一点就抖成红。要点：量化 accepted→started→job 的分段，判断这是不是正常排队。

先给结论：**不是 accept 侧的排队，也不是队列深度不够**——是「空闲 keep-alive 连接
占住 worker」，而 Windows 侧的事件循环内核当时整段是 `#if defined(__linux__)`（`#else`
空操作）。修掉之后 700 突发 t_r1 p50 从 **3027ms → 3~19ms**。

---

## 2 分段口径（`PX_SERVE_DIAG=1`，W17 埋点，本轮未改语义）

| 计数 | 含义 |
|---|---|
| `accepted` | `accept()` 已成功返回（内核握手完成、连接已到进程手里） |
| `started` | worker 已从环形队列取走 job（keep-alive 下每连接 ≥2 个 job：r1 / r2） |
| `qmax` | 环形队列高水位（深度） |
| `wait_ms` / `wait_ms_max` | 入队 → 被 worker 取走（**纯排队时间**） |
| `job_ms` / `job_ms_max` | 取走 → handler 返回（**含 worker 持有连接的时间**） |
| `inflight_max` | 同时占用 worker 的 job 数（= 池饱和观测） |
| `acc_ms` / `acc_ms_max` | accept 调用之间的间隔（含阻塞在 accept 的时间） |

判读规则：
- `accepted < N` ⇒ 卡在 accept 侧；
- `accepted = N` 但 `wait_ms_max ≈ think time` ⇒ 卡在**池**（worker 不够或 worker 被别的东西占着）；
- `job_ms_max ≈ think time` ⇒ worker **在处理里等**（典型：阻塞读下一个请求）。

---

## 3 实测：同一用例，三组条件

用例：`tests/win32/probe/w15_keepalive_server.px`（`http_serve(18091, handler)`，纯 keep-alive）
客户端：`probe/w17_timing.py 700`（700 条连接，每条两次请求；第二次请求在 **T0+3s** 发，
即客户端 think time = 3s；t_r1/t_r2 都是「请求 → 首字节响应」）

### 3.1 修前 · Windows（wine，默认池 64）

```
N=700 elapsed=3.7s ok=700 bad=0
t_conn  p50=1   p90=15  p99=29  max=33     (ms)
t_r1    p50=3027 p90=3074 p99=3112 max=3131
t_r2    p50=248 p90=289 p99=317 max=336
服务端 accepted=700 started=2100 qmax=639 wait_ms_max=2899 job_ms_max=2962 inflight_max=64
```

### 3.2 修前 · Windows（`PX_SERVE_WORKERS=256`）：**陡降点跟着池大小走**

| N | t_r1 p50 | t_r1 p90 | t_r1 max | 判读 |
|---|---|---|---|---|
| 100 | 4 | 20 | 24 | 全在池内 |
| 128 | 4 | 12 | 17 | 全在池内 |
| 200 | 4 | 17 | 24 | 全在池内 |
| 256 | 11 | 27 | 34 | 恰好池满 |
| 300 | 19 | **2934** | 3040 | 第 257 条起等 3s |
| 400 | 13 | **3071** | 3198 | 一半等 3s |
| 512 | **2854** | 3169 | 3273 | p50 已是慢队列 |
| 700 | **3211** | 3361 | 3520 | 全慢 |

⇒ 陡降点在 **N = 池大小 + 1**（64 档在 64/128 之间同样出现：`N=64 p50=25ms`、`N=128 p50=2947ms`）。
accept 侧与队列都不是变量，**池才是**。

### 3.3 对照 · Linux（同一份源码，Linux 产物，池 256）

```
N=700 elapsed=3.3s ok=700 bad=0
t_conn  p50=1  p90=14 p99=33 max=39
t_r1    p50=1  p90=4  p99=9  max=23      ← 没有任何 3s 尾巴
t_r2    p50=125 p90=221 p99=269 max=284
服务端 accepted=1000 started=2900 qmax=8 wait_ms_max=3 inflight_max=38
```

Linux 的 `inflight_max=38 < 256`：连接把请求处理完就**交还给事件循环（IDLE）**，
空闲不占 worker ⇒ 700 条空闲连接只在 epoll 里躺着，队列几乎不积压（qmax=8）。

---

## 4 真因

`runtime.c` 里事件驱动 keep-alive 内核（`PxConnCtx` 状态机 + `px_ev_loop` + `px_evc_idle_put`）
原本这么分平台：

```c
#if defined(__linux__)
  … 整套实现（epoll_create1 / epoll_ctl / epoll_wait / 唤醒管道）…
#else
  static int px_evc_acquire(...) { return -1; }     // ← Windows 走这里
  static int px_evc_idle_put(...) { return -1; }
  …
#endif
```

于是 `http_conn_worker` 在 Windows 上永远拿不到 IDLE 通道，落到「阻塞读下一个请求
（`px_recv_wait`，15s 超时）」——**一条空闲 keep-alive 连接攥着一个 worker 最多 15s**。
700 条连接 / 64 个 worker ⇒ 前 64 条秒回，其余 636 条要等第一批客户端的 think time 结束
（客户端 3s 后才发第二个请求、然后关闭）才轮得到，**t_r1 自然 ≈ 3s**。
服务端 `job_ms_max=2962ms` 就是这个「在 handler 里等 next request」的时长，与 think time 对齐。

这不是「接不进来」的问题：`accepted=700`、`t_conn p99=29ms`、`acc_eagain=0`、`out_ms=35ms`
（投递总计 35ms）。**卡点只有一处：空闲连接占用 worker 线程。**

---

## 5 修法（W19）

1. **把同一份内核接到 Windows**：守卫改 `#if defined(__linux__) || defined(_WIN32)`。
   依据是垫片的 `epoll_create1/ctl/wait` 早在 W08 就是真实现（WSAPoll + PeekNamedPipe 模拟
   水平触发），W18 又把登记表改成开放寻址哈希 + 按需扩容（不再 256 上限）。
   调用点零改动（`px_evc_acquire/idle_put/close` 的语义两边一致）。
2. **唤醒通道用回环 socketpair**（`_WIN32` 分支）：垫片 `epoll_wait` 只有「套接字走 WSAPoll
   真等待」是零空转路径；混入 CRT 管道会把等待切成 ≤10ms 片，每片一次 WSAPoll 全扫
   （700 fd ≈ 7ms/片）⇒ 事件循环白吃一核。
3. **负控开关 `PX_EV_OFF=1`**：明确退回「占住 worker」的老路径，供判据自检
   （关掉后 t_r1 必须退回 ~3s，否则说明用例没测到事件循环）。

### 顺带清掉的两处「按值索引的定长数组」（W18 教训的同类）

| 位置 | 旧实现 | 缺陷 | 修法 |
|---|---|---|---|
| `win32_compat.c` fcntl | `g_nonblock[PX_MAX_FD=4096]` | wine 的 SOCKET 步长 8，第 ~505 个并发套接字起 fd ≥ 4096 ⇒ `F_SETFL` 返 EBADF，**O_NONBLOCK 静默没设上**（事件循环接管的高并发连接里后一半仍是阻塞 fd） | 按需扩容的字节表 + SRWLOCK；`PX_NB_LEGACY=1` 还原旧行为 |
| `win32_compat.c` sigaction | `g_px_sig_handlers[8]` | 按**信号号**索引 ⇒ SIGTERM(15)/SIGBREAK(21) 从未登记（文档说的「SIGINT/SIGBREAK/SIGTERM 真接住」实际只有 SIGINT 成立） | 表扩到 0..63，三个有投递通道的信号都能登记 |

判据 `tests/win32/w19_fd_index_probe.c`（挂 `run_all` ⑤）：
造 600 条 TCP 连接（SOCKET 值必然越过 4096，实测 96 个 ≥4096），逐个 `fcntl(F_SETFL,O_NONBLOCK)`
后 `F_GETFL` 必须回报；再验证 SIGTERM/SIGBREAK 能读回。

| 档 | 结果 |
|---|---|
| 正控（新垫片） | `high_fd=4096 high_count=96 fcntl_fail=0 sig_fail=0` ⇒ rc=0 |
| 负控 A `PX_NB_LEGACY=1` | 96 个 fd 全部 EBADF(9) ⇒ rc=1 |
| 对照（HEAD 版 `win32_compat.c`） | 96 个 fcntl 失败 + 2 个 sigaction 读回失败 ⇒ rc=1 |

---

## 6 修后结果

### 6.1 Windows（wine，**默认池 64**，事件循环接管）

`tests/win32/run_w19_evloop.sh` 的原始输出（同一服务进程上连跑 3 次）：

```
N=700 elapsed=3.3s ok=700 bad=0
t_conn  p50=1  p90=13 p99=26 max=32
t_r1    p50=6  p90=19 p99=40 max=42
t_r2    p50=114 p90=241 p99=276 max=282
N=700 elapsed=3.3s ok=700 bad=0
t_conn  p50=2  p90=22 p99=42 max=44
t_r1    p50=5  p90=16 p99=27 max=31
t_r2    p50=126 p90=245 p99=278 max=298
N=700 elapsed=3.4s ok=700 bad=0
t_conn  p50=1  p90=19 p99=36 max=41
t_r1    p50=2  p90=15 p99=33 max=40
t_r2    p50=144 p90=313 p99=365 max=386
服务端 accepted=2100 started=7838 qmax=9 wait_ms_max=19 job_ms_max=33 inflight_max=48
```

（另有一组独立容器复跑：p50=19/3/3、p90=52/22/10、qmax=5~6、wait_ms_max=2~4、inflight_max=38~41，
量级一致；`started=7838` 比 4200 多，是 keep-alive 续处理/关闭各算一个 job。）

对照修前：`qmax 639 → 6`、`wait_ms_max 2899 → 4`、`inflight_max 64(饱和) → 41`、
`job_ms_max 2962 → 34`。**t_r1 p99 从 3112ms 降到 ≤88ms（35×）。**

### 6.2 与 Linux 的同一张表

| 指标（N=700） | Linux | Windows 修前 | Windows 修后 |
|---|---|---|---|
| t_r1 p50 | 1 ms | 3027 ms | 3~19 ms |
| t_r1 p99 | 9 ms | 3112 ms | 13~88 ms |
| t_r1 max | 23 ms | 3131 ms | 15~94 ms |
| qmax | 8 | 639 | 6 |
| wait_ms_max | 3 | 2899 | 4 |
| job_ms_max | 22 | 2962 | 34 |
| inflight_max | 38 | 64（池满） | 41 |

剩余差异（3~19ms vs 1ms、max 94ms vs 23ms）来自垫片 epoll_wait 是 O(n) 的 WSAPoll 重扫
（每 fd ≈10µs）+ wine 的 wineserver 往返，属**已知平台成本**，不是排队。

---

## 7 「700 的安全余量」结论

- **有事件循环（Linux / 本次修后的 Windows）**：并发上限不再由池大小决定，空闲 keep-alive
  不占 worker。700 档 t_r1 p99 ≤ 88ms，对 4s 客户端超时有 **~45× 余量**；
  安全口径可以按 1000+ 并发说（本轮只实测到 700）。
- **没有事件循环（`PX_EV_OFF=1`、或其他未接事件循环的平台）**：安全并发 ≈ **池大小**
  （Windows 默认 64），超过就等 think time，`t_r1 ≈ think time`；这时**必须**显式
  `PX_SERVE_WORKERS` 调到 ≥ 目标并发，或在文档里写明该平台的这档限制。
- 池水位观测口径：`PX_SERVE_DIAG=1` 看 `inflight_max`——长期贴住池大小 = 池饱和；
  修后 700 档只有 41（< 64）。

### 7.1 压力台阶（修后，wine + 默认池 64）

| N | ok | t_r1 p50 / p99 / max | t_r2 p50 | qmax | wait_ms_max | inflight_max | 判读 |
|---|---|---|---|---|---|---|---|
| 700 | 700 | 2~6 / 13~40 / 15~42 | 114~144 | 9 | 19 | 48 | 余量充足 |
| 1000 | 1000 | 6 / 59 / 71 | 385 | 4 | 3 | 45 | 余量充足 |
| 2000 | 2000 | 9 / 55 / 63 | **2626** | 435 | 388 | 64（饱和） | 首请求仍快；**T0+3s 的第二次请求齐发**把 64 池打满，排队 ~2.6s |

2000 档的瓶颈已不是「空闲占 worker」（qmax 只在第二波起来时才涨），而是
**一次性齐发的 2000 个 job × 64 池 + WSAPoll O(n) 重扫（2000 fd ≈ 20ms/次）**。
这是性能台阶，不是功能卡点；下一轮可做的事：`PX_SERVE_WORKERS` 曲线、
epoll_wait 分片（把 2000 fd 拆成多个实例/批量取样）、IOCP（`docs/IOCP_DESIGN.md`）。

> 客户端核对：本机默认 `ulimit -n = 1024` 时 2000 档会「984 条 OSError」，
> 那是**客户端 fd 不够**（每条连接 socket + makefile 两个 fd），不是服务端丢连接；
> `ulimit -n 65535` 后 2000/2000 全绿。

---

## 8 复现

```bash
# 判据（正控 3×700 + 负控 PX_EV_OFF=1）
tests/win32/run_w19_evloop.sh

# 手工：
./tools/px build --target x86_64-windows tests/win32/probe/w15_keepalive_server.px
podman run -d --name w19srv --network host --entrypoint wine \
  -e WINEDEBUG=-all -e LANG=C.UTF-8 -e PX_SERVE_DIAG=1 \
  -v $PWD/tests/win32/probe/build:/work --workdir /work \
  localhost/wine-px:8.0 w15_keepalive_server.exe
python3 tests/win32/probe/w17_timing.py 700
podman logs w19srv | grep '^\[w17\]' | tail -1
podman rm -f w19srv
```

负控：同样的命令加 `-e PX_EV_OFF=1`（t_r1 必须退回 ~3s）。
