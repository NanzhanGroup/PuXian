# QUIC / HTTP3 在 Windows 上的缺件清点（W42）

> 结论先说：**Windows 上没有 QUIC 是「能力缺失」，不是缺陷，也不是配置选择。**
> 现在 `--target x86_64-windows` 默认 `--no-quic`，四条入口都显式报错（门⑭ / W25），
> 且有一条**负控**证明「想链也没有库可链」。本文把「缺什么、缺在谁身上、
> 要做得多大」逐条写清，避免下一个人再问「是不是有个开关没开」。

## 0 现状（可复核的事实）

| 事实 | 证据 |
|---|---|
| Windows 目标默认 `--no-quic` | `tools/px` 的 `target_defaults`；`tools/make_release.sh:174` 同口径 |
| 裁剪由 `-DPX_NO_QUIC` 在 runtime 侧完成 | `runtime/runtime.c:527`、`15192`、`31768…32206` 的 `#ifndef PX_NO_QUIC` |
| 23 个 `quic_*` 内置在 Windows 二进制里**不存在** | `runtime/runtime_quic.c` 的 `px_ffi_register` 整段被裁 |
| 22 个 `h3_*` 内置同上 | `runtime/runtime_h3.c` |
| 四个入口必须**响亮**且**可操作** | 门⑭ `tests/win32/run_w25_quic_cut.sh`（① `px_serve opts{http3}` → R1002 + 文本含 `no-quic`；② `quic_listen` 内置 → R1001；③ Linux 正控真开 H3；④ mingw 链 ngtcp2 符号 **必须**失败） |

计数口径：`quic_*` 23 个注册名（含 `quic_poll` / `quic_pool_stats` 等）、`h3_*` 22 个注册名，
完整清单见 `tools/gen_native_table.sh` 的 281 项全量口径。

## 1 缺件逐条

| # | 缺件 | 依赖方 | 为什么 Windows 上拿不到 | 若补上需要做什么 |
|---|---|---|---|---|
| 1 | **libngtcp2（1.26）** | `runtime/runtime_quic.c` 全部实现 | 仓库只预置 **Linux ELF** 静态库（`runtime/third_party/ngtcp2/lib-<arch>/`）；交叉到 PE 无处可链 | 用 ngtcp2 的上游 CMake 以 `x86_64-windows-gnu` 自编，或引入 vcpkg/mingw 包；产出 `libngtcp2.a` 进 `lib-windows/` |
| 2 | **libngtcp2_crypto_quictls / _ossl** | 同上（握手适配层） | 该层把 ngtcp2 的 crypto 回调接到 OpenSSL；同一份 ELF | 与 1 同步自编；注意 `ngtcp2_crypto_*` 在 Windows 上要验证 `SSL_set_quic_*` 宏的实际可用性 |
| 3 | **OpenSSL 3.5 的 QUIC API** | 握手 / 0-RTT / session ticket | 现有 Windows TLS 走 **mbedtls**（`lib-windows/libmbedtls.a`），mbedtls **没有** QUIC 握手 API；OpenSSL 只有 Linux 版 | 自编 OpenSSL 3.5（`enable-quic`）+ 与 ngtcp2 的 crypto 适配层对齐；体积/许可证要一起评估 |
| 4 | **libnghttp3** | `runtime/runtime_h3.c`（QPACK/H3 帧） | 同为 Linux 静态库 | 自编；`h3_qenc/h3_qdec/h3_huff` 走的就是它 |
| 5 | **平台底座差异** | `runtime_quic.c` 的阻塞事件循环 | 该文件直接 `#include <poll.h>`、用 `POLLIN` + `recvfrom`；Windows 需 `WSAPoll`/`select`，`clock_gettime(CLOCK_MONOTONIC)` 与 timer 计算要换成 shim | 移植时把「等可读」抽成平台函数（与 W08 的 `epoll_*` → WSAPoll 同法），**不许**把 `#ifdef _WIN32` 渗进 QUIC 状态机（见陷阱 8） |
| 6 | **证书/随机/provider 加载** | `SSL_CTX` 初始化、自签证书 | 现有代码按 POSIX 路径加载 provider（`OSSL_PROVIDER_load`）与 PEM 文件；Windows 路径需 `px_win_path_w` 走宽字符（W11 判据） | 用 `runtime/win32/shim` 的宽路径层；证书搜索路径写死在 `runtime_quic.c` 的部分要复查 |
| 7 | **交叉编译开关联动** | `tools/px`、`make_release.sh` | `--no-quic` 目前是 Windows 的**默认且唯一**取值 | 真做时加 `--with-quic`，并在门⑭里把 ①④ 两条**同时翻转**（负控④从「必须失败」改成「必须成功」），否则不许改文档文案 |

## 2 两条路线（选一条再立项）

| 路线 | 做法 | 代价 | 风险 |
|---|---|---|---|
| A. 移植 ngtcp2 栈 | 自编 ngtcp2 + nghttp3 + OpenSSL(quic) 三件套到 PE，改 5/6 的平台层 | 3 个第三方库的 Windows 构建 + lua… 无；主要是 OpenSSL 与 crypto 适配层 | 与 Linux 三轨等价性最难保证；`ngtcp2_crypto_quictls` 在 mingw 下的实际可用性未验证 |
| B. msquic | 用微软的 msquic（Windows 原生 QUIC 实现）**重写** `runtime_quic.c` 后端 | 只需一个库，但 **API 语义完全不同**（回调/句柄 vs 阻塞调用），要重写 22 个内置的语义映射 | `quic_*` 的阻塞语义（`quic_recv` 阻塞到有数据）需要自己搭线程/事件桥；与 Linux 行为一致性是新风险 |

> 文档口径（`docs/PORTING_WINDOWS.md` §D）：B 比 A 现实，但「现实」只指能跑起来，
> **不指**与 Linux 三轨等价。真要对外宣称 Windows H3，必须先过门⑭ 的翻转版。

## 3 判据（谁来判「做完了」）

1. 门⑭ `run_w25_quic_cut.sh` 的 ①②③④ **全部按新语义翻转并通过**（不是删掉门）；
2. `px_serve opts{http3:true}` 在 wine + 真机（KR3S-39BK / ACP=936）都能 `HTTP/3 listening udp/`，
   且有客户端 `h3_client_*` 端到端交换（不是只有 listen 打印）；
3. `bin/` 体积变化、`lib/` 新增库的许可证与来源写进 `PROVENANCE` 与发行说明；
4. 真机报告须标明机型 / codepage / 目录（见交接单 §四）。

## 4 一句话给用户

> Windows 版**没有** QUIC/HTTP3：不是开关没打开，是仓库里没有 Windows 可用的
> ngtcp2/nghttp3/OpenSSL-QUIC 三件套（只有 Linux 版）。现在四条入口都会明确报
> 「本二进制以 --no-quic 构建」，不会静默不服务。要支持需要单独立项（见本文 §2）。

## 5 决策记录：Windows QUIC 暂不立项（2026-12-12）

> 本节的用途：**让下一个人不必再从头评估一遍**。改结论必须同时改本节与 §3 的判据。

### 5.1 结论
**不立项。** 不写代码、不改编译开关、不动门⑭的现有四条判据。

### 5.2 理由（收益 ≈ 0，不是成本问题）
- Windows 版当前定位 = **开发机 + 本地服务**，不是公网服务器。台账 W0–W14 全是「在 Windows 上写代码/跑工具」；
  P2 服务面做到 vhost/中间件/并发（W19/W23/W24）；最能说明问题的是 **W55：拿 4.9k 行真实项目 pxfd 在 Windows 上跑通 HTTP/HLS/BT/RPC/DHT**。
- H3 的价值在**对外服务**（UDP 被墙兜底、CDN 源站、浏览器直连）。一台 Windows 开发机上没人需要 HTTP/3。
- 「响亮失败」的设计已经合格：23 个 `quic_*` + 22 个 `h3_*` 内置在 Windows 二进制里不存在，四条入口报 `R1002 / no-quic`，门⑭第④条是负控（mingw 直链 ngtcp2 符号必须失败）。**不会出现「以为有、其实静默不服务」**。

### 5.3 触发条件（满足任一条再重新评估）
1. 出现「PuXian 在 Windows 上对外提供 Web 服务」的真实需求（非开发机、非内网自用）；
2. 有客户/上游明确要求 Windows 侧的 h3 源站；
3. msquic 在目标 Windows 版本上的 API 稳定性与许可证有确定的工程结论（而不是「大概能用」）。

### 5.4 届时怎么做
- **选路线 B（msquic）**，不选 A。
  - A 要自编 ngtcp2 + nghttp3 + OpenSSL(quic) 三件套到 PE，`ngtcp2_crypto_quictls` 在 mingw 下的可用性未验证 ⇒ 1–2 周+ 且等价性最难保证。
  - B 只需一个库；代价是重写 22 个内置的语义映射，`quic_recv` 的阻塞语义要自己搭线程/事件桥。
- **门⑭必须翻转，不许删门**：①④ 同时翻（④ 从「必须失败」改成「必须成功」），
  §3 判据 1–4 全部按新语义通过后才允许改文档文案（§4 的「没有 QUIC」表述）。
- **禁止**「先改文档说支持、再补实现」——这类排序在 M509 的 m180 上已经吃过一次（通用 505 抢先收口，专用分支永远走不到）。

### 5.5 与 M516 的关系
与 HTTP/2 无关，两者**不共用**工作量：
- H2 是**已编入**的代码（`runtime_h2.c` 里 `_WIN32` 出现 0 次，跨平台自动可用），M516 只需补 Windows 用例；
- QUIC 是**真缺件**（三个第三方库无 PE 版 + 平台层 `poll.h`）。

不要把这两件事打包成「Windows 也要补 h2/h3/quic」——它们的成本差一个数量级。
