普贤 PuXian · Windows 开发工具包
=================================

版本：见 px.cmd version
适用：Windows 10 / 11 x86_64（也在 wine 8.0 上回归验证过）

一、这是什么
------------
在 Windows 上写 PuXian（.px）代码的完整闭环：

  px build hello.px      →  build\hello.exe   （静态单文件，零依赖）
  px run   hello.px      →  直接解释执行（改一行立刻看结果）
  px doctor              →  自检环境

包里已含：编译器 pxc.exe、解释器 pxi.exe、格式化 pxfmt.exe、静态检查 pxlint.exe、
LSP 服务器 pxlsp.exe（含深度诊断后端 pxcheck.exe）、测试运行器 pxtest.exe，
以及整份 Windows 运行时对象与静态库。
M532 起另含字节码宿主 pxvm.exe —— 用 px build hello.px --pxe 发 .pxe，
再用 px run hello.pxe 跑（.pxe 平台无关，同一个文件 Linux/Windows 都能跑）。
你**不需要**自己编运行时，只需要一个能编 .c 的 C 编译器（见第二节）。

二、唯一的额外依赖：一个 C 编译器（三选一）
--------------------------------------------
PuXian 的编译后端是 C（生成 C 源码 → 交 C 编译器 → 静态链接成 exe）。

  1) zig（推荐，单文件绿色，无需安装）
     · 下载 zig-windows-x86_64-<版本>.zip（ziglang.org/download）
     · 解压到任意目录，把该目录加进 PATH
     · px.cmd 会自动识别：zig cc -target x86_64-windows-gnu
  2) MSYS2 + mingw-w64
     · 装完后 x86_64-w64-mingw32-gcc 在 PATH 里即可，px.cmd 自动识别
  3) 已经装了别的编译器
     · set PX_CC=<你的编译器命令>
       例：set PX_CC=clang --target=x86_64-windows-gnu

只有 px build 需要它；px run 不需要。

三、用法
--------
  px.cmd build hello.px              产物：hello 所在目录\build\hello.exe
  px.cmd build hello.px -full        链接全量运行时（产物更大，任何 native 都可用）
  px.cmd build hello.px -o app.exe   指定输出路径
  px.cmd build hello.px -v           显示细节
  px.cmd build hello.px --pxe       发字节码 build\hello.pxe（平台无关）
  px.cmd run   hello.pxe [args]     用 pxvm.exe 跑 .pxe 模块
  px.cmd run hello.px arg1 arg2      解释执行并传参
  px.cmd fmt hello.px               格式化到标准输出；加 -w 原地改写
  px.cmd lint hello.px              静态检查（0 错误 0 警告 即通过）
  px.cmd test tests\                 跑测试目录
  px.cmd lsp                        启动 LSP 服务器（编辑器用 stdio 方式接进来）
  px.cmd doctor                      自检
  px.cmd version

编辑器接法（VS Code / Neovim 等）：命令填 <解压目录>\bin\pxlsp.exe，
传输方式选 stdio 即可；补全、悬停、跳转定义、诊断都在这一个进程里。

四、跑出来的 exe 长什么样
-------------------------
· 单个 .exe，静态链接，**不依赖任何 PuXian 运行时 DLL**
· 依赖的系统 DLL 只有 WS2_32 与 UCRT（Win10 及以上自带）
· 没有控制台窗口需求时也可当无界面程序用（GUI native 仍在建设中）

五、已知边界（别当成 bug）
--------------------------
· `px build` 每次会重新把生成的 C 编一遍（秒级）；运行时对象是预编的，不重编
· Windows 上 **没有** fork / exec：`exec_sh`、`os_capture` 走 posix_spawn（可用），
  但 `fork` 语义不存在（Linux 专有）
· 并发 GC 的「停世界」信号在 Windows 上不存在 ⇒ 走单线程回收，行为等价但时机不同
· AF_UNIX 走的是本地回环实现（老系统/兼容性优先），与 Linux 的真 AF_UNIX 语义有细微差异
· QUIC/HTTP3 在 Windows 侧默认裁剪（第三方库只有 Linux 版）

六、先跑一次自检（推荐）
------------------------
解压后在本目录执行：`selfcheck.cmd`
它会**逐个编译并运行** 6 个自检程序，打印 PASS/FAIL：

  hello     纯计算 + 输出（含中文）
  trycatch  异常跨帧（setjmp / SEH）
  afunix    本地套接字（AF_UNIX）
  paths     中文/空格路径的建目录、读写、追加、stat、list_dir
  spawn     子进程 + 输出捕获 + 并发 GC 安全点
  net       TCP 回环双向（winsock 全链路）

全部 PASS 说明这台机器上 PuXian 的核心能力可用。某个 FAIL 就把那一小段输出发出来。

六之二、IOCP 诊断（真机 vs wine 唯一可判读的差异）
--------------------------------------------------
`selfcheck.cmd` 在最后还会跑一段 **[diag] iocp**：它编译并运行 `verify\iocp_probe.c`，
检查 Windows 完成端口（IOCP）的四件事 —— 建端口 / AcceptEx 投递完成包 /
WSARecv·WSASend 完成包 / CancelIoEx 取消回执。**这一段不计入 PASS/FAIL**。

  wine 8.0（我们的 CI 台架）：`IOCP RESULT: nfail=2`
      AcceptEx 不投完成包（GetQueuedCompletionStatus 超时 err=258）、
      取消回执码是 997 而不是 ERROR_OPERATION_ABORTED(995)
  真实 Windows：期望 `IOCP RESULT: nfail=0`

为什么单独量它：PuXian 的 Windows 服务面现在用「WSAPoll 模拟 epoll」跑通；
要不要改成完成端口（docs/IOCP_DESIGN.md 方案 B），取决于上面这一个事实。
请把 `IOCP RESULT:` / `IOCP VERDICT:` 两行原样发回来 —— 那是立项的唯一依据。


六之三、时延基线（真机才能取的那一格）
--------------------------------------
服务器侧只能用 wine 验，而 wine 的 wineserver 是单线程分派器 —— 700/2000 并发的
绝对时延在那边**结构性不可判**（同一份 exe、同一道门，10 分钟内 p99 能跨 40 倍）。
所以时延基线只能在真机上取一次，这个包里带了一套：

    baseline.cmd              跑一次（没基线就记录，有基线就比较）
    baseline.cmd -record      重新记录基线
    baseline.cmd --quick      只跑 c=1 / c=10 两档（30 秒冒烟）

档位 c=1/10/100/300/700，每连接 10 次 keep-alive 请求。判据是**相对**的：
每档 p99 ≤ 基线 p99 × 2 + 20ms，且 ok 满额、bad=0。

第一次跑会打印 5 行 `RESULT c=... p50= p90= p99=`，那就是这台机器的基线；
把它连同 `RESULT: BASELINE OK` 一起发回来即可（docs/W33_REALBOX_BASELINE.md 有完整口径）。

注意：脚本用的是 `baseline\pxbase_srv.exe`（bin\pxi.exe 的副本，唯一镜像名），
收尾按镜像名杀进程，**不会**误伤你自己开着的 pxi.exe。


七、出问题怎么查
----------------
1. `px.cmd doctor` —— 先看四行状态（compiler / interp / runtime / c compiler）
2. 编译失败：把 `-v` 打开，看生成的 C 与编译器原始报错
3. `px build` 报「找不到 C 编译器」：回到第二节
4. 运行期报错：错误文本形如 `R1003: ...`，见 docs/ERROR_CODES.md

注：`selfcheck.cmd` 里**没有** >260 字符的长路径用例 —— 那一条在 Linux 侧 wine 的 cmd
环境里有限制、无法预演；真机请用仓库里的 `tests/win32/run_all.sh` 对应档位验证。

八、这个包是怎么来的（可复现）
------------------------------
仓库 `NanzhanGroup/PuXian`（main 分支；原 `PuXianForWin` 已于 2026-12-08 归档并入）里：
  tools/win32/build_pxc_win.sh     编 pxc.exe
  tools/win32/build_pxi_win.sh     编 pxi.exe
  tools/win32/make_wintool_pkg.sh  打这个 zip
