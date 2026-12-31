# macOS（Darwin）移植 —— 载体 · kqueue 后端 · 构建口径

## 0 ⏸ 暂停（2026-12-31 11:14 用户令）—— **macOS 版发布与 CI 全部暂停**

> 用户令：「暂停整个 macOS 版的 PuXian 的发布，需要的时候再说，不仅仅是这一轮。CI 当中现有的也取消。」
> 为什么：GitHub 的 `macos-15`（arm64）runner **供给不足** —— 近期 13 次 PuXian CI 里 6 次排队 15 分钟
> 仍没分到 runner，被 GitHub 判 `cancelled`（`macos-15-intel` 那档 1/12）⇒ 每次 cancelled 都把整条
> CI 判红（12-31 08:48 run 52889036167 即是）；tag 发布里 `macos-arm64` 被 cancelled 还会把
> `assets-verify` 连坐**跳过**（比缺个包更糟：发布校验静默消失）。
>
> | 开关 | 暂停时的行为 | 恢复 |
> |---|---|---|
> | `ci.yml` → job `macos` | `if: vars.PX_MACOS_ENABLED == 'true'` ⇒ 默认 **skipped** | 仓库变量 `PX_MACOS_ENABLED=true` |
> | `release.yml` → `macos-x86_64` / `macos-arm64` | 同上，默认 skipped，不产 macOS 包 | 同上 |
> | `release.yml` → `assets-verify` | `if: !cancelled() && needs.release/bootstrap-arm64 成功` —— skipped 的依赖不再连带跳过它 | 无需改 |
> | `packaging/check_release_assets.sh` → A7/A8 | `MACOS_PAUSED=${PX_MACOS_PAUSED:-1}` ⇒ 缺 macOS 包打 `⏭` **不判红**（在位仍校哈希） | 默认值改 0 |
> | `packaging/chain/publish_windows_asset.sh` → `req_for_tag` | tag 树带暂停开关 ⇒ 不要求 macOS 包（否则补挂 Windows 会永等 `assets-incomplete`） | 随上一行自动 |
>
> **没有停**：`tools/make_release_macos.sh` / `tools/build_darwin_libs.sh` / darwin 运行时垫片 /
> m535·m536·m540·m542 等门（静态守卫照跑）；`backfill_macos_asset.yml`、`m542-macos-flake.yml`
> 只有 `workflow_dispatch`（手动触发），保留不动。

> 状态（2026-12-25 · **M540 = macOS 收尾**；v0.2.540）：M536（Mac 化 ②）已发 x86_64 包；
> M540 补 **arm64 发行包**（`puxian-<ver>-macos-arm64.tar.gz` · 实跑待 v0.2.540 发布轮 CI）；
> **签名/公证仍待证书**（见 §11），本轮未动。
> 本文件是 macOS 移植的**唯一入口**。按「已验 / 未验」分栏，未验的不写成已验。
> M535 已验：CI `macos` job（`macos-15-intel` · x86_64）实跑 **success**（run 51342644720 @5493697c）：
> `tools/build_darwin_libs.sh` → `native_bootstrap.sh` → `examples/m535_kqueue/run.sh`
> （`HELLO-BYTEEQ-OK` + `KQUEUE-BACKEND-OK`）。
> M536 已验（CI 实跑）：
> · x86_64：run 51368251161 / 51370967816 = **success** —— 12 件 + pxvm `NATIVE-TOOLS-OK`
>   （native_symbols=383）· `KQUEUE-BACKEND-OK` · `HTTP-SERVE-OK target=x86_64-macos`
> · arm64：run 51377294988 = **success** —— 同一套步骤 + **S2 探针 `DARWIN-PROBE-OK lines=15`**（§5 表即该轮读数）
> · arm64 / x86_64 两个 runner 都**各成功过至少一轮**（runner 供给不稳：排队 15min 会被 GitHub 取消，
>   该轮另一架构 job 结论 = cancelled —— 不是红；见 §10）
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
| CI `macos` job | GitHub `macos-15` / `macos-15-intel` | `tools/build_darwin_libs.sh` → `native_bootstrap.sh` → `selfhost/build_native_tools.sh`（12 件 + pxvm）→ `examples/m535_kqueue/run.sh` → `examples/m536_http_serve/run.sh` → `selfhost/darwin_probe.sh`（§5） |
| `m536_http_serve`（`examples/m536_http_serve/verify.sh`） | Linux + macOS | 静态守卫 8 断言 + Linux 响亮跳过（[585-SKIP-LOUD]）；Darwin 上委派 `run.sh` 跑动态判据（§8） |

## 5 S2 · 平台差异实测（`selfhost/darwin_probe.sh`）

探针在 CI `macos` job 里跑（clang 现编一段 C → 逐条打印 `S2PROBE <键>=<值>` → 判据行 `DARWIN-PROBE-OK`；
Linux 宿主响亮跳过）。下表是 **arm64（`macos-15`）run 51377294988** 的实读值，照抄不改：

| 项 | macOS 实测 | 与 Linux 的差 | 代码里怎么兜 |
|---|---|---|---|
| 实时信号 `SIGRTMIN` | **absent** | Linux 有 | `SIG_GC_STOP` = `SIGUSR1`（`runtime/runtime.c` M535） |
| GC 暂停信号 sigaction(SIGUSR1) | ok | 同名信号可用 | `SIGUSR1` 未被 runtime 另用 |
| `sigaltstack` | ok | 同 | GC 信号处理器照用 altstack |
| `ucontext`（`getcontext`） | ok（**须 `_XOPEN_SOURCE` 才暴露**） | Linux 无此要求 | `darwin_port.h` 置 `_XOPEN_SOURCE 600`；⚠️ 只能放在**系统头之后**（见下） |
| W^X：`PROT_READ\|WRITE\|EXEC` 匿名映射 | **EACCES**（被拒） | Linux 允许 | runtime 不申请 RWX 页（JIT 走 `MAP_JIT`，见下一行） |
| `MAP_JIT` | ok（可映射） | 无此机制 | 未用于当前 runtime（`-DPX_NO_QUIC` 不需要可写代码） |
| `flock(LOCK_EX\|LOCK_NB)` 同进程两 fd | ok；第二个 fd **EWOULDBLOCK** | 同 | `flock` 原语（M130）语义一致，无需兜 |
| `termios` | `sizeof=72` · `cfmakeraw` 有 · `c_ispeed` 有 · `tcgetattr` 在无 tty 的 CI 上 ENOTTY | 字段名/布局不同（BSD） | 只做编译期可用；`B460800/B921600` 有守卫（M535） |
| `mmap` 匿名 | ok | 同 | — |
| `st_mtim` | **absent**（`struct stat` 只有 `st_mtimespec`） | Linux 是 `st_mtim` | `darwin_port.h`：`#define st_mtim st_mtimespec` |
| `tm_gmtoff` | 有（CI 上 = 0，UTC） | 同 | 无需兜 |
| APFS 大小写 | **不敏感**（`access("CAFÉ.TXT")` == 0） | Linux 默认敏感 | 不能靠「仅大小写不同」区分文件名 |
| APFS Unicode 归一化 | 用 NFC 名创建：`readdir` 回 **NFC**（原字节保留）；用 **NFD** 路径 `access` 也 **ok** | Linux 按字节 | 查找是「归一化等价」的 ⇒ **按字节比较文件名会踩**（同一个文件两种写法都能开） |

**`_XOPEN_SOURCE` 的坑（CI run 51375573932 实抓）**：把这个 `#define` 放在文件最顶上（任何系统头之前），
macOS SDK 会把 `LOCK_EX / MAP_ANON / st_mtimespec / cfmakeraw` 等 Darwin 符号一起藏掉（9 个 undeclared）。
⇒ 照 runtime 的做法：系统头先照常 include，**最后**再 `#define _XOPEN_SOURCE 600` 引 `<ucontext.h>`（commit b4ed010c）。

## 6 S3 · 第三方静态库口径（**不入库**）

- `runtime/mbedtls/lib-darwin/` · `runtime/third_party/zlib/lib-darwin/` · `runtime/third_party/sqlite3/sqlite3-darwin.o`
  **都不进 git**（与 Windows 的 `lib-win32` 同款口径）。
- 理由：① 体积（每套数十 MB）② 绑死架构 + 工具链（Mach-O 静态库不能跨 arch 复用）③ 源包 sha256 已钉死，
  现编可复现 ⇒ 入库只会让仓库膨胀而不能替代现编。
- 现编：`bash tools/build_darwin_libs.sh`（仅 macOS；mbedtls 3.6.2 / zlib 1.3.1 / sqlite3 amalgamation，
  sha256 钉在脚本里）→ 落 `runtime/*/lib-darwin`。CI macos job 第一步就是它（`DARWIN-LIBS-OK`）。
- Linux 全量门不碰 darwin 库（Darwin 专属门响亮跳过）。

## 7 S4 · 原生自举 12 件 + pxvm（Darwin）

- `selfhost/build_pxvm.sh` 加 **Darwin 分支**：`cc=clang` · 无 `-static` / `-ldl` · 链 lib-darwin 三件 +
  `sqlite3-darwin.o` · `-I runtime/darwin/shim` + `darwin_compat.c` · `-DPX_NO_QUIC` · `shasum` / `stat -f` 回落。
- `tools/px` 的 `PX_TARGET_MAC` 补 Darwin 默认：rtcache 键与 rtkey 也按 mac 口径（不混用 Linux 对象缓存）。
- CI macos job 步骤（`selfhost/build_native_tools.sh --dir bootstrap --no-check`）：
  12 件（pxc pxi pxl pxpar pxfmt pxbench pxcheck pxdoc pxlint pxlsp pxmcp pxtest）+ pxvm 逐个在位 →
  `bootstrap/pxi examples/m201_interp_ffi/probe/dump_symbols.px` 的 `native_symbols` **≥ 300**（实测 383 = no-quic 值）
  + 9 个关键家族逐个在 → `bootstrap/pxvm --version` → 判据 `NATIVE-TOOLS-OK`。
- 实测：x86_64 run 51368251161 / 51370967816 = success；arm64 run 51377294988 = success。
- CI 实抓的三个 darwin 坑（`build_pxvm.sh` 的「runtime 对象自证」）：
  ① Mach-O 符号带下划线前缀（`_px_...`）② `strings` 在 macOS **不扫** Mach-O 的 `__TEXT,__cstring`
  ③ `nm` 也救不了（函数名是字面量不是符号）⇒ 最终 `grep -a` 直接搜对象字节（commit 4785d6ee）。

## 8 S5 · 服务面门（http_serve · kqueue 后端）

- `examples/m536_http_serve/{serve_smoke.px, run.sh, verify.sh}`：
  - **A** keep-alive 3 轮（同一连接连续请求）· **B** 8 连接并发（事件循环同时盯多个 fd）·
    **C** 64KB 大响应（`EVFILT_WRITE` 写全）
  - 判据标记：`M536 HTTP_SERVE SMOKE PASSED` · `HTTP-SERVE-OK target=<arch>-macos`
- 门 `m536_http_serve`（`verify.sh`）：Linux 只跑静态守卫 8 断言 + 响亮跳过（[585-SKIP-LOUD]）；
  Darwin 上委派 `run.sh` 真跑。进 `gates.registry`（423 门）· `gate_time_baseline.tsv`（1s）· `ci.yml`
  （examples job 静态 + macos job 动态）。
- CI 实测：`HTTP-SERVE-OK target=x86_64-macos`（run 51368251161 / 51370967816）· `target=arm64-macos`（run 51377294988）。

## 9 判据 5 · macOS 发行包进 Release

- `tools/make_release_macos.sh`：在 macOS runner 上把已现编好的东西打成
  `puxian-<ver>-macos-x86_64.tar.gz`（tools/ + bootstrap 12 件（Darwin）+ runtime/（含 lib-darwin）+
  stdlib/ + registry/ + LICENSE + VERSION + `README-macOS.md`），包内自检解包后 `px --version`；
  不含 selfhost/ · docs/ · examples/ · .git。
- `.github/workflows/release.yml` 新 job **`macos-x86_64`**（`macos-15-intel` · `needs: bootstrap-arm64`
  让 `sha256sums.txt` 追加串行）：产包 → 追加 sha256 行 → 并入清单；`assets-verify` 的 needs 加 `macos-x86_64`。
- `packaging/check_release_assets.sh` 期望清单加 **A7**（macOS 资产行；selftest 8/0 含 S8 负控）。
- `publish_windows_asset` 就绪条件加 macOS 包（否则与 macos job 改 `sha256sums.txt` 互踩）。
- 未签名：包内 `README-macOS.md` 写明首跑要 `xattr -d com.apple.quarantine <文件>`。
- **M540 补 arm64**：`tools/make_release_macos.sh` 按 `uname -m` 出 `puxian-<ver>-macos-<arch>.tar.gz`
  （x86_64 | arm64 都收，其它架构响亮 exit 2）；release.yml 新 job **`macos-arm64`**
  （`macos-15` · `needs: macos-x86_64` ⇒ 两 job 串行改 `sha256sums.txt`）；`assets-verify` needs 加它；
  `check_release_assets.sh` 加 **A8**（arm64 资产行 · selftest 9/0 · S9 负控）；
  `publish_windows_asset` 就绪条件两个 macOS 包都等。

## 10 边界（已验 vs 未验）

**已验（CI 实跑）**：x86_64 run 51368251161 / 51370967816 success（12 件 + pxvm · kqueue · http_serve）；
arm64 run 51377294988 success（同一套 + S2 探针 15 行）；`macos-15` / `macos-15-intel` 两个 runner 都各成功过。

**runner 供给不稳（不是红）**：macOS runner 排队 **15 分钟**会被 GitHub 取消（job 0 步、`runner_name` 空）。
实测发生过的组合：arm64 排队被取消（run 51342644720 / 51370967816）· x86_64 排队被取消（run 51377294988）。
⇒ 「同一 run 里另一个架构 cancelled」≠ 代码红；判据看已拿到 runner 的那个 job 的步骤结论。

**未验**：① 没有 Apple 真机（唯一载体 = GitHub runner）② codesign / notarization（未签名包，见 §11）
③ arm64 发行包：代码路径已接入（M540 · release.yml `macos-arm64` job + `make_release_macos.sh` 两架构），
  **实跑待 v0.2.540 发布那轮 CI** —— 没跑过就不算已验 ④ Mac App Store。

## 11 签名 / 公证接入点（证书到手后填 Secrets，不改代码）

- ⚠️ 2026-12-25（M540）复核：本节原写「release.yml macos job 预留「有 Secrets 才走」分支」—— **实际不存在**
  （release.yml 至今无 codesign / notarytool / UNSIGNED-PACKAGE 任何字样；M536 只写了本节计划）。
  签名分支留待证书到手后的里程碑实现，勿再引用「不改代码」那句。
- 现状：M536 发**未签名包**（包内 README 写 `xattr -d com.apple.quarantine`）。
- 证书到手后的 Secrets：`MACOS_P12` · `MACOS_P12_PASS` · `MACOS_SIGN_IDENTITY` ·
  `ASC_KEY_P8` · `ASC_KEY_ID` · `ASC_ISSUER_ID`（release.yml macos job 预留「有 Secrets 才走」分支）。
- 跑法（macos runner）：建临时 keychain → import p12 → 逐 Mach-O `codesign --force --options runtime --timestamp`
  （先内层后外层，不用 `--deep`）→ 打 `.dmg`（notarytool 不收 tar.gz；裸二进制不能 staple）→
  `notarytool submit --wait` → `stapler staple` → `spctl -a -vvv` 自验。
- 没有 Secrets 时：job 跳过签名段、打印 `UNSIGNED-PACKAGE`，资产照发（不阻断发布）。
