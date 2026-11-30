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
| `socketpair` | 回环 TCP 对 | 真双向 |
| `close` | 分派：套接字 → `closesocket`，文件 → `_close` | 句柄登记表 |

**套接字 errno 映射**是这一层的关键：winsock 只置 `WSAGetLastError`，而 runtime 遍布
`errno == EAGAIN / EINTR / ECONNRESET` 的判断。每个入口都把 WSA 错误翻成 errno
（`WSAEWOULDBLOCK → EAGAIN`，注意 mingw 的 `EWOULDBLOCK=140` 与 `EAGAIN=11` 并不相等）。

### C 档 · 服务面 —— 部分真实现 / 部分显式桩

| API | 状态 |
|---|---|
| `poll` / 套接字全族 | ✅ 真实现（实测 TCP 双向收发） |
| `epoll_create1` / `epoll_ctl` / `epoll_wait` | ❌ **显式桩**（返回 -1 + 一次告警）。IOCP 是**不同模型**，P2 单独立项 |
| `syscall`（futex） | ❌ 显式桩 —— 并发 GC 的 STW 因此不启用 |

### D 档 · 无实现 —— 显式桩，且**必须响**

| API | 行为 |
|---|---|
| `fork` / `waitpid` / `posix_spawnp` / `posix_spawn_file_actions_*` | 返回 -1 + 告警；P1 用 `CreateProcess` 替代 |
| `sigaction` / `sigprocmask` / `sigaltstack` / `sigsuspend` / `kill` | 返回 -1 / 空操作。**并发 GC 的 STW 不存在** ⇒ runtime 走单线程回收 |
| `getcontext` / `setcontext` / `swapcontext` | 返回 -1；GC 退化为只扫自身 C 栈（`ucontext_t` 结构仍按 glibc 顺序保留，供静态代码编译） |
| `pthread_getattr_np` | 返回 -1 ⇒ 线程栈扫描自动跳过（不越界） |
| `setrlimit` | 返回 -1 —— 沙箱 `memory_mb` 在 Windows 上**不生效**，必须响亮失败 |
| `backtrace` 家族 | 空实现（无符号化意义） |
| `fchmod` / `chown` | 成功空操作（Windows 无 POSIX 权限模型） |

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
| 进程模型 | `fork` + `exec` | 仅 `exec*`（CRT，替换当前映像） | `exec_sh` / 管道式子进程不可用 |
| 权限位 | 完整 mode | 只有只读位 | `chmod` 基本无效 |
| 文本/二进制 | 无区别 | 有区别 | 已由 `open`/`fopen` 强制二进制统一 |
| stdio 换行 | `\n` | 输出 `\r\n` | 控制台显示正确；**逐字节对拍需归一化行尾** |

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
