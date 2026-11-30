# tests/win32 —— Windows 交叉回归用例

判据来源：`docs/PORTING_WINDOWS.md §4` 的 P0-C1「Windows 产物与 Linux 产物**行为对拍**」。
每条用例都必须能在两轨上跑出**完全相同**的输出，否则视为移植缺陷（不是「Windows 差异」）。

## 跑法

```bash
tests/win32/run_win32_tests.sh              # 全跑
tests/win32/run_win32_tests.sh -k w01       # 只跑名字含 w01 的
tests/win32/run_win32_tests.sh --keep-build # 保留 build/ 便于排查
```

退出码：`0` 全绿 / `1` 有失败 / `2` 缺依赖。

依赖（服务器侧，见 `docs/WIN_CROSS_ENV.md`）：
`x86_64-w64-mingw32-gcc`（zig 0.16.0 包装器）、`pxwin`（podman + localhost/wine-px）。

## 判据的口径（三条，缺一不可）

1. **输出一致**：`\r\n` 归一后 `diff` 为空。
2. **退出码一致**：Linux 与 Windows 两侧进程退出码必须相等。
3. **不许「双边空」假绿**：两侧都没输出时判 `empty` 失败 —— 否则一个「什么都没干」的
   程序会永远通过。

## 用例清单

| 文件 | 覆盖 | 立项 |
|---|---|---|
| `w01_trycatch.px` | `setjmp/longjmp` 跨 SEH 帧（深帧/嵌套/catch 内再抛/GC 完整性/反复捕获/控制流） | W04 |

## 写新用例的三条纪律

1. **只用编译器（VM 轨）认可的表法** —— `let` 不可变，要改就用 `var`。解释轨更宽松，
   用 `let` 改值会「解释能跑、编译报 E3002」。
2. **必须自证**：结尾打一行 `W## ... ALL PASSED`，别让「空跑」混过去。
3. **不许依赖时间/随机/网络外部状态** —— 对拍要求确定性输出。
