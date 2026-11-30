# runtime/win32 —— Windows 平台层

> 唯一职责：让 POSIX 风格的 C runtime 在 mingw-w64 / zig cc
> （`-target x86_64-windows-gnu`）下**编译并运行**，且**不把 `#ifdef _WIN32`
> 渗进核心逻辑**。
>
> 完整设计、能力矩阵与语义差异见 **`docs/WIN32_SHIM.md`**；缺口清单与施工阶段见
> **`docs/PORTING_WINDOWS.md`**。

## 目录

```
shim/pxcompat.h        总垫片：类型/常量/宏/对外声明。**唯一平台条件编译入口**
shim/win32_compat.c    全部实现（真实现 60 项 / 显式桩 18 项）
shim/poll.h            struct pollfd 来自 winsock2.h；补 nfds_t 与 poll()
shim/signal.h          `#include_next` 转发到 mingw 真头（**不引入 pxcompat.h**，防包含环）
shim/ucontext.h        类型在 pxcompat.h；getcontext 为显式桩
shim/spawn.h           posix_spawn* 类型与声明（全部显式桩）
shim/termios.h         termios 结构 + B9600..B921600 等速率常量
shim/execinfo.h        backtrace 家族声明（空实现）
shim/netdb.h           getaddrinfo 家族转 ws2tcpip
shim/arpa/inet.h       inet_pton/ntop 转 ws2tcpip
shim/netinet/in.h      地址结构与常量
shim/netinet/tcp.h     TCP_NODELAY 等
shim/sys/socket.h      winsock2 转发 + AF_UNIX/MSG_*/SHUT_* 补齐
shim/sys/un.h          sockaddr_un
shim/sys/ioctl.h       FIONREAD
shim/sys/mman.h        mmap 家族（真实现）
shim/sys/wait.h        WNOHANG/WIFEXITED 等宏（无 fork）
shim/sys/resource.h    rlimit 结构与 RLIMIT_*（setrlimit 为显式桩）
shim/sys/epoll.h       epoll 三函数（显式桩，P2 换 IOCP）
shim/sys/syscall.h     SYS_futex 占位
shim/sys/poll.h        转发 poll.h
shim/linux/futex.h     FUTEX_* 常量
```

## 头文件放置纪律（踩过的坑）

1. **`shim/signal.h` 不能用 `#include <signal.h>` 转发**，必须 `#include_next`
   —— 否则 `-I shim` 会命中自身，真头永远进不来。
2. **`shim/signal.h` 不能包含 `pxcompat.h`** —— 真实包含环：
   `runtime.h → <pthread.h> → <signal.h> → shim/signal.h → pxcompat.h → <pthread.h>(未展开完)`
   ⇒ `pthread_t` 未定义。`pxcompat.h` 由 `runtime.h` 在**所有标准头之后**单点引入。
3. **垫片头不进 `.rtcache` 目录** —— 被扁平复制成 `$dir/signal.h` 后，第二次包含时
   守卫已定义 ⇒ 整个文件（含 `include_next`）被跳过 ⇒ 真 `signal.h` 进不来
   ⇒ `SIGINT` / `sig_atomic_t` 全部未定义。只复制 `.c`。
4. **`struct pollfd` 不要重定义** —— `winsock2.h:1192` 已有 `typedef struct pollfd …`。
5. **`open`/`fopen` 必须强制二进制** —— CRT 文本模式会改写 `\n`，毁掉 zip/TLS/PNG。
6. **`mkdir` 是宏** —— POSIX 双参 vs mingw 单参，用 `#define mkdir(p,m) _mkdir(p)` 吸收。

## 标「真实现」还是「桩」的规矩

- **真实现**：Windows 有语义等价的对应物（`LockFileEx` ↔ `flock`、
  `VirtualAlloc` ↔ `mmap`、`WSAPoll` ↔ `poll`、`_commit` ↔ `fsync` …）。
- **显式桩**：没有对应物，或对应物是**不同模型**（`epoll` ↔ IOCP）。
  桩必须返回失败并**出声**；调用方不得把它当成功继续跑。
- **静默档**（`px_win_shim_note`）：仅用于 runtime **已经显式兜底**的项
  （并发 GC → 单线程回收）。默认不打印，`PX_WIN_SHIM_DEBUG=1` 时可见。
