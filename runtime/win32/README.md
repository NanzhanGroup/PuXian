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
shim/win32_compat.c    全部实现（真实现 76 项 / 显式桩 9 项）
shim/poll.h            struct pollfd 来自 winsock2.h；补 nfds_t 与 poll()
shim/signal.h          `#include_next` 转发到 mingw 真头（**不引入 pxcompat.h**，防包含环）
shim/ucontext.h        类型在 pxcompat.h；getcontext 为**真实现**（RtlCaptureContext）
shim/spawn.h           posix_spawn* 类型与声明（**真实现**：CreateProcess + 句柄列表）
shim/termios.h         termios 结构 + B9600..B921600 等速率常量
shim/execinfo.h        backtrace 家族声明（**真实现**：RtlCaptureStackBackTrace）
shim/netdb.h           getaddrinfo 家族转 ws2tcpip
shim/arpa/inet.h       inet_pton/ntop 转 ws2tcpip
shim/netinet/in.h      地址结构与常量
shim/netinet/tcp.h     TCP_NODELAY 等
shim/sys/socket.h      winsock2 转发 + AF_UNIX/MSG_*/SHUT_* 补齐
shim/sys/un.h          sockaddr_un
shim/sys/ioctl.h       FIONREAD
shim/sys/mman.h        mmap 家族（真实现）
shim/sys/wait.h        WNOHANG/WIFEXITED 等宏（无 fork）
shim/sys/resource.h    rlimit 结构与 RLIMIT_*（setrlimit：RLIMIT_AS → Job Object）
shim/sys/epoll.h       epoll 三函数（**真实现**：WSAPoll + PeekNamedPipe 模拟水平触发）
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
6. **`mkdir` 是宏** —— POSIX 双参 vs mingw 单参。W11 起统一指向 `px_win_mkdir(path, mode)`
   （宽路径 + `CreateDirectoryW`），不再直接 `_mkdir`。
6b. **同名宏必须排在所有系统头之后**（W11 实测）—— `#define truncate/getcwd/stat(p,s) …`
   若早于 `<unistd.h>`，会把**声明**也展开成调用，报
   *function cannot return function type 'int (off32_t)'*。`pxcompat.h` 因此显式
   先 `#include <unistd.h> <dirent.h> <sys/stat.h>` 再定义这批宏。
6c. **`_wfopen` 的第二个参数也是宽字符**（W11 实测）—— 传 `char*` 只报
   `-Wincompatible-pointer-types` 警告，运行期读错指针 ⇒ `fopen` 恒 NULL、`errno=22`。
6d. **路径一律经 `px_win_path_w()`**（W11）—— 不再出现 `CreateFileA` / `_mkdir` / `opendir`。
   它会做 UTF-8→UTF-16、绝对化、超长加 `\\?\`（并把 `/` 换成 `\`，因为 `\\?\` 关闭归一化）。
6e. **wine 的文件名编码跟着 locale**（W11 坑，非代码 bug）—— 容器里不给 `LANG`（C/POSIX）时，
   `CreateDirectoryW(L"…中文…")` 返回 `ERROR_PATH_NOT_FOUND`，而 `GetACP()` 仍报 1252。
   `pxwin 0.2.0` 起固定 `LANG=LC_ALL=C.UTF-8`；自建环境一定要设。
7. **spawn 之后必须关父侧的句柄副本** —— `DuplicateHandle`/`CreateFile` 造出的
   `hStdInput/Output/Error` 若不关，父进程自己攥着管道写端 ⇒ 读端永远等不到 EOF
   （实测 `os_capture` 静默挂死）。用 `hs_owned[3]` 记账，`CreateProcess` 后统一关。
8. **管道写端关闭要映射成 `POLLIN|POLLHUP`** —— `PeekNamedPipe` 在写端关闭后返回 FALSE，
   若当成「不是管道」，POLLIN 永不就绪 ⇒ `poll()` 空转、调用方卡死。
   `ERROR_BROKEN_PIPE / ERROR_PIPE_NOT_CONNECTED / ERROR_HANDLE_EOF` 都要识别。
9. **非阻塞 `connect` 的 `WSAEWOULDBLOCK` = `EINPROGRESS`，不是 `EAGAIN`** ——
   通用映射规则会把 `WSAEWOULDBLOCK` 翻成 `EAGAIN`，而 runtime 的 HTTP 客户端按
   `errno != EINPROGRESS` 判失败 ⇒ 连接一律被判失败。`px_win_connect` 里单独特判。
10. **`read()/write()` 在 Windows 上不认套接字 fd** —— POSIX 里这组调用同时管文件与
   套接字（`unix_connect()` 返回的 fd 就是靠它们收发的），而 CRT 的 `_read/_write`
   只认文件句柄 ⇒ 对 socket 直接 `EBADF`。修法：`runtime.h` 的 `PX_IO_READ/PX_IO_WRITE`
   （Windows 走 `px_win_read/px_win_write`，按 fd 类型分派到 `recv/send`）。
   **不要**用函数式宏 `#define write(...)` 去改：`PxHttpOut` 有成员 `write`，
   `o->write(...)` 会被宏一起改坏（实测 3 处编译错）。
11. **`SO_RCVTIMEO / SO_SNDTIMEO` 的单位不同** —— POSIX 是 `struct timeval`，
   winsock 是 **`DWORD` 毫秒**。直接透传会把 180 秒变成 180 毫秒（`tv_sec` 恰好是
   第一个 DWORD）⇒ 本地 unix 套接字「首次请求成功、之后全部 `ETIMEDOUT(138)`」。
   垫片在这两个选项上做双向换算。
12. **AF_UNIX 不是处处都有** —— Windows 10 1803+ 原生支持，但 wine / Win7 / Win8
   返回 `WSAEAFNOSUPPORT(10047)`。垫片内置「回环 + 端口文件」降级档（详见
   `docs/WIN32_SHIM.md` §2「C+ 档」），并支持 `PX_WIN_UNIX=native` 强制原生
   以便把「降级」与「写坏」区分开。
13. **标准流默认是文本模式（重定向时也一样）** —— CRT 会把 `\r\n` 翻成 `\n`。
   做协议（LSP 的 `Content-Length: …\r\n\r\n`、HTTP、任何分帧）就会「帧永远收不全」，
   表现为**静默退出、零输出**（实测 `pxlsp.exe` 97 字节输入读成 95 字节）。
   修法：`px_win_ctor` 里 `_isatty()` 为假时对 0/1/2 `_setmode(_O_BINARY)`；
   控制台保留文本模式（否则阶梯错行）。
14. **`sigaction` 返回 0 不代表信号能投递**（W13 实测，最阴的一条）—— 垫片对任意合法信号
   都「接受注册」，但 `pthread_kill(tid, SIGRTMIN+2)` 返回 `ESRCH` 且处理器永不执行。
   若把 `ESRCH` 当「线程已退出」忽略，GC 会在**活线程仍在跑**时扫描并回收
   ⇒ 随机 use-after-free。判能力的唯一办法是**真发一次**（见 runtime 的 `gc_stop_channel_ok`）。
15. **名字要守门，不能只测**（W53）—— Windows 会**静默改写**两类名字：尾随空格/尾随点被剥掉
   （`write_file("a.txt ")` 改的是 `a.txt`），`:` 变成 NTFS 备用数据流（本体 0 字节、数据隐身）。
   都在 `px_win_path_w()` 里拒收（`EINVAL`），组件级判定；`PX_WIN_PATH_STRICT=0` 可关（负控）。
   删除则对齐 POSIX：只读位不阻止 `unlink/rmdir`（清位重试一次，失败还原属性）。
   **语义差异只写进文档不算修好** —— 必须在唯一转换点定契约，否则每个调用点都会重新踩一遍。

## 标「真实现」还是「桩」的规矩

- **真实现**：Windows 有语义等价的对应物（`LockFileEx` ↔ `flock`、
  `VirtualAlloc` ↔ `mmap`、`WSAPoll` ↔ `poll`、`_commit` ↔ `fsync` …）。
- **显式桩**：没有对应物，或对应物是**不同模型**（`epoll` ↔ IOCP）。
  桩必须返回失败并**出声**；调用方不得把它当成功继续跑。
- **静默档**（`px_win_shim_note`）：仅用于 runtime **已经显式兜底**的项
  （并发 GC → 单线程回收）。默认不打印，`PX_WIN_SHIM_DEBUG=1` 时可见。
