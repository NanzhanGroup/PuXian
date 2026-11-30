# Windows 平台垫片（runtime/win32/shim）—— 能力清单与设计说明

> 状态：**已入库，干净克隆可复现**（2026-11-30）
> 对应施工图：`docs/PORTING_WINDOWS.md`（缺口清单）· 环境：`docs/WIN_CROSS_ENV.md`
> 一句话：**垫片不是「让它编过」**——每一项都标明是「真实现」还是「显式桩」，
> 桩在运行期出声（`[PuXian/win32] … 不可用`），**不允许静默降级**。

---

## 1 为什么在 `runtime/win32/` 而不是散在 runtime.c 里

文档 §5 第 8 条：「`#ifdef _WIN32` 不许渗进 runtime.c 核心逻辑」。
落地方式是**两个单点**：

```
runtime/runtime.h
    #ifdef _WIN32
    #include "pxcompat.h"        ← 唯一入口（在全部标准头之后）
    #endif
    #define PX_STAT_MTIME_NS(st) …   ← 跨平台宏 1
    #define PX_TM_GMTOFF(tm) …       ← 跨平台宏 2
```

`runtime.c` / `vm.c` / `coro.c` 仍**一份源码两平台**，只有两处调用点改成宏：

| 位置 | 改前 | 改后 |
|---|---|---|
| runtime.c:10084 | `st.st_mtim.tv_sec * 1e9 + st.st_mtim.tv_nsec` | `PX_STAT_MTIME_NS(st)` |
| runtime.c:31657 | `lt.tm_gmtoff` | `PX_TM_GMTOFF(&lt)` |

`tools/px` 侧的接线（4 处，均以 `PX_TARGET_WIN` 为唯一开关）：

```
PX_TARGET_WIN    由 cc 名决定（*mingw* / *windows*）——在 --target/--cc 全部解析后落定
rt_src_files     追加 win32/shim/ 的文件清单（**头文件也进键** ⇒ 改垫片自动冷缓存）
rt_cache_compile 复制 .c 时扁平化；垫片**头文件不进缓存目录**（否则 include_next 被守卫短路）
                 编译参数头部插入 -I runtime/win32/shim（必须早于 mingw sysroot）
链接             去掉 -lm -ldl，追加 -lws2_32 -lbcrypt
```

---

## 2 能力矩阵（A/B/C/D 四档）

### A 档 · 纯计算 —— 零改动
整数/浮点/字符串/列表/字典/闭包/递归/管道运算符，全部走同一份 C 代码。

### B 档 · 文件与路径 —— **真实现**

| API | 实现 | 备注 |
|---|---|---|
| `open` / `fopen` | **强制二进制** | CRT 默认文本模式会把 `\n`↔`\r\n`，会毁掉 zip/TLS/PNG；`stdout/stderr` **仍保持文本**（否则 Win32 控制台阶梯错行） |
| `pread` / `pwrite` | `ReadFile/WriteFile` + OVERLAPPED | 真正的位置读写，线程安全 |
| `fsync` / `fdatasync` | `_commit` | — |
| `ftruncate` | `SetFilePointerEx` + `SetEndOfFile` | — |
| `lstat` | `GetFileAttributesEx` | 秒级时间；reparse point → `S_IFLNK` |
| `readlink` | **`/proc/self/exe` 特判** → `GetModuleFileNameA` | runtime 的 exe 路径探测零改动可用 |
| `realpath` / `symlink` / `link` / `mkdir(p,m)` / `mkdtemp` | Win32 对应物 | `mkdir` 用宏吸收 POSIX 双参 |
| `flock` | **`LockFileEx`** | 进程退出即释放，语义与 flock(2) 一致（PID 锁可用） |
| `fcntl` | 只 `F_GETFL/F_SETFL` | `O_NONBLOCK` 走 `ioctlsocket(FIONBIO)` |
| `gmtime_r` / `localtime_r` / `timegm` | `*_s` / `_mkgmtime` | — |
| `strptime` | 自实现子集 | 未识别转换符**返回 NULL**，不猜 |
| `getline` / `strndup` / `asprintf` / `vasprintf` / `dprintf` / `strcasestr` | 自实现 | — |
| `setenv` / `unsetenv` | `_putenv_s` | 进程环境块 |
| `mmap` / `munmap` / `mprotect` | **`VirtualAlloc` / `MapViewOfFile` / `VirtualProtect`** | 匿名映射（GC 堆）与文件映射两条路都实现 |
| `poll` | **`WSAPoll`（套接字）+ `PeekNamedPipe`（管道）** | 混合场景走 1 ms 粒度短循环，不用 WSAPoll 处理非套接字句柄（§5 第 4 条） |
| `ioctl(FIONREAD)` | `ioctlsocket` / `PeekNamedPipe` | 其余 `ENOTTY` |
| `tcgetattr` / `tcsetattr` / `cfmakeraw` | `GetConsoleMode` / `SetConsoleMode` | 串口波特率仅记录 |
| `socket`/`bind`/`listen`/`accept`/`connect`/`send`/`recv`/`setsockopt`/`shutdown`/`getpeername` | **winsock + errno 映射** | 见下节 |
| `read` / `write`（套接字 fd） | **按 fd 类型分派**（0.1.0 起） | POSIX 上 `read/write` 同时管文件与套接字；Windows 的 CRT `_read/_write` 不认套接字句柄（EBADF）。见 §2 末尾「W08」 |
| `setsockopt(SO_RCVTIMEO/SO_SNDTIMEO)` | **`struct timeval` → `DWORD` 毫秒**（0.1.0 起） | 单位不同，直传会把「2 秒」变成「2 毫秒」 |
| `socketpair` | 回环 TCP 对 | 真双向 |
| `close` | 分派：套接字 → `closesocket`，文件 → `_close` | 句柄登记表 |

**套接字 errno 映射**是这一层的关键：winsock 只置 `WSAGetLastError`，而 runtime 遍布
`errno == EAGAIN / EINTR / ECONNRESET` 的判断。每个入口都把 WSA 错误翻成 errno
（`WSAEWOULDBLOCK → EAGAIN`，注意 mingw 的 `EWOULDBLOCK=140` 与 `EAGAIN=11` 并不相等）。

### C 档 · 服务面 —— 真实现（WSAPoll 模拟 epoll，不是 IOCP）

| API | 状态 | 做法 / 限制 |
|---|---|---|
| `poll` / 套接字全族 | ✅ 真实现 | TCP 双向收发实测通过 |
| `epoll_create1` / `epoll_ctl` / `epoll_wait` | ✅ **真实现**（0.1.0 起） | 套接字走 `WSAPoll`（真等待、零空转），管道/控制台走 `PeekNamedPipe`；**水平触发**语义，`EPOLLET` 被接受但按 LT 处理（不漏事件，可能重复通知）；单实例 ≤256 fd；伪 fd 基址 `0x6E000000`，不与 CRT/socket fd 相撞 |
| `eventfd` / `signalfd` | ❌ 仍为桩 | runtime 未用；需要时用 socketpair 造唤醒通道 |
| `syscall`（futex） | ❌ 显式桩 | 并发 GC 的 STW 因此不启用（走单线程回收） |

> 为什么不是 IOCP：runtime 的事件循环是「取一次就绪集合」的 LT 模型，IOCP 是完成端口
> （每投递一次完成包），语义不同、要改调用点。用 WSAPoll 模拟**观测语义**，
> 调用点零改动；真要 IOCP 是 P2 的独立改造项。

### C+ 档 · AF_UNIX（W08，0.1.0 起）—— 原生优先，缺失时自动降级

| 项 | 状态 | 做法 |
|---|---|---|
| `socket(AF_UNIX, SOCK_STREAM/DGRAM)` | ✅ **真实现（两档）** | Windows 10 1803+ 的 winsock 原生支持 `SOCKADDR_UN`；不支持时（**wine 8.0 / Win7 / Win8 / Server 2012**，实测 `WSAEAFNOSUPPORT=10047`）自动降级为「回环 + 端口文件」 |
| `bind` / `connect` / `accept` / `getsockname` / `getpeername` | ✅ 两档同形 | 降级档：`bind` 时把回环端口写进 path 指向的**端口文件**，`connect` 时从该文件读端口；`getsockname/getpeername/accept` 一律回填 `sockaddr_un` —— 调用方看到的仍是「路径即地址」 |
| 路径语义 | ✅ 与 Linux 同义 | 相对路径按**当前工作目录**解析（`_fullpath`）；长度上限沿用 `sun_path[108]` |
| 抽象命名空间（首字节 `\0` / `@name`） | ❌ 显式失败 | Windows 无对应物 ⇒ `EAFNOSUPPORT` + **响亮告警**（不静默） |
| 强制开关 | `PX_WIN_UNIX=auto(默认) / native / emu` | `native` 在 wine 上会**响亮失败** —— 用来证明「降级档是被迫走的，不是把原生档写坏了」 |

端口文件格式（可 `cat`，出问题时一眼看出谁在监听、监听哪一端口）：

```
#PUXI-UNIX-EMU 1 stream 51234 1234
```

> 为什么必须有降级档：**wine 8.0 没有 AF_UNIX**（实测 10047），而它正是本项目的回归环境；
> Win7/Win8 存量机器同理。降级档让「同一份源码、同一套判据」在这两者上都成立，
> 代价是 socket 文件变成一个**普通文本文件**（见 §3）。

### D 档 · 无实现 —— 显式桩（其余已转真实现）

| API | 状态 | 说明 |
|---|---|---|
| `posix_spawnp` / `posix_spawn_file_actions_*` / `posix_spawnattr_*` | ✅ **真实现**（0.1.0 起） | → `CreateProcessA`；`adddup2`→`STARTUPINFO.hStd*`，`addopen`→`CreateFileA`，`addclose`→`PROC_THREAD_ATTRIBUTE_HANDLE_LIST` 精确放行，`addchdir_np`→`lpCurrentDirectory`，`envp`→双 NUL 环境块 |
| `waitpid` | ✅ **真实现** | 句柄表登记 + `WaitForSingleObject`；`WNOHANG` 支持；退出码按 `(code&0xff)<<8` 编码，`WEXITSTATUS` 与 Linux 一致 |
| `kill` | ✅ **真实现（部分）** | `sig 0` = `OpenProcess` 存在性探测；`SIGKILL/SIGTERM/SIGINT` = `TerminateProcess`；其余信号号 `EINVAL`（不假装投递成功） |
| `getcontext` | ✅ **真实现** | `RtlCaptureContext` → 按 glibc x86_64 的 `REG_*` 顺序填 `gregs[]`（RIP/RSP/RBP + 通用寄存器） |
| `pthread_getattr_np` | ✅ **真实现（仅当前线程）** | 从 TEB 取 `StackBase/StackLimit`；其他线程 TEB 不可达 ⇒ 返回 -1，调用方跳过 |
| `backtrace` 家族 | ✅ **真实现** | `RtlCaptureStackBackTrace`；`backtrace_symbols` 给地址文本（无 PDB 符号化） |
| `sigaction` | ⚠️ **部分实现** | `SIGINT/SIGBREAK/SIGTERM` → `SetConsoleCtrlHandler`（能真接住 Ctrl-C/关闭事件）；其余信号接受注册但**永不触发** |
| `setrlimit` | ⚠️ **部分实现** | `RLIMIT_AS` → Job Object 的 `JOB_OBJECT_LIMIT_PROCESS_MEMORY`（失败则**响亮返错**，不假装生效）；`RLIMIT_NOFILE/RLIMIT_CORE` 恒成功（Windows 无对应硬限） |
| `fork` | ❌ 显式桩（**不可实现**） | 要复制地址空间，Windows 无等价物。但 runtime 的 spawn 快路径走 `posix_spawnp`，成功即不碰 fork |
| `setcontext` / `swapcontext` / `sigaltstack` / `sigsuspend` | ❌ 显式桩 | 换栈恢复 / 备用信号栈在 Windows 上不存在 |
| `fchmod` / `chown` | ✅ 成功空操作 | Windows 无 POSIX 权限模型 |

> **告警分两档**：
> `px_win_shim_warn()` 默认打印（功能会坏）；
> `px_win_shim_note()` 仅 `PX_WIN_SHIM_DEBUG=1` 时打印 —— 用于 runtime **已有显式兜底**的项
> （`sigaction` / `getcontext`）。这不是「静默降级」：降级发生在 runtime 的显式分支里。

---

## 3 已知语义差异（必须知道，不是 bug）

| 项 | Linux | Windows | 影响 |
|---|---|---|---|
| 文件时间精度 | `st_mtim` 纳秒 | `st_mtime` 秒 | `mtime_ns` 末 9 位恒 0 |
| 并发 GC | 信号中断 + ucontext 扫描 | 无 → 单线程回收 | 多线程下回收时机不同；STW 不存在 |
| 进程模型 | `fork` + `exec` | `posix_spawnp` → `CreateProcess`（`fork` 无等价物） | 子进程/捕获/退出码可用；`fork` 本身不可用 |
| 权限位 | 完整 mode | 只有只读位 | `chmod` 基本无效 |
| 文本/二进制 | 无区别 | 有区别 | 已由 `open`/`fopen` 强制二进制统一 |
| stdio 换行 | `\n` | 控制台：输出 `\r\n`；**重定向（管道/文件）：不转换**（0.1.0 起 `_setmode(_O_BINARY)`） | 控制台显示正确；重定向后与 Linux **逐字节一致** |
| AF_UNIX 套接字文件 | `S_IFSOCK` 特殊文件 | 原生档：Windows socket 文件；**降级档：普通文本文件（内容是端口）** | `ls -l` 类型不同；端口文件可被误读/误删（删掉后新连接报 `ENOENT`，与 Linux 删 socket 文件同义） |
| AF_UNIX 路径不存在 | `connect` → `ENOENT(2)` | 同（降级档读不到端口文件也返回 `ENOENT`） | 一致 |
| `SO_RCVTIMEO` 单位 | `timeval` | winsock 是 `DWORD` 毫秒 → 由垫片转换 | 上层写法不变 |

---

## 4 怎么验（三条命令）

```bash
# 1) 交叉编译（干净克隆即可）
./tools/px build --target x86_64-windows examples/hello.px

# 2) 在服务器上用 wine 跑（见 docs/WIN_CROSS_ENV.md 的 pxwin）
pxwin examples/build/hello

# 3) 打开垫片调试档，看哪些桩被触达
PX_WIN_SHIM_DEBUG=1 pxwin examples/build/hello
```

**判据（P0-C1）**：同一份 `.px`，Linux 产物与 Windows 产物输出一致（行尾归一化后逐字节相等）。

---

## 5 本轮补齐的实测证据（2026-12-01）

环境：zig 0.16.0 交叉编译 + 容器 wine 8.0（`pxwin 0.1.0`）。

| 用例 | 覆盖 | 结果 |
|---|---|---|
| `shimtest.exe`（垫片直测） | epoll 套接字就绪 / epoll 管道就绪 / spawn+文件重定向 / spawn+管道捕获 / getcontext / backtrace / setrlimit | **ALL-PASS（fails=0）** |
| `os_capture`（PuXian 层） | `cmd.exe /c echo`：stdout、stderr、退出码 7 | `rc=0 out=hi` / `err=boom` / `rc3=7` ✅ |
| `examples/p4_http_server.px` | GET 路由 / query / POST form / 404 / JSON 头 / HEAD / multipart / URL 解码 / 中文路径 | **P4 HTTP SERVER TESTS PASSED** ✅（Linux 与 Windows 同一套断言） |
| GC 压力对拍 | 10 万次 `[i, i*2, "s"+str(i)]` 分配 | Linux `15000438890` = Windows `15000438890` ✅ |
| `pxc.exe --emit-c` | Windows 上的自举编译器 | 与 Linux 宿主产出的 C **逐字节一致**（仅 CRLF 差异）✅ |

### 这轮踩到并修掉的三个真 bug（都写进了 README 的坑位表）

1. **spawn 泄漏句柄 ⇒ 父进程等 EOF 永久挂死**
   `DuplicateHandle`/`CreateFile` 造出的标准句柄副本在 `CreateProcess` 之后没关，
   父进程自己攥着管道写端 ⇒ 读端永远等不到 `ERROR_BROKEN_PIPE`，`os_capture` 直接卡死。
   （表现：`px_sub.exe` 在 wine 里静默无输出、CPU 空转。）

2. **管道 EOF 未映射成 POLLHUP ⇒ poll 空转**
   `PeekNamedPipe` 在写端关闭后返回 FALSE，旧实现把它当「不是管道」，POLLIN 永不就绪。
   修法：`ERROR_BROKEN_PIPE / ERROR_PIPE_NOT_CONNECTED / ERROR_HANDLE_EOF`
   → `POLLIN|POLLHUP`（epoll 侧同理给 `EPOLLIN|EPOLLHUP`）。

3. **非阻塞 connect 的错误码口径**
   winsock 的 `WSAEWOULDBLOCK` 在 `connect` 上表示「连接进行中」= POSIX `EINPROGRESS`，
   而不是 `EAGAIN`。旧映射按通用规则翻成 `EAGAIN`，runtime 的 HTTP 客户端
   `if (rc < 0 && errno != EINPROGRESS)` 判成失败 ⇒ `http_get` 报「连接失败 (11)」。

### W08 · AF_UNIX 实测（2026-12-01，wine 8.0 = 降级档）

判据：`tests/win32/w08_afunix.px` 在 Linux 与 Windows 上输出**逐字节一致**（行尾归一化后）。

```
PASS 0 套接字就绪 path=w08_afunix.sock
PASS 1 GET /ping status=200 body=pong
PASS 2 POST /echo status=200 body=hello-普贤
PASS 3 GET /nope status=404
PASS 4 GET /big body_len=20000
PASS 5 路径不存在 errno=2
PASS 6 unlink 后重建 ready=true status=200
── ok=7 fail=0
```

**这一轮又抓到两个真 bug（都是「静默错」型，Linux 上永远看不见）：**

4. **`write()/read()` 对套接字 fd 直接 EBADF**
   POSIX 上 `read/write` 同时管文件与套接字（`unix_connect()` 的文档就是「用 read/write 收发」），
   而 Windows 的 CRT `_read/_write` 只认文件句柄。修前：AF_UNIX 上 `write(fd,…)` 恒 `-1`，
   `http_unix` 报「连接关闭」，裸 `unix_connect` 一个字节都发不出去。
   修法：`runtime.h` 增加 `PX_IO_READ/PX_IO_WRITE` 单一入口（Linux 直连 `read/write`，
   Windows 走**按 fd 类型分派**的 `px_win_read/px_win_write`），`runtime.c` 只在
   `px_io_read/px_io_write` 两处改用该入口 —— 核心逻辑仍不见 `#ifdef`。

5. **`SO_RCVTIMEO` 单位错位：`timeval` 被当成毫秒**
   runtime 写的是 POSIX `struct timeval{180,0}`（180 秒），winsock 读的是**第一个 DWORD**
   ⇒ `tv_sec=180` 变成 **180 毫秒**、`tv_sec=2` 变成 **2 毫秒**。
   症状极隐蔽：本地 unix 套接字**第一次**请求能成（数据已在缓冲），之后全部
   `ETIMEDOUT(138)`。修法：垫片在 `setsockopt/getsockopt` 上对这两个选项做
   `timeval ⇄ DWORD 毫秒` 转换。

### W10 · 编辑侧工具链（2026-12-01）：标准流文本模式把协议打坏

把 `pxfmt / pxlint / pxlsp / pxcheck / pxtest` 都编成 Windows 原生 exe 之后，
**唯一跑不起来的那个恰好暴露了一条平台级 bug**：

```
pxlsp.exe < lsp.in     →  零输出、退出码 0
```

根因不是 LSP，而是 **CRT 标准流的文本模式**：

```
输入 97 字节（含 2 个 \r\n 定界）  →  read(0, …) 只拿到 95 字节
bytes_find(buf, "\r\n\r\n")        →  null   （\r 被吃成 \n）
⇒ jr_pull 认为「帧还没收全」→ 再 read → EOF → 静默退出
```

修法（`px_win_ctor`）：`_isatty()` 为假时对 fd 0/1/2 调 `_setmode(_O_BINARY)`；
真控制台仍保留文本模式（否则 Win32 控制台阶梯错行）。修后：

```
len=97  find=18                     ← 与 Linux 逐字节一致
pxlsp initialize 响应 256 字节        ← 与 Linux 版逐字节一致
```

> 教训：**「控制台看着正常」不等于「字节流正确」**。凡是做协议（LSP / HTTP / 帧）的
> 程序，标准流必须是二进制 —— 这条在 Linux 上根本不需要想，所以也最容易漏。

### 版本规则
工具脚本（`pxwin` 等）版本号一律 **`0.<minor>.<patch>`**，每段 0..999；
不出现 `1.0` / `2.0` 这类大版本号。首个 0.x 版本为 `0.1.0`。

