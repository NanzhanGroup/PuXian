# PuXian 运行时 Windows / macOS 原生移植 —— 缺口清单与施工图

> 状态：**调研完成，工程未开工**（2026-11-30 · 东月实测）
> 读者：接手这件事的工程师（不需要读过 M442/M453 的上下文）
> 一句话结论：**编译链已经通了**（zig cc + 366 行垫片 → 真 PE32+ exe），
> **真正缺的是运行时的平台层与 native 分层**，不是字节码、不是编译器、也不是「有没有 VM」。

---

## 0 为什么会有这份文档

用户问过三件事，答案都在这里：

| 问题 | 答案 | 依据 |
|---|---|---|
| `.pxe` 能不能在 Win/Mac 跑？ | 能跑的前提是**有宿主**；`.pxe` 本身平台无关 | `.pxe` = 96B 头 + 8B 定长指令（78 个操作码）+ 常量/名字/全局/函数四表 + crc32/sha256 |
| 要不要先写 Go VM？ | **不要**（会把一条正确的轨拆成两条要对拍） | 现成 `bootstrap/pxvm` 就是 C 宿主；三条轨（解释/静态 C/.pxe）等价判据已成型 |
| 要不要把字节码转汇编？ | **不要**（收益上限实测 = 逼近 -O0，跨平台零帮助） | 100 万次 int 累加：C -O0 61ms · pxvm 125ms/10万 = 20.5×C-O0；源码解释轨慢 pxvm 141× |

**要做的只有一件事：把 C 运行时的平台层补起来，并按平台给 native 分档。**

---

## 1 已经证实的事实（可复核）

```
产物        hello.exe  3,306,496 B  PE32+ executable (console) x86-64, for MS Windows
同源 Linux  3,299,520 B              ⇒ Windows 版只大 6,976 B（+0.2%）
依赖 DLL    WS2_32.dll + api-ms-win-crt-*（UCRT，Win10+ 自带，无需另装运行库）
工具链      zig 0.16.0（clang 21 后端），包装成 x86_64-w64-mingw32-gcc 供 tools/px 识别
垫片        19 个头文件 / 共 366 行（全文见附录 A）
源码改动    **2 行**（runtime.c:10061 st_mtim → st_mtime；runtime.c:31613 tm_gmtoff → GetTimeZoneInformation）
```

收敛过程（7 轮，每轮剩余编译错误数）：

| 轮 | 剩余 error | 主要缺口 |
|---|---|---|
| 1 | 4 | `poll.h` / `sys/epoll.h` / `sys/socket.h` 等头不存在 |
| 2 | 20 | `ucontext` 的 `REG_*` 索引、`SO_REUSEPORT` |
| 3 | 20 | `sigaction` / `siginfo_t` / `pthread_getattr_np` |
| 4 | **156**（放开 error-limit 看全貌） | 33 个函数 + 19 个宏 + 2 个结构体成员 |
| 5 | 18 | `mkdir` 两参、`fcntl` 变参、`sockaddr_un` |
| 6 | 1 | `pthread_sigmask` 在 mingw 里本就是宏 |
| 7 | **0** | runtime.c → COFF 2.33 MB，链接成功 |

仓库里**本来就有的** Windows 资产（不是空壳，2026-09-06 入库）：
```
runtime/mbedtls/lib-windows/libmbedtls.a      1,322,708 B
runtime/mbedtls/lib-windows/libmbedx509.a       334,768 B
runtime/mbedtls/lib-windows/libmbedcrypto.a   3,090,984 B
runtime/third_party/zlib/lib-windows/libz.a     399,072 B
runtime/third_party/sqlite3/sqlite3-windows.o 4,957,319 B
```
`tools/px` 里 **`--target x86_64-windows` 已经实现**（Issue 14 W1）：
折叠 `cc=x86_64-w64-mingw32-gcc` + `lib-windows` 库布局 + 默认 `--no-quic`，
缺工具链时直接给三条获取路径，并写明「CI 已用 zig cc」。

### 1.1 垫片已入库 + 干净克隆可复现（2026-11-30 晚补记）

> 上面那 19 个头 / 366 行原本**只存在于作者本机**，干净克隆编不过。
> 已按同一份缺口清单重建并入仓，位置 `runtime/win32/shim/`。

```
runtime/win32/shim/pxcompat.h        总垫片：类型/常量/宏/声明（唯一平台条件编译入口）
runtime/win32/shim/win32_compat.c    实现：真实现 60 项 / 显式桩 18 项（详见 docs/WIN32_SHIM.md）
runtime/win32/shim/poll.h  signal.h  ucontext.h  spawn.h  termios.h  execinfo.h
runtime/win32/shim/netdb.h  arpa/inet.h  netinet/{in,tcp}.h
runtime/win32/shim/sys/{socket,un,ioctl,mman,wait,resource,epoll,syscall,poll}.h
runtime/win32/shim/linux/futex.h
```
```
干净克隆验证（/data/code/PuXianForWin，HEAD 上一提交即可复现）：
  ./tools/px build --target x86_64-windows hello_win.px
  → 编译成功: build/hello_win （1,940,480 字节）  PE32+ executable (console) x86-64
  → wine 运行：hello windows / 4950          ✅ 与真机结果逐字节一致
```
与本文原记录的差异（都是**预期内**的）：
```
产物体积  1,940,480 B vs 原记 3,306,496 B —— zig 把调试信息拆到独立 .pdb（6.4 MB），
          exe 本身是优化后体积；行为不受影响
源码改动  由「2 行字面量」改为「2 个跨平台宏」——
          runtime.c 的两处仍各只改 1 行，但宏本身承载 Linux/Windows 双分支：
            PX_STAT_MTIME_NS(st)   Linux: st_mtim（纳秒） / Windows: st_mtime（秒）
            PX_TM_GMTOFF(&lt)        Linux: tm_gmtoff       / Windows: px_win_local_gmtoff()
          两者都定义在 runtime.h，**runtime.c 里不出现 #ifdef _WIN32**（纪律见 §5 第 8 条）
条件编译  全仓 `_WIN32` 出现处：runtime.h 的 2 个宏定义块 + 原有 runtime.c:2809 的
          pthread_atfork 一处。核心逻辑零分支 ✅
```

功能实测（wine 8.0 + 服务器无 GUI，均通过）：

| # | 覆盖 | 结果 |
|---|---|---|
| T1 | 纯计算 + 循环 + print | `hello windows` / `4950` ✅ |
| T2 | 列表/字典/字符串/递归/管道运算符/文件写读 | ✅（读回内容逐字节一致） |
| T3 | GC 压测：10 万次 `[i, 2i]` 分配 | ✅ 1.86 s，结果 `900000` 正确 |
| T5 | json_stringify/parse、now_ns、bytes、try-catch | ✅ 异常正确捕获 |
| T6 | mkdir / write_file / file_stat / list_dir | ✅ size=3 / count=1 |
| T7 | TCP：listen → connect → accept → send/recv（跨线程） | ✅ `ping`/`pong` 双向往返 |

### 1.2 B 目标（在 Windows 上写代码）：编译器本身已经能跑

> **这一步不需要新的移植工作** —— 仓库里已有编译器的 C 产物基准
> `selfhost/golden/compiler.c`（1.3 MB），把它和**同一套 Windows runtime .o**
> 交叉链接即可得到 `pxc.exe`。脚本：`tools/win32/build_pxc_win.sh`。

```
产物        pxc.exe  4,356,096 B  PE32+ executable (console) x86-64
前置        ./tools/px build --target x86_64-windows --full <任意>.px
            （--full 才会生成 26+ 个全模块 .o；自动裁剪的最小集只有 ~15 个，链编译器缺符号）
实测 1      pxwin pxc.exe --version
            → pxc 0.2.454 (普贤 PuXian · selfhosted M-B9a)          ✅
实测 2      pxwin pxc.exe --emit-c hello_win.px > win.c
            diff <(sed 's/\r$//' win.c) build/hello_win.c（Linux 宿主产出）
            → **逐字节一致**                                           ✅
```
⇒ 「编译器行为与宿主机无关」这条已被实测钉死。

**离「完整开发闭环」还差什么**（诚实边界 —— 下表已按 W07/W10 的进展改写）：

| 项 | 状态 |
|---|---|
| Windows 侧驱动 | ✅ **已做**：`tools/win32/px.cmd`（0.2.0）提供 `build / run / fmt / lint / lsp / test / doctor / version`；`.cmd` 而非 `.ps1` 是因为 PowerShell 默认执行策略会拦下载来的脚本 |
| 其余工具 | ✅ **已做**：`bootstrap/win32/` 下 `pxc / pxi / pxfmt / pxlint / pxlsp / pxcheck / pxtest` 七个原生 PE32+，均由 `tools/win32/build_bootstrap_win.sh` 复现；`pxfmt` 输出与 Linux 版**逐字节一致**，`pxlsp` 的 `initialize` 响应亦一致 |
| 发行包 | ✅ `dist/PuXianWin-0.2.0-x86_64.zip`（14.2 MB，含七个 exe + 预编运行时 + 头文件） |
| gcc/clang on Windows | ⚠️ 仍需用户自备一个 C 编译器（zig / MSYS2 mingw 均可，`px doctor` 会点名缺什么）；我们不在包里内置 |
| 子进程能力 | ✅ 驱动调编译器走 `posix_spawnp` → `CreateProcess`（`os_capture` / `os_spawn` 实测可用）；`fork` 仍无等价物 |

---

## 2 还没证实的事（诚实边界 —— 别把上一节当「已支持 Windows」）

- ~~**没跑过**~~ → **已验（2026-11-30，真机）**：`px-hello-windows.exe` 在 Windows 实机运行，
  输出 `hello windows` / `4950`（`4950 = 1+2+…+99`，循环与整数语义正确），与本文预期值一致。
  服务器侧另建了 wine 回归环境（zig 0.16.0 + 容器化 wine 8.0 + Xvfb），见 `docs/WIN_CROSS_ENV.md`。
  ✅ **垫片已入库**（2026-11-30 晚）：`runtime/win32/shim/`，干净克隆可直接
  `./tools/px build --target x86_64-windows`（见 §1.1 的复现记录与功能实测表）。
- **没验过**：~~并发 GC~~ / ~~HTTP 服务~~ / 子进程在 Windows 上的语义。
  更新（2026-11-30 晚）：**并发（spawn + chan + select）与 TCP 收发已在 wine 上跑通**；
  更新（2026-12-01）：**并发 GC 的 STW 已可用** —— W14 协作式安全点落地（无信号/ucontext
  也能停世界），判据双向可证：正控 21 ms / 负控（拔掉安全点）5000 ms，
  见 `docs/W14_COOP_STW.md` 与 `tests/win32/w14_coop_check.sh`。
  HTTP 服务面与子进程（fork/exec）**仍未做** —— 它们是 P1/P2 的施工项。
- **没做**：macOS 一次都没编过（但见 3.3：它比 Windows 容易得多）。

---

## 3 缺口四层（按「卡在哪一步」分类，而不是按文件）

> ⚠️ **本节是 2026-11-30 的调研原文**，状态已大幅推进。**逐条现在的状态看
> `docs/W19_PORT_GAPS.md`**（W19 对账表：每行给判据/代码位置 + 「必须修 / 永久差异」二分）。
> 本节保留原文是为了留住「当时怎么想的」；下面的「现状对照」小节随每轮更新。

### 3.1 A 层：编译期缺口（**已由垫片掩盖，但每一处都要真实现**）

垫片当前补掉的符号（这是实测清单，不是估计）：

```
函数  gmtime_r localtime_r timegm strptime strcasestr setenv unsetenv realpath
      pread pwrite fsync lstat pipe fchmod fcntl flock fork kill geteuid setuid
      setgid setsid setpgid posix_spawnattr_setpgroup dprintf readlink
      pthread_getattr_np backtrace sysconf
      mmap munmap mprotect ioctl
      tcgetattr tcsetattr cfmakeraw cfsetispeed cfsetospeed
      sigaction sigprocmask sigaltstack sigemptyset sigfillset sigaddset sigdelset
      getcontext setcontext swapcontext
      epoll_create1 epoll_ctl epoll_wait waitpid posix_spawnp + posix_spawn_* 一族
      poll（→ WSAPoll） mkdir（→ _mkdir）
宏    MAP_SHARED O_NONBLOCK F_GETFL F_SETFL POLLRDHUP MSG_DONTWAIT SHUT_RD SHUT_RDWR
      SIGKILL SIGPIPE SIGUSR1/2 SIGRTMIN/MAX SIGALRM SS_DISABLE SA_SIGINFO SA_RESTART
      SA_ONSTACK SA_NODEFER SIG_BLOCK/UNBLOCK/SETMASK WNOHANG WIFEXITED WEXITSTATUS
      WIFSIGNALED WTERMSIG S_ISLNK SO_REUSEPORT MSG_NOSIGNAL B9600…B921600 TCSANOW
      CLOCK_MONOTONIC_COARSE CLOCK_MONOTONIC_RAW POSIX_SPAWN_SETPGROUP AF_UNIX
结构  struct sigaction / siginfo_t / stack_t / sigset_t / termios
      struct sockaddr_un / struct rlimit / struct epoll_event / ucontext_t
```

**这些「能编过」不等于「能工作」。** 下面 B 层逐条说哪个是空操作。

### 3.2 B 层：语义缺口（**这才是真正的工作量**）

| 面 | 垫片现状 | 必须换成 | 影响 |
|---|---|---|---|
| `sigaction` / `sigaltstack` / `sigprocmask` | 返回 -1 / 0，**空操作** | `SetConsoleCtrlHandler` + 线程内异常处理；STW 改协作式 | **并发 GC 的 STW 信号机制在 Windows 上不存在** |
| `getcontext`（GC 寄存器快照） | 返回 -1 | `RtlCaptureContext` / `GetThreadContext`（需 SuspendThread） | 跨线程栈/寄存器保守扫描不可用 |
| `epoll_*` | 返回 -1 | **IOCP**（完成端口），不是就绪事件模型 —— 是改造不是替换 | `http_serve` / `ws` / `quic` 服务端面不可用 |
| `fork` / `posix_spawnp` | 返回 -1 | `CreateProcess` + 句柄继承 + pipe 重定向 | 子进程原语不可用（`exec_*`、`sh -c`） |
| `flock` / `fcntl(F_SETFL)` | 空操作 | `LockFileEx` / `SetNamedPipeHandleState`；非阻塞位用 `PIPE_NOWAIT` 或重叠 I/O | **PID 锁失效**（多实例同时启动不会被挡） |
| `termios` / `ioctl(FIONREAD/TIOCGWINSZ)` | 空操作 | `GetConsoleMode` / `PeekNamedPipe` | 终端交互、管道可读字节数 |
| `mmap` → `VirtualAlloc` | 语义未验证 | 需要核对 `mprotect`/`munmap` 与 GC 页管理的组合（GC 页面按 4K/64K 粒度？） | GC 堆行为 |
| `poll` → `WSAPoll` | 可用但有已知缺陷 | Windows <10 1809 的 `WSAPoll` 在 closed-socket 上报错；建议直接上 IOCP 或 `select`+`WSAEventSelect` | 网络面 |
| `AF_UNIX` | ✅ **已实现（W08，2026-12-01）** | Win10 1803+ 走 winsock 原生 `SOCKADDR_UN`；wine/Win7/Win8（实测 `WSAEAFNOSUPPORT=10047`）自动降级为「回环 + 端口文件」，**对外仍是路径即地址**（细节见 `docs/WIN32_SHIM.md` §2「C+ 档」） | 本地 IPC（`ws-push-*` 一类） |
| `fork` 语义 | — | **POSIX fork 在 Windows 上无等价物**：`gc_atfork_child` 那条路径要按「spawn 即新进程」重构（runtime.c:2809 现有 `#ifndef _WIN32` 正是这一处） | GC 软屏蔽层栈复位 |
| `TRYENTER` 用 `setjmp/longjmp` | 编得过 | mingw 的 `setjmp` 与 SEH 交互须实测（异常穿帧） | `try/catch` 语义 |

**现状对照（2026-12-01 补齐后，逐行对应上表）**

| 面 | 现状 | 实测 |
|---|---|---|
| `sigaction` | ⚠️ 部分：`SIGINT/SIGBREAK/SIGTERM` → `SetConsoleCtrlHandler` 真接住；其余信号「注册成功但永不触发」（W13 起 GC 用「真投一次」自证，不再信返回值） | — |
| `getcontext` | ✅ 真实现：`RtlCaptureContext` → glibc 顺序 `gregs[]` | `rip=0x1400056a6 rsp=… rbp=…` |
| `epoll_*` | ✅ 真实现：`WSAPoll` + `PeekNamedPipe` 模拟水平触发（**不是 IOCP**，调用点零改动）。**W19 起服务面真的启用事件循环**（此前 Windows 走 `#else` 空操作 ⇒ 空闲 keep-alive 占住 worker）。IOCP 设计稿见 `docs/IOCP_DESIGN.md`（**未立项**，触发条件已写明） | 服务面已可用：`p4_http_server` 全绿、`w08_afunix` 7/7、`w19_evloop` 700×3 全绿；限制：`epoll_wait` 为 O(n) 重扫（700 fd ≈7ms/次），登记表上限 65536（W18 起不再 256） |
| `fork` / `posix_spawnp` | `posix_spawnp` ✅ 真实现（`CreateProcess` + 句柄列表 + 管道重定向）；`fork` ❌ 无等价物 | `os_capture` rc/stdout/stderr/退出码全对 |
| `flock` / `fcntl` | ✅ `flock` → `LockFileEx`；`fcntl` 只 `F_GETFL/F_SETFL` | — |
| `termios` / `ioctl` | ✅ `GetConsoleMode` / `PeekNamedPipe` | — |
| `mmap` | ✅ `VirtualAlloc` / `MapViewOfFile` / `VirtualProtect` | GC 10 万次分配与 Linux 同结果 |
| `poll` | ✅ `WSAPoll`（套接字）+ `PeekNamedPipe`（管道）；**补了管道 EOF→POLLHUP** | `os_capture` 不再挂死 |
| `AF_UNIX` | ✅ 真实现（W08）：Win10 1803+ 原生；其余自动降级「回环 + 端口文件」 | `w08_afunix` 7 条断言，两边逐字节一致 |
| `setrlimit` | ⚠️ 部分：`RLIMIT_AS` → Job Object（失败则响亮返错） | — |
| `TRYENTER` / `setjmp` | ✅ 已实测（W04）：6 组穿帧用例（深帧 40 层 / catch 内再抛 / 跨 native 帧 / 捕获后再分配 / 反复抛 50 次 / 捕获后控制流） | `w01_trycatch` 两边逐字节一致 |
| **路径层（UTF-8 / 长路径）** | ✅ 真实现（W11）：全部文件 API 走 W 系列，中文/空格/`>260` 均可 | `w11_paths` 28 行一致；`longpath_prefix=21` 自证 |
| **并发 GC 的 STW** | ✅ **已实现（W14）**：协作式安全点 —— VM 指令边界 / 分配出口 / I/O 返回 / 临界区出口四处停车，「阻塞在系统调用 / 等注册锁 / 等条件变量」三种状态按「已停」采信；任何中途返回都放弃 sweep | `w14_coop_check`：正控 21 ms（Linux 0 ms）/ 负控拔掉安全点 5000 ms；`w14_coop_stw` 两边逐字节一致 |

服务端面不再「缺」：`examples/p4_http_server.px`（GET/query/POST/404/JSON/HEAD/multipart/URL 解码/中文路径）
在 Windows 产物上整套断言通过，与 Linux 产物同一套判据。

> 自有 runtime 代码里，平台条件编译**总共只有 1 处**（`runtime.c:2809` 的 `#ifndef _WIN32`，包住 `pthread_atfork`）。
> 也就是说：**移植面从来没有被设计过，现在是从零建立。**

### 3.3 C 层：native 分档（358 个，实测唯一名数 / 359 次注册）

按名字前缀的实测分布（`px_set_global("…")` 去重）：

```
os 15 · ws 14 · bytes 14 · aes 12 · tcp 10 · http 9 · img 8 · sqlite 7 · rsa 7
regex 7 · json 7 · tls 6 · session 6 · udp 5 · hmac 5 · font 5 · base64 5 · xml 4
s3 4 · sha256 4 · zip 2 · tz 2 · env 3 · file 3 · ed25519 3 · bus 3 · …
```

施工时请**逐条**标注（建议做成与 `runtime/native_mod_map.txt` 同类的机器可读清单，
这份清单本身就该有一条门守着 —— 见 M456 建议 ②）：

| 档 | 含义 | 量级（按前缀粗分，需逐条确认） | 施工动作 |
|---|---|---|---|
| **A 纯计算** | 不碰内核对象：str/bytes/json/regex/base64/hex/base32/aes/rsa/ed25519/sha/hmac/zlib/zip/xml/时间日期/字典列表/math | 大约一半以上 | 直接编，零改动 |
| **B 文件与进程** | file_/dir_/os_/env/exec/stat/rename/chmod/cwd/argv/exit/sleep | 数十 | 走 Win32 API 映射（`_stat64`/`CreateFile`/`FindFirstFile`），**注意路径分隔符与 UTF-16** |
| **C 网络与服务** | tcp_/udp_/http_/ws_/tls_/session_/s3_/sqlite_/mysql_/bus_/quic|h3 | 数十 | ~~必须 IOCP~~ **实测：WSAPoll 模拟 epoll 够用**（W08 起，W19 起 keep-alive 空闲连接交事件循环）；TLS 走 mbedtls（已有 windows 静态库）；QUIC 无（见 D）；IOCP 是性能项（`docs/IOCP_DESIGN.md`，未立项） |
| **D 无实现** | ~~onnx（依赖 onnxruntime 面）~~ **更正：onnx 是纯 C 实现**（`runtime/onnx_proto.c/onnx_tensor.c/onnx_ops.c`，不链 onnxruntime） | 9 | QUIC(quic_/h3_) 是唯一真缺件（默认 `--no-quic`）；onnx 在 Windows 上「可编」，**性能/算子覆盖待真机实测** |

### 3.4 D 层：外部 C 库

| 库 | Windows 静态库在仓库里？ | 说明 |
|---|---|---|
| mbedtls | ✅ `runtime/mbedtls/lib-windows/` | 3 个 .a，齐 |
| zlib | ✅ `runtime/third_party/zlib/lib-windows/libz.a` | 齐 |
| sqlite3 | ✅ `runtime/third_party/sqlite3/sqlite3-windows.o` | 齐 |
| **ngtcp2 / nghttp3 / openssl-quictls** | ❌ | 现有方案是 **Windows 上裁掉 QUIC**（`--target x86_64-windows` 默认 `--no-quic`）。要保留 QUIC，需自编（且 openssl 的 QUIC 在 Windows 上要另外验证 `ngtcp2_crypto*`） |
| onnxruntime | ❌ | 建议 Windows 档不做 |
| msquic（替代路线） | — | 若要 Windows 上的 HTTP/3，msquic 是比移植 ngtcp2 现实的路，但那是新依赖 |

### 3.5 macOS（结论：比 Windows 容易，但没有一次编译记录）

- 自有 runtime 里 `__APPLE__` / `__MACH__` 条件编译 **0 处**（同样是从零开始）。
- 但 POSIX 面齐全：真正的缺口只有 **`epoll` → `kqueue`**（实测调用点：`epoll_ctl` 11 · `epoll_wait` 12 · `epoll_create1` 1，共 24 处，一一对应可替换）。
- `fork` / `AF_UNIX` / `pthread_create` / `flock` / `termios` / `mmap` 全都有。
- 所以 macOS 的施工量 ≈「24 处 kqueue 替换 + 少量 `#ifdef` + 一次真机验证」，
  和 Windows 的「信号/GC/IOCP/进程模型重构」不是一个量级。

---

## 4 施工图（四阶段，每阶段自带验收判据）

> 原则：**每一阶段都必须能独立交付且能被机器判据守住**，不要一次改到底。
> 判据纪律照本仓习惯：正控 + 负控 + 前提自证。

### P0 · 纯计算档可用（预估 1–2 周）

做什么：
1. 垫片正式入仓（改名 `runtime/win32/`，逐文件加注释说明「真实现 / 暂桩」）；
2. 把 3.2 表里**与纯计算无关**的桩保留，但**在运行期显式报错**（不许静默返回 -1 后继续跑）；
3. 让 GC 走「单线程显式回收」路径（`g_gc_precise=0` + 无并发 GC），
   即「不依赖信号、不依赖 ucontext」的最小可运行配置；
4. `px build --target x86_64-windows` 端到端：源码 → exe → 运行。

验收判据（建议做成 `selfhost/check_win_p0.sh`）：
```
C1  同一 hello.px，Windows exe 与 Linux 静态产物输出**逐字节一致**
C2  A 档 native 抽样 30 个（str_/json_/regex/base64/aes/sha256/zlib/zip/dict/list）
    在 exe 上全绿，且与 Linux 结果对拍
C3  内存：跑 10 万次分配后 RSS 不增长（GC 真回收，不是泄漏）
C4  N1 负控：故意把某个 A 档 native 返回值改错 ⇒ 对拍必红
C5  N2 前提自证：确认被测 exe 确为 PE32+（file/objdump 读头）
```

### P1 · 文件与进程档（预估 1–2 周）

做什么：B 档 native 的 Win32 映射；`flock` → `LockFileEx`（PID 锁必须真生效）；
`exec_*` / `sh -c` → `CreateProcess`；路径分隔符与 UTF-8↔UTF-16 转换统一在一处。

验收判据：
```
C1  PID 锁：同目录起两个实例 ⇒ 第二个必须被拒（负控：删掉 LockFileEx ⇒ 必绿 ⇒ 判据失效）
C2  file_*/dir_* 全档正控：读/写/追加/stat/rename/删除/权限位（Windows 的只读位语义单独说明）
C3  exec_sh("echo hi") 返回 "hi"
C4  路径：中文/空格/长路径（>260 用 \\?\ 前缀）各一例
```

### P2 · 服务面（预估 1–2 个月，**建议单独立项**）

做什么：网络栈换 IOCP；`http_serve` / `ws` / `tcp_*` / `udp_*` 全档；
`AF_UNIX` 用 Win10 1803+ 真实现，老系统降级命名管道。
**不建议在 P2 里做 QUIC**（ngtcp2 的 Windows 移植是另一件事）。

验收判据：
```
C1  http_serve 起服 → curl 1000 并发 × 10k 请求零失败（与 Linux 版吞吐对拍，容差 ±20%）
C2  ws 双向 echo 压测（含半关闭、RST）
C3  端口残留扫描门（M430 的口径）在 Windows 上同样适用
C4  负控：把 IOCP 的完成键处理写错一处 ⇒ C1 必红
```

### P3 · 可选（不建议现在做）

QUIC/HTTP3（ngtcp2 或 msquic）· ONNX · 字体渲染 · 图形。

---

## 5 陷阱清单（踩过或必然会踩的）

1. **`st_mtim`**：Windows `struct stat` 没有 `st_mtim`，只有 `st_mtime` → 纳秒精度丢失，需要 `GetFileTime` 补。
2. **`tm_gmtoff`**：没有；用 `GetTimeZoneInformation` 算（注意 `Bias` 是 UTC=local+bias，符号是反的）。
3. **`setjmp` 与 SEH**：`TRYENTER` 依赖 `setjmp/longjmp`，在 mingw 下跨 SEH 帧的 `longjmp` 行为必须实测，否则 `try/catch` 会静默失效。
4. **`WSAPoll` 的已知缺陷**：Win10 1809 之前对已关闭 socket 会返回 `WSAENOTSOCK`；不要依赖它做服务面。
5. **`AF_UNIX`**：Win10 1803+ 才有，路径是 `\\?\pipe\` 之外的普通路径但长度/字符集受限。
6. **UCRT**：`api-ms-win-crt-*` 在 Win10+ 自带；Win7/8 需要装 VC++ 2015-2022 运行库。若目标含 Win7，得静态链 CRT（`-static` 对 mingw 的 CRT 是否成立要验证）。
7. **SmartScreen**：未签名 exe 会拦；发布给用户的产物要么签名，要么在 README 写清「更多信息 → 仍要运行」。
8. **`#ifdef _WIN32` 会污染语义**：本仓的判据是「三轨等价」，平台分叉必须**只出现在平台层**，不许渗进 runtime.c 的核心逻辑（否则 Linux 判据看不见 Windows 的行为）。
9. **不要把垫片当实现**：现在这 366 行里有 9 处返回 -1/0 的空操作。它们在 P0 阶段可以留，但**必须有运行期显式报错**；否则用户看到的是「函数返回了个怪值」而不是「这功能 Windows 不支持」。
10. **不要在 Windows 上裁 QUIC 就宣布「支持 Windows」**：`--target x86_64-windows` 默认 `--no-quic`，这是**能力缺失**，必须写进文档与 `--help`。

---

## 6 复现方法（可重跑，30 分钟）

```bash
# 1) 工具链：zig 作 mingw 包装（EPEL mingw64-gcc 亦可）
ZIG=/opt/zig/zig-x86_64-linux-0.16.0/zig
mkdir -p /tmp/zigwin && printf '#!/bin/sh\nexec %s cc -target x86_64-windows-gnu "$@"\n' "$ZIG" \
  > /tmp/zigwin/x86_64-w64-mingw32-gcc && chmod +x /tmp/zigwin/x86_64-w64-mingw32-gcc
export PATH=/tmp/zigwin:$PATH

# 2) 垫片：把附录 A 的 19 个文件放到 /tmp/zigwin/shim/，编译时加 -I/tmp/zigwin/shim
# 3) C 轨出 C 单文件，再与 runtime 各 TU 同 defines 编译、链接
./bootstrap/pxc build hello.px > hello.c
#    其余步骤见 /data/autodrive/20261130-px-win/build.sh（东月本机；含全部 defines 与库顺序）
```

产物自检：
```bash
file hello.exe              # PE32+ executable (console) x86-64, for MS Windows
objdump -p hello.exe | grep 'DLL Name'
```

---

## 7 不要做什么

| 想法 | 为什么不 |
|---|---|
| 先用 Go 写一个 VM，再谈跨平台 | 会把「三轨等价」变成四轨对拍；且 native 白名单/GC/协程都要重写，人月级 |
| 把 `.pxe` 转成汇编/JIT | 收益上限实测 20×（逼近 C -O0），对跨平台零帮助；还要为精确 GC 产出栈图 |
| 只补头文件就宣布「支持 Windows」 | 现在这 366 行就是这个状态：能编、能链、语义不全。会被用户当成「功能坏了」 |
| 在 `runtime.c` 里到处 `#ifdef _WIN32` | 会污染三轨等价判据；平台分叉只许在平台层 |

---

## 8 附录 A：366 行垫片全文

> 用途：证明「编译期缺口就这么多」，接手者可据此判断工作量。
> **它不是实现**，第 3.2 节的表才是施工重点。

### A.1 `pxcompat.h`（153 行，主垫片）

```c
/* pxcompat.h —— 实验用 Windows/POSIX 兼容垫片 */
#ifndef PX_WIN_COMPAT_H
#define PX_WIN_COMPAT_H
#ifndef _WIN32
#error "仅为实验"
#endif
#include <stddef.h>
#include <stdarg.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>
#include <io.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <sys/types.h>
#include <process.h>
#include <direct.h>
#include <winsock2.h>
#include <windows.h>
#include <pthread.h>

typedef long suseconds_t;
#define _SC_NPROCESSORS_ONLN 1
static inline long px_sysconf(int n){ (void)n; SYSTEM_INFO si; GetSystemInfo(&si); return (long)si.dwNumberOfProcessors; }
#define sysconf px_sysconf

#ifndef MAP_SHARED
#define MAP_SHARED 1
#endif
#ifndef O_NONBLOCK
#define O_NONBLOCK 0
#endif
#ifndef F_GETFL
#define F_GETFL 3
#define F_SETFL 4
#endif
#ifndef POLLRDHUP
#define POLLRDHUP 0x2000
#endif
#ifndef MSG_DONTWAIT
#define MSG_DONTWAIT 0
#endif
#ifndef SHUT_RD
#define SHUT_RD SD_RECEIVE
#endif
#ifndef SIGKILL
#define SIGKILL 9
#endif
#ifndef POSIX_SPAWN_SETPGROUP
#define POSIX_SPAWN_SETPGROUP 0x01
#endif
#ifndef S_ISLNK
#define S_ISLNK(m) 0
#endif
#ifndef WTERMSIG
#define WTERMSIG(s) ((s) & 0x7f)
#endif
/* 波特率占位（Windows 走 DCB 设置，termios 层本就不适用） */
#define B9600 9600
#define B19200 19200
#define B38400 38400
#define B57600 57600
#define B115200 115200
#define B230400 230400
#define B460800 460800
#define B921600 921600

#ifndef mkdir
#define mkdir(p,m) _mkdir(p)
#endif

/* ---- 时区偏移（原 tm_gmtoff）---- */
static inline long px_win_gmtoff(const struct tm *t) {
    (void)t;
    TIME_ZONE_INFORMATION tz; DWORD r = GetTimeZoneInformation(&tz);
    long b = -tz.Bias;
    if (r == TIME_ZONE_ID_DAYLIGHT) b -= tz.DaylightBias;
    return b * 60;
}

/* ---- 缺失函数 ---- */
static inline struct tm *px_gmtime_r(const time_t *t, struct tm *r){ struct tm *x = gmtime(t); if(!x) return 0; *r=*x; return r; }
#define gmtime_r px_gmtime_r
static inline struct tm *px_localtime_r(const time_t *t, struct tm *r){ struct tm *x = localtime(t); if(!x) return 0; *r=*x; return r; }
#define localtime_r px_localtime_r
static inline time_t px_timegm(struct tm *t){ return (time_t)_mkgmtime64((struct tm*)t); }
#define timegm px_timegm
static inline char *px_strptime(const char *s, const char *f, struct tm *t){(void)s;(void)f;(void)t;return 0;}
#define strptime px_strptime
static inline char *px_strcasestr(const char *h, const char *n){
    size_t ln = strlen(n); if(!ln) return (char*)h;
    for(const char*p=h;*p;p++) if(_strnicmp(p,n,ln)==0) return (char*)p;
    return 0; }
#define strcasestr px_strcasestr
static inline int px_setenv(const char*n,const char*v,int ow){(void)ow;return _putenv_s(n,v);}
#define setenv px_setenv
static inline int px_unsetenv(const char*n){return _putenv_s(n,"");}
#define unsetenv px_unsetenv
static inline char *px_realpath(const char*p,char*r){ return _fullpath(r,p,260); }
#define realpath px_realpath
static inline int px_pread(int fd,void*b,unsigned n,long long off){
    long long o=_lseeki64(fd,0,SEEK_CUR); if(o<0) return -1;
    if(_lseeki64(fd,off,SEEK_SET)<0) return -1;
    int r=_read(fd,b,n); _lseeki64(fd,o,SEEK_SET); return r; }
#define pread px_pread
static inline int px_pwrite(int fd,const void*b,unsigned n,long long off){
    long long o=_lseeki64(fd,0,SEEK_CUR); if(o<0) return -1;
    if(_lseeki64(fd,off,SEEK_SET)<0) return -1;
    int r=_write(fd,b,n); _lseeki64(fd,o,SEEK_SET); return r; }
#define pwrite px_pwrite
static inline int px_fsync(int fd){ return _commit(fd); }
#define fsync px_fsync
static inline int px_lstat(const char*p,struct stat*s){ return _stat64(p,(struct _stat64*)s); }
#define lstat px_lstat
static inline int px_pipe(int fd[2]){ return _pipe(fd,4096,_O_BINARY); }
#define pipe px_pipe
static inline int px_fchmod(int fd,int m){(void)fd;(void)m;return 0;}
#define fchmod px_fchmod
static inline int px_fcntl(int fd,int cmd,...){ if(cmd==F_GETFL){ (void)fd; return 0;} return 0;}
#define fcntl px_fcntl
static inline int px_flock(int fd,int op){(void)fd;(void)op;return 0;}
#define flock px_flock
static inline int px_fork(void){ return -1; }
#define fork px_fork
static inline int px_kill(int p,int s){(void)p;(void)s;return -1;}
#define kill px_kill
static inline unsigned px_geteuid(void){ return 0; }
#define geteuid px_geteuid
static inline int px_setuid(unsigned u){(void)u;return 0;}
#define setuid px_setuid
static inline int px_setgid(unsigned g){(void)g;return 0;}
#define setgid px_setgid
static inline int px_setsid(void){ return 0; }
#define setsid px_setsid
static inline int px_setpgid(int p,int g){(void)p;(void)g;return 0;}
#define setpgid px_setpgid
static inline int px_posix_spawnattr_setpgroup(void*a,int g){(void)a;(void)g;return 0;}
#define posix_spawnattr_setpgroup px_posix_spawnattr_setpgroup
static inline int px_dprintf(int fd,const char*f,...){
    char buf[2048]; va_list ap; va_start(ap,f);
    int n=vsnprintf(buf,sizeof buf,f,ap); va_end(ap);
    if(n>0) _write(fd,buf,(unsigned)(n< (int)sizeof buf ? n : (int)sizeof buf-1));
    return n; }
#define dprintf px_dprintf
static inline int px_readlink(const char*p,char*b,size_t n){(void)p;(void)b;(void)n;return -1;}
#define readlink px_readlink
typedef struct { size_t stacksize; void *stackaddr; } px_pthread_attr_t;
static inline int px_pthread_getattr_np(pthread_t t, px_pthread_attr_t *a){(void)t;(void)a;return -1;}
#define pthread_getattr_np px_pthread_getattr_np
#include <stdarg.h>
#endif
```

### A.2 `signal.h`（45 行）—— **全是空操作，见 3.2**

```c
#ifndef PX_SHIM_SIGNAL_H
#define PX_SHIM_SIGNAL_H
#include_next <signal.h>
#ifndef PX_SHIM_SIGSET_T
#define PX_SHIM_SIGSET_T
typedef struct { unsigned long __px_val[16]; } sigset_t;
#endif
typedef struct { int si_signo; int si_errno; int si_code; int si_pid; void *si_addr; } siginfo_t;
struct sigaction { void (*sa_handler)(int); void (*sa_sigaction)(int, siginfo_t*, void*); sigset_t sa_mask; int sa_flags; void (*sa_restorer)(void); };
#define SA_SIGINFO 4
#define SA_RESTART 0x10000000
#define SA_ONSTACK 0x08000000
#define SA_NODEFER 0x40000000
#ifndef SIGPIPE
#define SIGPIPE 13
#endif
#ifndef SIGUSR1
#define SIGUSR1 10
#endif
#ifndef SIGUSR2
#define SIGUSR2 12
#endif
#ifndef SIGRTMIN
#define SIGRTMIN 34
#define SIGRTMAX 64
#endif
#ifndef SIGALRM
#define SIGALRM 14
#endif
#ifndef SS_DISABLE
#define SS_DISABLE 2
#endif
typedef struct { void *ss_sp; int ss_flags; size_t ss_size; } stack_t;
#define SIG_BLOCK 0
#define SIG_UNBLOCK 1
#define SIG_SETMASK 2
static inline int sigemptyset(sigset_t*s){(void)s;return 0;}
static inline int sigfillset(sigset_t*s){(void)s;return 0;}
static inline int sigaddset(sigset_t*s,int n){(void)s;(void)n;return 0;}
static inline int sigdelset(sigset_t*s,int n){(void)s;(void)n;return 0;}
static inline int sigismember(const sigset_t*s,int n){(void)s;(void)n;return 0;}
static inline int sigaction(int n,const struct sigaction*a,struct sigaction*o){(void)n;(void)a;(void)o;return -1;}
static inline int sigprocmask(int h,const sigset_t*s,sigset_t*o){(void)h;(void)s;(void)o;return 0;}
static inline int sigaltstack(const stack_t*s,stack_t*o){(void)s;(void)o;return -1;}
#endif
```

### A.3 `sys/epoll.h`（18 行）—— **无等价物，必须换 IOCP**

```c
#ifndef PX_SHIM_EPOLL_H
#define PX_SHIM_EPOLL_H
#include <stdint.h>
#define EPOLLIN 0x001u
#define EPOLLOUT 0x004u
#define EPOLLERR 0x008u
#define EPOLLHUP 0x010u
#define EPOLLET (1u<<31)
#define EPOLL_CTL_ADD 1
#define EPOLL_CTL_DEL 2
#define EPOLL_CTL_MOD 3
#define EPOLL_CLOEXEC 0
typedef union epoll_data { void *ptr; int fd; uint32_t u32; uint64_t u64; } epoll_data_t;
struct epoll_event { uint32_t events; epoll_data_t data; } __attribute__((packed));
static inline int epoll_create1(int f){(void)f;return -1;}
static inline int epoll_ctl(int e,int o,int f,struct epoll_event*v){(void)e;(void)o;(void)f;(void)v;return -1;}
static inline int epoll_wait(int e,struct epoll_event*v,int m,int t){(void)e;(void)v;(void)m;(void)t;return -1;}
#endif
```

### A.4 `ucontext.h`（16 行）—— GC 寄存器快照用，Windows 需 `RtlCaptureContext`

```c
#ifndef PX_SHIM_UCONTEXT_H
#define PX_SHIM_UCONTEXT_H
#include <stddef.h>
typedef long greg_t;
typedef greg_t gregset_t[23];
/* glibc x86_64 REG_* 索引 */
enum { REG_R8=0, REG_R9, REG_R10, REG_R11, REG_R12, REG_R13, REG_R14, REG_R15,
       REG_RDI, REG_RSI, REG_RBP, REG_RBX, REG_RDX, REG_RAX, REG_RCX,
       REG_RSP, REG_RIP };
typedef struct { gregset_t gregs; void *fpregs; unsigned long __reserved1[8]; } mcontext_t;
typedef struct ucontext_t { unsigned long uc_flags; struct ucontext_t *uc_link;
    void *uc_stack; mcontext_t uc_mcontext; } ucontext_t;
static inline int getcontext(ucontext_t*u){(void)u;return -1;}
static inline int setcontext(const ucontext_t*u){(void)u;return -1;}
static inline int swapcontext(ucontext_t*o,const ucontext_t*n){(void)o;(void)n;return -1;}
#endif
```

### A.5 其余 14 个头（共 137 行，逐文件说明）

| 文件 | 行 | 内容 | 性质 |
|---|---|---|---|
| `sys/mman.h` | 13 | `mmap`→`VirtualAlloc`、`munmap`→`VirtualFree`、`mprotect` 空操作 | **语义未验证** |
| `spawn.h` | 15 | `posix_spawn*` 全族返回 -1 | 空操作 |
| `sys/socket.h` | 14 | 引入 winsock2 + `SO_REUSEPORT 0` / `MSG_NOSIGNAL 0` / `SHUT_RDWR` | 常量垫片 |
| `sys/un.h` | 9 | `sockaddr_un` 结构 + `AF_UNIX 1` | **Win10 1803+ 才真可用** |
| `sys/wait.h` | 9 | `waitpid` 返回 -1、`W*` 宏 | 空操作 |
| `termios.h` | 13 | 结构 + `tc*attr` 返回 -1 | 空操作 |
| `sys/ioctl.h` | 7 | `FIONREAD`/`TIOCGWINSZ` + `ioctl` 返回 -1 | 空操作 |
| `sys/resource.h` | 8 | `setrlimit` 返回 0、`getrlimit` 返回 -1 | 空操作 |
| `poll.h` | 6 | `poll`→`WSAPoll` | **可用但有已知缺陷**（见陷阱 4） |
| `pthread_extra.h` | 6 | `pthread_getattr_np` 返回 -1 | 空操作（线程栈扫描用） |
| `execinfo.h` | 4 | `backtrace` 返回 0 | 空操作 |
| `arpa/inet.h` `netdb.h` `netinet/in.h` `netinet/tcp.h` | 各 4 | 只 `#include <winsock2.h> <ws2tcpip.h>` | 纯转发 |
| `time.h` | 10 | 补 `CLOCK_MONOTONIC_COARSE/RAW` 常量 | 常量垫片 |

合计：`153 + 45 + 18 + 16 + 137 = 369` 行（含重复的 include guard 与空行；`wc -l` 实计 366）。

---

## 9 附录 B：这份文档用到的实测命令

```bash
# native 规模
grep -oE 'px_set_global\("[a-zA-Z0-9_]+"' runtime/runtime.c | sort -u | wc -l     # 358

# 平台相关调用点
for s in epoll_ctl epoll_wait epoll_create fork\( AF_UNIX SO_REUSEPORT pthread_create \
         ucontext sigaction getcontext flock termios ioctl mmap; do
  printf "%-16s %s\n" "$s" "$(grep -rn -- "$s" runtime/*.c runtime/*.h | wc -l)"; done

# 自有代码的平台条件编译（应为 0 / 仅 1 处 #ifndef _WIN32）
grep -nE "_WIN32|__APPLE__|__MACH__" runtime/runtime.c runtime/*.h
```

---

## 10 相关缺陷与后续编号（预留）

| 编号 | 内容 | 状态 |
|---|---|---|
| 976 | `build_pxvm.sh` aarch64 链接失败（QUIC 对象未剔除） | M454 已修 |
| 977 | release.yml `| tee` 缺 `pipefail`（失败被吞成假绿） | M454 已修 |
| 978 | 发布件清单齐全门（缺 pxvm 免检） | M454 已修 |
| **979–983** | 语言层四项（import fail-closed / REQUEST / MIME / mime_of）+ 文档 | M453 已修 |
| **GA-1 / GA-2** | middleware 钩子 / `client_ip` 与 `req.version` 口径 | 待 M456 |
| **待取号** | 本文件 P0 阶段（Windows 纯计算档） | 未立项 |
| **待取号** | macOS `epoll`→`kqueue`（24 处） | 未立项 |
| **待取号** | native 平台能力矩阵（A/B/C/D 机器可读清单 + 门） | 未立项 |
