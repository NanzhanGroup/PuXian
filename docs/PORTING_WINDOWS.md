# PuXian 运行时 Windows / macOS 原生移植 —— 缺口清单与施工图

> 状态：**P0 / P1 已完成并过真机验收；P2 功能全通、事件模型部分落地；P3 的 ONNX 功能面与真实模型都已过真机；QUIC/H3 自 M531（2026-12-22）起默认带（msquic 后端）**（2026-12-04 更新；QUIC 条 §0 见下）
> 读者：接手这件事的工程师（不需要读过 M442/M453 的上下文）
> 一句话结论：编译链早已通（zig cc + 垫片 → 真 PE32+ exe）；当前**真机自检 11/11 全绿、
> IOCP 完成端口在本机可用、700 并发 `ok=7000 bad=0`**；剩下的不是字节码、不是编译器、
> 也不是「有没有 VM」，而是**服务面的尾延迟归因**与 **native 分层**。
>
> ⚠️ **先读下面的「状态速览」**。§1–§4 是 2026-11-30 的调研原文（保留是为了留住
> 「当时怎么想的」），其中「未做 / 未验」的条目多数已完成；逐条现状以状态速览、
> `docs/WIN32_LEDGER.md`（W00–W38）与 `docs/W19_PORT_GAPS.md` 为准。
>
> ⚠️ **QUIC/H3 已不再缺（M531 · 2026-12-22）**：Windows 自 M531 起**默认带 QUIC/H3**（msquic 后端，
> `runtime_quic_msquic.c` · `msquic.dll` 运行期动态加载）；`--no-quic` 可显式裁。
> 本文件下文「QUIC ⛔ 未做 / 默认 `--no-quic`」均为 **2026-12-04 及更早的口径**，
> 缺件清点与验收见 [`QUIC_WINDOWS_GAP.md`](QUIC_WINDOWS_GAP.md) · 预研见 [`QUIC_WINDOWS_MSQUIC_PLAN.md`](QUIC_WINDOWS_MSQUIC_PLAN.md)。

---

## 状态速览（2026-12-04 更新）

> 本表是**唯一权威的现状**；每个单元的目标 / 判据 / 提交号见 `docs/WIN32_LEDGER.md`。

| 阶段 | 内容 | 状态 | 判据 / 证据 |
|---|---|---|---|
| **P0** | 纯计算档（编译 → exe → 运行、GC、try/catch） | ✅ **完成** | 真机 `selfcheck` 11/11；Linux↔Windows 逐字节对拍 `PASS 9 / FAIL 0` |
| **P1** | 文件 / 进程 / 路径 / 锁 | ✅ **完成** | 中文·空格·**364 字符**长路径真机通过（按磁盘侧码点核对）；`LockFileEx` 双实例带负控 |
| **P2** | 服务面（HTTP / TLS / SSE / vhost / WS） | 🟡 **功能全通，事件模型部分** | 真机 c=700 `ok=7000 bad=0`；IOCP 后端可用（`PX_WIN_IO=iocp`，探针 `nfail=0`） |
| **P3** | QUIC / ONNX / 图形 | 🟡 **ONNX 功能面 + 真实模型均已过真机（W51 / W52）；QUIC/H3 自 M531 起默认带（msquic 后端）；图形 ⛔ 未做** | ONNX（W51，hongfuyuan 真机）：解析面 12/12 三方一致 + 4/4 负控判红 + head16 逐字节 + 三轨 JSON 同 sha256；算子面 5/5 跑通 + 7/7 负控指名算子 + 复算/分档/等价三腿全绿；量化面 27/27 三方一致 + 14/14 负控指名算子。**真实模型（W52）**：生产 int8 bge（102,407,793 B / 1177 节点 / 363 initializer）端到端跑通（2.81 s / 2.25 s），DIMS `[1, 4, 768]`、NBYTES 12288、21 个算子全部已注册；与可信真值 `max_abs_err` **5.01e-06**（阈值 1e-4）· corr **1.000000**；**输出与 Linux C 轨逐字节相同**（不是「误差内相等」，是同一个字节串）；两次运行逐字节一致；改一个 token ⇒ 输出必变。**性能未测**。见 `docs/WIN32_LEDGER.md` W51 / W52。QUIC 是**能力缺失**：`--no-quic` 构建，四个入口都显式报错（门⑭）；缺件逐条清点见 `docs/QUIC_WINDOWS_GAP.md` |

**真机验收面板**（Windows 11 Home China · ACP=936 · 2026-12-01 · `D:\tmp`，跑完已删）

```
selfcheck（poll 档）      RESULT: ALL PASS -- 11/11
selfcheck（iocp 档）      RESULT: ALL PASS -- 11/11
IOCP 探针                 nfail=0   VERDICT: PASS
时延基线 c=700            ok=7000  p50 1.71ms  p90 5.79ms  p99 192.05ms  rps 16067
```

**三个还没解决的问题（诚实边界）**

1. **尾延迟归因（W38 → W39）**：换成完成端口对 `p99` 只有 −3%~−26%，而 `p50` 恒定 ⇒ W34 的
   「O(n) 重扫」推断被真机 A/B **否证**；W39 又查出 W38 留下的「池大小」实验用错了旋钮
   （`PX_SERVE_WORKERS` 对 `px_serve` 无效，真正的是 `opts{max_conn}`，默认 32）。
   目前有直接证据的是 **keep-alive 突发把池占满 → 有界队列堆积（`busy=32 queue=177`）→
   accept 背压 → 连接被拒**，且**访问日志落盘使拒连接翻倍**（同档 0 → 155–166，三次复现）；
   另有「风暴后服务粘住（`ok=0`）」这一可用性缺陷待查。见 `docs/W39_TAIL_ATTRIBUTION.md`。
   **W40 进展**：wine 台架两轮 70k 请求都完成（ok 54 968 / 55 022，失败 ≈0.23%，第二轮更快）
   ⇒ 「永久粘住」**未复现**（W39 那次是 pool=256 档且只跑一轮）；但确认并修掉了
   **队列满时 accept 逐条等 3s 的监听停摆**（accept 侧改 20ms 预算，旧 91s → 新 82s/69s）。
   另有一次「续服务路径也快拒」的改法被自己否证（吞吐 6 分钟只服务 21k）并撤回。
   **W43 进展**：把这一格压成「解压 → 敲 `storm.cmd` → 看四行」（N 轮 + 风暴后探活 +
   日志 file/nul 对照 + `-neg-probe` 负控），并先在台架自证（门⑳ 三例全过）。
   真机取证仍待补跑：本轮设备 `KR3S-39BK` 在传包时反复掉线，判据一条都还没在真机上跑；
   见 `docs/W43_STORM_REALBOX.md` §5。
   真机取证仍是待办：见 `docs/W40_ACCEPT_STALL.md` §6。
   两个待归因数：吞吐天花板 **8.0–8.6 k rps**（`c=8` 就封顶 ⇒ 跨 worker 串行化点）、
   **每请求 CPU 0.5–0.65 ms**（待 Linux 同源对拍）。
2. **2000 并发档的绝对时延**：真机只取到 700 档；wine 台架上结构性不可判（见 §5-20）。
3. **QUIC**：属能力缺失而非缺陷；要在 Windows 上支持需另立项移植 ngtcp2。

---

## 0 为什么会有这份文档

用户问过三件事，答案都在这里：

| 问题 | 答案 | 依据 |
|---|---|---|
| `.pxe` 能不能在 Win/Mac 跑？ | 能跑的前提是**有宿主**；`.pxe` 本身平台无关。**Windows 宿主 `pxvm.exe` 已随包发货（M532）**，`px build x.px --pxe` → `px run x.pxe` | `.pxe` = 96B 头 + 8B 定长指令（78 个操作码）+ 常量/名字/全局/函数四表 + crc32/sha256 |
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
干净克隆验证（/data/code/puxian，HEAD 上一提交即可复现）：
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
| 其余工具 | ✅ **已做**：`bootstrap/win32/` 下 `pxc / pxi / pxfmt / pxlint / pxlsp / pxcheck / pxtest / pxpar / pxvm` 九个原生 PE32+（pxpar 为 M525 补：Windows 轨 `px fmt` 的语法闸后端；pxvm 为 M532 补：`.pxe` 字节码宿主），均由 `tools/win32/build_bootstrap_win.sh` 复现；`pxfmt` 输出与 Linux 版**逐字节一致**，`pxlsp` 的 `initialize` 响应亦一致 |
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
  更新（2026-12-01）：**HTTP 服务面已可用** —— `px_serve` / route / TLS / SSE / vhost /
  中间件全部有门（W21–W24），真机 c=700 `ok=7000 bad=0`；子进程走
  `posix_spawnp → CreateProcess`（`w13_spawn_gc` 两边对拍）。**`fork` 仍无等价物**（永久差异，文档化）。
- **没做**：macOS 一次都没编过（但见 3.3：它比 Windows 容易得多）。
- **真机验收已做（2026-12-01，Windows 11 · ACP=936）**：`selfcheck.cmd` **11/11 PASS**
  （poll 档与 `PX_WIN_IO=iocp` 档各跑一遍）；IOCP 探针 `nfail=0`；中文/空格/364 字符长路径
  在编译轨与解释轨都通过 —— 且**按磁盘侧码点核对**，不信 `.px` 自带的 `list_dir`（W35 就被它骗过）。
- **仍然没验 / 验不了的**：
  · 2000 并发档的**绝对时延**（真机只取到 700 档）；
  · **`p99` 的归因**（换事件模型只 −3%~−26%，池大小尚未做判决性实验）；
  · **ONNX 的性能**（W51 取功能面、W52 取真实模型，两者都只回答「对不对」；「快不快」一条都没测。
    真实模型单次 2.81 s 是**一次性加载+单批 seq=4**的数字，不是吞吐判据；多批/变长/padding 面未验）；
  · Windows 侧 QUIC（能力缺失，见 §5-10）。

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
| **D 无实现** | ~~onnx（依赖 onnxruntime 面）~~ **更正：onnx 是纯 C 实现**（`runtime/onnx_proto.c/onnx_tensor.c/onnx_ops.c`，不链 onnxruntime） | 9 | QUIC(quic_/h3_) 是唯一真缺件（默认 `--no-quic`，逐条清点见 **`docs/QUIC_WINDOWS_GAP.md`**）；onnx 在 Windows 上「可编」，**W51 已过真机功能面**（解析 12/12 + 算子四腿 + 7 负控全红），**性能仍未测** |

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

### P0 · 纯计算档可用（预估 1–2 周）✅

> **状态（2026-12-01）：✅ 已完成。** 判据落地在 `selfcheck.cmd` 第 1/2 项（hello / trycatch）
> 与 `run_win32_tests.sh` 的 Linux↔Windows 逐字节对拍；C1–C5 已并入 W01/W06/W23。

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

### P1 · 文件与进程档（预估 1–2 周）✅

> **状态（2026-12-01）：✅ 已完成。** `flock → LockFileEx`（W12，带负控）、路径层
> `UTF-8 → 宽路径 + \\?\`（W11）、`exec_* → CreateProcess`（W13）；
> 中文 / 空格 / 364 字符长路径在真机按**磁盘侧码点**核对（W36）。`fork` 无等价物，属永久差异。

做什么：B 档 native 的 Win32 映射；`flock` → `LockFileEx`（PID 锁必须真生效）；
`exec_*` / `sh -c` → `CreateProcess`；路径分隔符与 UTF-8↔UTF-16 转换统一在一处。

验收判据：
```
C1  PID 锁：同目录起两个实例 ⇒ 第二个必须被拒（负控：删掉 LockFileEx ⇒ 必绿 ⇒ 判据失效）
C2  file_*/dir_* 全档正控：读/写/追加/stat/rename/删除/权限位（Windows 的只读位语义单独说明）
C3  exec_sh("echo hi") 返回 "hi"
C4  路径：中文/空格/长路径（>260 用 \\?\ 前缀）各一例
```

### P2 · 服务面（预估 1–2 个月，**建议单独立项**）🟡

> **状态（2026-12-01）：🟡 部分落地（B1 + B2a）。** `epoll_*` 已改成后端分派器，新增 IOCP 后端
> （完成包 → 每连接预读缓冲 → 真水平触发 → 背压 → `CancelIoEx` 收尾后才释放对象），
> 开关 `PX_WIN_IO=poll|iocp`，**调用点零改动**；真机 11/11（两档）+ `nfail=0`。
> 未做：`AcceptEx` 池、TLS 零拷贝、就绪队列（O(事件数)）；**默认档仍是 `poll`**。
> 下面 C1–C4 里「1000 并发 × 10k」在真机 700 档已达标（`ok=7000 bad=0`），1000 档待补测。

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
11. **发行包会取错 `.rtcache`**（W32）：打包脚本按「`.o` 最多的目录」挑运行时，并列时按字典序
    取到**最旧**一份 ⇒ 包里的 `mkdir/stat/opendir` 全是 CRT 的 ANSI 版，中文路径在真机变乱码，
    而 wine 永远绿（容器 ACP=65001，「当 ACP 解」与「当 UTF-8 解」恰好等价）。
    修：`pick_rtdir.sh`（取最新**合格**目录）+ `audit_pkg.sh`（审计不过拒绝出包）。
12. **`bin/*.exe` 可能是陈年产物**（W36）：构建脚本里有一行 `cp /tmp/pxi.exe`，而那个文件
    从来不由构建产生 ⇒ 拷到的是 `/tmp` 的历史遗留物（sha 对得上 W11 之前的版本）。
    修：`audit_pkg.sh` 查导入表（任何 exe 导入 CRT `_mkdir` ⇒ 拒绝出包）+ 安装前垫片自检。
13. **Windows 的默认存档就是坏的源文件**（W37）：UTF-8 **带 BOM** ⇒ `E L002 / R1001 未定义变量: 'print'`；
    **CRLF** ⇒ `E1001 非法字符: '\r'`。两条都指不到编码上，而且**在 Linux 上也复现**（只是 Linux
    编辑器默认不这么存）。修：词法入口 `normalize_source()`（只剥一个 BOM、只做 `\r\n→\n`，口径刻意窄）。
14. **判据必须对着「要发出去的那一份」取**（W32/W36/W37 三次复发）：不能对着「刚编出来的那份」、
    也不能对着「脚本现造的 fixture」。随包样本要真的被编译一次，否则它就是死文件。
15. **`WaitForMultipleObjects` 一次最多等 64 个句柄**（W34）：压测器 c≥65 时 `WAIT_FAILED`
    被忽略 ⇒「一个请求都没发」却判成功（`ok=0 rc=0`）。任何批量等待都要看返回值。
16. **`AcceptEx` 的完成包投给「监听套接字所关联的完成端口」**（W28）：不先把 listen socket
    关联就 `GetQueuedCompletionStatus` 只会拿到超时 err=258；同一支探针在 wine 上的「失败」
    曾被误读成「wine 的 IOCP 残缺」（W28 已推翻）。
17. **cmd 的四个坑**（W26/W33）：`verify.cmd` 撞内置命令 `verify on|off`；嵌套
    `for %%T in (…) do (…)` 在 wine 的 cmd 里漏展开；`set "F=c%C.txt"` 单百分号被吞；
    `if … set "X=%~2" & shift` 的 `&` 不分块。**自检脚本要 wine 与真机都绿才算成立**。
18. **`findstr` 的大小写**：wine 不区分、真机区分。`W08` 的「成功标记」曾因匹配到
    `w08_afunix.sock` 而假绿（真机立刻红）。
19. **端侧沙箱**：inbox 一类受保护目录是 auto-deny（不弹框），在那里做验收会「看着像写不进/删不掉」。
    真机验收放 `D:\tmp\<wNN>`，跑完即删。
20. **不要把台架噪声当结论**：wine 的 `wineserver` 是单线程分派器，700/2000 并发的绝对时延
    结构性不可判（同一份 exe、同一道门，10 分钟内 p99 跨 40 倍；c=200 两轮差 9.2 倍）。
    台架只判「功能 / 正确性 / 相对退化」，**绝对时延只在真机上取**。
21. **调参实验必须先自证「这个旋钮真的生效」**（W39）：`PX_SERVE_WORKERS` 对 `px_serve` 根本
    无效（它只管 `http_serve`/`sse_serve` 的 `fserve`），而 `px_serve` 的池是 `opts{max_conn}`。
    用错旋钮跑出的 12 档「完全一致」看起来像「池不是主因」，实际是旋钮空转。
    **自证方式：线程数 / 配置回显 / diag 行必验其一**（默认 39 vs `max_conn=256` 263）。
22. **风暴类缺陷必须跑成对的两轮**（W39）：同一档 `c=100 r=1000` 两轮，`pool=32` 与 `pool=256`
    的失败率在 {0%, 10.9%} 与 {22.7%, 0%} 之间来回翻转。单轮采样会得出相反的结论。
23. **`cp` 会毁掉时间戳判据**（W41）：门的第一次实现在临时包里用 `cp -f` 摆产物，
    拷贝把 mtime 刷成「现在」⇒「产物不早于源码」恒真，18:29 的老 exe 照样 PASS。
    凡是要拿 mtime 当判据的地方，**一律 `cp -p`**；能不用时间戳就别用（内容指纹更硬）。
24. **`--skip-build` 不信任 exe 的年龄**（W41）：包内 7 个自举工具逐个校「垫片指纹 +
    mtime ≥ 全部输入源」（`tools/win32/check_pkg_bins.sh`），任一不过即拒绝打包。
25. **mtime 判据在干净克隆上恒真**（W42）：`git checkout` 把源码与 exe 的 mtime 一律刷成
    checkout 时间 ⇒「产物不早于源」永远成立，哪怕 exe 是上一个版本编的、源码早已改过。
    改法：`bootstrap/win32/PROVENANCE.tsv` 记 `exe sha256 + size + src_digest`
    （`src_digest = sha256(排序后的 "sha256(文件)  相对路径" 文本)`），校验时逐项比对。
    写/验同源（`check_bin_src.sh --digest-only` 供 `write_provenance.sh` 调用），
    避免两边各写一遍排序规则导致永不相等。**mtime 只当第二道，内容指纹才是判据。**
26. **新增自举工具必须登记指纹**（W42）：`PROVENANCE.tsv` 里没有该工具行 ⇒ 直接 FAIL
    （缺行 = 忘了重建或忘了登记，不是「不校验」）。指纹表由
    `build_bootstrap_win.sh` 装车后自动写（`write_provenance.sh`），不要手改。
27. **wine cmd 会把「能用」和「不能用」都藏起来**（W43）：① wine 8.0 的 `findstr`
    对任何文件都返回空（连自己造的 CRLF 文件也一样）⇒ 台架上「零解析、零报错」，
    真机上才是对的 —— **台架静默、真机能跑**，这是最危险的差异形态，等于废掉自证手段；
    ② `call :label` 里打不开相对路径（`File not found`），主干里同一路径正常
    ⇒ 文件读取必须留在主干；③ `call :sub %%a` 的传参会被 `=` 二次切分
    （`ok=100` → `ok` `100`）⇒ 参数一律加引号，子程序用 `%~1`。
    **推论：任何要推给客户的 `.cmd` 必须先在本机 `pxwin --cmd` 跑通同一分支。**
28. **Windows 驱动 `px run` 漏了「脚本放末尾」这条中文（W51）**：解释器约定脚本是**最后一个参数**
    （`selfhost/interp.px`：`a[len(a)-1]`），Linux 的 `tools/px` 在 M106-S4 就修过并留了长注释；
    但 `tools/win32/px.cmd` 的 `:do_run` 仍是 `pxi.exe "%SRC%" !REST!`（脚本在首位）⇒
    **Windows 上 `px run <file> [args...]` 只要带参数就必挂**，报的是 `io: 读取文件失败 <最后一个参数>`
    （与真实病因毫不相干）。不带参数的探针、以及 `build` 后直跑 exe 都不受影响，所以 W43/W49/W50
    一直没暴露。修法一行：`pxi.exe !REST! "%SRC%"`；自证方式：故意传一个不存在的数据文件名，
    修前报「读取文件失败 <data>」、修后报数据侧真实错误。**这条对 `verify.sh` 类脚本影响面最大**。
    **已修（0.3.16）**，且修法就是那一行。真机自证（hongfuyuan，同一条命令）：
    `px run hello.px foo bar` → 0.3.15 `运行时错误 [main 行328]: io: 读取文件失败 bar`（rc=1）；
    0.3.16 `HELLO, 普贤`（rc=0）；不带参数对照 rc=0 不变。
29. **「已知缺陷」会自己过期，而把它写成区间的判据不会**（W52）：m311 的「自洽」判据假定
    `onnxruntime ⇄ 可信真值` 恒有 ≈0.477 的偏差（那是 ORT `MatMulInteger(u8s8)` kernel 的账，
    缺陷 533）。W52 在与登记基线同一台机器上实测，该偏差只剩 **4.8e-07** —— M315 登记为
    「必须偏离」的两个最小装置（`mmi_k3_ortbad` / `mmi_k16_hi`）现在**与规范一致**，
    `check_truth.py ort` 自己就报「登记可能已过期」。⇒ 门里 `0.25 ≤ ORT 自身误差 ≤ 1.0`
    那一行目前**必然误红**，而且**与 Windows 无关**：同一份输出在 Linux 侧同样判红
    （W52 证据里两条并列）。教训：凡把「第三方实现的缺陷」写成判据区间的，必须同时配一条
    **登记过期探测器**（M315 的双向登记核对就是这个），否则第三方哪天悄悄修好，门会永久红、
    而红会被算到移植头上。**判据注释要写清「这个区间凭什么存在、什么条件下必须重登」。**
30. **「测出来」不等于「定契约」——语义差异必须落到唯一转换点**（W53）：W49/W50 把 Windows 的
    `尾随空格静默覆盖` / `冒号→ADS` / `只读文件删不掉` 一条条测红了，但**什么都没改**，
    于是每个调用点都会重新踩一遍（`examples/` 里 7 处 `remove()` 没包 try 就是现成的账单）。
    W53 的做法：三条全部改在 `px_win_path_w()`（唯一转换点）+ `px_win_unlink_w/rmdir_w`，
    并留 `PX_WIN_PATH_STRICT=0` 做负控。判据的可信度靠**三臂**：改前对象（红）→ 改后对象（绿）
    → 改后对象 + 关守门（重新变红）。第三臂是关键 —— 它证明「变绿」是这一段代码干的，
    不是环境凑巧。**同一个套件在改了契约之后必须重写断言**：W50 的 T1/T3 现在报 `threw`，
    那个 throw 是**正确结果**，不是回归（W53 另起 `w53-winonly.px` 表达新契约）。
    另：`env()` 对未设置变量返回 **null** 而非 `""`，`len(null)` 会 `R1002` 打死进程
    —— W50 的 T7 就因此连汇总行都打不出来。
31. **「改了对象 ≠ 改了产品」—— 垫片修完必须重编 7 个 exe（W53→W54）**：W53 只换了
    `lib/win32_compat.o`，同一台机上 `px run`（包内预编译 `pxi.exe`）**仍然静默覆盖**，
    `px build`（链新对象）才正确拒绝 —— 同一句 `write_file("a.txt ")` 两条轨给出相反结论，
    用户看到的还是旧的。0.3.16 因此把 7 个 exe（pxc/pxi/pxcheck/pxfmt/pxlint/pxlsp/pxtest）
    全部重编（zig + 同一套 `lib/*.o`），并补第 4 条同族语义：**rename(2) 覆盖只读目标**。
    POSIX 允许（只读位保护的是内容，不是目录项），`MoveFileExW(REPLACE_EXISTING)` 却报
    `ACCESS_DENIED` ⇒ 「写 tmp 再 rename」这套原子写在目标带只读位时整条断掉，而只读位来自
    代码检出、光盘拷入、安装器，非常常见。判据沿用三臂：旧垫片 4 红 / 新垫片 8 绿 /
    同族 W53 那 8 条在关闭守门后重新变红。
    ⇒ **发行判据只有一条：包内 7 个 exe 的 `bootstrap/win32/PROVENANCE.tsv` 指纹等于当前源码；
    对象新、exe 旧，等于没修。**

32. **`import "x.px"` 的模块解析只认正斜杠 —— Windows 的原生写法直接编不过（W55）**：
    `px build src\main.px` 与 `px build D:\tmp\pxfd\src\main.px` 都在 `[1/3] emit C` 之后报
    `E3005: 找不到模块 'globals.px'`；把同一个路径写成 `src/main.px` 就一次过（build OK 3.7 MB）。
    根因是模块搜索目录从**输入路径字符串**里剥（找最后一个 `/`），反斜杠不参与切分 ⇒ 目录算成空。
    Linux 上没人用反斜杠，所以这条永远暴露不出来。**判据：同一份源，两种分隔符必须同结果。**
    （临时规避：一律用正斜杠调用；根治：解析时同时认 `\` 与 `/`。）

33. **spawn 协程内的运行时错误在 Windows 上打死整个进程（`0xC0000028 STATUS_BAD_STACK`）**：
    最小复现（`tools/win32/w55/repro-coro-spawn.px`）：主协程 `spawn` 一个会 `write_file` 到
    不存在目录的协程 → Linux 打印 `[px-coro] 协程运行时错误已隔离（第 1 次…）` 后继续跑完
    `HOST-ALIVE-1/2`、`MAIN-END`，退出码修正为 1；**Windows 上进程在出错那一刻就没了**
    （退出码 `-1073741784` = `0xC0000028`），`HOST-ALIVE-1` 一次都没打印，**`[px-coro]` 那行也没有**。
    ⇒ 隔离用的 `setjmp/longjmp`（`px_spawn_isolate_begin`，TLS `g_err_jmp`）在 Windows 上没落到捕获点，
    而是以坏栈收场。对产品的影响不是「少一条日志」，是**单点失败放大为整进程死亡**：
    pxfd 的 RPC `serve` 只因一条任务的落盘目录不存在，整个守护进程就退出（Linux 只是该任务失败）。
    同理 BT worker、分段下载 worker、`udp_serve` 回调里的任何运行时错误，在 Windows 上都会带走进程。
    回避写法：`spawn` 的协程体里**只用 Result/`?` 收敛可预期错误**，不要让它抛运行时错误。

34. **TLS 的 CA 只认三个 Linux 路径 —— Windows 上所有 https 下载都失败（W55）**：
    `runtime.c` 的候选表写死 `/etc/pki/tls/certs/ca-bundle.crt` · `/etc/ssl/certs/ca-certificates.crt`
    · `/etc/ssl/cert.pem`，没有 Windows 候选、不读 `SSL_CERT_FILE`、不导出系统证书store ⇒ 每个 https
    请求都 `R1010: 无可用 CA 证书 ⇒ 拒绝建立加密连接`（不静默降级，这点是对的）。
    实测 `PX_TLS_INSECURE=1` 时 TLS 栈本身**完全正常**（example.com 取回 577 B），
    ⇒ 缺的只是「去哪儿找 CA」，不是 TLS 不能跑。待办：加 Windows 候选（`%ProgramData%\...`、
    `C:\Windows\System32\...` 或直接从 `cert:\LocalMachine\Root` 导出成 PEM 落盘）并支持
    `PX_CA_BUNDLE`/`SSL_CERT_FILE` 覆盖。
    另：CA 失败后 pxfd 报 `R1002: 此类型不支持索引: result` —— `pfd_probe` 没有处理 `http_request`
    的错误返回，属套件侧的健壮性问题。
35. **`import` 进来的模块，顶层「语句」不执行，只有声明初始化生效（W55，与平台无关）**：
    最小复现：`mod.px` 顶层写 `var M = {}` / `M.set("k","v")` / `print("[mod] top-level executed")`，
    被 `import` 后 —— `M` 是 `{}`（`.set()` 没跑）、`print` 没输出，而 `var SCALAR = 42` 正常是 42。
    ⇒ 真实后果：pxfd 的 `globals.px` 用 `PFD_GLOBAL_OPTS.set(...)` 写默认值，全部丢失
    （实测 `PFD_GLOBAL_OPTS` 为空字典），`--seed` 走到 `PFD_GLOBAL_OPTS["max-overall-upload-limit"]`
    直接 `R1008: 字典没有键`，**做种功能在这个运行时上起不来**（Linux 同样复现，不是 Windows 的账）。
    回避：模块顶层的初始化改成字面量（`var M = {"k":"v"}`）或延迟到 `main()` 里做。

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
| **W00–W27** | 交叉环境 / 垫片 / 编译器上 Windows / 回归跑批 / 工具链 / AF_UNIX / 路径 / 锁 / GC 停世界 / HTTP 并发 / epoll 容量 / keep-alive 事件化 / 池曲线 / SSE·TLS·route / vhost·中间件 / 判据审计 / 一键自检 | ✅ 全部完成（见 `docs/WIN32_LEDGER.md`） |
| **W28** | IOCP 探针（真机能不能用完成端口） | ✅ `nfail=0` |
| **W29** | 判据相对化（台架抖动不得冒充回归） | ✅ 三档返回码 0/1/2 |
| **W32** | 发行包陈旧运行时（真机中文路径乱码） | ✅ `pick_rtdir.sh` + `audit_pkg.sh` |
| **W33** | 真机时延基线（原生 PE 压测器 + 记录/比较/负控） | ✅ `baseline.cmd` |
| **W34** | 压测器 c≥65 假绿（`WaitForMultipleObjects` 64 上限） | ✅ 真机首次拿到绝对值 |
| **W35** | `pxi` 在 ACP=936 下写乱码路径（定性） | ✅ 结论被 W36 推翻（真因是包里是老 exe） |
| **W36** | 发行包装着 W11 之前的 `pxi.exe` | ✅ 导入表闸门 + 解释轨门 |
| **W37** | BOM / CRLF 归一化 | ✅ 真机 11/11 |
| **W38** | IOCP 后端（B1+B2a），真机 A/B 否证「O(n) 重扫」 | ✅ 两档 11/11；尾延迟待归因 |
| **W49** | Windows 文件系统语义边界套件（尾点/空格/保留名/大小写/分隔符/255/元字符…） | ✅ 17 条真机判读（Linux 台架 15/17，两条在 Windows 上应转绿） |
| **W50** | Windows-only 语义陷阱 6 条（静默覆盖 / 冒号→ADS / 只读删不掉 / mkdir 恒 true / 控制台乱码；幽灵目录**撤回**） | ✅ 全套件 6 红为基线（POSIX 一致性套件） |
| **W51** | ONNX 三层真机验收 + `px run` 参数顺序 P0 | ✅ 解析 12/12 · 算子 5/5+7 负控 · 量化 27/27+14 负控；P0 于 0.3.16 修复 |
| **W52** | 真实模型 m311（int8 bge，1177 节点）Windows 首验 | ✅ `max_abs_err` 5.01e-06 / corr 1.000000 / 与 Linux **逐字节相同**；性能未测 |
| **W53** | 三条语义落到唯一转换点（守门 + POSIX 对齐删除） | ✅ 三臂 8 红 → 16 绿 → 关守门复红；m311 输出零影响 |
| **W54** | `rename(2)` 覆盖只读目标 + **0.3.16 重编 7 个 exe 真正出包** | ✅ 4 红 → 8 绿；selfcheck 11/11；PROVENANCE 全过 |
| **待取号** | 池大小 × 并发档（尾延迟判决性实验） | 下一步 |
| **待取号** | `AcceptEx` 池 / TLS 零拷贝 / 就绪队列（B2b/B3） | 未立项 |
| **待取号** | macOS `epoll`→`kqueue`（24 处） | 未立项 |
| **待取号** | 2000 并发档真机绝对时延 | 未测 |
| **待取号** | native 平台能力矩阵（A/B/C/D 机器可读清单 + 门） | 未立项 |
