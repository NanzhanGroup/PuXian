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
| W07 | Windows 工具链 | `pxi.exe` + PowerShell 驱动，Windows 上一条命令编译/运行 | wine 下 `px.ps1 build/run` 跑通示例 | 🚧 进行中 | — |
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
