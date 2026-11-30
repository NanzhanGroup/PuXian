# Windows 移植 · 立项台账（WIN32 LEDGER）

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
| W08 | AF_UNIX | 真实现（Win10 1803+）+ 不支持时显式报错 | 二选一：roundtrip 通过 / 明确 EAFNOSUPPORT | ⏳ 待立项 | — |
| W09 | IOCP 服务面 | epoll → IOCP（P2） | 1000 并发 × 10k 请求零失败 | ⏳ 待立项（大） | — |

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
