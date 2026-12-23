# macOS（Darwin）移植 —— 载体 · kqueue 后端 · 构建口径

> 状态（2026-12-23 · **M535 已发布 v0.2.535**；M536 = Mac 化 ② 进行中）：
> 本文件是 macOS 移植的**唯一入口**。按「已验 / 未验」分栏，未验的不写成已验。
> M535 已验：CI `macos` job（`macos-15-intel` · x86_64）实跑 **success**（run 51342644720 @5493697c）：
> `tools/build_darwin_libs.sh` → `native_bootstrap.sh` → `examples/m535_kqueue/run.sh`
> （`HELLO-BYTEEQ-OK` + `KQUEUE-BACKEND-OK`）。
> arm64（`macos-15`）该轮 job 结论 = cancelled（未取到结论，不是红）；
> ⚠️ 未在 Apple 真机上验过（唯一载体 = GitHub macos runner）。

## 1 S0 · 验证载体（已钉死）

| 档 | runner label | 架构 | 备注 |
|---|---|---|---|
| arm64 | `macos-15` | arm64（M1，3 vCPU / 7 GB） | 公开仓库 runner 免费不限量 |
| x86_64 | `macos-15-intel` | Intel（4 vCPU / 14 GB） | 同上 |

依据：2026-12-23 实读 GitHub 文档《GitHub-hosted runners reference》的
「Standard GitHub-hosted runners for **public** repositories」表：macOS 一行只列
`macos-latest / macos-15 / macos-26 / xcode-27`（arm64）与 `macos-15-intel / macos-26-intel`（Intel）。
**原计划档里的 `macos-14` / `macos-13` 已不在该表**（已下线）⇒ 以本表为准。

真机：手上一台 Mac 都没有 ⇒ M535 只用 runner 载体（CI job `macos`）。

## 2 S1 · kqueue 后端（epoll API 建在 kqueue 上，调用点零改动）

文件（与 Windows 的 `runtime/win32/shim/` 同款分层）：

- `runtime/darwin/shim/sys/epoll.h` —— epoll 类型/常量/原型（`-I runtime/darwin/shim` 排在系统头之前）
- `runtime/darwin/shim/darwin_compat.c` —— 真实现：每 epfd 一张登记表 + kevent 增删/等待

映射表：

| epoll | kqueue |
|---|---|
| `epoll_create1(flags)` | `kqueue()`（kq fd 即 epfd） |
| `EPOLL_CTL_ADD / MOD / DEL` | `kevent(EV_ADD / EV_DELETE)` 增删 `EVFILT_READ / EVFILT_WRITE` |
| `EPOLLIN \| EPOLLRDHUP` | `EVFILT_READ` |
| `EPOLLOUT` | `EVFILT_WRITE` |
| `EPOLLET` | `EV_CLEAR` |
| `EV_EOF`（读滤器） | `EPOLLRDHUP`（fflags≠0 再置 `EPOLLERR`） |
| `EV_EOF`（写滤器） | `EPOLLHUP`（fflags≠0 再置 `EPOLLERR`） |
| `EV_ERROR` | `EPOLLERR` |

调用的接线（**30 处 epoll 调用点一行未改**）：

- `runtime/runtime.c`：两处 `#if defined(__linux__) || defined(_WIN32)` → 加 `|| defined(__APPLE__)`（仅此 2 行）
- `runtime/runtime.h` 的 `#include <sys/epoll.h>` 不变（靠 `-I` 解析到垫片）

已知偏差（写在 `sys/epoll.h` 文件头，不装懂）：

- `EPOLL_CTL_ADD` 对已登记 fd 按 MOD 刷新（不返回 EEXIST）—— fd 关闭后 kqueue 已自动摘除，
  登记表可能陈旧，按刷新处理让 fd 复用可重新登记成功
- 不支持 `EPOLLONESHOT / EPOLLEXCLUSIVE`（调用点未用）
- 同 fd 的读写事件在 `epoll_wait` 里合并成一条（同 Linux epoll 粒度）

## 3 构建口径（tools/px）

```
px build --target arm64-macos  app.px     # arm64（Apple Silicon）
px build --target x86_64-macos app.px     # x86_64（Intel）
```

- `target_defaults`：`cc=clang` · `no_quic=1`（无 ngtcp2/openssl darwin 库）· `mbedtls_lib=runtime/mbedtls/lib-darwin`
  · `sqlite_obj=runtime/third_party/sqlite3/sqlite3-darwin.o` · `zlib_lib=runtime/third_party/zlib/lib-darwin`
- 只能在 macOS 宿主上构（Linux 没有 Apple SDK ⇒ 明确报错，不假装能交叉）
- macOS 宿主未给 `--target`：按 `uname -m` 自动落 `arm64-macos` / `x86_64-macos`
- 链接差异：**不传 `-static`**（libSystem 只有动态版）· 不传 `-no-pie`（Darwin 默认 PIE）· 不传 `-ldl`（dlopen 在 libSystem）
- `-I runtime/darwin/shim` 放在最前（与 Windows 垫片同款）；垫片源/头进 `.rtcache` 键（改一字节就冷缓存）

三方静态库（**不入库**，按需现编）：

```
bash tools/build_darwin_libs.sh     # 仅 macOS；mbedtls 3.6.2 / zlib 1.3.1 / sqlite3 amalgamation
```

宿主工具依赖（stock macOS 自带 bash 3.2 + BSD 工具，已由脚本自带垫片兜住）：

- `tools/px` 顶部 Darwin 垫片：无 `sha256sum` → `shasum -a 256`；无 `md5sum` → `md5 -q`；
  无 GNU `stat -c` → BSD `stat -f` 小翻译（%z/%m/%N）；`px_stat_sig` 走 python3（纳秒）·
  无 `mapfile` → `while read` 循环。**不需要 brew**（brew install coreutils 实测 >20min）。
- 脚本里 `$VAR` 紧贴非 ASCII 字符（如 `$LINK_MODE（`）在 bash 3.2 会被吞进变量名 ⇒ `unbound variable`；
  全脚本已统一改成 `${VAR}` 形式（M535 CI 实测 run 51306424756 抓到）。
- 读 / 写 / 链接：macOS 15 自带 `readlink -f`；`shasum` / `md5` / `python3` 均在系统内。
源码包 sha256 钉死在脚本里（mbedtls 3.6.2 = `8b54fb9b…85ccdca` · zlib 1.3.1 = `9a93b2b7…72df23`），
产物落在 `runtime/*/lib-darwin`，脚本末行 `DARWIN-LIBS-OK`。

原生自举（`selfhost/native_bootstrap.sh` 加 Darwin 分支）：`CC=clang` · 自动 `-DPX_NO_QUIC` ·
`-I runtime/darwin/shim` · 编 `darwin_compat.c` · 链 `lib-darwin` 三件 + `sqlite3-darwin.o` ·
不传 `-static` · 跳 ELF 口径的可移植性门 · 无 `timeout(1)` 时直跑。

## 4 判据与门

| 门 | 宿主 | 内容 |
|---|---|---|
| `m535_kqueue`（`selfhost/check_m535_kqueue.sh`） | Linux | mock kqueue（`tests/darwin/mock_include` + `tests/darwin/kq_mock.c`）跑**同一份** `darwin_compat.c`：正控 32 断言 + 负控 4 条（漏 DEL / 漏 RDHUP / 不合并 / 漏 EV_CLEAR） |
| CI `macos` job | GitHub `macos-15` / `macos-15-intel` | `tools/build_darwin_libs.sh` → `native_bootstrap.sh` → `examples/m535_kqueue/run.sh`（hello 逐字节对拍 + keep-alive 事件循环冒烟） |

## 5 M536 待办（Mac 化 ②）

- S2 平台差异逐条实测（GC 信号 sigaltstack/ucontext、W^X、flock/termios/mmap/st_mtim/tm_gmtoff、APFS NFD 归一化）
- S3 第三方库「入库」决策（当前是 CI 现编，不入库）
- S4 原生自举的其余件（bootstrap 12 件 + pxvm darwin；M535 CI 只编了 pxc）
- S5 `http_serve` 并发/keep-alive 正式门（M535 只到最小冒烟）
- macOS 发行包进 Release（`puxian-<ver>-macos-x86_64.tar.gz` + sha256sums + check_release_assets 期望）
- codesign / notarization（不在本期）
