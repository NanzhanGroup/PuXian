# W19 · Windows 卡点全量盘点（`PORTING_WINDOWS.md` §3 A/B/C/D + 垫片显式桩）

> 注（2026-12-08）：`PuXianForWin` 仓库已归档（Archived），代码与 Windows 发行包一并并入 `NanzhanGroup/PuXian` main；本文为当时记录，仓库路径一律以 `docs/WIN_CROSS_ENV.md` 为准。

日期：2026-12-01 ｜ 仓库：`PuXianForWin` ｜ 环境：zig cc 交叉编译 + wine 8.0
配套：`docs/WIN32_SHIM.md`（能力矩阵）、`docs/W19_KEEPALIVE_QUEUE.md`（本轮修的事件循环）

> 本文不是施工图，而是**对账表**：逐条回答「§3 那一行现在是什么状态、凭什么说、
> 还剩什么必须修、什么是永远修不了的差异」。每行都给判据或代码位置，不给「应该可以」。

---

## 1 方法（三条，缺一不可）

1. **逐条核对 §3**：A（编译期）/ B（语义）/ C（native 分档）/ D（外部 C 库）。
2. **扫「显式桩」**：`grep px_win_shim_warn / px_win_shim_note` 全量列出声响点（§4），
   再反查 runtime 是否真的走到（没走到的桩不算卡点，但必须写进文档）。
3. **扫「按值索引的定长数组」**（W18 教训）：`grep '\[fd\]|\[sock|\[sig|static .*\[[0-9]+\]'`，
   逐个人工判定值域。W18 清了 2 处，本轮又清 2 处（§5）。

判绿口径固定：**正控 + 负控 + 前提自证**；不给「能编过」判绿。

---

## 2 A 层：编译期缺口 —— 全部收敛（0 error）

| 项 | 状态 | 依据 |
|---|---|---|
| 19 个头 / 366 行垫片 | ✅ 已入库、干净克隆可复现 | `runtime/win32/shim/`；`./tools/px build --target x86_64-windows examples/hello.px` |
| 编译器本身在 Windows 上跑（B 目标） | ✅ | `pxc.exe --emit-c` 与 Linux 宿主产出逐字节一致（`docs/WIN32_SHIM.md` §5） |
| runtime.c 平台条件编译 | ✅ 只剩 **1 处**（`pthread_atfork` 的 `#ifndef _WIN32`）+ 本轮 W19 的 2 处守卫（事件循环、唤醒通道） | `grep -n '#if.*_WIN32' runtime/runtime.c` |

> 结论：A 层**没有剩余卡点**；A 层列出的每个符号都已落到 B 层逐条给状态（下表）。

---

## 3 B 层：语义缺口 —— 逐条对账

| 面 | §3 原判 | 现在 | 判据 / 位置 |
|---|---|---|---|
| `sigaction` / `sigprocmask` / `sigaltstack` | 空操作 | ⚠️ **部分**：`SIGINT/SIGTERM/SIGBREAK` → `SetConsoleCtrlHandler` 真接住（**W19 修好了登记表**，此前只有 SIGINT 生效）；其余信号接受注册但永不触发；`sigaltstack/sigsuspend` 显式 ENOSYS | `tests/win32/w19_fd_index_probe.c`（SIGTERM/SIGBREAK 读回）；runtime 未用 sigaltstack |
| 并发 GC 的 STW | 不可用 | ✅ **已实现（W14）**：协作式安全点（指令边界/分配出口/I-O 返回/临界区出口），停不下来就放弃 sweep | `w14_coop_check.sh`：正控 21ms / 负控拔点 5000ms |
| `getcontext` | 返回 -1 | ✅ `RtlCaptureContext` → glibc 顺序 `gregs[]`；跨线程栈扫描**永久差异**（TEB 不可达 ⇒ 该线程跳过） | `w14_coop_stw` 对拍 |
| `epoll_*` | 必须换 IOCP | ✅ `WSAPoll` + `PeekNamedPipe` **模拟水平触发**（W08/W18）；**W19 起服务面真的用它**（keep-alive 空闲连接不占 worker） | `docs/W19_KEEPALIVE_QUEUE.md`：700 突发 t_r1 p50 3027→3~19ms；`run_w18_epcap.sh` 容量边界 |
| `fork` | 必须 `CreateProcess` | ⚠️ `posix_spawnp` ✅ 真实现（句柄列表/管道重定向/chdir/env）；`fork` ❌ **永久差异** | `os_capture` rc/stdout/stderr/退出码；runtime 的 atfork 路径已按「spawn 即新进程」重构 |
| `flock` | 空操作 | ✅ `LockFileEx`（进程退出即释放） | `run_w12_lock.sh` 双实例 + 负控 `PX_WIN_LOCK_NOP=1` |
| `fcntl` | 空操作 | ✅ `F_GETFL/F_SETFL`（`O_NONBLOCK` → `FIONBIO`）；**W19 修值域缺陷**（原 4096 定长表，第 ~505 个套接字起静默失败） | `run_w19_fdidx.sh` 正控/负控 |
| `termios` / `ioctl` | 空操作 | ✅ `GetConsoleMode/SetConsoleMode`、`PeekNamedPipe`；设备类 ioctl **永久差异**（响亮 `ENOTTY`+告警） | — |
| `mmap` | 语义未验证 | ✅ `VirtualAlloc/MapViewOfFile/VirtualProtect`；映射记录表 512 条定长，**表满后 `munmap` 走 `VirtualQuery` 兜底**（仍正确，非卡点） | GC 10 万次分配与 Linux 同结果 |
| `poll` | WSAPoll 有旧版缺陷 | ✅ 套接字 WSAPoll + 管道 PeekNamedPipe；管道 EOF → `POLLHUP`（修过挂死） | `os_capture` |
| `AF_UNIX` | 无 | ✅ 两档：Win10 1803+ 原生 `SOCKADDR_UN`；wine/Win7/8 自动降级「回环 + 端口文件」；抽象命名空间**永久差异**（响亮 `EAFNOSUPPORT`） | `w08_afunix` 7 条断言，两边逐字节一致 |
| `TRYENTER` / `setjmp` | 交互须实测 | ✅ 6 组穿帧用例 | `w01_trycatch` |
| 路径层（UTF-8 / 长路径） | 未提 | ✅ 全走 W 系列 + `\\?\` | `w11_paths` 28 行一致，`longpath_prefix=21` 自证 |
| **事件驱动 keep-alive（新）** | — | ✅ **W19**：同一份内核接上 Windows（`#if defined(__linux__) \|\| defined(_WIN32)`），唤醒通道改回环 socketpair | `run_w19_evloop.sh` 3×700 + 负控 `PX_EV_OFF=1` |
| 子进程登记表（新） | — | ✅ **W19**：定长 64 → 按需扩容。旧行为「表满 = 子进程已创建却登记失败 ⇒ 孤儿进程」 | 代码位置 `px_proc_register` |

### 3.1 剩余「必须修」清单（按优先级）

| # | 项 | 为什么是卡点 | 触发条件 / 现状 |
|---|---|---|---|
| 1 | ~~空闲 keep-alive 占 worker~~ | 700 并发 t_r1≈3s（4s 超时只剩 1s） | **W19 已修** |
| 2 | ~~`g_nonblock[4096]` 值域~~ | 第 ~505 个套接字起 `O_NONBLOCK` 静默不生效 | **W19 已修**（`run_w19_fdidx.sh`） |
| 3 | ~~`g_px_sig_handlers[8]`~~ | SIGTERM/SIGBREAK 从未登记 | **W19 已修** |
| 4 | ~~进程表 64 定长~~ | 表满 ⇒ spawn 返 EAGAIN 但子进程已跑（孤儿） | **W19 已修**（按需扩容） |
| 5 | `WSAPoll` 是 O(n) 重扫 | 700 fd ≈ 7ms/次等待；10000 连接会明显吃 CPU | **性能项，不是功能卡点**；IOCP 设计稿 `docs/IOCP_DESIGN.md`（未立项，触发条件已写） |
| 6 | 真机验收 | wine 的数字 ≠ 真 Windows（`MAX_PATH`、`WSAPoll` 版本差异、原生 AF_UNIX） | 产物 `dist/PuXianWin-*.zip`，**等用户开口** |
| 7 | QUIC / HTTP3 | 无 ngtcp2/openssl-quictls 的 Windows 静态库 | 默认 `--no-quic`；要保留需自编 → 见 §4「永久差异」 |

---

## 4 永久差异（必须写进 `--help` 与文档，不许静默）

| 差异 | Linux | Windows | 对外说明 |
|---|---|---|---|
| `fork` | 完整 | **无等价物**；`posix_spawnp` 是替代路径 | 报错文案指向 `posix_spawnp`（响亮 warn） |
| 并发 GC STW | 信号中断 + ucontext 扫描 | 协作式安全点（阻塞在系统调用/等锁/等条件变量按「已停」采信） | 单线程/空闲线程照常回收；多线程长跑保守放弃 sweep（宁可漏回收） |
| `sigaltstack/setcontext/swapcontext/sigsuspend` | 可用 | ENOSYS | runtime **未使用**（协程走自带栈切换）；对外只是垫片能力 |
| 除 3 个控制信号外的信号 | 可投递 | 注册成功但永不触发 | `PX_WIN_SHIM_DEBUG=1` 时出声 |
| 权限位（`chmod/fchmod/chown`） | 完整 mode | 只有只读位 / 成功空操作 | `chmod` 基本无效 |
| 文件时间 | 纳秒 | 秒 | `mtime_ns` 末 9 位恒 0 |
| `AF_UNIX` 抽象命名空间 | 支持 | 不支持（`EAFNOSUPPORT`） | — |
| AF_UNIX 降级档的 socket 文件 | `S_IFSOCK` | 普通文本文件（内容是端口） | `ls -l` 类型不同；删掉即 `ENOENT`（与 Linux 同义） |
| QUIC / HTTP3 | 完整 | 裁剪（`--no-quic` 默认） | `--help` 已写明三条获取路径 |
| 超长相对路径 | 无限制 | ≥248 自动 `\\?\`，超长相对路径失去 `..` 归一化 | `w11_paths` 覆盖 |
| 控制台行尾 | `\n` | 控制台 `\r\n`，**重定向后不转换** | 重定向可与 Linux 逐字节对拍 |

---

## 5 按 fd / SOCKET / 信号号索引的定长数组 —— 全量扫描结果

`grep -n 'static .*\[\([0-9]\+\)\]|\[fd\]|\[s\]|PX_MAX' runtime/win32/shim/win32_compat.c`

| # | 位置 | 索引键 | 值域 | 判定 | 处置 |
|---|---|---|---|---|---|
| 1 | `g_sock_used[4096]`（W18 前） | SOCKET 值 | wine 步长 8，到 4096+ | ❌ 第 505 个起「不登记」→ 被当文件 | **W18 改开放寻址哈希集**；`PX_SOCK_LEGACY=1` 兜底 |
| 2 | epoll 登记表（W18 前） | 定长 256 | — | ❌ 第 257 个 `ENOSPC` | **W18 改堆分配按需扩容**；`PX_EP_ITEMS` 可收紧 |
| 3 | `g_nonblock[PX_MAX_FD=4096]` | fd 值 | 同上 | ❌ 第 ~505 个起 `F_SETFL` 返 EBADF，`O_NONBLOCK` 静默没设上 | **W19 改按需扩容字节表**；`PX_NB_LEGACY=1` 兜底 |
| 4 | `g_px_sig_handlers[8]` | 信号号 | SIGTERM=15 / SIGBREAK=21 | ❌ 两个信号从未登记 | **W19 表扩到 0..63** |
| 5 | `g_maps[PX_MAX_MAP=512]` | 槽位（非 fd） | — | ✅ 表满后 `munmap` 走 `VirtualQuery` 兜底，仍然正确 | 保留（写进 §3 备注） |
| 6 | `g_procs[PX_PROC_MAX=64]` | 槽位（非 fd） | — | ❌ 表满 ⇒ 子进程已创建却登记失败（孤儿） | **W19 改按需扩容** |
| 7 | `g_sp_fa/g_sp_at[32]`（posix_spawn 属性槽） | 槽位（非 fd） | 同时 32 个未 destroy 的 file_actions | ⚠️ 超限返 `ENOMEM`（**响亮失败**，不是静默） | 保留；典型用法是 init→spawn→destroy，不会撞 |

> 口径：**「按 fd/句柄值索引」才是危险类**（wine 的句柄是步长 8 的大整数）；
> 「按槽位索引」只是容量上限，只要超限时**响亮失败**就不算静默卡点。

---

## 6 判据索引（挂 `tests/win32/run_all.sh`）

| 判据 | 覆盖 | 正控 / 负控 |
|---|---|---|
| `run_win32_tests.sh` ① | w01/w08/w11/w13/w14… 逐字节对拍 | Linux ↔ Windows |
| `run_w12_lock.sh` ② | `flock` 双实例互斥 | `PX_WIN_LOCK_NOP=1` 必须变红 |
| `w14_coop_check.sh` ③ | 协作式 GC 停顿时延 | 拔掉安全点 5000ms 必须变红 |
| `run_w18_epcap.sh` ④ | epoll/套接字登记表容量 | `PX_EP_ITEMS=256` / `PX_SOCK_LEGACY=1` |
| `run_w19_fdidx.sh` ⑤ | fcntl 值域 + 信号登记表 | `PX_NB_LEGACY=1` |
| `run_w19_evloop.sh` ⑥ | 700 keep-alive 空闲不占 worker | `PX_EV_OFF=1` 必须退回 ~3s |
