# Windows 移植 · 立项台账（WIN32 LEDGER）

> 注（2026-12-08）：`PuXianForWin` 仓库已归档（Archived），代码与 Windows 发行包一并并入 `NanzhanGroup/PuXian` main；本文为当时记录，仓库路径一律以 `docs/WIN_CROSS_ENV.md` 为准。

> 上位文档：`docs/PORTING_WINDOWS.md`（缺口与四阶段）、`docs/WIN32_SHIM.md`（平台层能力矩阵）。
> 本文件只记**立项单元**：每个单元的目标 / 判据 / 现状 / 提交号。
> 纪律：**每个立项必须自带可机器判定的判据**，跑绿才算完成；没有判据的改动不进台账。

## 台账

| 编号 | 立项 | 目标 | 判据 | 状态 | 提交 |
|---|---|---|---|---|---|
| W00 | 交叉验证环境 | 服务器侧能「编 → 跑 → 对拍」Windows 产物 | wine 容器 + zig 0.16.0 + Xvfb 就位，`pxwin` 可跑 PE | ✅ 已完成 | `5f0e8668` `5cdb02e2` |
| W01 | 垫片入库 | 干净克隆能交叉编译 Windows 产物 | 克隆后 `px build --target x86_64-windows` 成功 | ✅ 已完成 | `85e6954f` |
| W02 | 垫片补齐 | epoll/spawn/waitpid/getcontext 转真实现 | `shimtest` ALL-PASS + p4 HTTP 全绿 | ✅ 已完成 | `81e84e45` |
| W03 | 编译器上 Windows（B 目标第一步） | `pxc.exe` 能在 Windows 上编译 .px | `pxc.exe --emit-c` 与 Linux 宿主逐字节一致 | ✅ 已完成 | `3e585511` |
| W04 | try/catch 穿帧实测 | 验 `setjmp/longjmp` 跨 SEH 帧不静默失效 | 6 组用例 Linux/Windows 输出逐字节一致 | ✅ 已完成 | 见下 |
| W05 | 产物后缀 .exe | `--target *windows*` 产物带 `.exe` | `build/<name>.exe` 存在且 `file` 认 PE32+ | ✅ 已完成 | 见下 |
| W06 | 回归跑批器 | 一条命令跑全 Windows 用例并与 Linux 对拍 | `tests/win32/run_win32_tests.sh` 全绿 | ✅ 已完成 | 见下 |
| W07 | Windows 工具链 | `pxc.exe` / `pxi.exe` + `px.cmd` 驱动 + 打包，Windows 上一条命令编译/运行 | wine + 真 Windows 版 mingw 下 `px.cmd build/run/doctor` 全绿，产物与 Linux 输出逐字节一致 | ✅ 已完成 | 见下 |
| W08 | AF_UNIX | 真实现（Win10 1803+）+ 不支持时显式报错 | 二选一：roundtrip 通过 / 明确 EAFNOSUPPORT | ✅ 已完成 | `49406aae` |
| W09 | IOCP 服务面 | epoll → IOCP（P2） | 1000 并发 × 10k 请求零失败 | 📐 设计稿（未立项实施） | `5d7f983f` |
| W10 | 原生自举工具链 | 七个 exe + `px.cmd 0.2.0`（fmt/lint/test/lsp） | `pxlsp initialize` 与 Linux 逐字节一致 | ✅ 已完成 | `8076931e` |
| W11 | 路径层 | UTF-8 → 宽路径 + 长路径 `\\?\` | `w11_paths.px` 两边逐字节一致；`longpath_prefix ≥ 1` | ✅ 已完成 | 本轮 |
| W12 | flock 双实例 | `LockFileEx` 真互斥 + 负控 | 子进程被拒 EAGAIN；`PX_WIN_LOCK_NOP=1` 时必红 | ✅ 已完成 | 本轮 |
| W13 | 并发 GC 停世界 | 无投递通道时不得「假装停住」 | 告警一行 + `w13_spawn_gc.px` 两边一致 + 跳过着数 | ✅ 已完成 | 本轮 |
| W14 | 协作式安全点 | 并发 GC 在 Windows 上真能停线程 | 停顿 ≤50ms 正控 / 拔掉安全点必须 5s 超时（`w14_coop_check.sh`） | ✅ 已完成 | `a21152c5` |
| W15 | HTTP 并发陡降点 | 468/500 定性 | 见 `docs/W15_HTTP_CONCURRENCY.md` | ✅ 已完成 | `9971f1e5` |
| W16 | backlog 假设否证 | 完成队列深度不是原因 | 128→1024 无变化 ⇒ 回滚 | ✅ 已否证（无改动） | `7c2e4c65` |
| W17 | accept 排空 + 生产者唤醒 | 500 突发必须全成 | `ok=500`（修前 468） | ✅ 已完成 | 见 `docs/W17_ACCEPT_STALL.md` |
| W18 | epoll 登记表容量 | 504 连接后不得静默变哑 | 正控 1024 连接 + 负控 `PX_EP_LEGACY` 必红 | ✅ 已完成 | 见 `docs/W18_EP_SCALE.md` |
| W19 | keep-alive 事件化 | 空闲连接不占 worker | `qmax<100` 单次采样 + `PX_EV_OFF` 负控必红 | ✅ 已完成 | 见 `docs/W19_KEEPALIVE_QUEUE.md` |
| W20 | 池曲线 | 扩池是不是负收益 | 各组 `ok` 满额 + 池 512 相对变差 | ✅ 已完成 | 见 `docs/W20_POOL_CURVE.md` |
| W21 | accepted socket 继承非阻塞 | 700 突发不得只剩 14 | `ok` 14→700 + SSE 并发 | ✅ 已完成 | 见 `docs/W21_SERVE_KINDS.md` |
| W22 | SSE / TLS / route | 三档并发正确性 | 正控满额 + `PX_EV_OFF` 负控 | ✅ 已完成 | 见 `docs/W22_*.md` |
| W23 | vhost / 中间件 | 分支与短路不串扰 | 各分支 body/状态码 + 限流 429 + CORS 204 | ✅ 已完成 | 见 `docs/W23_VHOST_MW.md` |
| W24 | keep-alive 停顿 | 空闲后首请求不得卡一个 tick | 负控抓到 16/60 落窗 | ✅ 已完成 | 见 `docs/W24_KEEPALIVE_STALL.md` |
| W25 | 判据审计 | 门不绿的真因是口径不是代码 | 9 门判据落到「正确性/相对/印迹」三类 | ✅ 已完成 | `16fc282a` `eb2e0476` |
| W26 | 一键自检 | 解压即知哪项能跑 | `selfcheck.cmd` 7 项 PASS/FAIL（真机 7/7） | ✅ 已完成 | `a0ed807f` `6f2414a1` |
| W27 | 对拍收尾 | net/paths 进 run_all | `run_win32_tests.sh` PASS 7 / FAIL 0 | ✅ 已完成 | `8330d51a` |
| W28 | IOCP 探针 | 真机能不能用完成端口 | `IOCP RESULT: nfail=0`（真机 v2 探针） | ✅ 已完成 | `568153fb` `4286e48e` |
| W29 | 判据相对化 | 台架抖动不得冒充回归 | 三门相对判据 + 三档返回码（0/1/2） | ✅ 已完成 | `6472330c` `5e749d60` |
| W30 | 台架饱和点标定 | 哪些档在本机结构性不可判 | c=200 两轮差 9.2 倍 ⇒ 时延只标印迹 | ✅ 已完成 | `e453345f` |
| W31 | 门禁首次全绿 | `run_all` EXIT=0 | 14 门全绿 | ✅ 已完成 | `94fbb1d0` |
| W32 | 发行包陈旧对象（P0） | 包里不许装 W11 之前的运行时 | `audit_pkg.sh` 审计 + 门⑮负控；真机 7/7 | ✅ 已完成 | `4db64638` |
| W33 | 真机时延基线 | 台架判不了的那一格改成「真机一次」 | `run_w33_baseline.sh` 三档（记录/比较/负控）自证 | ✅ 工具已完成 | `b4f399be` |
| W34 | 真机基线首跑 | 在真机取到绝对时延；压测器自身缺陷 | 旧/新压测器 A/B（c=64 vs 65）+ 可重现负控（`-sim-bad`） | ✅ 已完成 | 见 `docs/W34_REALBOX_LOADGEN.md` |
| W35 | 解释轨中文路径（P0） | 真机 ACP=936 下 `pxi.exe` 乱码落盘 | 磁盘侧码点 A/B（编译轨 vs 解释轨）+ 两条轨必须逐码点相同 | ⚠ 已定性·修复未落地 | 见 `docs/W35_PXI_ACP.md` |
| W36 | 发行包装着老 `pxi.exe`（推翻 W35） | 包里的 exe 必须链了垫片 | `audit_pkg.sh` 查导入表（CRT `_mkdir` ⇒ 拒出包）+ 解释轨门 | ✅ 已完成 | `c5b939cf` `29fe192d` |
| W37 | BOM / CRLF 归一化 | Windows 默认存档直接能编译 | 词法入口 `normalize_source()` + 真机 11/11 | ✅ 已完成 | `a319e58f` `e1130c1c` |
| W38 | IOCP 后端（B1+B2a） | epoll 后端分派 + 完成端口后端 | 四档判据（含负控）+ 真机两档 11/11 | ✅ 已完成 | `efa51949` `7a69edee` |
| W39 | 尾延迟归因（真机） | 到底是不是池/事件模型 | diag `busy=32 queue=177` + 日志落盘三次复现 155–166 failconn + 旋钮前提自证 | ✅ 完成（部分归因，W40 接） | 见 `docs/W39_TAIL_ATTRIBUTION.md` |
| W40 | 队列满时 accept 被钉住 | 风暴期监听不得停摆 | accept 侧 20ms 预算（`PX_ACCEPT_PUSH_TMO_MS` 负控）+ 两轮不粘住门；**快拒改到续服务路径被否证** | ✅ 台架完成·真机待取证 | 见 `docs/W40_ACCEPT_STALL.md` |
| W41 | `--skip-build` 来源校验 | 包里的 exe 必须「由当前源编出」 | `check_pkg_bins.sh`（7 个工具：垫片指纹 + mtime ≥ 全部输入源）+ 门 4 段（含两个负控）+ 真仓库重建后 4/4 | ✅ 已完成 | 见 `docs/W41_BIN_PROVENANCE.md` |
| W42 | 产物来源校验补内容指纹 | 判据必须对着「要发出去的那份内容」 | `PROVENANCE.tsv`（exe sha256 + src_digest）+ 门⑲ 7 例（含两负控） | ✅ 已完成 | `70c5efe5` |
| W43 | 真机风暴取证（`storm.cmd`） | 「风暴后粘住」只有真机能判 | 四条判据（含 `-neg-probe` 负控）+ 门⑳ 三例台架自证 | ⚠ 台架完成·真机被设备掉线打断 | `cd0ca41b` |

## W04 · try/catch 穿帧（2026-12-01）

**为什么测**：`PORTING_WINDOWS §3.2` 把它列进「编得过但可能悄悄错」的一档 ——
`TRYENTER` 是 `setjmp/longjmp`，mingw 下跨越 SEH 帧的 `longjmp` 行为在文档里是**未实测**。

**用例**（`tests/win32/w01_trycatch.px`，6 组）：

1. 深帧（40 层递归）抛出 → 顶层捕获，错误文本非空
2. 在 `catch` 块内再抛 → 被外层接住（验证从 handler 里二次 longjmp）
3. 跨 native 帧（`json_stringify` 之后抛）→ 捕获
4. 捕获后 2 万次分配 + 引用校验 → GC 状态未损坏
5. 同一点反复抛 50 次 → 文本与状态不漂移
6. 捕获后正常路径继续正确（`safe(n)` 三例）

**结果**：Linux 与 Windows 输出**逐字节一致**（仅行尾 CRLF 差异），6 组全绿。

**顺带修掉的一处真差异**：VM 轨编译器比解释轨严格 ——
`let x = 0` 后 `x = ...` 在 `px run`（tree-walking）能过，在 `px build`（VM）报 `E3002`
「对不可变变量赋值」。用例已按编译器口径写 `var`。这条记在这里，避免下次误判成移植缺陷。

## W05 / W06 · 产物后缀与跑批器（2026-12-01）

- `tools/px`：`--target *windows*` 时产物落 `build/<name>.exe`。此前是无后缀的 `build/<name>`，
  拷到 Windows 双击不认、wine 也只能靠内容嗅探；后缀只由 `target` 决定，不猜 `cc`，
  保证 `--print-plan` 与实际落盘一致。
- `tests/win32/run_win32_tests.sh`：逐用例「Linux 编+跑」→「Windows 编+wine 跑」→
  归一化 CRLF → `diff`。附加两条负控保护：退出码必须相等、**双边输出不得同时为空**
  （防止「两边都什么都没打印」被当成一致）。

## W07 · Windows 工具链（2026-12-01 · 进行中）

**目标**：在 Windows 上「一条命令」编译与运行 `px` 程序 —— 这是 B 目标（在 Windows 上用 PuXian 开发）
的最后一公里。此前 `pxc.exe` 已能在 Windows 上跑（W03），但用户还得自己拼 `emit-c → cc → link` 三条命令。

**交付物**（`tools/win32/`）：

| 文件 | 作用 |
|---|---|
| `px.cmd` | Windows 侧驱动：`build` / `run` / `doctor` / `version`。纯 ASCII 输出（见下「坑 1」） |
| `build_pxi_win.sh` | 交叉构建解释器 `pxi.exe`（`--full`，泛化分派件必须全模块） |
| `make_wintool_pkg.sh` | 打 `dist/PuXianWin-<ver>-x86_64.zip`（12.1 MB，解压 34 MB） |
| `PKG_README.txt` | 面向用户的使用说明（含「只需一个 C 编译器」的分档） |

包内结构：`px.cmd` + `bin/{pxc,pxi}.exe` + `include/`（runtime.h / vm.h / arch*.h / shim/）
+ `lib/`（27 个运行时 .o + mbedtls/zlib/sqlite 静态库 + `objs.rsp` 链接清单）。

**为什么用 `.cmd` 而不是 `.ps1`**：PowerShell 默认执行策略（RemoteSigned）会拦住下载来的
脚本，用户得先 `Set-ExecutionPolicy`；`.cmd` 双击即用。附带好处：wine 的 cmd 能跑它 ⇒
Windows 侧驱动脚本在 Linux 构建服务器上**可回归**。

**已验证**（wine 8.0 的 cmd.exe + **真 Windows 版 mingw**（winlibs gcc 16，跑在 wine 里））：

```
px.cmd doctor            → compiler OK / interp OK / runtime OK / c compiler OK → verdict OK
px.cmd run hello.px      → HELLO, 普贤            （与 Linux 侧逐字节一致）
px.cmd build hello.px    → build OK 3,610,338 B   PE32+ x86-64
  └─ 产物运行            → HELLO, 普贤            （与本机 Linux 输出一致）
px.cmd build w01_trycatch.px → build OK 3,613,940 B
  └─ 产物运行            → W01 TRY/CATCH ALL PASSED（6 组全过）
px.cmd version           → px.cmd 0.1.0 / pxc 0.2.454 / pxi 0.2.454
```

含 `-full` 语义的全量运行时（27 个 .o + mbedtls/zlib/sqlite 静态库）打包进 zip 后仍可用，
用户侧无需重编运行时（省 1-2 分钟首次编译）。

**验证覆盖到哪里（诚实边界）**：`build` 全流程（`pxc --emit-c` → `cc -c` → `cc 链接 @objs.rsp`）
已在 **wine 里的 Windows 版 gcc.exe** 上真实跑通，产物是 PE32+ 且行为与 Linux 一致。
仍未覆盖的只有两件：① 真 Windows 机器上的首次运行（用户侧验收）；② SmartScreen / 杀软对
未签名 exe 的拦截（属签名问题，不是功能问题）。

### 本轮踩到的坑（都会复发，写下来）

1. **`cmd.exe` 的代码页**：px.cmd 最初用中文消息 + UTF-8 文件，在 wine 的 cmd 里全是乱码
   （`t����� C ���t��n+`）。cmd 默认 437/936，不认 UTF-8 无 BOM 脚本。⇒ **批处理消息一律
   ASCII**，中文放进 README（浏览器/记事本正常显示）。
2. **zig 在 wine 里编不了 C**：`zig version` 能跑，但 `zig cc` 报
   `failed to delete temporary directory ... Unexpected` → `CacheCheckFailed`
   —— wine 8.0 的目录删除/文件锁语义与 zig 的缓存校验不兼容。**这是 wine 的限制，不是
   PuXian 的**；真 Windows 上 zig cc 正常。
   ⇒ 想在服务器侧验 build 全链路，改用 **winlibs 的真 Windows 版 mingw**（`gcc.exe` 在
   wine 下可跑）：装在 `/opt/mingwwin/mingw64/bin`，`pxwin --cmd` 自动挂进 `WINEPATH`。
   注意 winlibs 的编译器名是 `gcc.exe`，不是 `x86_64-w64-mingw32-gcc`，所以容器内验证时
   要 `PX_CC=gcc`（见坑 4）。
3. **`for %%F in (...) do A & B` 的展开顺序**：最初写成
   `for %%F in ("%SRC%") do set "SRCDIR=%%~dpF" & set "NAME=%%~nF"`，
   `%%~nF` 被当成字面量 `%~nF` 塞进 `NAME`（生成 `%~nF.c`）。⇒ 用括号块分行写。
4. **`where` 在 wine 里会找到 Linux 的 ELF**：wine 的 `Z:` 映射整个 `/`，`where
   x86_64-w64-mingw32-gcc` 命中了宿主 `/usr/bin` 的 Linux 版，紧接着执行就报
   「Can't recognize ... as an internal or external command」。⇒ 容器内验证时用
   `PX_CC` 显式指定，别依赖自动探测。

## W11 · 路径层（2026-12-01 · 已完成）

**为什么立项**：`PORTING_WINDOWS §4 P1` 的判据里写着「中文 / 空格 / >260 长路径各一例」，
而这一格此前是**结构性缺口**：垫片全走 ANSI（`CreateFileA` / `fopen` / `_mkdir` / `opendir`），
`.px` 里的 UTF-8 路径在非 936 代码页下会变成 `?`，`≥ MAX_PATH` 直接失败。

**交付**（`runtime/win32/shim/`）：

| 项 | 内容 |
|---|---|
| 单点转换 | `px_win_path_w()`：UTF-8 → 绝对宽路径 → 超长加 `\\?\`（UNC 走 `\\?\UNC\`） |
| 回程规范化 | `px_win_norm_back()`：去前缀、`\`→`/`（保证 `.px` 里 `p + "/" + name` 跨平台一致） |
| 改写调用面 | `open/fopen/stat/lstat/readlink/symlink/realpath/mkdir/mkdtemp/link/utimes` 全走 W 系列；新增 `remove/rmdir/rename/unlink/chmod/truncate/access/getcwd/chdir/opendir/readdir/closedir` 包装 |
| 逃逸阀 | `PX_WIN_PATH_ANSI=1`（ANSI 语义）、`PX_WIN_NO_LONGPATH=1`（不加前缀） |
| 自证 | `PX_WIN_PATH_DEBUG=1` → 退出打印 `utf8->utf16 / longpath_prefix / ansi_fallback` |

**判据**：`tests/win32/w11_paths.px` 两边 28 行逐字节一致；前提自证 21 vs 0。

**顺带修掉的真 bug**：
1. `_wfopen(path, mode)` 的 mode 传了 `char*`（应 `wchar_t*`）⇒ `fopen` 恒失败、`errno=22`；
2. `posix_spawnp` 的 `addopen` 用 `CreateFileA` ⇒ 子进程重定向到中文路径失败；
3. 垫片宏必须排在**所有系统头之后**，否则 `unistd.h` 里 `truncate/getcwd/stat` 的**声明**
   会被宏展开成调用（*function cannot return function type*）；
4. **wine 的 Unix 代码页跟 locale 走**：容器不给 `LANG` 时中文路径必败而 `GetACP()` 仍报 1252
   ⇒ `pxwin 0.2.0` 固定 `LANG=LC_ALL=C.UTF-8`（否则会误判成代码 bug）。

**诚实边界**：wine **不强制** `MAX_PATH`，所以「关掉 `\\?\` ⇒ 用例变红」在 wine 上不成立 ——
`>260` 这一格仍需**真机**做负控；wine 侧只做到「功能通过 + 前缀分支被走到」。

## W12 · flock 双实例（2026-12-01 · 已完成）

**判据**：父进程持锁 → `posix_spawnp` 起的**独立**子进程加锁必须被拒；负控打开后必须变红。

```
正常：parent lock OK → child lock REJECTED errno=11 → child exit 0 → RESULT: PASS
负控：PX_WIN_LOCK_NOP=1 → child lock OK → child exit 3 → RESULT: FAIL（rc=1）
```

交付：`tests/win32/w12_lock_probe.c` + `tests/win32/run_w12_lock.sh`（一条命令跑正常档 + 负控）。
为什么是 C 而不是 `.px`：`.px` 层没有 `flock` 原语，判据只能落在垫片上。

## W13 · 并发 GC 的停世界（2026-12-01 · 已完成「不再误回收」这一半）

**发现（P0 级，Windows 独有）**：`spawn` 活跃时 GC 走并发路径 → `pthread_kill(SIGRTMIN+2)`
返回 **ESRCH** → 等待循环把它当「线程已退出」忽略 → `remain==0` → **没有任何线程被暂停，
GC 却认为全员已停**。保守扫描掩盖了大部分情况，但活跃线程正在分配、尚未进根栈的对象会被误回收。
更阴的是垫片的 `sigaction` 对任意合法信号都**返回 0**（「接受注册、永不触发」），
所以「看返回值判断能力」也是错的。

**修法**：
1. `gc_stop_channel_ok()` 真发一次信号给自证（要求 `pthread_kill==0` **且** handler 真执行）；
2. 无通道 ⇒ 有活跃线程时 `g_gc_skips++` 立即返回（不空等 5s、不在活线程下扫描），stderr 告警一次；
3. 等待循环兜底：`rc != ESRCH` 的失败一律算「未暂停」（防止任何平台再出现「把失败当退出」）。

**实测**：Windows 告警一行 + 结果与 Linux 一致（2.2s vs 0.43s）；全套 `PASS 4 / FAIL 0`。

**未做（W14 候选）**：跳过回收只保证「不误回收」，没解决「多线程长跑内存增长」。
正解为协作式安全点或 `SuspendThread` 桥；已量代价：4 线程挂起+恢复 **831 µs/轮**
（`tests/win32/w13_stw_probe.c`，RIP 可读 800/800），每轮 GC 多付 0.8 ms，不能直接拿来当 STW。

## W34 · 真机时延基线首跑：压测器自己有 4 个缺陷（2026-12-01 · 已完成）

**为什么重要**：这是 W33 那条「台架判不了、交给真机」的路第一次真的走通 ——
同时也说明**量具本身必须先被验**。

**根因（真机专有，wine 上看不见）**：`WaitForMultipleObjects` 一次最多等
`MAXIMUM_WAIT_OBJECTS = 64` 个句柄，传 80 个会**立刻返回 `WAIT_FAILED`**，
而 0.1.0 不检查返回值 ⇒ `wall≈0`、`ok=0`、`bad=0`，然后按 `rc=0` 成功收工。
分界实测正好在 64/65（`ok=640` → `ok=0`）；`c=150` 还会因为主线程先退出、
worker 仍往 free 过的 `lat` 写而 `0xC0000005`。

**一并修掉的「判据说谎」**：
1. `rc` 只看 `bad>0` ⇒ 「一个请求都没发出去」被判成功；改为 `ok != c×r` ⇒ `INCOMPLETE` + `rc=1`；
2. 不完整的轮次照样落基线 ⇒ 0 请求成为后续基准；改为 `BASE REFUSED`；
3. 失败路径不 join ⇒ 访问违例；
4. 负控「把基线调小」在快机器上**永远判绿**（限有 10ms 地板）⇒ 新增 `-sim-bad MS`
   把实测值抬高，任何机器上都必红（证明比较算术真会开火）。

**判据改版**：`p50`/`p90` 紧（`base×2+10ms`）+ `p99` 松（`base×3+50ms`）+ `BASEINVALID`
（读到不完整基线必须报错）。理由：真机 c=100 的 p99 三轮内跨 4.4 倍（8.29/28.45/36.89），
p50 稳定在 1.6~1.7ms —— 拿 p99 当唯一判据就是随机报丧。

**真机数字（首次）**：c=700 → `ok=7000/7000`、`p50=1.71ms`、`p99=192ms`、`rps=16k`；
c=100 → p99=23.6ms。**p99 随并发近线性爬升 = `WSAPoll` 模拟 epoll 的 O(n) 重扫特征**，
这是 W09（IOCP）从「设计稿」变成「值得做」的量化依据。

**诚实边界**：`-record` 首跑出现过一次 `bad=20`（=2 条连接 ×10 次），
随后 60 轮 c=100 零复现，紧邻「换服务进程」时刻 ⇒ 暂判台架竞态，未列为代码缺陷。

## W35 · 解释轨在真机 ACP=936 下写乱码路径（2026-12-01 · 定性完成，**修复未落地**）

**真机 A/B（同一台机、同一 .px、只换执行轨）**：
```
px build t_cn.px → build\t_cn.exe → 磁盘名 [测试 目录]        ✅
bin\pxi.exe t_cn.px              → 磁盘名 [娴嬭瘯 鐩綍]      ❌（UTF-8 字节被当 GBK）
```
`is_dir`/`list_dir` 用同一套反向转换 ⇒ **自己看自己自洽**，`mkdir_cn` 断言反而 PASS；
`write_file` 走正确转换 ⇒ 找不到父目录 ⇒ `io: 写入文件失败`。

**为什么一直没被发现**：wine 的 ACP 跟 `LANG`（容器里 65001）⇒「UTF-8 当 ACP」与
「UTF-8 当 UTF-8」完全等价；`selfcheck` 的 `paths` 用例走的是**编译轨**（`lib/*.o`）。

**已排除**（都有实验）：包内旧对象（W32 类）、陈旧产物（重编 sha256 相同）、
链了别的 `.rtcache`（`bash -x` 抓链接行：636 处全是 `27337ac50b99eb53`，与 `lib/` 同源）、
两层构建缓存、CRT 的 `_mkdir`（导入表只有 `CreateDirectoryW`）。
⇒ 两侧对象相同，差异在「`.px` 字符串 → 原生路径」那一层；线索 A：解释轨退出时不打
`[PuXian/win32] path:` 计数器行，编译轨打。

**顺带**：UTF-8 **带 BOM** 的 `.px` 直接 `R1001: 未定义变量: 'print'`（BOM 未剥），
Windows 编辑器默认存 BOM ⇒ 高概率撞上。

**必须补的判据**：解释轨跑一次 `verify/paths.px`，并**从磁盘侧（PowerShell）核对真实名字码点**，
不能只信 `.px` 自己的 `list_dir`（自洽会骗人）；再与编译轨逐码点比对，不一致即红。

---

## W36 · 真机中文路径乱码 —— 根因是「发出去的二进制太老」（2026-12-01 17:0x）

**W35 的结论被推翻**：不是代码里多了一次 ACP 转换，而是 **0.3.9 的 `bin/pxi.exe`
是 01:16（W11 之前）的产物**，导入 CRT `_mkdir`（ANSI）⇒ 真机 ACP=936 下中文名落成乱码。

判据（硬证据，可复核）：
```
sha256 0.3.9/bin/pxi.exe  = 1a7bf95e… = bootstrap/win32/pxi.exe（01:16）
sha256 0.3.10/bin/pxi.exe = 924b07ba…（16:49 重编）   ← W35 比的是这个，不是包里那个
strings -a <exe> | grep -qx _mkdir：老货=1，垫片版=0
```

真机 A/B（同机同脚本，只换 pxi.exe）：老货落盘码点 `28051,57695,26499,…`（乱码）、
`read_file` 中文名 `ENOENT`；新货 `20013,25991,32,30446,24405`（`中文 目录`）、读到 `PS-MADE`。

同时查出：0.3.10 里 `pxfmt/pxlint/pxlsp/pxcheck/pxtest` **五个工具仍是老产物**
（打包脚本只从 `bootstrap/win32/` 复制，从不重建）。

修法（四层）：① 五个工具 + pxi 重编；② `audit_pkg.sh` 新增第 7 项 —— `bin/*.exe`
**任何**一个导入 CRT `_mkdir` ⇒ `AUDIT FAIL`，拒绝出包；③ `make_wintool_pkg.sh`
`--skip-build` 分支复制后立即查导入表，命中即 `exit 1`；④ `selfcheck.cmd` 新增第 8 项
`interp`（用 `bin\pxi.exe` 跑 `paths.px`，此前解释轨**没有任何判据**）。

仍开着：UTF-8 **带 BOM** 的 `.px` 跑不了（`R1001: 未定义变量: 'print'`）——
修它要动 golden 编译器链，本轮不动，单列下一步。

---

## W37 · Windows 默认存档（UTF-8 BOM / CRLF）必须直接能编译（2026-12-01 18:0x）

**两个缺陷，同源**：文件带 `EF BB BF` 或行尾是 `\r\n` 时，词法入口把它们当源字符处理 ⇒
编译轨 `E L002: 未定义变量: 'print'` / 解释轨 `R1001`；CRLF 则是 `E1001: 非法字符: '\r'`。
两者**在 Linux 上同样复现**，只是 Linux 编辑器默认不这么存盘，所以一直没人踩到；
而在 Windows 上，记事本（新）默认 BOM、所有编辑器默认 CRLF —— 用户装好包写的第一个
`hello.px` 就编不过，且报错与编码毫无关系。

**修法**：`selfhost/pxlexer.px` 与 `tools/fmtlexer.px` 各加 `normalize_source(src)`，
`lex_tokens` 第一行改成 `var src = normalize_source(src_in)`。口径刻意窄：
只剥**开头一个** BOM；只把 `\r\n` → `\n`（孤立 `\r` 仍报错）。

**判据**（新门 `tests/win32/run_w37_encoding.sh`，进 `run_all.sh` ⑯）：
① LF/BOM/CRLF 三种存档的 C 产物逐字节相同；② `pxi` 两条存档各跑一次；③ `pxlint`
不得再报 L002（`px build` 的构建前检查走它）；④ 负控 A：两个 BOM 必须失败；
⑤ 负控 B：孤立 `\r` 必须失败；⑥ 带 BOM 的 `import` 模块。

**真机判据**：`selfcheck.cmd` 8 → 11 项，新增 `bom`（pxc 编译）、`crlf`（pxc 编译）、
`bomi`（pxi 解释），`verify/bom.px`、`verify/crlf.px` 按字节入库。

**连带成本（必须同批）**：改 `pxlexer.px` 会改 `PXSRC-*` 指纹 ⇒ `--update-golden`
等价操作（`bootstrap/pxc build selfhost/compiler.px > golden/compiler.c`）+
`rebake_bin.sh --rebake-all`。**实测 `--check-all` 在本轮开始时报 7/14 件陈旧**，
其中 `pxlint` 不重烘就会让 `px build` 继续把 BOM 文件判死（已实测复现）。

**W37 真机落地（同日 18:2x）**：`selfcheck` 11/11 全绿（含 `bom`/`crlf`/`bomi`），
`IOCP nfail=0`；端到端「记事本默认存档（UTF-8+BOM + CRLF + 中文名）→ `px.cmd build` → 运行」
= `NOTEPAD OK`，解释轨与 `pxfmt -w` 同文件亦通过。真机另抓到两处「假通过」：

1. **随包样本自己写错**：`tests/win32/bom.px` 注释用了 `rem`（PuXian 用 `#`）⇒ 真机 E1005。
   生成式 fixture 全绿，唯独自检用的那两个样本从没被编译过 ⇒ 门里加第 ⑦ 项
   **直接编译 `tests/win32/bom.px`、`crlf.px` 本身**。
2. **`build_bootstrap_win.sh` 一直在拷不存在的 `/tmp/pxi.exe`**：`build_pxi_win.sh` 只写
   `selfhost/build/interp.exe`，那行 `cp /tmp/pxi.exe` 拷的是 `/tmp` 里的陈年遗留物
   （`sha256 1a7bf95e…`，= W36 查出的「W11 之前的 pxi」）⇒ W36 修好的问题从另一个入口回来。
   修：改取 `selfhost/build/interp.exe`（缺失 `exit 5`）+ 安装前**垫片自检**
   （`bin/*.exe` 导入 CRT `_mkdir` ⇒ `exit 8`）。**这解释了 W36 的谜团**：老 pxi 不是
   「忘了重编」，是这条拷贝路径从来没拷对过。

## W38 · epoll 后端分派 + IOCP 后端（B1+B2a）

**做了什么**：`epoll_create1/ctl/wait` 变成后端分派器（实例带 `backend` 字段），
新增 IOCP 后端：完成包取走即入每连接预读缓冲（`PX_IOCP_BUF`，默认 64K），
`epoll_wait` 观察「缓冲非空 ⇒ EPOLLIN」（真 LT），`recv` 先吃缓冲、吃空才补投
（背压），`close` 前 `CancelIoEx` 且取消包到达后才释放对象（防 fd 复用串扰）。
**调用点零改动**；开关 `PX_WIN_IO=poll（默认）| iocp`。

**抓到的两个真缺陷**（wine 判据首跑就把它们打出来了）：

1. **监听套接字被投 `WSARecv`** ⇒ `WSAENOTCONN` 记成 `rerr` ⇒ `epoll_wait` 恒报
   `EPOLLIN|EPOLLERR` ⇒ 上层忙轮询 `accept`。iocp 档 **12/50**。
   修：attach 时 `getsockopt(SO_ACCEPTCONN)` 判定，不投读；wait 对监听套接字用
   `WSAPoll(0ms)` 探测（`AcceptEx` 池留 B3）。
2. **预读缓冲吃掉非阻塞语义** ⇒ 空闲 keep-alive 占住 worker（W19 的镜像版）。
   iocp 档 **21/50**。修：`recv` 读 `fcntl` 维护的 `g_nonblock` 表，非阻塞时
   `reap(0)` 不等待排一次包，仍无数据返 `EWOULDBLOCK`。→ **50/50**。

**判据**（`tests/win32/run_w38_iocp.sh`，已进 `run_all` ⑰）：
poll 50/50、iocp 50/50、负控 `PX_IOCP_NEG=1`（故意「一次性置位」）**23/50 必红**、
`PX_IOCP_BUF=4096` 背压路径 50/50。回归 `run_win32_tests.sh` PASS 9 / FAIL 0。
真机 0.3.13：`selfcheck` 两档各 **11/11**，IOCP 探针 `nfail=0`。

**真机 A/B 否证了本轮立项假设**（同日 19:2x，Windows 11，同机同包只换开关）：

| c | poll p99 | iocp p99 | 变化 |
|---|---|---|---|
| 100 | 71.82 | 52.82 | −26% |
| 300 | 286.47 | 278.64 | −3% |
| 700 | 401.49 | 363.64 | −9% |

`p50` 全部持平。**W34 把「p50 恒定 + p99 爬升」读成 O(n) 重扫，真机不支持这个解释**：
本轮 IOCP 的 `epoll_wait` 仍是 O(n) 全表遍历（还原 LT 的必然代价），
省掉的是「重建 WSAPoll 数组 + 一次系统调用」，不是遍历本身。
下一步是判决性实验：**池大小 × 并发档**（塌下来 = 排队问题，不塌 = 才轮到事件模型），
而不是继续改后端。就绪队列（O(事件数)）与 `AcceptEx` 池属 B2b/B3，本轮未做。

---

## W39 · 尾延迟归因：第一次把旋钮用错了，真凶是 stall 风暴 + 每请求 CPU 成本（2026-12-01 19:3x）

全文：`docs/W39_TAIL_ATTRIBUTION.md`。四句话：

1. **旋钮用错**：`PX_SERVE_WORKERS` 对 `px_serve` **无效**（它只管 `http_serve`/`sse_serve` 的
   `fserve`）；`px_serve` 的池是 `opts{max_conn}`，默认 **32**。自证：线程数
   默认 39 / `PX_SERVE_WORKERS=512` 39 / `max_conn=256` **263**。W38 遗留的 12 档矩阵因此作废。
2. **正确旋钮下结论翻转两次**：`c=100 r=1000` 两轮，`pool=32` 与 `pool=256` 的失败率
   在 {0%, 10.9%} 与 {22.7%, 0%} 之间来回 ⇒ **失败率的主因不是池大小**。
3. **风暴机制有直接证据**：`[px-serve:diag] pool=32 busy=32 queue=177 inflight=134`，
   同档 166 条连接被拒。**访问日志落盘**（stderr→文件，7 万行 / 5 MB）使同档
   failconn 从 0 变 155–166 —— **三次复现**。
4. **风暴后服务会「粘住」**：`pool=256` 出现 22 687 次超时后，紧接的 `c=700 r=10`
   `ok=0 / failconn=570`（进程在、端口占着，就是不再服务）⇒ **W40 第一优先**。

另外拿到两个待归因数：吞吐天花板 **8.0–8.6 k rps**（`c=8` 就封顶 ⇒ 存在跨 worker 串行化点）、
**每请求 CPU 0.5–0.65 ms**（170 字节静态文件，偏高）。下一步用 **Linux 同源对拍**判定是
平台层开销还是框架开销。

纪律：本轮把「调参实验必须先给前提自证」写进 §5-14 同类清单 —— 拿一个不生效的旋钮
做判决性实验，差点写下反向结论。

---

## W40 · 队列满时 accept 被钉住：20ms 预算 + 一次被自己否证的改法（2026-12-01 20:4x）

全文：`docs/W40_ACCEPT_STALL.md`。五句话：

1. **复现了机制，没复现「永久粘住」**：wine · pool=32 · `c=700 r=100` · 日志落盘，
   两轮 70k 请求都完成（ok 54 968 / 55 022，失败 159 / 157 ≈ 0.23%），第二轮不比第一轮差。
   W39 §7-1 的 `ok=0` 在台架**不可复现**（那次是 pool=256 档且只跑了一轮）⇒ 真机待取证。
2. **监听停摆是真的**：风暴期 diag 长期 `pool=32 busy=32 queue=256`，accept 线程在
   `px_pool_push_tmo(3000)` 里逐条等满 3s 才拒一条 ⇒ 700 条 ≈ 35 分钟不 accept，
   backlog(128) 打满后新连接连不上。旧码 91s → 新码 82s / 69s（wine）。
3. **失败量不因此下降**（159 vs 156）：那 0.23% 是**容量拒绝**，不是停摆造成 ——
   别把「快拒」当扩容方案。
4. **一次被否证的改法**：把**事件循环续服务**路径也改成快拒，吞吐崩塌（6 分钟只服务 21k/70k）。
   被拒的全是已服务过一轮的 keep-alive 连接 ⇒ 用「杀连接」换 accept 响应，净亏。已撤回。
5. 判据（`tests/win32/run_w40_accept.sh`，Linux 直跑 ≈100s，rc=0）：两轮 ok ≥ 40000、
   第二轮不粘住、默认档确有 `accept-reject-queue-full`、负控 `PX_ACCEPT_PUSH_TMO_MS=3000`
   同档 ≤1 次。实测 69 600 / 69 700 / 负控 70 000，拒绝 7 / 0。
6. **（M544 轮5 · 2026-12-29 用户拍板 方案A）判据加 steal 闸**：steal ≥ 5% 时 ① 改「同轮负控档 ok 的 1/2」
   自基准（steal < 5% 仍按绝对 40000）；②③④ 不变。判决本体 `tests/win32/w40_verdict.sh` +
   夹具 `tests/win32/selftest_w40_steal.sh`（11 例）。理由：同 SHA 同机三次 2 绿 1 红，绝对 40000 是旧台架指纹。

---

## W41 · `--skip-build` 不再信任 exe 的年龄：产物 ↔ 源码来源校验（2026-12-01 20:4x）

全文：`docs/W41_BIN_PROVENANCE.md`。五句话：

1. **补上 W36 留下的口子**：`--skip-build` 此前无条件信任 `bootstrap/win32/*.exe` 的年龄
   （只查导入表）。现在包内 **7 个自举工具**逐个校验「垫片指纹 + mtime ≥ 全部输入源」，
   任一不通过就拒绝打包；普通构建路径同样走这一步。
2. **门第一次跑就抓到我自己写的假通过**：校验前用 `cp -f` 摆包 → mtime 被刷成「现在」，
   「产物比源码新」恒真，18:29 的老 exe 照样 PASS。改 `cp -p` 后立刻红。
3. **校验抓出真问题**：`bootstrap/win32` 的 7 个 exe 是 18:29 编的，而 W40 改的
   `runtime/runtime.c` 是 20:27、W38 的 `win32_compat.c` 是 19:07 ⇒ 0.3.13 包里的 `bin/`
   全都不含当前运行时。
4. **已重建**：Windows 全量对象 `0c3525…`（27 `.o`，20:40:53）→ 7 个 exe（20:42，
   `pxwin --version` 7/7 + 垫片自检 7/7）→ 门 4/4 PASS。
5. **打包实测**：`--skip-build --ver 0.3.14-test` ⇒ `check_pkg_bins OK` + `AUDIT PASS`
   （zip 14,761,011 B，验证后移出 `dist/`）。残留：mtime 只是代理（干净克隆上会放行），
   内容指纹（PROVENANCE.tsv）列为下一步；真机侧 W40 §6 仍未取证（本轮无设备执行通道）。

---

## W42 · 产物来源校验补内容指纹（2026-12-01 21:0x）

全文见提交 `70c5efe5`。四句话：

1. **W41 的来源判据只有 mtime**：`git checkout` 把源码与 exe 的 mtime 一律刷成 checkout 时间
   ⇒「产物不早于源」恒真，旧 exe + 改过的源码照样放行（判据取错对象第 5 次同形状复发）。
2. **改法**：`bootstrap/win32/PROVENANCE.tsv` 记每个工具的 `exe_sha256 / size / src_digest / n_files`，
   `src_digest = sha256(排序后的 "sha256(file)  相对路径")`，与 mtime 彻底脱钩；
   `write_provenance.sh` 装车后写表（缺件/未链垫片/源过期一律拒绝写）。
3. **门⑲ 从 4 例扩到 7 例**：+篡改 exe 但 mtime 不动 ⇒ 红；+源内容改而 mtime 钉成产物同值 ⇒ 红
   （mtime 判据打印 OK，指纹拦住）；+干净克隆同 mtime 不假红。
4. 顺带产出 `docs/QUIC_WINDOWS_GAP.md`（QUIC 缺件逐条：ngtcp2/nghttp3/OpenSSL-QUIC/平台底座/
   证书路径/开关联动，以及 ngtcp2 vs msquic 两条路线与翻转判据）。

---

## W43 · 真机风暴取证脚本（storm.cmd）+ 门⑳ · 台架完成、真机被设备掉线打断

全文：`docs/W43_STORM_REALBOX.md`。五句话：

1. **目标**：W39 §7-1 / W40 §6 记的「风暴后粘住」（进程在、端口占着、不返回）是**可用性**缺陷，
   而 wine 的 `wineserver` 单线程分派器让绝对行为结构性不可判 ⇒ 只有真机能结案。
   本单元把它压成「解压 → 敲一条命令 → 看四行」。
2. **`storm.cmd`**：N 轮 `c=700 r=100` + 风暴后探活（新连接 c=1 r=10）+ 日志 `file|nul` A/B；
   四条判据：每轮 ok ≥ 57%·c·r、第 k 轮 ≥ 0.8×第 1 轮、探活 10/10、**负控 `-neg-probe` 必须先杀服务
   再探活并判红**（否则「探活通过」是永不红的假判据）。
3. **台架自证门⑳ 三例全过**（`tests/win32/run_w43_storm.sh`，已进 `run_all`）。
   过程中踩到三个 wine cmd 陷阱并写进脚本头：① wine 8.0 的 `findstr` 对任何文件都返回空
   （第一版脚本在台架「零解析零报错」，上真机才会暴露 —— 这是最危险的差异形态）；
   ② `call :label` 里打不开相对路径（`File not found`），文件读取必须留在主干；
   ③ `call :sub %%a` 传参被 `=` 二次切分（`ok=100` → `ok` `100`），参数必须加引号。
4. **真机取证本轮未完成（不冒充）**：设备 `KR3S-39BK` 在传包过程中反复掉线 ——
   14.7 MB 整包推送三次失败（`设备不在线` / `写设备连接失败 i/o timeout`），
   降到 2.0 MB 仍失败（`下行写等待超时(13s)`），再降到 293 KB 单块成功但随后
   `device_exec` 的写入开始超时，最终网关报 `不在线`。判据一条都还没在真机上跑。
5. **交付**：`storm.cmd` 进包（`make_wintool_pkg.sh` 5e 段，CRLF 化）、
   `dist/PuXianWin-0.3.14-x86_64.zip`（14,763,071 B，`AUDIT PASS`，`bin/` 8 个 exe 无 CRT `_mkdir`）,
   提交 `cd0ca41b`。**下一步（W44）不是继续写新功能，而是把这一格补跑完**：
   设备恢复后先在真机跑 `storm.cmd`（新 pxi）+ `-log nul` 对照 + `-neg-probe` 负控；
   若粘住复现 ⇒ 立刻按「哪一类等待把 32 个 worker 全占死」定位；
   若不复现 ⇒ 把「真机不可复现」写成结论并复核台架那次的 pool=256 前提。

---

## H44 · 移交观音（2026-12-01 21:4x）· 非技术结论

五句话：

1. **移交原因**：不是做不下去，是**通路**。2026-12-01 21:13 起，我这台（美国）服务器到客户 Windows 设备
   `KR3S-39BK` 的推送/执行连续超时（14.7 MB 整包三次失败 → 2.0 MB 两次失败 → 293 KB 单块成功 →
   随后 `device_exec` 写入超时）。观音离设备最近，由它接手更划算。
2. **移交时的真机状态**：0.3.12（11/11）与 0.3.13（poll/iocp 双档 11/11）已真机验收；
   **0.3.14 未装真机**；W40 accept 修复与 W43 `storm.cmd` 均「台架过、真机未跑」。
3. **唯一非真机不可的待办**：P0-1「风暴后粘住」取证（`storm.cmd` 三档 + 负控）。
   其余（访问日志异步化、每请求 CPU 对拍、`max_conn` 默认值曲线、IOCP 翻默认、QUIC 缺件）见交接单。
4. **判据纪律随件移交**：「判据必须对着要发出去的那一份取，内容优先于时间戳」——
   本轮同形状错误复发五次（W32/W36/W37/W41/W42），这是比代码更该带走的东西。
5. **全文**：`docs/HANDOFF_GUANYIN_20261201.md`（含设备侧事实、构建铁律、八条「别做的事」）。

---

## W45 · 0.3.15 重打包（storm.cmd 取仓库定稿）· 2026-12-01 22:5x

五句话：

1. **问题**：`0.3.14` 的包在 21:10 打出，定稿 `tools/win32/storm.cmd` 21:17 才进仓库（`cd0ca41b`），
   **包没重打** ⇒ 发出去的判定器是 8,624 B / 274 行的旧稿，在真 cmd 上 `ok=69500` 被 `=` 切分后恒不匹配，
   门恒 FAIL(1)+FAIL(3)、PASS(2) 阈值为 0（空判据）。台架（wine cmd 不按 `=` 切）看不见。
2. **本次只做重打包，不重编译**：本机无 zig / mingw-w64 / wine，也没有合格的 `.rtcache`
   （`pick_rtdir.sh` 报「没有合格的 Windows 全量 runtime 对象目录」），跑不了 `make_wintool_pkg.sh` 的全链路。
   因此以 `0.3.14` 包为底，**只替换 4 个脚本**：`storm.cmd`（→ 仓库定稿 9,892 B / 308 行）、
   `px.cmd` / `selfcheck.cmd` / `baseline.cmd`（**仅版本号** 0.3.14→0.3.15，其余逐行相同）。
3. **判据换成「与上一版逐字节比对」**（`--expect-dir` 缺 .rtcache 时的等价替代，且更强）：
   新包 99 个文件 vs `0.3.14` 包，**仅上述 4 个文件不同**；`bin/`(8 exe)、`lib/`(32 对象)、`include/`、
   `verify/`、`baseline/`、`README.txt` **全部逐字节一致** ⇒ 二进制未被触碰，真机数据仍可与 0.3.14 基线对齐。
   `tests/win32/audit_pkg.sh` 结果 **AUDIT PASS**（objs.rsp 32/32、`px_win_mkdir`/`px_win_path_w` 指纹在、
   8 个 exe 无 CRT `_mkdir`、verify 齐全）。
4. **新包指纹**：`dist/PuXianWin-0.3.15-x86_64.zip` · **14,763,625 B** ·
   sha256 `b450f87aec51886941abfac8e3fbcb44bf9476c0083d0f279bc8e10866ddabe1`
   （对照 0.3.14：14,763,071 B / `95081e09…ed67`）。包内 `storm.cmd` 归一化后与仓库定稿 md5 一致
   （`12cf7cda…`），旧包同法为 `33dfa10f…` —— 这条是本次的核心判据，不看时间戳只看内容。
5. **未做（留给下一格，不冒充）**：真机复跑 `storm.cmd` 三档 + 负控尚未执行；0.3.15 尚未在真机装机。
   待真机通路恢复后按 W44 报告 §3 的判据重跑，重点看「第 2 轮容量塌陷」是否仍是 70% 一档。

---

## W46 · 真机测试机定为一台 + 测试套件经 SMB 交付 · 2026-12-01 23:0x

六句话：

1. **基准定案**：真机测试**只在 `84RM-UR2N` / 主机名 `hongfuyuan` / `192.168.1.52` 上执行**。
   此前 `22:58` 把 0.3.15 包与三个脚本推到了 `KR3S-39BK`（`Mustang` / `192.168.1.56`）——**发错机器**，
   已在汇报里更正；`22:22–22:39` 那 32 次端侧执行与 W43 取证、第一轮真机结论**全部产自 hongfuyuan**，数据归属不变。
2. **通路**：hongfuyuan 的 `D:\Temp` 已用 cifs 3.0 挂在服务器 `/mnt/mustang-temp`
   （`/etc/fstab` + `credentials` 文件 600 + `nofail` + `x-systemd.automount`），实测 12.5 MB/s。
   测试物料不再走公网 hub（1 MB/s），直接落盘到该共享。
3. **交付物**（`D:\Temp\w45\`，服务器侧同源留在 `/data/puxian-win/dist/tools/`）：
   `PuXianWin-0.3.15-x86_64.zip`（14,763,625 B / sha256 `b450f87a…dabe1`，**过 SMB 拷贝后重算一致**）、
   `w45-verify.cmd`（一键盘：zig → 解包 → `px version/doctor` → `storm` 三档 → `selfcheck`，日志写回共享）、
   `w45-zig.ps1`（取 zig `0.16.0` x86_64-windows，97,217,739 B / sha256 `68659eb5…75a7e`，
   校验后解到 `D:\GreenApp\zig-x86_64-windows-0.16.0`，并写 **system PATH**——需一次 UAC，拒绝也不影响本次电池）、
   `w45-shell.cmd`（可选常驻跑批器：读 `jobs\jobNNN.txt` → 输出 `out\jobNNN.txt`，仅本地便利件）。
4. **为什么要装 zig**：W44 里 `selfcheck` 3 PASS / 8 FAIL **全部**是 `no C compiler found`；
   该机既无 zig 也无 mingw（交接单里的 `D:\GreenApp\zig-…` 是另一台机器的路径）。装上编译器，这 8 条才有判读意义。
5. **云端模式约束（不冒充）**：本轮执行环境为云端模式，端侧 `device_exec` 不可用 —— 服务器**能读写**
   hongfuyuan 的共享目录，但**不能代跑命令**。故真机电池要么人工双击 `w45-verify.cmd`，
   要么先启动 `w45-shell.cmd` 由服务器投递 `jobs\` 文件驱动。日志一律落 `D:\Temp\w45\`，服务器侧直接读，
   不依赖 upload 通道。
6. **未做**：0.3.15 真机电池**尚未执行**；W45 第 5 条「风暴后粘住 + 第 2 轮塌陷」的复跑结论仍空缺。
   跑完按同样格式补 W47，判据仍按「内容优先于时间戳」。

---

## W47 · zig 0.16.0 改由真机本地供给（不再下载） · 2026-12-01 23:1x

六句话：

1. **来源变更**：用户把官方包放到 hongfuyuan `D:\Temp\zig-win-x86_64-0.16.0.zip`。服务器侧实测
   **97,217,739 B / sha256 `68659eb5…684a75a7e`**，与 W45 记录的官方值**完全一致**；`unzip -t` 全绿
   （20,832 个条目，含 `zig-x86_64-windows-0.16.0/zig.exe` 177,108,480 B）。⇒ 服务器侧那条
   16 KB/s 的下载路（97 MB 需 1h40m）**作废并弃用**，残件早已清掉。
2. **`w45-zig.ps1` 改造**：判定顺序改为「已解包 → **本地 zip（先验 size+sha256）** → 才下载」；
   新增 `-LocalZip` 参数。校验不过直接拒收，**不"先解后验"**。解包优先 `tar.exe -xf`
   （20k+ 小文件，PS5.1 的 `Expand-Archive` 会拖到分钟级），失败才回退 `Expand-Archive`。
   **用户提供的 zip 不删**，只有脚本自己下载的临时件才清理。
3. **`w45-verify.cmd`** 第 1 段两行改动：显式把 `D:\Temp\zig-win-x86_64-0.16.0.zip` 传给 ps1，
   日志提示改为「先试本地 zip」。其余段落一字未动。
4. **新增 `w45-zig-only.cmd`**：只装 zig（校验 → 解包 → 写 system PATH），一次 UAC，
   日志 `D:\Temp\w45\zig-install.log`，把"装编译器"与"跑电池"解耦，出问题好定位。
5. **PATH 仍是系统级**（HKLM），脚本自提升；UAC 被拒只影响 PATH，不影响本次电池
   （电池本身用 `!ZIGDIR!\zig.exe` 直调，不依赖 PATH）。
6. **未做**：电池仍未执行——云端模式下服务器**能读写**共享但不能代跑命令，需人工双击一次。
   跑完按 W44 §3 判据补 W48，重点仍是「第 2 轮容量塌陷是否仍为 70% 一档」与
   「装上编译器后 selfcheck 那 8 条 `no C compiler found` 是否转绿」。

---

## W48 · 0.3.15 真机电池跑通（zig 到位 / selfcheck 11-11 / 塌陷定因排除两项） · 2026-12-01 23:16–23:35

七句话：

1. **执行模式澄清**：hongfuyuan（84RM-UR2N / 192.168.1.52）一直是**智能模式 + 完全访问**。
   W46/W47 记的"云端模式到不了机器"是误判——用户当时用另一台 ws-win（KR3S-39BK）说话，
   而 ★ 标记跟着对话设备走。**真机测试基准机只有 84RM-UR2N**，本轮起服务器直接 `device_exec` 自己跑，
   不再需要人工双击。这条更正覆盖 W46 §5 / W47 §6 的"未做"。
2. **发现并修掉一个真 bug（`w45-verify.cmd` 第 2 段）**：原用 `Expand-Archive` 解包，
   在本机（Win10 19045 + PowerShell 7 的 Microsoft.PowerShell.Archive）直接抛
   `MethodCountCouldNotFindBest`（"找不到 ExtractToDirectory 的重载，参数计数为 3"）→ 电池第 2 段就断了。
   改为 **`tar.exe -xf`（bsdtar 3.8.9，0.25 s 解完 112 条目）+ `||` 回退 Expand-Archive**，一行替换。
   ⚠ 教训：**解包别信 Expand-Archive**，Win10 自带 bsdtar 又快又稳；这一条同样适用于 W45 及以后所有真机脚本。
3. **zig 0.16.0 落地**：`where zig` → `D:\GreenApp\zig-x86_64-windows-0.16.0\zig.exe`，`zig version` = 0.16.0。
   `px doctor` 的 `c compiler` 一行由「缺失」变为 **`zig cc -target x86_64-windows-gnu`**，verdict = OK。
4. **selfcheck 11/11 ALL PASS**（W45 那次是 3 PASS / 8 FAIL，8 条全是 `no C compiler found`）。
   装上 zig 后 8 条编译轨全绿：hello / trycatch / afunix / paths / spawn / net / bom / crlf / interp / bomi / tools。
   ⇒ W45 §4「3/11 不能当产品结论」的悬案**关闭**，结论是**缺编译器**，不是产品缺陷。
5. **IOCP 诊断全绿**：`nfail=0`，CreateIoCompletionPort / WSASocket(OVERLAPPED) / AcceptEx×2 /
   GQCS / WSARecv / WSASend / CancelIoEx(995) 全 PASS，含 stale packet 排空与 `Internal=0xc0000120` 校验。
   ⇒ "完成端口在 Win10 上不可用"这一类怀疑可以排除。
6. **第 2 轮容量塌陷：定因排除了两个候选，剩下的指向连接层**。0.3.15 判据跑 6 次（两臂各 3 次）：
   | 臂 | rep | ok1 | ok2 | ok3 | 判定 |
   |---|---|---|---|---|---|
   | log=file | 1 | 69400 | **7017** | 69400 | FAIL |
   | log=file | 2 | 69700 | **50215** | 69535 | FAIL |
   | log=file | 3 | 69300 | **9237** | 69200 | FAIL |
   | log=nul | 1 | 69900 | 69800 | 69366 | PASS |
   | log=nul | 2 | 69800 | **6611** | 69900 | FAIL |
   | log=nul | 3 | 69600 | **7101** | 69900 | FAIL |
   - **排除 A：日志落盘不是原因**。nul 臂（丢弃 stderr）塌了 2/3，file 臂塌 3/3，两臂都塌 ⇒
     W45 记录的"日志落盘让失败暴涨"不成立，撤回。
   - **排除 B：动态端口耗尽**。`netsh` 实查 49152–65535（16,384 个），压测中 `ESTABLISHED` 峰值 **1,232**
     （≈700 连接 × 环回两端），`TIME_WAIT` 全程未超 **4,925** 且**单调下降不增长**。端口没打满。
   - **形状**：塌陷是**双峰**的 —— 要么满额（69–70k），要么掉到 **~10%（6.5–9.2k）**，中间态 50k 少见；
     **第 3 轮 100% 回到 69–70k**，探活每次 10/10。⇒ 仍**不是"永久粘死"**，是**第 2 轮的一次性抖动**。
   - **服务端日志反证**：file 臂的 `storm\srv.log` 148,341 行**全部是 `200 170 0ms`，零错误行**；
     而客户端报 `FIRSTERR recv hdr=10054`（ECONNRESET）、`bad≈63.5k`。
     ⇒ 服务端认为每个进了访问日志的请求都成功，**失败发生在连接层（accept/close 一侧），不是请求处理**。
7. **本轮新增/改动**：`tools/win32/w45/w45-verify.cmd`（tar 解包）、新增 `tools/win32/w45/w45-arms.cmd`
   （两臂各 3 次对照，已知小瑕疵：`%DATE% %TIME%` 未用延迟展开，六段表头时间戳相同，不影响数据）。
   证据：`/data/puxian-win/evidence/W48/{battery_0315.log, arm_compare.log, probe_run.log}`。
   **未做**：跨机对照（压测端挪出被测机）仍缺第二台可达机；服务端 accept/close 计数尚未插桩。
   下一步优先级：① 服务端插桩统计 accept 失败/主动 close；② 找第二台机做跨机对照。

---

## W49 · 转「非压测」：文件系统语义边界套件 + 3 条 shim 静态审查发现 · 2026-12-01 23:40–23:5x

七句话：

1. **用户口径变更**：**不做压测**；真机核验只在 hongfuyuan（84RM-UR2N）；另一台 Windows 已关机
   ⇒ 跨机对照（压测端挪出被测机）**无限期搁置**。本轮改做**纯功能**的 Windows 语义核验。
2. **执行通道现状（先说清，别糊）**：本轮对话来自安卓端（M7YM-C46K）+ 云端模式，工具集里**没有端侧执行**
   （没有 device_exec 可调）。可用通路只有两条：SMB 共享 `//192.168.1.52/Temp → /mnt/mustang-temp`
   （实测 12–17 MB/s）与**跑批器协议**（`D:\Temp\w45\jobs\*.txt` → `out\*.txt`）。
   **跑批器当前没在运行**（`w45\runner.alive` 不存在、`out\` 为空）⇒ 作业已排队但**尚未执行**。
   要服务器全程不打扰地迭代，需在 hongfuyuan 上**双击一次** `D:\Temp\w45\w45-shell.cmd`（常驻）。
   另：已删除 `w45\jobs\job001.txt`（那是 0.3.15 压测电池，与「不做压测」冲突），改为 `job002.txt`（W49 功能套件）。
   主动纠偏，记在这里。
3. **静态审查发现①（设计性缺陷）：`px_win_path_w` 的 248 字符阈值让同一个 API 有两种名字语义。**
   `runtime/win32/shim/win32_compat.c · px_win_path_w` 末尾 `if (wcslen(abs) < MAX_PATH - 12) return abs;`
   —— 短路径**不加** `\\?\`，Win32 归一化生效（尾随点/空格被剥、`..` 折叠、`/` 归一化）；
   路径 ≥248 才加 `\\?\`，于是**反过来**（尾点保留、`..` 不折叠、设备名照进）。
   后果：同一段 `.px` 因**工作目录深浅不同**而语义不同。最脏形态是「幽灵目录」：`\\?\` 能在磁盘上
   真建出 `t_dot.`，而资源管理器与不带前缀的程序**看不到也删不掉**。W49 的 M 组专门盯这条
   （27 层 / 249 字符 + 尾点，磁盘侧用 LiteralPath 列真名）。
4. **静态审查发现②（跨平台语义分裂）：`remove()` 删不掉只读文件。**
   `px_win_remove` 直接 `DeleteFileW`，不先清 `FILE_ATTRIBUTE_READONLY` ⇒ 只读文件 `ERROR_ACCESS_DENIED`
   → errno EACCES。POSIX `remove()` 对只读文件**是成功的**（可删性取决于目录写权限）。
   ⇒ stdlib 里任何「写 tmp → chmod 0444 → remove 清理」或「清理只读缓存」的代码，在 Windows 上会抛 `R2001`。
   且 `bi_remove` 失败即 `px_error`（**抛错**），与 `file_stat` 的「失败返回 null」口径不同 ⇒ 调用方必须 try 包住。
   **影响面实测**：`stdlib/` 里没有任何文件 `remove()` 调用（只有 `cookiejar` 的 `cj_remove`，非文件 API）
   ⇒ 标准库干净；但 `examples/` 里有 **7 处无 try 包裹的 `remove()`**（`m115_proc_env`、`m130_flock_chmod`、
   `m66_proc`、`m143_float32` 等），在 Windows 上遇到「只读 / 仍被占用（DeleteFileW 对已打开文件失败，
   而 POSIX unlink 允许）」就会抛 `R2001` 直接中断示例。列为**候选风险，真机未验**。
5. **静态审查发现③（正向确认，免得下一个人重查）**：`px_win_rename` 用
   `MoveFileExW(..., MOVEFILE_REPLACE_EXISTING)`，**已对齐** rename(2) 的覆盖语义
   ⇒「写 tmp 再 rename」这一套原子写写法在 Windows 上可用。（目标只读时仍失败，与②同源。）
6. **套件 W49 已入库并就绪**（`tools/win32/w49/`）：
   `w49-fsedge.px`（9 组 / 15 断言）+ `w49-run.cmd`（两轨：`bin\pxi.exe` 解释轨 / `px.cmd` 编译轨）
   + `w49-disk.ps1`（磁盘侧真名与 UTF-16 码点、属性、**幽灵名扫描**、日志 **UTF-8·GBK 双解**）
   + `README-W49.txt`。覆盖：尾随点/空格、保留设备名 CON/NUL、大小写不敏感、分隔符混用、
   单组件 255 上限、只读删除、rename 覆盖、cmd 元字符 `% ! &`、非 ASCII 输出字节、
   mkdir 已存在、非法字符 `:`（ADS！）与 `*`、长路径+尾点。
   **Linux 台架已先跑**（`bootstrap/pxi`）：**15 PASS / 2 FAIL**，两个 FAIL 恰是 C1（大小写）与 D1（反斜杠），
   都是 **Linux 的正确语义** ⇒ 语法已证明可跑，真机上任何**额外** FAIL 都是 Windows 侧真发现。
   ⚠ 刻意「只打印观测、判决交给磁盘侧」：W35 的教训是 `.px` 自己 `list_dir` 自己看永远自洽，
   会把乱码与幽灵名一起盖过去。
7. **未做 / 下一步**：真机执行待跑批器启动（`job002` 已排队）；冒号名在 Windows 上会变成 **ADS**
   （目录里只看得到一个 `t_ill` 文件）—— 判决同样只在磁盘侧成立；跨机对照按用户口径搁置。
   证据：`/data/puxian-win/evidence/W49/{linux_bench.log, w49-fsedge.px}`。


---

## W50 · 0.3.15 真机核验（hongfuyuan 直连执行）：6 条 Windows-only 语义陷阱 + 控制台乱码取证 · 2026-12-04 17:40–18:0x

**先纠一条判断**：W49 结束时我以为「跑批器没在跑、只能靠共享目录」，本轮用户在 hongfuyuan 上把模式切成
智能模式 + 完全访问后，`device_exec` 直接可用 —— 这一轮**全部命令都是我在这台机器上自己跑的**，
服务器不再依赖 SMB（`/mnt/mustang-temp` 本轮实测**未挂载**，automount 未拉起，已不影响工作流）。

**关于"跑批器卡住 5 分钟"的澄清（用户此问的正面回答）**：
`job002`（W49 套件）其实 **17:32:54 起、17:32:59 结束，`out\job002.rc=0`**，五秒就跑完了；
用户看到的"一直在跑"是 `w45-shell.cmd` 的**常驻轮询**（`for /f dir /b` + `ping -n 3` 心跳，
每 2 秒重写 `runner.alive`）。它是设计成不退出的，不是卡死。
停止口径原本就写死：往 `jobs\` 丢一个首行为 `stop` 的作业即退出。

**W49 job002 真机结果（要注意判读口径）**：双轨 **17 PASS / 0 FAIL**，但这是**套件自己写宽了**：
A1/A2 的断言写成 `dotted=true bare=true` ⇒ 尾点被剥之后两条都为 true，于是"通过"。
真判决要看磁盘侧 —— 本轮已改成 W50 的写法：**断言 POSIX 语义，Windows 上就该红**。

1. **新发现①（数据丢失面，最高优先级）：尾随空格会静默覆盖同名文件。**
   `write_file("a.txt ", "HIJACK")` 之后，磁盘上仍只有一个 `a.txt`，内容变成 HIJACK，
   而 `exists("a.txt ")` 返回 true（指向同一个文件）。POSIX 下这是两个不同文件。
   ⇒ 任何"用户输入/CSV 表头/配置项直接拼成文件名"的写法，在 Windows 上会**越过目标文件去改写另一个**，
   且**全程无异常、无警告**。同类：`mkdir("d_sp ")` 落盘为 `d_sp`；`mkdir("d_pt.")` 落盘为 `d_pt`。
2. **新发现②（静默隐藏）：名字里的 `:` 在 Windows 变成 ADS。**
   `write_file("adsbase:colon.txt", "PAYLOAD")` ⇒ 磁盘上出现 `adsbase`（**本体 0 字节**）
   + 数据流 `colon.txt`（7 字节）。语言内部按同一条路径读回 PAYLOAD，一切正常；
   **任何别的程序（编辑器、资源管理器、备份、sha256）看到的都是一个空文件**。
   备份/同步工具默认不搬 ADS ⇒ 数据在"看起来存在"的前提下丢失。
3. **新发现③（W49 静态发现②的真机确认）：`remove()` 删不掉只读文件。**
   `chmod(f, 0444)` 后 `remove(f)` 抛 `fs: 删除失败`，文件仍在（磁盘侧 attr=ReadOnly,Archive）。
   `px_win_remove` 直接 `DeleteFileW`，不清 `FILE_ATTRIBUTE_READONLY` ⇒ EACCES；POSIX 是成功的。
   影响面沿用 W49 addendum：`stdlib/` 干净，`examples/` 有 7 处无 try 包裹的 `remove()`。
4. **新发现④：`mkdir` 对已存在目录返回 `true`（POSIX 报 EEXIST）。**
   shim 层 `px_win_mkdir` 正确地把 `ERROR_ALREADY_EXISTS` 映成 `EEXIST` 并返回 -1，
   **但语言层 `mkdir` 把 EEXIST 吞成 true** ⇒ 静默幂等。好处是"建目录不用先判存在"，
   坏处是"我建成功了"这句话不再可信：**你能确认目录存在，却无法确认是自己建的**（并发/误配时难查）。
   要不要保留这个语义，需要一句明确的规范，现在属于**未定义行为**。
5. **W49 假设①被推翻（负结果，价值等同正结果）：幽灵目录（尾点真名）在本机不成立。**
   W49 静态审查推断「`px_win_path_w` 的 248 字符阈值 ⇒ 带 `\\?\` 前缀时尾点会被保留，
   能建出资源管理器看不见的 `t_dot.`」。真机做了两口径对照（目标绝对路径 278 字符）：
   - 默认（`PX_WIN_PATH_DEBUG` 显示 `longpath_prefix=4`）：`mkdir` 返回 true，**磁盘原始名仍是 `t_ghost`（尾点被剥）**
   - 负控 `PX_WIN_NO_LONGPATH=1`（`longpath_prefix=0`）：`mkdir` 直接失败（超 MAX_PATH → ENOENT）
   ⇒ **NTFS 在对象层就把尾点剥掉，`\\?\` 只解决长度、不解决名字**。所以那个阈值分裂的表现**不是幽灵名**，
   而是"短路径静默改名 / 超长路径直接失败"两种结果 —— 依旧是同一 API 两种语义，但危害方向不同，
   **不要再按"幽灵目录"去排期修**。W49 M 组保留（它现在测的是这个负结果）。
6. **新发现⑤（用户可见面最大）：中文 Windows 控制台下 `print` 的中文与全部诊断 100% 乱码。**
   系统 ACP=936；`pxi.exe` **不调 `SetConsoleOutputCP`、不调 `WriteConsoleW`**（导入表实证），
   `bi_print` 走 `printf`/`fwrite(stdout)` ⇒ **裸 UTF-8 字节**直出；
   控制台按 936 解码 ⇒ 乱码。取证不是"看截图猜"，是用 `AttachConsole` +
   `ReadConsoleOutputCharacterW` **直读控制台屏幕缓冲区**：
   `中文·测试 ★ → ° 度数 花体` 实际显示为 `涓枃路娴嬭瘯 鈽?鈫?掳 搴︽暟 鑺变綋`，
   连 `[PuXian/gc]` 的诊断行本身也是乱码 —— 中文 Windows 用户打开程序看到的第一句话就是烂的。
   好消息：**管道路径是对的**（非 tty 时 `_setmode(_O_BINARY)`，重定向/日志/`2>&1` 全是干净 UTF-8），
   所以只影响"人到控制台看"这一路。修法三选一见 `evidence/W50/console-codepage.txt` §6：
   (a) 启动 `SetConsoleOutputCP(CP_UTF8)`（一行，但控制台是共享资源）；
   (b) stdout 为控制台时改 `WriteConsoleW`（最稳，要重排 print 的实时刷写）；
   (c) 折中：只让诊断/`px_error` 走 `WriteConsoleW`。
   **未实施，等一句批准**（改的是 runtime 公共路径，影响所有程序的 stdout 语义）。
7. **本轮新增**：`tools/win32/w50/{w50-winonly.px, w50-disk.ps1, README-W50.txt}`
   —— 7 组探针（T1–T7），真机 **ok=0 fail=6**、T7 只观测。**红即基线**：
   这是 POSIX 语义一致性套件，Windows 上全红是预期；任何一条变绿都说明 shim 被改过、必须解释。
   证据：`/data/puxian-win/evidence/W50/{w50-run.log, console-codepage.txt}`。
   **未做**：① 上述 6 条的修法都还没动代码（等批）；② 跨机对照仍搁置（另一台已关机）；
   ③ `list_dir` 对 ADS 的可见性只验了"只看得见本体"，没验 FindFirstFile 是否返回流（属 W51）。


## W51 · ONNX 解析面 + 算子面真机首验（hongfuyuan 直连执行）· 2026-12-04 17:52–18:1x

**为什么做**：`PORTING_WINDOWS.md` 的 P3 行把 ONNX 与 QUIC 并列成「⛔ 未做」，而 §3.3 D 层
自己写着「onnx 是纯 C 实现（不链 onnxruntime）… 在 Windows 上『可编』，**性能/算子覆盖待真机实测**」。
两处口径不一致，而且「待真机实测」是本轮唯一能推进的 P3 格子（QUIC 是能力缺失，要移植 ngtcp2；
图形没素材）。**压测按用户口径不做**，所以只取功能面。

**环境**（真机实测）：Windows 10 专业版 build 19045 · ACP=936 · 4 逻辑核 · PowerShell 7.6.10
SDK `PuXianWin-0.3.15-x86_64`（`px.cmd` sha256 `bba32375…`，`bin/pxi.exe` sha256 `fcd4879e…`）
编译器 zig 0.16.0（`D:\GreenApp\zig-x86_64-windows-0.16.0`，系统 PATH）

### 1. 解析面（`examples/m156_onnx`）—— 全通

`px.cmd build onnx_dump.px` → `build\onnx_dump.exe` 3,431,936 B（sha256 `67fbac0a…`），16 秒内完成。

| 判据 | 结果 |
|---|---|
| 正例 12 个（t01–t09,t13–t15） | **12/12 rc=0**，JSON 落盘 183–628 B |
| 负控 4 个（t10_nograph / t11_truncated / t12_field0 / t16_rank9） | **4/4 rc=3 + `ONNX-ERR`** |
| 权重 head16（t01 `W`，float32） | `0000803f000000400000404000008040` ✔ 与门内期望逐字符相同 |
| 权重 head16（t04 `f16`，窄类型低 2 字节） | `003c00c0` ✔ |
| 三方对拍（构造真值 ↔ 独立 protobuf 参考 ↔ 真机 C 侧） | **12/12 PASS**（判读在服务器侧 python3 跑 `onnx_ref.py --triple`） |
| 三轨一致（VM 轨 vs 解释轨） | 两份 JSON **逐字节相同**，同为 sha256 `56afb105…` |

### 2. 算子面（`examples/m308_onnx_ops`）—— 四腿全绿

`px.cmd build onnx_exec.px` → `build\onnx_exec.exe` 3,431,936 B（sha256 `9c41f438…`）。

| 判据 | 结果 |
|---|---|
| 正例 5/5（e13_s4_ops / e14_rms_axis_eps / e15_trilu_alias / e16_kv_decode / e17_rope） | rc=0，`M308-RUN-OK`，输出 8/3/1/2/7 项 |
| 行为负控 7/7 | rc=4 + `RUN-ERR`，**每条都指名自己那个算子**：ScatterND×4（越界 / updates 长度 / k>rank / dtype）、Gelu（approximate=relu）、RMSNormalization×2（axis 越界 / scale 长度） |
| ③a 三方对拍（`exec_ref.py`） | 5/5 绿，独立参考覆盖 **11 个算子** |
| ③b 复算腿（`ops_ref.py`，不复用 ③a 的参考） | 12 项复算，**最大绝对误差 2.23e-07**（阈值 1e-06） |
| ③c 分档腿（`gelu_tiers.py`） | erf / tanh 两档各自闭式吻合（8.39e-08 / 7.82e-08），**两档逐元素可判异，最小间距 1.72e-05**（阈值 1e-05） |
| ③d 等价腿（`kv_equiv.py`） | KV cache「逐步 ScatterND」⇄「一次性 Concat」**6 点严格相等**；且**写入真的发生**（落在第 2 槽，其余槽逐值未动） |

⇒ **P3 的 ONNX 从「⛔ 未做」更正为「🟡 功能面真机通过、性能未测」**（见 PORTING 状态速览）。

### 2.5 量化面（`examples/m306_onnx_quant`）—— 27/27 全绿

`px.cmd build quant_exec.px` → `build\quant_exec.exe` 3,431,936 B。

| 判据 | 结果 |
|---|---|
| 正例 **27** 个（q01–q23 量化 + c01–c04 fp16/bf16） | **27/27 rc=0**，JSON 120–248 B |
| 行为负控 **14** 个 | **14/14 rc=4 + `RUN-ERR`**，且消息里**指名算子 + 给出实质原因**（block_size≠0 / saturate=0 / scale 长度 / zp 类型 / x 类型两向 / axis 越界 / scale 含 0 / scale rank / a_zero_point 长度 / 内维不一致 / arity / zp 类型 / x 类型） |
| 三方对拍（`quant_ref.py`：手算真值 ↔ 自写半精度位运算的独立参考 ↔ 真机 C 侧） | **`M306-REF: 27 OK / 0 BAD`** |

注意：负控的 feeds 是门内统一指定的空 feeds（`models/feeds/q01_dq_u8_pertensor.json`），
**不是** `models/neg/<name>.json`（后者不存在）—— 第一次按名字拼路径跑出来 14 条都是
「io: 读取文件失败」，那是跑法错误，不是产品缺陷。这条已写进 `tools/win32/w51/README-W51.txt`。

覆盖面边界：真实第三方模型（m311/m315 需下载）本轮**没跑**，SKIP 不算 PASS。

### 3. 新缺陷（P0 契约级）：Windows 驱动的 `px run` 参数顺序漏了 M106-S4 的修正

**症状**（真机复现，两次）：
```
> px.cmd run onnx_dump.px models\t02_attrs.onnx out\tr_cmd.json
运行时错误 [main 行328]: io: 读取文件失败 out\tr_cmd.json
```
**根因**：解释器约定**脚本是最后一个参数**（`selfhost/interp.px`：`a[len(a)-1]`），
Linux 侧 `tools/px` 在 M106-S4 就修过同一处并留了长注释（"旧版放首位 → `px run prog.px data.txt`
会把 data.txt 当源码编译，症状是…「读取文件失败」，与真实病因毫不相干，极难定位"）。
`tools/win32/px.cmd` 的 `:do_run` 仍是旧版形状：
```
"%PXBIN%\pxi.exe" "%SRC%" !REST!
```
⇒ Windows 上 `px run <file> [args...]` **只要带参数就必挂**，而 `px run <file>`（无参）正常，
`px build` + 直接跑 exe 也正常（所以此前的 W43/W49/W50 探针不带参数，一直没暴露）。

**影响面**：`docs/PORTING_WINDOWS.md §1.2` 把「Windows 侧驱动提供 build/run/fmt/lint/lsp/test」
记为 ✅ —— `run` 这一项在有参数时是**不成立**的；仓内大量 `verify.sh` 依赖 `px run x.px args`。
`px.cmd` 里 `pxi.exe` 只有这一处调用点（第 178 行），其余子命令走 `pxc/pxtest`，不受影响。

**修法**（一行，未落盘，等批准 —— 改的是随包发出的驱动脚本）：
```
-"%PXBIN%\pxi.exe" "%SRC%" !REST!
+"%PXBIN%\pxi.exe" !REST! "%SRC%"
```
连带要补一条自证：`px run` 后跟一个**故意不存在的数据文件名**，修复前报「读取文件失败 <data>」、
修复后报数据侧真实错误（或正常运行），据此区分「参数顺序」与「真读不到文件」。

### 4. 顺带确认的两条（不新，但真机第一次跑到）

- `px.cmd build` 在 zig 就位后**任何例子都是一条命令**（--emit-c → zig cc → link），
  两个 exe 都是 3,431,936 B（同一 runtime 全量链接，未裁剪）。
- 解释轨在真机上**能跑 ONNX 全套**（只要把脚本放末尾）—— 与 W50 记的「控制台乱码」不冲突：
  这次所有输出都走重定向/文件，管道侧是干净 UTF-8。

### 5. 本轮新增

- `tools/win32/w51/w51-onnx.cmd`（一键复现：build 两个驱动 → 16+5+7 例 → 打包 `w51-onnx-out.tgz`）
- `tools/win32/w51/README-W51.txt`（判据表、复现步骤、参数顺序陷阱、未覆盖面）
- 证据：`/data/puxian-win/evidence/W51/`（真机 5 个算子输出 JSON + m156 VM/解释轨 JSON + 四腿判读日志）

### 6. 未做 / 下一步

1. `px.cmd` 那一行**没有改**（等一句批准）。改完要重出 0.3.16 并过 `audit_pkg.sh`。
2. 真实模型（m311/m315）未跑 —— 要下模型（这台机到 HF 的链路未测）。量化面 m306 已跑（27/27，见 §2.5）。
3. 性能面**按用户口径不做**；P3 里 ONNX 的「性能」一格仍是空的，不许写成已验。

## W52 · 真实模型（m311）Windows 真机首验：生产 int8 bge 端到端 ⇄ 可信真值 · 2026-12-04 18:07–18:20

**为什么做**：PORTING_WINDOWS.md 的 P3 行在 W51 后变成「🟡 功能面已过真机、真实模型未跑」，
而「真实模型 m311/m315 未跑」是文档自己列的未验清单之一。用户口径：**不做压测、只在这台
hongfuyuan 上核验**（另一台 Windows 已关机），所以本轮选的是「非性能」那一格。

**做法上的一个关键决定**：判读**不搬**到 Windows 上。compare.py 要 numpy，这台 Windows 上没有
Python（也没装）——这是设计：**判据只有一份，在服务器侧**；Windows 只负责「跑 + 吐 HEX」。

**环境**：HONGFUYUAN · Windows 10 19045 · ACP=936 · 4 逻辑核 · PowerShell 7.6.10 ·
SDK `PuXianWin-0.3.15-x86_64` · zig 0.16.0（`D:\GreenApp\zig-x86_64-windows-0.16.0`，系统 PATH）
服务器侧：Rocky（AMD A8-7600 / 4 核）· Python 3 + numpy 2.0.2（`/opt/fw`）· onnxruntime 1.19.2

### 1. 模型搬运（先把「怎么到机器上」这件事定死）

| 方式 | 实测 |
|---|---|
| 服务器 → 机器：SMB | **不通**。服务器 ping 192.168.1.52 100% 丢包、445 超时；`mount.cifs` 报 `could not connect` |
| 机器 → 服务器：TCP | 通（ping RTT 1 ms；8080 / 8443 / 9322 全可连） |
| **机器主动拉（HTTP）** | **15.75 MB/s，102 MB 用 6.2 s** ← 本轮采用 |
| 网关推送 `device_send_file` | 已转后台作业、约 0.1 MB/s 量级，102 MB 不划算（最终确认送达，作冗余） |

SMB 反向不通的根因（本机查证）：网络配置文件是 **Private**，但「文件和打印机共享」
的**入站规则一条都没启用** ⇒ 445 被入站挡。要用 SMB 就得开 SMB-In（安全面变更，留待授权）。
另：本机 **没有** `D:\GreenApp\ws-win`，真实 ws-win 在 `D:\ws-win`（inbox/upload 在其下）——
W45/W49 脚本里那个前缀是从另一台机器抄来的，已在本条更正。

模型校验：`sha256 c11bdcfa…78064` · 102,407,793 B，**两端（服务器 / 真机）分别算、结果相同**。

### 2. 真机结果

探针：`examples/m311_real_model/run_px.px`（模型路径经 `M311_MODEL` 注入，未写死），
`px.cmd build` → `build\probe.exe` 3,431,936 B；ctrl 臂 `alt.px`（token 102→103）同尺寸。

| 面 | 判据 | 结果 |
|---|---|---|
| 结构 | 解析 + 执行 | rc=0；**2.81 s**（第 2 次 2.25 s） |
| 结构 | DIMS / NBYTES | `[1, 4, 768]` / 12288 ✔ |
| 结构 | 算子集合 | 21 个，全部已注册（含 MatMulInteger / DynamicQuantizeLinear / DequantizeLinear） |
| 数值 | **[A] PuXian ⇄ truth_bge_fixed.npy** | **max_abs_err 5.01e-06**（阈值 1e-4）· mean 9e-08 · **corr 1.000000** |
| 数值 | [B] PuXian ⇄ onnxruntime 原始 | 5.01e-06 ≤ 0.477361×1.25 ✔；mean ≤ 0.066037×1.25 ✔ |
| 跨平台 | **Windows C 轨 ⇄ Linux C 轨** | **HEX 24,576 字节逐字节相同**（去 CRLF 后 `cmp` 完全一致） |
| 确定性 | 同输入跑两次 | 输出逐字节相同 ✔ |
| 负控 | token 102→103 | 输出必变 ✔ |
| 判据强度 | 篡改真值 +0.5 ⇒ [A] 必红 | 红：0.49999992 > 1e-4 ✔ |
| 判据强度 | 真值全 0 ⇒ 自洽必红 | 红：ORT 自身误差 4.68 ∉ [0.25,1.0] ✔ |

**「逐字节相同」是本轮最硬的一条**：不是「在 1e-4 内相等」，而是同一串字节。
它排除了整类「浮点路径/归约顺序/x87 vs SSE」的漂移可能，也说明单线程 C 轨在本负载上是
**平台无关**的（整数量化主体 + float32 尾段都在 IEEE-754 下确定）。

### 3. 顺带查出的两件事（都不是 Windows 的账，必须记清）

**① 门里的「自洽」判据已过期，现在必然误红。**
m311 的 `0.25 ≤ ORT自身误差 ≤ 1.0` 是为 ORT `MatMulInteger(u8s8)` kernel 缺陷（533，0.477）设的。
本轮在与登记基线同一台机上实测：**ORT 原始 ⇄ 可信真值只剩 4.8e-07**；
M315 登记「必须偏离」的两个最小装置 `mmi_k3_ortbad` / `mmi_k16_hi` **现在与规范一致**，
`check_truth.py ort devices` 直接输出「登记可能已过期（ORT 或许已修好）」。
⇒ 该行现在必然红，且**Linux 侧同一份输出同样红**（证据里两条并列）。已写成
PORTING 陷阱 #29（「已知缺陷会自己过期，而把它写成区间的判据不会」）。
**没有动门的分母，也没改 baseline.tsv** —— 这是需要用户拍的口径变更（见下「待决」）。

**② `python3` 裸调用缺 numpy。**
`verify.sh` 的负控 A/C 用裸 `python3`（不带 `PYTHONPATH=/opt/fw`）写临时 npy ⇒ 真机种子上直接
`ModuleNotFoundError`，于是「负控没牙」表现为假红。本轮改用 `PYTHONPATH=/opt/fw` 逐条重跑，
三条负控全部按设计判红。⇒ **门自身在 Linux 侧现在是 14 通过 / 4 失败**（1 条自洽 + 3 条连带），
与本轮 Windows 结果无关，属于独立待修项。

### 4. 产出

- `tools/win32/w52/w52-real-model.cmd`（一键：铺源 → build ×2 → 跑两次 → 负控 → 断言 → 可选上传；
  真机实跑 **PASS**，总耗时 9.26 s，含两次 build 与三次执行）
- `tools/win32/w52/probe.px`（= `examples/m311_real_model/run_px.px`，sha256 `11e6b74d…`）
- `tools/win32/w52/alt.px`（token 103 变体，sha256 `dd40eb1a…`）
- `tools/win32/w52/README-W52.txt`
- `examples/m311_real_model/` 与 `compare.py` / `baseline.tsv` / `truth_bge_fixed.npy` **一字未改**
- 证据：`/data/puxian-win/evidence/W52/`

### 5. 未覆盖

· **性能**（2.81 s 是一次性加载+单批 seq=4，不是吞吐）· 多批/变长/padding/并发 · fp32 与其它架构 ·
 真实模型只走 C 轨（build 后直跑），VM 轨未在该模型上对拍。

### 6. 待决（需用户拍）

1. m311 的「自洽」判据怎么处理：**(a)** 重登基线区间 → 收窄为「ORT ⇄ 真值 ≤ 1e-4」并把 533 标成
   「本机已不复现」；**(b)** 先查清 ORT 为何行为变了（换过包？CPU/MLAS 分派变化？）再改；
   **(c)** 维持现状，接受这条永久红。**我倾向 (b)→(a)**：不改判据去迁就现象，
   但也不能留一条没人看得懂的红。
2. `px.cmd` 那一行 argv 顺序（W51 缺陷）仍未改 —— 等同一句批准，可顺手并进 0.3.16。
3. SMB 反向不通要不要修（开 SMB-In 入站规则）。当前「机器拉」方案够用，但每次都要临时开端口。

## W53 · 把 W50 的三条语义落地：名字守门 + 只读删除（hongfuyuan 直连执行）· 2026-12-04 18:23–19:0x

### 1. 口径

师兄指令：「把 W50 那三条 shim 语义（尾随空格覆盖 / 冒号变 ADS / 只读文件删不掉）落地」。
真机只在 84RM-UR2N / hongfuyuan / 192.168.1.52 上执行，不做压测。

### 2. 改了什么（`runtime/win32/shim/win32_compat.c`，+5.5 KB 源码）

**① 名字守门挂在唯一转换点 `px_win_path_w()`**
组件以空格结尾 / 以点结尾 / 含 `':'` → `errno=EINVAL`，返回 NULL。
一处生效于 open/fopen/stat/mkdir/rename/opendir/unlink/truncate/access/chdir
⇒ 没有「漏改某个调用点」的余地。`"." / ".."`、盘符 `X:`、`\\?\` / `\\.\` 前缀不参与判定；
`X:name`（盘符相对）单独拒收。逃逸阀 `PX_WIN_PATH_STRICT=0`（逐进程）。

**② 删除对齐 POSIX（`px_win_unlink_w` / `px_win_rmdir_w`）**
`ACCESS_DENIED` 且目标确带 `FILE_ATTRIBUTE_READONLY` ⇒ 清位重试一次；仍失败则**还原属性**
（不在用户文件上留副作用）再报错。`unlink` / `rmdir` / `remove` 三者共用。
影响面（W49 静态发现）：`examples/` 里 7 处 `remove()` 未包 try，以前遇只读/占用直接 R2001。

### 3. 真机结果（Win10 19045 / 4 核 / zig 0.16.0 / ACP=936）

三条改动**分别**验，同一份源码、同一台机、只换 `lib/win32_compat.o`：

| 臂 | 条件 | 套件 | 磁盘侧判决 |
|---|---|---|---|
| OLD | 改前对象（`pre_w53.o`） | **ok=9 fail=8**（A1–A6 全红 = W50 基线） | — |
| NEW | W53 对象 | **ok=17 fail=0** | **ok=9 fail=0** |
| OFF | NEW + `PX_WIN_PATH_STRICT=0` | **ok=12 fail=5** | **ok=5 fail=4** |

- OFF 臂 A1/A2/A3/A5 重新变红、**A4/A6（只读删除）保持绿** ⇒ 守门与删除是**两处独立改动**，
  各自被自己的判据钉住。
- 磁盘侧（.NET 直读，不信 .px 自己的视图）：OFF 臂实测 `a.txt` 内容 `HIJACK`、
  `adsbase :colon.txt` 数据流**真实存在**、`d_pt` / `d_sp` 被建出来；NEW 臂三者全部干净。
- OLD 臂 `OBS A4 remove threw: fs: 删除失败 ro.txt` —— 与 W50 记录一字不差，缺陷复现可复算。

### 4. 回归（同一台机、同一份 SDK）

- **m311 真实模型**（int8 bge / 1177 节点）：重跑后 `px1.out` 与 W52 基线**逐字节相同**
  （sha256 `4f27b92c…`）⇒ 垫片改动对数值零影响。
- **selfcheck**：11/11 ALL PASS，IOCP `nfail=0`。
- **W50 套件**在新 shim 下的读法变了：T2/T4/T6 绿、T1/T3 报 `threw`（那正是本轮要的行为）、
  T5 仍红（M184 把 `mkdir` 定义成 MkdirAll，已存在 ⇒ true，与 W50 原断言相反，属另一件事）。

### 5. 顺手修的一个门缺陷

`w50-winonly.px` 的 T7 用 `env("W50_DEEP")` 后直接 `len()`，而 **`env()` 对未设置变量返回 `null`**
（不是 `""`）⇒ `R1002: len 不支持类型 null`，进程死在该行，**连汇总行都没有**（我第一次跑就踩到）。
改为先 `type()=="string"` 归一化；W53 同写法照此实现（未设 `W53_DEEP` 时优雅跳过 R7，16/16）。

### 6. **未落地（必须说清）**

改动只进了**源码 + `lib/win32_compat.o`**。包里预编译的 7 个 exe 仍是改前垫片：

```
px run   (pxi.exe 0.2.454, 包内预编译)  -> PROBE content=[HIJACK]   静默覆盖仍在
px build (pxc + 新 lib 对象)            -> PROBE content=[ORIG]     正确拒绝
```

⇒ 要对外生效必须**重出 0.3.16**（重编 pxc/pxi/pxcheck/pxfmt/pxlint/pxlsp/pxtest）。
这是 W32/W36「包里的二进制与源码不一致」同一类问题，不掩饰。
`rename` 覆盖只读目标仍 `ACCESS_DENIED`（POSIX 可覆盖）—— 同类，本轮**未动**，留 W54 候选。

### 7. 产出

- `runtime/win32/shim/win32_compat.c`（守门 + 删除）、`runtime/win32/shim/pxcompat.h`（§1b 设计说明）
- `runtime/win32/README.md` 纪律第 15 条
- `tools/win32/w53/`：`w53-winonly.px`（17 断言）、`w53-disk.ps1`（磁盘侧 9 条）、
  `w53-prepare.ps1`（>260 字符树）、`w53-run.cmd`（三臂编排，真机实跑自测通过）、`README-W53.txt`
- `tools/win32/w50/w50-winonly.px`（env-null 崩溃修复 + 读法说明）
- 证据：`/data/puxian-win/evidence/W53/`

### 8. 指纹（可复算）

| 件 | sha256（前 16） | 字节 |
|---|---|---|
| `runtime/win32/shim/win32_compat.c`（W53） | `f5571dfe340f7190` | 156,140 |
| 真机编出的 `lib/win32_compat.o`（W53） | `bcadff7f5abddb19` | 271,107 |
| 改前 `lib/win32_compat.pre_w53.o` | `6f63f1e6056a15fe` | 266,019 |
| m311 输出 `px1.out`（改后重跑） | `4f27b92c10d2d89d` | 25,079 |

最后一行与 W52 基线**逐字节相同** ⇒ 垫片改动对数值零影响（`platform_identical_after_w53.txt`）。

---

# W54 · rename(2) 覆盖只读目标 + 0.3.16 重编七个 exe（2026-12-04）

> **一句话**：W53 把三条语义改进了 `lib/win32_compat.o`，但**包里的 7 个 exe 还是旧的** ——
> 同一台机上 `px run`（预编译 pxi）照样静默覆盖，`px build`（链新对象）才拒绝。
> 于是本轮把包真正重出成 0.3.16，并顺手补上同族第 4 条：**rename 覆盖只读目标**。

## 1. 环境指纹

| 项 | 值 |
|---|---|
| 机器 | 84RM-UR2N / hongfuyuan / 192.168.1.52（Windows 10 19045，ACP=936，4 核） |
| 工具链 | zig 0.16.0（`D:\GreenApp\zig-x86_64-windows-0.16.0`，`zig cc -target x86_64-windows-gnu`） |
| 基线 SDK | `D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64`（pxc/pxi 0.2.454） |
| 新包 | `D:\tmp\build0316\pkg\PuXianWin-0.3.16-x86_64` |
| 服务端 | 无 mingw、无 zig、无 wine ⇒ **本轮是「真机自编」，不是服务器交叉编译** |

## 2. 改了什么

### ① `rename` 覆盖只读目标（`runtime/win32/shim/win32_compat.c`）

POSIX `rename(2)` 替换的是**目录项**，目标的只读位保护的是**内容**不是目录项 ⇒ Linux 上
`mv src dst`（dst 只读）成功。`MoveFileExW(REPLACE_EXISTING)` 报 `ACCESS_DENIED`。
影响面不是边角：只读位来自**代码检出 / 光盘拷入 / 部分安装器**，而「写 tmp 再 rename」正是
原子写的标准做法 —— 失败点还在**数据已经落盘之后**。

修法与 W53 的删除一致：`ACCESS_DENIED` + 目标确带只读位 ⇒ 清位重试一次；仍失败则**还原属性**
（不在用户文件上留副作用）再报错。

### ② `px.cmd` 的 argv 顺序（W51 陷阱 #28 的落地）

`:do_run` 由 `pxi.exe "%SRC%" !REST!` 改成 `pxi.exe !REST! "%SRC%"`（解释器约定脚本是最后一个参数）。

## 3. 真机判据（同一条命令、同一台机，只换 exe/对象）

| 套件 | arm OLD（0.3.15 bins + 旧对象） | arm NEW（0.3.16 bins） |
|---|---|---|
| W54（rename 契约，8 断言） | **4 ok / 4 fail** | **8 ok / 0 fail** |
| W54 磁盘侧（.NET，4 条） | — | **4 ok / 0 fail** |
| W53（守门 + 只读删除，16 断言） | 8 ok / 8 fail | **16 ok / 0 fail（ALL-PASS）** |
| selfcheck | — | **11/11 ALL PASS**，IOCP `nfail=0` |
| m311 真实模型 | 基线 `px1.out` | **HEX 逐字节相同**（24,576 字符，sha256 `8b8099d1…`） |

OLD 臂的具体红（可复算）：

```
OBS A1 renamed=false content=[OLD] src_exists=true
FAIL A1_rename_over_readonly_target renamed=false
OBS B1 write threw: io: 写入文件失败 dst_ro.txt
```

磁盘侧不信 .px 自己的视图（W35/W49/W50 的教训），用 .NET 直读：
`dst_ro.txt` = `AGAIN`、`ReadOnly=False`、`src.txt` 已消失、目录里**没有**以空格或点结尾的名字。

### `px run` 带参数（P0 的自证）

```
0.3.15: px run hello.px foo bar  -> 运行时错误 [main 行328]: io: 读取文件失败 bar   (rc=1)
0.3.16: px run hello.px foo bar  -> HELLO, 普贤                                  (rc=0)
         px run hello.px         -> HELLO, 普贤                                  (rc=0)  对照不变
```

## 4. 一个必须先说清的坑（本轮自己踩到）

第一次跑 m311 时 `px_new.out` 与 `px1.out` **不逐字节相同**（24,804 vs 25,079 B）。
逐行 diff 后确认：差的**只有一行** `[PuXian/gc] …` —— W52 那次把 stderr 合并进了 stdout，
本轮分开重定向，它就落到了 `.err` 里。**HEX / DIMS / NBYTES / OPS 三行完全一致**，
HEX 的 sha256 两边都是 `8b8099d1…`。⇒ 判据仍然是「逐字节相同」，但**红线要落在载荷上，
不是落在整个重定向文件上**。

## 5. 0.3.16 出包

| 件 | 字节 | sha256（前 16） |
|---|---|---|
| `dist/PuXianWin-0.3.16-x86_64.zip` | 18,111,399 | `fca8d398edb981d2` |
| `bin/pxc.exe` | 4,414,464 | `a67c1341c3e95870` |
| `bin/pxi.exe` | 3,868,672 | `cd759d44e224d1e2` |
| `bin/pxcheck.exe` | 3,641,856 | `699fadff0d5e5c29` |
| `bin/pxfmt.exe` | 3,500,544 | `9007ec9e845e6db7` |
| `bin/pxlint.exe` | 3,644,416 | `cd54a0a4a9be01b1` |
| `bin/pxlsp.exe` | 3,483,648 | `95636bc492646c38` |
| `bin/pxtest.exe` | 3,446,272 | `128636fb69405d07` |
| `lib/win32_compat.o` | 271,421 | `75797a8034fae670` |
| `runtime/win32/shim/win32_compat.c`（W53+W54） | 157,028 | `423c7ac65e6c951a` |

- `tools/win32/write_provenance.sh` 重写 `bootstrap/win32/PROVENANCE.tsv`（7 行，src_digest 各 92 个输入源）
- `tools/win32/check_pkg_bins.sh` 对包内 7 个 exe 全绿（导入表无 `_mkdir` + mtime + 内容指纹）
- 打包时剔掉了自检留下的 `verify\build\*.pdb`、`storm\*`、`lib\win32_compat.pre_w53.o` ——
  否则 zip 会从 14.7 MB 涨到 43.7 MB（第一次就打成 43.7 MB，被自己抓到）

## 6. 产出

- `runtime/win32/shim/win32_compat.c`（+W54 rename 修复）
- `tools/win32/px.cmd`（argv 顺序，W51 陷阱 #28）
- `tools/win32/w54/`：`w54-rename.px`（8 断言）、`w54-disk.ps1`（磁盘侧 4 条）、`w54-run.cmd`（两臂编排）、`README-W54.txt`
- `docs/PORTING_WINDOWS.md`：陷阱 #28 标注「已修（0.3.16）」、新增陷阱 #31、缺陷表补 W49–W54
- `dist/PuXianWin-0.3.16-x86_64.zip`、`bootstrap/win32/*.exe` + `PROVENANCE.tsv`

## 7. 未做 / 待决

- **macOS**（`epoll`→`kqueue` 24 处）：手上一台 mac 都没有，只能台架，没动。
- **ONNX 性能**：按口径不做压测。
- **QUIC**：能力缺失（`--no-quic`），见 `docs/QUIC_WINDOWS_GAP.md`。
- 服务端仍无 mingw/zig/wine ⇒ **Windows 出包只能在真机上做**。这是流程性风险，建议后续把
  工具链固化到服务器（或改用容器），否则每次出包都依赖师傅那台机器在线。

## 8. 取证时自己踩到的第二个坑（记下来免得下一个人重踩）

修好之后，`w54-rename.px` / `w53-winonly.px` 的产物**故意不清理**（磁盘侧判决要用）。于是
**用旧垫片跑第二遍时，第一遍留下的只读文件把第二遍直接打死**：

```
cleanup-skip ro.txt
运行时错误 [<top> 行100]: io: 写入文件失败 ro.txt     ← 进程连汇总行都没打出来
```

这不是回归，**正是缺陷本身**：旧垫片的 `remove()` 删不掉只读文件，删不掉就留着，留着就毒化下一次。
⇒ 旧臂取证前必须从 PowerShell 用 .NET 清 `ReadOnly` 位再删（`$_.Attributes = $_.Attributes -bxor 'ReadOnly'`）。
`w54-run.cmd` 里 arm OLD 现在是「跑一遍就走」，需要重复跑时先手工清场。

---

# W55 · 用 pxfd 当 Windows 移植的压力样本（真实第三方项目）

**日期**：2026-12-04 · **机器**：hongfuyuan（84RM-UR2N，192.168.1.52，Win10 19045，4 核，ACP=936，PS 7.6.10）
**工具链**：PuXianWin 0.3.16（pxc/pxi 0.2.454）+ zig 0.16.0 · **Linux 基线**：px 0.2.456
**样本**：`https://github.com/banshanhanfu/pxfd`（`ae877bd`，15 个 .px / 4877 行 / 452 KB）

## 1. 为什么拿它做样本

自造探针（W49–W54）验的是「我想到的语义」，pxfd 验的是「**别人按自己理解写的 5000 行、真协议栈**」：
HTTP Range 分段、HLS/DASH/Metalink/FTP、BitTorrent（peer wire/块调度/做种）、DHT（Kademlia/UDP）、
aria2 兼容 JSON-RPC + WebSocket + 内置 WebUI。它踩到的坑，是真实用户会踩的坑。

## 2. 基线（先做，否则所有红都记错账）

Linux：`px build src/main.px` 48.6 s → 3,651,672 B；`version/help`/`get -x 4`/`hls` 全通。
Windows：`px build src/main.px` 95 s → `main.exe` 3,720,704 B。

## 3. 功能矩阵（源：服务器 192.168.1.5 上自建的带 Range 静态服务器 + 最小 tracker + 最小 BEP3 做种端）

| 项 | 判据 | Windows |
|----|------|---------|
| version / help | rc=0 | PASS |
| 单连接 get | 28 B 一致 | PASS |
| 多连接分段 `-x 4` | 8,388,608 B，sha256 = `28f183ac…` | PASS（0.59 s）|
| `--checksum` 不符 | 非 0 + got/want | PASS |
| `-c` 配置 | 生效 | PASS |
| 中文名 + 空格目录 | 磁盘名 = `中文文件.txt` | PASS（控制台显示乱码 = W50 已知编码问题）|
| 超长路径（268 字符）| .NET 长路径 API 读回内容 | PASS（W53 的 `\\?\` 生效）|
| HLS（master→media→4 片）| 524,288 B + 变体选择 | PASS |
| DASH | — | **源缺陷**（`pfd_xml_child` R1002），Linux 一比一复现 |
| Metalink | — | **源缺陷**（同上），Linux 复现 |
| BT 下载（2 MiB / 8 片 / 块调度）| 片 sha1 + sha256 一致 | PASS（0.38 s）|
| BT 做种 + 回环 leech | 8/8 片 sha1 ok | PASS（本地补一行 has() 判空后）|
| RPC serve + WebUI | getVersion / `GET /` 3020 B | PASS |
| RPC addUri（目录存在）| 落地 sha256 一致 | PASS |
| RPC addUri（目录不存在）| 宿主应继续、该任务失败 | **进程死亡** ← 缺陷 A |
| DHT 节点（UDP 6881）| 合法 KRPC ping 回 `y=r` | PASS |
| HTTPS | — | **失败** R1010（缺陷 C）；`PX_TLS_INSECURE=1` 时正常 |

## 4. 三条记在 Windows 账上的缺陷

**A（P0）· 协程错误隔离在 Windows 上失效 —— 单点失败放大成整进程死亡。**
`repro-coro-spawn.px`：`spawn` 一个会 `write_file` 到不存在目录的协程。
Linux：`[px-coro] 协程运行时错误已隔离（第 1 次…）` → `HOST-ALIVE-1/2` → `MAIN-END`，退出码修正为 1。
Windows：进程在出错那一刻消失，退出码 `-1073741784`（`0xC0000028 STATUS_BAD_STACK`），
`HOST-ALIVE-1` 一次没打印，**`[px-coro]` 那行也没有** ⇒ `setjmp/longjmp` 隔离点没落到。
产品级后果：pxfd 的 RPC `serve` 只因一条任务落盘目录不存在就整体退出；BT worker、分段 worker、
`udp_serve` 回调同理。**这条比任何单个 API 语义 bug 都重**（W51 的 px.cmd argv 还有「带参数必挂」的味道，
但那条只毁一条命令，这条毁一个守护进程）。

**B · `import` 的模块解析只认正斜杠。**
`px build src\main.px` / `px build D:\…\src\main.px` ⇒ `E3005: 找不到模块 'globals.px'`；
`px build src/main.px` ⇒ build OK。Windows 的原生写法就是反斜杠，**这是 Windows 用户第一步就会踩的**。

**C · TLS 的 CA 只认三个 Linux 路径。**
`runtime.c` 候选表写死 `/etc/pki/tls/...`，无 Windows 候选、不读 `SSL_CERT_FILE`、不导出系统证书
⇒ 所有 https 下载 `R1010`。`PX_TLS_INSECURE=1` 时同一请求正常（example.com 577 B）⇒ 缺的只是「CA 从哪儿来」。

**D（运维面）· 入站端口默认被 Windows 防火墙拦。**
做种端口 6891 / DHT 的 UDP 在 LAN 不可达（本机回环正常）；pxfd 不注册防火墙规则，
图形界面第一次会弹「Windows 安全警报」，无人值守就是静默不可达。判「端口不通」前先分清代码/防火墙。

## 5. 两条不是 Windows 的账（Linux 一比一复现，记给源码/运行时契约）

1. **`--seed` 必崩** `R1008: 字典没有键 'max-overall-upload-limit'`（`seed.px:141` 未判 has）。
   根因更深一层：`globals.px` 顶层用 `PFD_GLOBAL_OPTS.set(...)` 写默认值，而 **import 模块的顶层语句不执行**
   （`var SCALAR = 42` 生效、`M.set(...)` 与 `print` 都不生效 ⇒ 运行时该字典是空 `{}`）。见陷阱 #35。
2. **DASH / Metalink 全红**：`xml_parse` 把空白文本节点当 **string** 塞进 `children`，
   pxfd 的 `pfd_xml_child` 假定 `children[i]` 必是 dict ⇒ `R1002: 索引必须是整数，实际是 string`。

## 6. 取证手法（可复现）

- 源：`rangeserv.py`（Range + `?delay=ms` 限速）· `tracker.py`（BEP3 compact，可钉静态做种端）·
  `pyseed.py`（最小 BEP3 做种）· `pyleech.py`（最小 BEP3 下载，验 sha256）—— 均在
  `/data/puxian-win/work/pxfd-test/`
- 后台起进程用 `Invoke-CimMethod Win32_Process Create`（PowerShell `Start-Process` 会让网关的
  exec 一直等子进程退出而超时 —— 本轮踩了两次）
- 别用 `pkill -f '<pattern>'`，pattern 会命中自己的 `bash -c` 命令行（本轮把自己 kill 了一次）

## 7. 产出

- `tools/win32/w55/repro-coro-spawn.px`、`w55-pxfd.cmd`（一键复现：分隔符判据 + 协程隔离 + 功能矩阵）、
  `README-W55.txt`
- `docs/PORTING_WINDOWS.md` 陷阱 #32（反斜杠 import）/ #33（协程隔离）/ #34（CA 路径）/ #35（模块顶层语句）
- 源码侧未改动；pxfd 的一行 has() 补丁只落在本地取证副本，未提交上游


---

# W56 · pxfd「magnet 真机不可用」六处根因（真磁力链接实测，2026-12-04）

**触发**：本源师兄给的**真实磁力链接**（`btih 650c7269…`，dn=豪门劫案，xl=9,629,076,155）。
口径：只在 hongfuyuan 跑，不做压测；分账三桶（PuXian / PuXianWin / pxfd）。

## 1. 环境与手法

- hongfuyuan：Windows 10 19045 · PowerShell 7.6.10 · PuXian SDK 0.3.16 · zig 0.16.0
- pxfd 源码 `ae877bd` 先复制到 `D:\tmp\pxfd`，用 `px build src/main.px -o <绝对路径>` 重编（单次约 60–95 s）
- 后台起进程一律 `Invoke-CimMethod Win32_Process Create`（`Start-Process` 会让网关 exec 等到子进程退出）
- 判据取证：`Get-NetUDPEndpoint`（每次 krpc 新开一个端口 → 端口不变 = 卡在同一次 recv）、
  自建本地 UDP 监听器 dump 出 pxfd 实际发出的字节、`Get-NetTCPConnection` 看 SynSent

## 2. 六处根因（全部属 **pxfd**，非 Windows）

| # | 现象（真机） | 根因 | 修法 |
|---|---|---|---|
| 1 | `pxfd magnet` **0 CPU 挂死 12 分钟**，无任何输出 | `pfd_krpc` 直接 `udp_recv`；`udp_recv` 是裸 `recvfrom`（阻塞、无超时，PuXian 无 `udp_opt`）；首个引导点 router.bittorrent.com 本网不回包 | `fd_wait(sock,1200)` 等到可读再收，等不到跳过；`udp_send` 解析失败包 try/catch |
| 2 | 有 peer 但**永远拿不到元数据** | 握手 reserved 8 字节全 0 ⇒ 对端认为不支持 BEP-10，永不回扩展握手（实测 `ut_metadata=-1 metadata_size=-1`） | `reserved[5] |= 0x10`；修后同一 peer `ut_metadata=1 metadata_size=184581`，metadata 4 字段返回 |
| 3 | 一个连不上的 peer **直接杀进程** | `tcp_connect` 失败是 `px_error`（实测 RC=1） | `tcp_connect_ex(…,{timeout_ms:5000})` + try/catch，失败换 peer |
| 4 | 扩展握手/取元数据抛错也杀进程 | 同上 | 包 try/catch |
| 5 | HTTP tracker 响应非 dict ⇒ `R1002` 杀进程 | `pfd_bt_peers` 无类型/键判空（实测 4 个 tracker 全挂这一行） | 判空 + try/catch |
| 6 | 引导点在本网不可用 | `router.bitcomet.com` **不解析**（`udp_send` 抛错杀进程）；`router.bittorrent.com` 不回包（DNS 被投毒到 31.13.85.34） | transmissionbt 提首位 + 增 `dht.libtorrent.org:25401` |

**第 1 条不是 Windows 独有**：同一份 pxi 在 Linux（`/tmp/mt/fn.px`）打 router.bittorrent.com 同样永久阻塞。
⇒ 记账在 pxfd，不记 Windows。

## 3. 顺带查清的两件事（负结果也算结果）

- **DHT 引导节点返回垃圾**：`87.98.162.88` 的 find_node 回 8 条**完全相同**的记录（同 id 同 ip 同 port）。
  用 PowerShell 独立收包 + 独立解析复核，确认是节点侧的数据，不是 pxfd 解析错 —— RT 去重后只剩 1 个节点属正确行为。
- **`tcp_connect_ex` 的超时在 Windows 上有效**：黑洞 192.0.2.1 实测 3008 ms 返回（应 3000 ms）。
  ⇒ 之前看到的「SynSent 挂几分钟」是**未关闭的失败连接残留**，不是超时失效。

## 4. 验证

- Linux 侧 `px build src/main.px` 通过（3,651,768 B）⇒ 改动跨平台可编
- Windows 侧重编后：magnet 不再挂死；peers 由 0 → 49–96（tracker + DHT）；
  与真实 peer 完成 BT 握手并协商出 `ut_metadata=1`；`pfd_bt_get_metadata` 在可达 peer 上返回 4 字段
- 仍未完成端到端下载：**swarm 可达性差**（89 个 peer 里多数 TCP 不可达 / 不回包），
  单轮扫描在 6 s 读超时下约 90 s 走完，未获得完整 metadata 就进入下一轮 —— 属**环境**，已在报告里分开说

## 5. 提交

- pxfd 上游：`642d4d1`（seed 兜底）+ `d940422`（本轮六处）已推 GitHub `banshanhanfu/pxfd` main
- 改的是 `src/dht.px`、`src/bt_transport.px`、`src/bt_core.px`（+ 上一轮 `src/seed.px` 一行）
- 注意：Windows 侧写回的文件是 CRLF，提交前必须 `sed -i 's/\r$//'`，否则整文件 diff

## 6. 待办 / 交接

- **转东月（PuXian 核心）**：`udp_recv` 无超时参数、且没有 `udp_opt` / `udp_recv_ex`，
  与 `tcp_opt` / `tcp_recv_ex` 族不对称 ⇒ 使用者只能靠 `fd_wait` 自己兜。
  建议补 `udp_opt(fd,{read_timeout_ms})` 与 `udp_recv_ex`（返回 `{ok,data,timeout,eof}`），口径对齐 M149 家族。
- pxfd 侧可继续做（未做）：peer 扫描并发化（现在是串行，慢）；同批 peer 去重；PEX 扩 peer。

---

# W57 · pxfd magnet 端到端（新磁力 Win11 ISO）+ 旧磁力下线（2026-12-04 深夜）

**本轮输入**：本源师兄换磁力 `btih b73d1398…`（zh-cn_windows_11_business_editions_version_26h2_x64_dvd，9,264,506,880 B），
并要求把上一轮磁力（`650c7269…` 豪门劫案）及其相关文件删除。

## 1. 旧磁力下线（已执行，可复查）

- 停止进行中的测试进程（pid 8624 = `main.exe magnet 650c7269… -d D:\tmp\magtest2`）
- 删除 `D:\tmp\magtest2\`（含控制文件 `.pxfd-bt-650c7269…`）与 `D:\tmp\magnet-test\`（69 个探针/日志）
- 复查：`D:\tmp`、`D:\Temp`、`C:\Users\yuhou` 下已无 `650c7269|magtest|magnet-test|豪门|dygang` 命中；
  无残留进程；6881/6891/8080/8443 全空闲
- 删除前最后一批输出（23:20 起）已取值：并发探活生效（并发=8，51/52，40s）、**metadata 拿到**
  （豪门劫案 9,629,076,155 B / piece 1 MiB）、下载阶段派 4 peer 后无 unchoke
  ⇒ W56 里「magnet 不可用」已被推翻一半：元数据可拿，卡在下载阶段

## 2. 新磁力真机测试（hongfuyuan · Windows 10 19045 · PuXian 0.3.16 · pxfd 源码 23:12 版）

### 2.1 第一轮（23:25，旧二进制）

- 4 个 UDP tracker 共 170 peers → 去重 100 → 探活 98/100（40 s）→ **握手 0/28，metadata 失败**

### 2.2 独立复核（PowerShell 自建 BEP15 announce + 握手，不经过 pxfd）

- 4 tracker 合并 83 peers，抽 40 个：TCP 可连 8、**握手回包且 info_hash 一致 5**
- 可用 peer：123.14.255.215:35335 / 117.85.58.232:20016 / 114.223.146.82:20041 /
  117.84.191.36:20003 / 119.109.58.75:56650
- ⇒ swarm 是活的，`0/28` 不是网络问题，是客户端侧

### 2.3 打点定位后重跑（23:36）

- peers 147 → 探活 122/147（40 s）→ **握手 5/7 → metadata ok**
  （zh-cn_windows_11_…iso，9,264,506,880 B，piece 2 MiB）
- 下载阶段：`[dl] 第 1 批：派 4 个 peer` 之后挂住 >3.5 min，无数据落盘，CPU 4.9 s

### 2.4 两条新根因（都属 pxfd）

| # | 现象 | 根因 | 修法 |
|---|---|---|---|
| 1 | 握手被判失败（`readn=48`，耗时 22–28 ms） | **对端握手首包会被拆包**（实测 20 B + 28 B，第三段未到）；`pfd_tcp_readn` 在 `tcp_recv` 返回空时立即返回 —— `tcp_opt(read_timeout_ms)` 对 `tcp_recv` 生效不稳定 | `readn` 改成「recv 空则 `fd_wait(fd, 剩余预算)` 轮询」，不依赖 socket 超时 |
| 2 | 下载阶段派 4 peer 后永久挂住 | worker 等 `unchoke` 没有截止时间；派批次也无进度打印 | unchoke 等待加 deadline（与 W56 的 peer 换批同口径），批次加进度输出 |

## 3. 提交

- pxfd 上游 **`e12b614`**（已推 `banshanhanfu/pxfd` main）：
  8 协程并发探活（只做 `tcp_connect_ex`+`tcp_close`）、DHT/tracker 双路合并去重、
  内置公共 tracker 兜底、`_ex` 系列网络原语、元数据优先使用刚给出元数据的 peer
- 提交信息里已写明两条残余：拆包握手判失败、下载阶段挂住

## 4. 环境与手法备注

- `px build` 的源路径**必须用正斜杠**（W55 陷阱 #32）：`px build D:/tmp/pxfd/src/main.px` 可用，反斜杠报 E3005
- 后台起进程用 `Invoke-CimMethod Win32_Process Create`；`Start-Process` 会让网关 exec 等子进程退出
- 本机 `Get-Content`/`Set-Content` 改 .px 源码会带 CRLF，写回前统一按 LF 落盘，否则提交 diff 满天飞

## 5. 下一步

1. 修 2.4 的两条（readn 轮询 / unchoke deadline），同一磁力复测，才能给「能下 / 不能下」的终局结论
2. 端到端跑通后再看是否需要 PEX 扩 peer

---

# W58 · pxfd magnet **端到端下载跑通**（Win11 ISO 磁力）+ 四条根因（2026-12-05 凌晨）

**本轮输入**：师兄「继续」，接着 W57 的两条未修（拆包握手判死 / 下载阶段挂死）。
同一条磁力：`b73d139893f28f3b77b49b18c9218405030cba6f`，
`zh-cn_windows_11_business_editions_version_26h2_updated_nov_2026_x64_dvd_946c126d.iso`，
9,264,506,880 B / 4418 片 / piece 2 MiB。真机：hongfuyuan（Windows 10 19045）· PuXian 0.3.16 · zig 0.16.0。

## 1. 结论（真机实测）

| 面 | W57 | W58 |
|---|---|---|
| 元数据 | 15.7 s，常 0/22 握手 | **1.9 s / 0.6 s / 5.6 s 三次，首尝试即成功** |
| 下载 | 派 4 peer 后永久挂住，0 字节 | **落盘 24 片 = 48 MiB**，每片 2,097,152 B |
| 数据正确性 | — | 24/24 片通过 torrent 自带 sha1（代码只在 sha1 通过后写片文件） |
| 速率 | — | 单 peer 22 片 / 202.8 s = **227 KB/s ≈ 1.8 Mbit/s**；首片 70.5 s 出现 |
| 可观测性 | 全程无输出，只能靠猜 | 每 10 s 心跳 + worker 每条退出路径留痕（connect 失败 / 握手失败 / 未 unchoke / 读失败） |
| 收尾 | 需人工杀进程 | 正常批间轮换、进程 0 残留、片目录已清、端口空闲 |

## 2. 四条根因（都属 pxfd，都已在真机上定位到机制）

| # | 现象 | 取证 | 根因 | 修法 |
|---|---|---|---|---|
| 1 | 握手被判失败（`readn=48`，22–28 ms） | 临时打点：`ask=68 got=20` / `ask=48 got=28` / `ask=20 got=0` | 对端把 68 B 握手拆成 **20 + 28 + 20** 三段发；旧 `readn` 把「recv 返回空」当 **EOF** ⇒ 第三段还没到就判死 | `pfd_readn_budget`：`fd_wait(fd, 剩余预算)` 轮询可读再 recv；只有「poll 报可读 + recv 0 B」才是真 EOF。握手给 3 s 预算（沉默 peer 不能把扫描退化成 22×15 s） |
| 2 | 批次静默挂死 3.5 min、零输出 | 日志只有 `[dl] 第 1 批：派 4 个 peer`；`Get-NetTCPConnection` 显示只有 1 条 Established | 3 个 worker 快速退出、第 4 个卡住 ⇒ `wdone` 永远差 1；批次等待既无墙钟截止也无心跳 | 加**墙钟截止**（110 s 无进展才换批；有进展则续命）+ 10 s 心跳 + worker 每条退出路径 `print` |
| 3 | 连上了却不给数据 | 独立探针 `peer_probe2.px`（不经 pxfd）：对端位图 **4418/4424 = 完整做种者**，`interested` 之后 **38.25 s** 才 `id=1` unchoke | unchoke 等待只有 20 s ⇒ 真做种者在截止后才放行，被判「不给数据」换掉 | 20 s → **65 s** |
| 4 | 10 批全砸在死 peer 上 | 探活 128 个里只有 27 个真能连上（PowerShell 独立复核：`14.145.64.15:10110` 等 3 s 超时、`59.35.80.192:46441` 拒绝） | 探活结果只用于抓元数据，下载阶段仍按原始 287 个候选轮换 | 探活集 `PFD_ALIVE` 前置：`[dl] 候选 287 个，其中探活通过 27 个优先` |

## 3. 一条 PuXianWin 缺陷（已改源码，**0.3.16 不含**）

`tcp_recv_ex` 的 timeout 语义跨平台不一致：`SO_RCVTIMEO` 到期时 winsock 报 **WSAETIMEDOUT** ⇒ `errno=ETIMEDOUT(138)` ⇒
`{ok:false, timeout:false}`；Linux 报 EAGAIN ⇒ `{ok:false, timeout:true}`。
任何「按 `timeout` 分支重试」的代码在 Windows 上直接走失败路径（本轮 pxfd 的 `readn` 首版就吃到这一条）。

- 修法（最小面）：只对 **recv 路径**把 `WSAETIMEDOUT` 映射成 `EAGAIN`；connect 的超时仍由 poll 判定、保留 ETIMEDOUT 文案
- 位置：`runtime/win32/shim/win32_compat.c` `px_win_recv`
- 状态：**源码已改，尚未编译验证、随 0.3.17 出包生效**；0.3.16 上 pxfd 已用「非 ok 即放弃」绕开，不依赖该标志

## 4. 未解决（下一轮）

1. **槽位空转**：6 个 worker 里只有 1 个拿到数据，另 5 个 65 s 后退出就**不再回填** ⇒ 27 个探活 peer 里只用到 6 个。需「worker 退出即补位」或按历史成绩排序复用
2. **自耗偏高**：150 s 墙钟 / 72.5 s CPU（单 peer）。`pfd_bytes_splice` 每 16 KiB 块都在 2 MiB 片上整体复制 ⇒ 每片 128×2 MiB = 256 MiB memcpy。应改为「片内按 begin 收集、片完成时一次拼装」
3. PEX 扩 peer、tracker 定时 re-announce 未做
4. **没有**下完 9.26 GB（按师兄口径不做长时间跑；片级 sha1 已证明数据正确性，速率可按 227 KB/s 外推约 11 h）

## 5. 环境与手法备注

- `px build` 的源路径**必须用正斜杠**（W55 陷阱 #32）
- 后台起进程用 `Invoke-CimMethod Win32_Process Create`（`Start-Process` 会让网关 exec 等子进程退出）
- `.px` 源码写回必须按 LF 落盘（`Get-Content/Set-Content` 会带 CRLF）
- 调试要先确认**跑的是不是最新二进制**：本轮 W57 的两轮观测（23:25 / 23:36）实际跑的是 21:22 的旧 exe，源码 23:07–23:38 的修改根本没进那次运行 —— 差一点把「已经修好的」当成「还没修」
- 探针要能自证：`peer_probe2.px` 让对端位图与 unchoke 时间戳直接可见，才敢把「20 s 太短」写进结论

## 6. 证据

- `/data/puxian-win/evidence/W58/{dbg.log, fix2.log, fix3.log}`
  - `dbg.log`：拆包握手的三段原始读长（根因 1 的直接取证）
  - `fix2.log`：加墙钟截止 + 退出留痕后的批次轮换（根因 2 修复后仍 0 字节，暴露根因 3/4）
  - `fix3.log`：端到端下载 24 片、心跳与 unchoke 时间线（最终通过）


# W59 · pxfd magnet 调度：补位 / 块收集 / 位图过滤 / choke 处理 / stall 检测（2026-12-05 下午）

> 目标（师兄上一轮口径）：把 W58 的三条收尾做完 —— 槽位补位、片内块收集（替掉 O(n²) 复制）、再拿同一条 Win11 ISO 磁力复测。
> 结论先说：**三件都做完且在真机可见生效，但本轮没跑出「完成一片」** —— 原因是这个时段 swarm 里可服务的做种者只有 2 个、且轮换 unchoke 每波只给 4–16 块。不含糊。

## 1. 改动（pxfd `src/bt_sched.px`，189+/24-）

| # | 改动 | 依据 |
|---|---|---|
| 1 | **槽位补位**：worker 一退出，监督循环立刻用下一个候选补同一槽位 | W58：6 槽只用上 1 个，27 个探活 peer 实际只试了 6 个 |
| 2 | **片内块收集**：按 begin 存 map，整片到齐「成对归并」一次拼装（替掉 `pfd_bytes_splice`） | W58：128 块 × 2 MiB = 256 MiB memcpy/片，150 s 墙钟里 72.5 s 是 CPU |
| 3 | **位图过滤**：解析 bitfield(5)/have(4)，只向对端要它有的片 | 旧实现不看位图，对部分做种者也要第 0 片 ⇒ 请求被静默丢弃 |
| 4 | **choke/unchoke 处理**：id 0 作废悬空请求并允许抢占；被 choke 的槽位多留 39 s 等它回来 | 旧实现只认 id 1，不看 id 0 ⇒ 16 个「在飞」请求永久悬空、槽位死锁 |
| 5 | **30 s 静默 stall 检测**：keep-alive 不停但不给片时退出换人 | 旧代码此时读不到 EOF、超时也不触发，一个坏 seed 能永久占槽 |
| 6 | 心跳仪表加「最大片 M/2048 KB、已试 K 个 peer、近 10 s K KB/s」 | 没有它分不清「收了 1.8 MB 但 0 片」是没数据还是片被切碎 |

## 2. 真机数据（hongfuyuan · Windows 10 19045 · PuXian 0.3.16）

- **拼装单元测试** `probe_assemble.px`：12 个乱序整片（含末片非整块）+ 1 个缺块用例 ⇒ **pass=13 fail=0**（缺块必须返回空，不许半片充数）
- **微基准** `probe_bench.px`（2 MiB 片 / 128 块 / 各 5 次）：旧 splice **1576 ms** → 新收集 **74 ms** ⇒ **21.3 倍**
- **独立探针** `probe3.px`（不经 pxfd）
  - `119.162.199.123:59239`（位图 4418/4418）：unchoke @14,650 ms → 请求 4 块 → 4×16,393 B（65,572 B）→ **id=0 CHOKED @10,012 ms**
  - `120.43.45.110:48181`：TCP 连上但 70 s 无握手回包（死 peer）
  - ⇒ 做种者确实服务我们，但只给一波就 choke；这是「有数据却拼不齐片」的真因，**不是**我们请求格式错
- **端到端** `w59d.log`（新二进制 3,753,472 B / 15:41:56）：9 分钟试 159 个 peer、**只有 2 个 unchoke**（1 次 choke + 1 次重新 unchoke）、收 0.703 MB、**最大片 720/2048 KB、完成 0/4418 片**

## 3. 必须说白的三条

1. **本轮 0 片完成**：拼装路径只有单元测试证明，真机端到端还没走到那一步。不许把「单测通过」写成「下载跑通」。
2. 本轮（15:00–16:00）swarm 质量远差于 W58 凌晨（那次单种子持续供片 227 KB/s）：159 个 peer 里 2 个 unchoke，且轮换、每波 4–16 块。两次不可直接比。
3. 现场干净：进程 0 个、6881/6891/8080/8443 空闲、下载数据已清（`.pxfd-bt-*` 目录已删）。

## 4. 下一步（按优先级）

1. **按片分桶请求**：把某一片的 128 块一次性分给多个 peer。现在每个 worker 都从全局「第一个未领取块」开始，片被碎片化，正是「720/2048 KB 卡住」的机制
2. **槽位 6→12 + 好 peer 记分复用**：轮换种子的 unchoke 窗口很短，窗口一开必须多槽位同时压上
3. 换时段复测，跑到整片 sha1 通过再报「能下」

## 5. 证据

- `/data/puxian-win/evidence/W59/{w59c.log, w59d.log}`
  - `w59c.log`：加 choke 处理前的对照（0.70→1.78 MB 但 0 片，且无 choke 记录）
  - `w59d.log`：最终二进制，含「最大片」仪表与补位/choke/重新 unchoke 时间线
- `tools/win32/w59/{probe3.px, probe_assemble.px, probe_bench.px, README-W59.txt}`

---

# W60 —— 按片分桶 + 槽位 12 + 好 peer 记分复用（pxfd 上游 `4d42e00`）

**日期**：2026-12-05 16:16–17:20 · **机器**：hongfuyuan（84RM-UR2N）· PuXian 0.3.16 + zig
**测试磁力**（师兄提供，`D:\Temp\mg.txt`）：`8e3c7f896f602f84599a953dc49013c03cfbf56b`，
5,418,446,700 B / 1292 片 / **片长 4 MiB** / 单文件。

## 1. 三条正题改动（`src/bt_sched.px` 调度器重写）

| # | 改动 | 机制/理由 |
|---|---|---|
| 1 | **请求单位 块 → 桶** | 桶 = 同一片内连续 32 块（512 KiB）。一个桶同一时刻只属于一个 worker；认领时优先「已有进度」的片。旧实现每个 worker 都从全局未领取块的第一块拿，一片 256 块被十几个 peer 切碎，谁都拼不齐 |
| 2 | **槽位 6 → 12** | 做种者轮换 unchoke（W59 探针：14.6 s unchoke → 给 4 块 → 10 s 后 choke），窗口一开必须多槽位同时压上 |
| 3 | **好 peer 记分复用** | 候选池按 peer 记 b/p/f/ru 四项；给过字节的回「热队列」再压（≤3 轮），两次零收获淘汰；薄 swarm 下「试过但没淘汰」的允许回收（f<3 且 ru<4） |

## 2. 顺带挖出并修掉的四条（全部真机复现）

1. **已收满的桶被反复认领 ⇒ 100% CPU 死循环**（`bt_sched.px`，本轮我自己引入）
   单 peer 收满 512 KB（恰好一个桶）后：claim 选同一个桶 → 桶内块全在 `got` → 一块都不用发 →
   立刻再认同一个桶。实测 CPU 0.9 s → **139 s**、WS 89 → 121 MB、日志再无一行、连接已断也不退出。
   修法：认领时统计桶内 `got` 命中数，满了直接跳过。
2. **choke 分支排在「桶已发完」之后 ⇒ 同样的空转**（本轮自测踩到）
   被 choke 且当前桶恰好发完时：桶发完分支 release→cur=-1→continue，回循环顶又满足同一条件。
   实测 CPU 26 s → 90 s、日志停在「收到 choke(0)」。修法：choke 分支前置，桶发完分支加 `cur >= 0`。
3. **HTTP tracker 全部被判死**（`bt_core.px`，W56 遗留）
   `http_request` 返回 result 对象，`type()` 报 `"result"` 而非 `"dict"`，于是 W56 那句
   `if type(resp) != "dict"` 把每一个 http:// tracker 都丢掉（真机日志三条「响应异常（非 dict）」即此）。
   改为只看能否取到 status；并显式 `timeout_ms=8000` —— 不给时能卡到分钟级（16:26 那次 2 分钟零输出、CPU 0.09 s）。
4. **DHT 引导被 DNS 投毒清空**（`dht.px`）
   `router.bittorrent.com` 本网解析到 203.111.254.117（KRPC ping 无回应），引导全空 ⇒ `dht peers=0`。
   引导列表前置三个**实测 KRPC 有回应**的 IP（87.98.162.88:6881 / 212.129.33.59:6881 /
   185.157.221.247:25401，2026-12-05 本网实测 ping 回包 OK）。效果：`dht peers` **0 → 4**，
   tracker peers **4 → 8**。

## 3. 真机数据

| 环节 | 结果 |
|---|---|
| 元数据 | **1.37 s** 取到（peer `121.188.174.9:51207`，BEP-9/10 正常） |
| 候选 | 4 个（DHT 4 + tracker 8，去重后；tracker 修好后 8 → 去重仍少，见下） |
| 可达性 | 4 个候选里 **只有 1 个真的能连并 unchoke**（`121.188.174.9`，位图 1276/1292） |
| 下载 | 4 分钟收 **0.86 MB**；**最大片 880/4096 KB**；**完成 0/1292 片** |
| choke 行为 | 该 seed 每轮 unchoke 给 ~0.2–0.6 MB 就 choke，25 s 内会再 unchoke（choke → 等 → 重新 unchoke 循环在日志里成串出现） |
| 片内进度跨 worker 存活 | 最大片从 208 → 608 → 736 → 880 KB 一路涨（跨多次 choke、跨 worker 重建）—— 分桶 + 共享 piecemap 的设计按预期工作 |
| 空转验证 | 修好后同一场景 CPU 稳定（26 s/130 s = 20%，无单调飙升）、WS 平稳 132 MB |

**结论（不粉饰）**：三条改动落地、真机跑起来了，机制层面都对；但**这条磁力在本网只有一个可达 seed**，
它轮换 unchoke、平均 3.6 KB/s，5.4 GB 无法在本轮下完，**没有完成任何一片**，因此
**不能报「下载跑通」**。W58 凌晨那次 227 KB/s 是多 seed 条件，不可与今天直接比。

## 4. 一条 PuXian 缺口（已转东月）

`append_file(path, data)` **只吃字符串**：传 bytes 会被序列化成 `"<bytes N>"` 文本写盘
（3 字节 → 9 字节；300 字节 → 11 字节）。且没有 `write_bytes_at` / `append_bytes` / `seek`，
落盘只能「整文件进内存」——5.4 GB 直接 OOM。本提交用 `bytes_to_str(bytes)` 绕开：
做过 0–255 全字节往返校验（1024 字节原样、sha256 `785b0751…` 一致）。
**修法建议**：`append_file` 接受 bytes（或新增 `append_bytes`），与 `write_bytes` 对称。

**2026-12-07 已修（东月 · M469 / 缺陷 1027）**：`write_file` / `write_file_opt` / `append_file` /
`append_file_opt` / `write_at` 五个入口现在都接受 bytes 并原样写出（含内嵌 NUL）；
修后实测 `bytes("XY")` → 2 字节 `5859`。本节原始实测保留作为历史证据。

## 5. 现场

- 进程残留 0；`D:\Temp\mgtest6*`、`mg6*.cmd`、各日志、`ht.px`/`apptest*.px` 全清；只留师兄的 `mg.txt`
- 无 `\.pxfd-bt-*` 残留目录；**未产生任何下载数据**（0 片落盘）
- 本轮共用 7 次真机 build（每次 ~105 s），最终二进制 `main.exe` 3,753,472 B

## 6. 下一步

1. 换一条**做种活跃**的种子复测（这条磁力的 swarm 在本网基本不可用）——目标：跑到整片 sha1 通过
2. PEX 扩 peer（本磁力没带 tr、DHT 只回 4 个，peer 来源太窄）
3. 若 PuXian 补上 `append_bytes`，把 `bytes_to_str` 这层绕行去掉

---

# W61 · pxfd 的代理支持现状与「用代理换更多 peer」实测（2026-12-05）

**结论一句话**：pxfd 的 `--proxy` 只覆盖 HTTP 文件分段下载，**BT / DHT / tracker / peer 连接一律不走代理**；
用观音的代理（SOCKS5 7448 / HTTP 7449）实测，**拿不到更多 peer，反而更差**——不建议给 BT 侧加代理。

## 1. 代码事实（静态，无需运行即可确认）

`PFD_PROXY` 全仓仅 4 个引用点：

| 位置 | 作用 |
|---|---|
| `src/globals.px:46` | `var PFD_PROXY = ""` 声明 |
| `src/main.px:156` | `--proxy` 参数解析 |
| `src/core.px:378-379` | **唯一消费点**：`pfd_http_stream_range()` 里拼 `http://host:port/path` 绝对 URI |

`bt_core.px` / `bt_sched.px` / `bt_transport.px` / `dht.px` / `seed.px` 中 **`PFD_PROXY` 命中数 = 0**，
它们全部走裸 `tcp_connect(_ex)` / `udp_send` / `udp_recv`。⇒ **`pxfd magnet ... --proxy ...` 对 peer 获取零影响**。

## 2. 观音代理能力（服务器侧实测）

| 端口 | 类型 | 探测结果 |
|---|---|---|
| 7449 | HTTP 代理 | 正常；`CONNECT` 到任意 peer 端口无响应/失败 |
| 7448 | SOCKS5 | 握手 OK；TCP CONNECT 任意端口 OK；**UDP ASSOCIATE 返回 REP=7（不支持）** |

三路出口 IP **完全相同**：

```
直连          → 1.203.111.186 (Beijing, AS4847 China Networks)
HTTP 代理 7449 → 1.203.111.186
SOCKS5  7448 → 1.203.111.186
```

⇒ 代理出口与直连同 IP，P2P 可达性不可能因此改变。

## 3. 实测对比（info_hash `8e3c7f89…f56b` / waaa-412ch / 5,418,446,700 B）

| 维度 | 直连 | 经代理 | 结论 |
|---|---|---|---|
| HTTP tracker（16 条） | 5 peers（4 条可用） | **5 peers** | 零增益；tasvideos/anidex/firebit/open.demonii 代理侧返回 502，openbittorrent 403 |
| DHT `get_peers`（两轮，4 引导点） | **0 peers** / 18 nodes | 无法测试 | SOCKS5 无 UDP ASSOCIATE，UDP 走不了 HTTP/SOCKS5 代理 |
| BT 握手（8 个历史 seed） | **1/8**（仅 121.188.174.9:51207） | **1/8**（同一个） | 完全相同；且代理路径对不回包的 peer 多耗 8s 超时 |
| 客户机直连已知 seed | **3/3 TCP 可达**（121.188.174.9 / 119.162.199.123 / 114.226.78.248） | — | 客户机到 peer 的通路**优于服务器**（服务器仅 1/8） |
| 客户机 → 观音代理 | — | **7448/7449 均不可达** | 服务器防火墙只放 25/443/8080/8081/8443/9322 |
| 客户机 tracker announce | 5 peers（4 条可用） | — | 与服务器一致 |

## 4. 判断

1. **不新增 BT 代理代码**：三条硬理由——出口 IP 相同、SOCKS5 无 UDP、握手成功率无差异。加了只会多一层失败点与 8s 超时。
2. **pxfd 应跑在客户机**：客户机直连 peer 3/3，服务器 1/8。这是 W60「只有 1 个 seed」之后最值得固定的一条架构结论。
3. **真正的瓶颈不是代理，是 peer 来源**：本磁力 16 条 tracker 里 4 条可用且只回 1–2 个 peer（其余未注册/已死），DHT 回 0。**PEX 扩 peer** 仍是下一步的正解（W60 遗留第 2 条）。
4. `--proxy` 当前仅支持 `http://` 且仅支持明文 HTTP 目标（`scheme != "http"` 直接返回 unsupported）——若将来要支持，应先补 SOCKS5 与 `https` CONNECT，但这属功能补强，不属缺陷修复。

## 5. 现场

- 本轮**未修改任何代码**，只做探测；服务器与客户机均无残留进程
- 客户机未产生下载数据；`D:\Temp\mg.txt` 原样保留

# W62 · 控制台编码（D1237）与启动噪声门（D1238）—— M525 · 2026-12-19

## 1. 输入（用户真机回执 2026-12-18 20:24）

```
PS C:\Users\BANSHANHANFU> pxc --version
[PuXian/gc] 鏈钩鍙版棤 SIG_GC_STOP 鎶曢€掗€氶亾…
pxc 0.2.522 (鏅嬭搐 PuXian 路 selfhosted M-B9a)
```

- 系统 ACP=936；runtime / 垫片从不调 SetConsoleOutputCP ⇒ printf/write(2) 直出裸 UTF-8 字节，控制台按 CP936 解
  （W50 新发现⑤ 已取证）。
- 同一次还看到 `runtime.c:3327` 的诊断无条件 write(2) —— Windows 上 `gc_stop_channel_ok()` 恒 0 ⇒ **每次启动都打**。

## 2. 修法

| 编号 | 位置 | 改动 |
|---|---|---|
| D1237 | `runtime/win32/shim/win32_compat.c` `px_win_ctor` | `_isatty(1)||_isatty(2)` 时 `GetConsoleOutputCP()` 记原值 → `SetConsoleOutputCP(65001)` → `atexit` 还原；非 tty 不动 |
| D1238 | `runtime/runtime.c` `gc_install_handler` | 该诊断包进 `if (g_gc_debug)`（`PX_GC_DEBUG=1` 才打） |

- 重烘：rt_key `b45a325c499ece0b`；Linux 14 件 + win32 7 件重建，PROVENANCE 刷新。
- 门：`tests/win32/run_w62_console_cp.sh`（gate `run_w62_conscp`；win32 聚合子门 24 → 25）——
  静态 + 导入表（7 exe 须导入 `SetConsoleOutputCP`）+ wine 双档（默认静默 / PX_GC_DEBUG=1 出声）；负控/正控 3 条。
- 修前实测 6/14（8 红）→ 修后 14/14 PASS。

## 3. 边界（诚实）

wine 的控制台是 UTF-8 ⇒ **真机 CP936 控制台下「显示对不对」wine 测不出**，只能真机复核（`pxc --version` 中文正常、
退出后控制台 CP 还原回 936）。

# W63 · Windows 轨 pxpar.exe + px fmt 语法闸后端 —— M525 · 2026-12-19

## 1 输入

- M523 · D1079 给 `px fmt` 加了语法闸：先跑 `pxpar --check <file>`，rc≠0 ⇒ 诊断转 stderr、
  **不产出不写盘**、exit 1；找不到 pxpar ⇒ exit 2 显式报错。
- Linux 轨 `bootstrap/pxpar` 在（源 `selfhost/parser.px`）；**Windows 轨此前没有 pxpar.exe**，
  且 `pxfmt` 自找路径固定 `dirname(os_self_path()) + "/pxpar"`（不带 `.exe`）
  ⇒ Windows 上 `px fmt` 恒 exit 2（诚实失败但功能不可用）。

## 2 修法

| 位置 | 改动 |
|---|---|
| `tools/pxfmt.px` `pxf_parse_gate` | 自找路径时若 `os_self_path()` 以 `.exe` 结尾 ⇒ 找同目录 `pxpar.exe`（`ends_with(selfp, ".exe")`）；Linux 仍 `pxpar`；`PX_PXPAR` 覆盖口保留 |
| `tools/win32/build_bootstrap_win.sh` | 新增 pxpar 段：`./tools/px build --target x86_64-windows selfhost/parser.px` → `selfhost/build/parser.exe` → `/tmp/winboot/pxpar.exe`；冒烟对 pxpar 走双档 `--check`（好 rc=0 / 坏 rc≠0；它没有 `--version`） |
| `bootstrap/win32/` 7 → 8 件 | 新增 `pxpar.exe`（2,219,008 B）+ `PROVENANCE.tsv` 8 行 |
| 清单同步 | `write_provenance.sh` / `check_pkg_bins.sh` TOOLS 8 个 · `check_bin_src.sh` `--src-set pxpar` → `selfhost/parser.px` · `make_wintool_pkg.sh` 1b 拷贝清单加 pxpar · `tests/win32/run_w41_binprov.sh` 夹具同步 |
| 门 | 新 `tests/win32/run_w63_fmtparse.sh`（gate `run_w63_fmtparse`；win32 聚合子门 25 → 26） |

## 3 门（9 断言 · 实测 9/9 PASS）

- ① 静态：`pxf_parse_gate` 含 `.exe` 分支（负控：剥掉 `bin + ".exe"` 行 ⇒ 红）
- ② `bootstrap/win32/pxpar.exe` 是 PE
- ③ wine 正控：`pxfmt.exe good.px` rc=0 且 stdout 与 Linux `bootstrap/pxfmt` **逐字节一致**；
  `-w` 写回 rc=0、写回后 `--check` rc=0
- ④ wine 负控（语法错）：`pxfmt.exe bad.px` rc=1、stdout 空、stderr 有诊断；`-w bad.px` rc=1 且文件 sha 不变
- ⑤ 负控（缺 pxpar）：pxfmt.exe 单独放空目录 ⇒ rc=2 且 stderr 提「找不到 pxpar」（不退回假成功）

## 4 备注

- 构建脚本的 pxwin 冒烟在本机自驱会话（PATH 首段有 mutate-shim，含 iptables 假桩）下会因
  podman/netavark 取 `iptables --version` 被假桩打坏而失败（`Error: netavark: iptables: invalid version number`）；
  门内用 `podman run --network none` 不受影响。同一环境问题也导致 15:55 那次 win32 重建冒烟报 7 ✗（非代码回归）。
