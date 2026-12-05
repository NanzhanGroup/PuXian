# W14 · 协作式安全点（Windows 上的 stop-the-world）

> 状态：**已实现、已上判据、Linux 与 Windows 双侧实测通过**（2026-12-01）
> 前一轮：`W13` 判明 Windows 没有 `SIG_GC_STOP` 投递通道 ⇒ 当时只能「有活跃线程就整轮跳过回收」
> 相关：`docs/WIN32_SHIM.md`（垫片能力）· `tests/win32/w14_coop_check.sh`（判据）

---

## 1 问题

Linux 的并发 GC 靠实时信号停世界（`docs/GC_STOP_PROTOCOL.md`）：采集器 `pthread_kill(SIG_GC_STOP)`
把每个线程打进信号处理器，处理器保存 `ucontext` 后自旋等本轮结束。

Windows 上两条路都不通：
- `sigaction` 对 `SIGRTMIN+2` 只能「接受注册、永不投递」（垫片对任意合法信号返回 0）；
- `getcontext` 不可用 ⇒ 拿不到寄存器快照。

W13 的处置是**整轮跳过**：正确（不会在活线程下扫描），但**多线程长跑内存只涨不落**。

## 2 做法：让线程自己走到安全点

采集器置 `g_gc_stop_in_progress` 并 `++epoch`，然后等每个线程满足其一：

| 状态 | 判据 | 为什么安全 |
|---|---|---|
| 已暂停 | `ti->paused && ti->epoch == g_gc_epoch` | 它自己停在安全点，根面已写进自己的槽位 |
| 阻塞在系统调用 | `ti->io_depth > 0` | 系统调用期间不碰堆；栈位 `park_sp` 在进入前记下 |
| 等注册锁 | `ti->wait_gc_mu` | 采集器此刻持有 `g_gc_mu`，它不可能把对象挂进 `g_objs` |
| 等条件变量 | `ti->io_depth > 0`（同一登记） | `pthread_cond_wait` 期间互斥量已由 pthread 释放 |
| 超时 5s | 放弃本轮 | 与既有兜底一致：宁可漏回收，不可误回收 |

**安全点位置**（四类，全部在「不持任何运行时锁」的点上）：

```
① VM 解释循环指令边界        每 1024 条一次（vm.c 的 vm_tick 兼作节拍）
                             —— 纯计算热循环（10 万次累加也不分配）唯一能被停下的地方
② gc_register 出口          注册完成、刚放开 g_gc_mu
                             —— 分配型负载的主停车点
③ 阻塞 I/O 返回处            px_io_poll/accept/read/recv/send/sleep/connect 包装层
                             —— 返回后立刻过安全点，绝不带着可能已回收的引用继续跑
④ 软屏蔽临界区出口           既有 gc_pause_if_requested（M110-S2）
```

**根面**：暂停线程**自己**把自己的 `tmp_root / vm_state / TLS 根栈 / 栈范围` 写进槽位 ——
不需要跨线程读 TLS，也不需要 `ucontext`（`setjmp` 把 callee-saved 寄存器溢出到本帧栈上，
随栈一起被保守扫描覆盖）。扫描用 `gc_scan_stack_range(park_sp, stack_end)`。

## 3 三条「宁可漏回收」的守卫（都带序号）

| 情形 | 判据 | 处置 |
|---|---|---|
| 被采信为「阻塞中」的线程在本轮 mark 期间返回了 | `io_seq != io_seq_at_stop`（且 `coop_io_epoch == 本轮`） | 放弃 sweep，一个对象都不 free |
| 暂停线程自旋 6s 提前挣脱 | 与信号路径同一套 `g_gc_early_resume_epoch` | 放弃 sweep |
| sweep 期间仍有新对象登记 | `g_obj_count > sweep_n` | 尾部条目原样保留（下一轮再判） |

序号自增点在 `px_gc_io_enter/leave`；`px_gc_block_leave`（条件变量）**只解除登记、不停车**
—— 它返回时通常仍持有互斥量，就地停车会连累另一个等锁的线程。

## 4 开关

| 变量 | 默认 | 含义 |
|---|---|---|
| `PX_GC_COOP=1` | 关 | 即使有信号通道也走协作式 ⇒ **协作式代码在 Linux 上也能跑全部判据**（不在目标平台才跑得到的代码最容易长期带病） |
| `PX_GC_NO_SP=1` | 关 | 关掉全部协作式安全点（**负控专用**：拔掉它必须退化成 5s 超时） |
| `PX_GC_DEBUG=1` | 关 | 超时逐个槽位打状态（paused/epoch/io/mu/tries/wchan），回答「谁没停」 |

## 5 判据（`tests/win32/w14_coop_check.sh`）

被测场景：worker 正在跑**纯计算**循环（一个对象都不分配），主线程这时 `gc()`。

```
① 正控 PX_GC_COOP=1                gc_ms < 1500
② 负控 PX_GC_COOP=1 PX_GC_NO_SP=1  gc_ms >= 4000   ← 拔掉安全点必须变红
③ 前提自证 两侧 sum_ok == true      回收没有误伤活对象
```

实测（2026-12-01）：

| 平台 | 正控 | 负控 |
|---|---|---|
| Linux x86_64 | **0 ms** | 5000 ms |
| Windows（wine 8.0） | **21 ms** | 5000 ms |

`tests/win32/w14_coop_stw.px`（对拍用例）另外断言：`runs > 0`、`live_objs < 200000`、`skips < 8`，
且 Linux 与 Windows 输出逐字节一致。

## 6 边界（诚实登记）

- `gc_skips` 仍会偶发 +1：来自「阻塞中的线程在本轮返回」这条守卫（宁可漏回收）与
  「sweep 期间新登记」的尾部保留。实测 10 轮里 0–2 轮，`live_objs` 稳定在 4.4 万不增长。
- **未**做 OS 级抢占（Windows `SuspendThread`）：W13 实测 4 线程挂起+恢复 831 µs/轮、
  RIP 可读 800/800，但「挂起在临界区里的线程」与 `malloc` 锁的相容性没有判据 ⇒ 暂不采用。
- `px_gc_collect` 的**信号路径一字未改**（Linux 生产行为零回归）。
