# Windows 交叉验证环境（服务器侧 · 可复现记录）

> 建立：2026-11-30 · 维护：lulu（文殊智能体）
> 对应文档：`docs/PORTING_WINDOWS.md`（东月的移植调研）
> 用途：让 **「改代码 → 交叉编译出 PE → 立刻跑一遍」** 这条回路在 Linux 服务器上闭环，
> 不用每次开真 Windows 机器。**它不能替代真机验收**，这一点在最后一节写清了。

---

## 1 环境拓扑

| 层 | 组件 | 版本 / 位置 |
|---|---|---|
| 宿主 | Rocky Linux 9.9 (Blue Onyx) · kernel 5.14.0-741.28.1.el9_9 | — |
| 编译器 | **zig 0.16.0**（EPEL `zig-0.16.0-1.el9`，clang 21 后端） | `/usr/bin/zig` |
| 包装器 | `x86_64-w64-mingw32-gcc` → `zig cc -target x86_64-windows-gnu` | `/usr/local/bin/` |
| 运行器 | podman 5.8.2（daemonless，无常驻服务） | `podman` |
| 镜像 | `localhost/wine-px:8.0`（2.18 GB）= Debian 12.15 + wine 8.0 + mingw-w64 gcc 12 + 已初始化 prefix | — |
| GUI | Xvfb 1.20.11，`:99`，1280x800x24 | `/usr/bin/Xvfb` |
| 入口 | `pxwin`（0.1.0） | `/usr/local/bin/pxwin` |

> zig 版本与 `docs/PORTING_WINDOWS.md` §1 记录的 **0.16.0 / clang 21 完全一致** ——
> 同一套工具链，不是等价替代品。

## 2 为什么 wine 放容器里

宿主机直装 EPEL 的 `wine-core 8.0` 会失败：

```
nothing provides mesa-libOSMesa(x86-64) needed by wine-core-8.0-1.el9.x86_64
```

RHEL9 在 mesa 25 里把包改名为 `mesa-compat-libOSMesa`，EPEL9 的 wine 仍按旧名写死依赖
（EPEL 只有 8.0-1 一个版本，无修复）；WineHQ 官方源**没有 el9 构建**。
强行 `--nodeps` 会跳过 X11/gstreamer/vulkan 等 500+ 依赖，装完起不来。

⇒ 走容器：宿主只加 podman（16 个包），wine 及全套依赖关在镜像里，
`podman rmi localhost/wine-px:8.0` 一条命令即可彻底移除，宿主不留痕迹。

## 3 用法

```bash
# 控制台程序（hello / 单测 / CLI）
pxwin app.exe [args...]

# GUI 程序（自动拉起 Xvfb :99，挂 X11 socket）
pxwin --gui app.exe

# 编译 + 运行
x86_64-w64-mingw32-gcc -O2 -o app.exe app.c      # 宿主直接调 zig
pxwin app.exe

# 调试
pxwin --winfo                 # 当前 X 窗口树（确认 GUI 窗口真的出现）
pxwin --xvfb status|start|stop
pxwin --shell                 # 进容器 bash
pxwin --info                  # wine / gcc / zig / prefix 状态
pxwin --version               # pxwin 自身版本（0.1.0；规则：0.<minor>.<patch>，每段 0..999）
PXWIN_DEBUG=1 pxwin app.exe   # wine 详细日志
```

PuXian 侧：

```bash
cd /data/code/PuXianForWin
./tools/px build --target x86_64-windows examples/hello.px
pxwin examples/build/hello.exe
```

## 4 已验证（2026-11-30 实测，非推测）

| 项 | 证据 |
|---|---|
| zig 交叉出 PE32+ | `ztest.exe: PE32+ executable (console) x86-64, for MS Windows`（188,416 B） |
| wine 运行结果与真机一致 | `hello windows` / `4950`（`\r\n` 行尾），真机同值 |
| winsock 可用 | `WSAStartup(2,2) → winsock ok 2.2`；`socket(AF_INET, SOCK_STREAM)` 成功 |
| UCRT apiset 解析 | 磁盘无 `api-ms-win-crt-*.dll`，但 wine 按 apiset schema 全部 LOADED（含 `ucrtbase.dll`、`ws2_32.dll`） |
| GUI 链路 | zig 编译的 Win32（MessageBox）程序 → wine + Xvfb → `xwininfo` 读到窗口 `"PuXian Wine GUI" 100x63+590+378` |
| wine 内置 notepad | 窗口 `"Untitled - Notepad" 752x543` 正常创建 |

## 5 已知缺口（~~**阻塞项**~~ → 已解决，2026-11-30 晚）

**`--target x86_64-windows` 在全新克隆上跑不通 —— 垫片头文件没有入库。**

```
$ ./tools/px build --target x86_64-windows examples/hello.px
错误: runtime 预编译失败 runtime.c（x86_64-w64-mingw32-gcc）
  runtime.h:15:10: fatal error: 'poll.h' file not found
      15 | #include <poll.h>
  1 error generated.
```

`docs/PORTING_WINDOWS.md` 附录 A 描述的 19 个头 / 366 行垫片
（`pxcompat.h` 153 行、`signal.h` 45、`sys/epoll.h` 18、`ucontext.h` 16、其余 14 个 137），
**在仓库里不存在**，服务器上也不存在 —— 它们是东月本机手工产物，未提交。
⇒ 今日之前「编译链已通」这句结论**只在他的机器上成立**，不可复现。

补齐它属于 P0 的第一件事，落地位置建议：

```
runtime/win32/shim/          # 垫片头（-I 优先于 mingw sysroot）
runtime/win32/README.md      # 每个头标注「真实现 / 临时桩 + 运行期必须报错」
```

> **2026-11-30 晚更新：已按本清单重建并入仓**，实测干净克隆
> `./tools/px build --target x86_64-windows` → `1,940,480 B PE32+`，
> wine 运行输出 `hello windows` / `4950`。
> 设计与逐项能力见 **`docs/WIN32_SHIM.md`**（本文第 5 节的清单只作历史记录保留）。

zig 0.16.0 自带的 mingw 头（`/usr/lib/zig/libc/include/any-windows-any`，1463 个）缺失：

```
缺  poll.h  sys/epoll.h  ucontext.h  spawn.h  termios.h  execinfo.h
缺  sys/socket.h  sys/un.h  sys/mman.h  sys/wait.h  sys/resource.h  sys/ioctl.h
缺  arpa/inet.h  netdb.h  netinet/in.h  netinet/tcp.h
有  signal.h  fcntl.h  sys/file.h  sys/stat.h  unistd.h  dirent.h  errno.h  strings.h
```

## 6 边界（必须写清楚，别含糊）

1. **wine ≠ Windows**：字体渲染、SmartScreen/签名、真实句柄语义、SEH 细节都可能不同。
   本环境只用于**回归**；真机验收仍是唯一判定标准（2026-11-30 的真机结果就是这类验收）。
2. **无 GPU、无窗口管理器**：Xvfb 是纯软件帧缓冲，能证明「窗口被创建、消息循环在跑」，
   不能证明渲染/字体/DPI 正确。
3. **每次运行是临时容器**（`--rm`），prefix 改动不持久 —— 这是刻意的，避免状态污染；
   需要持久调试用 `pxwin --shell`。
4. **wine 8.0（2023）**，不是 WineHQ 10.x。已跑通的控制台/UCRT/winsock 面够用；
   遇到新 API 再评估升级（需在容器里加 i386 架构，体积约 +1.5 GB）。
