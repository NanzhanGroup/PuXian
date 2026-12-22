# Windows QUIC（路线 B · msquic）—— M527 S0 预研结论 + 接口映射表

> 立项：2026-12-20 03:06 用户令选 1（路线 B · msquic）· 03:13 立项 · 04:00 拆三期。
> 本期（M527）：**S0 预研结论**（本文）+ **S1 平台层抽离**（`runtime/runtime_quic.c` 的「等可读 / 单调时钟」）。
> 证据源：`/data/autodrive/M527-S0-REALMACHINE.md`（真机）· `/data/autodrive/M527-S0-WINE.md`（wine 台架）·
> 缺件清点 `docs/QUIC_WINDOWS_GAP.md`（§5.1「不立项」已由 12-20 用户令推翻，路线见 §5.4 = B）。

## 0 结论速览（四条，验收判据 1）

| 问题 | 结论 | 证据 |
|---|---|---|
| 许可证 | msquic 两 flavor 均 **MIT**；**OpenSSL flavor** 另带 OpenSSL 的 **Apache 2.0**（NuGet 包内 THIRD-PARTY-NOTICES） | NuGet 2.6.5 包内文本 |
| 分发形态 | 只带 **OpenSSL flavor 的 `msquic.dll` 单件**（4,196,136 B，OpenSSL 静态编入、无额外 DLL）；**不带 Schannel flavor** | 下文 §1 |
| 目标 Windows 版本 | **Win10 19045 可用**（OpenSSL flavor）；**Schannel flavor 不可用**（要求 Win11 / Server 2022 的 TLS 1.3） | 真机 12-20 04:2x |
| wine 台架 | **wine 10.0 能跑（3/3 PASS）**，需 3 个仅台架用的 workaround；wine 8.0 跑不了（缺 `IPHLPAPI.GetCurrentThreadCompartmentId`） | §2 · `M527-S0-WINE.md` |

一句话：**路线 B（msquic）在 Win10 19045 上成立；后端实现（M528）以「`msquic.dll`（OpenSSL flavor 2.6.5）随包分发 + 阻塞桥」为基线；wine 台架可当快检，终验仍走真机。**

## 1 许可证 / 分发形态（结论定死）

- 版本：**2.6.5**（NuGet `Microsoft.Native.Quic.MsQuic.OpenSSL` / `…MsQuic.Schannel`）。
- 只选 **OpenSSL flavor**：
  - Schannel flavor 在 Win10 19045 上 `ConfigurationLoadCredential` 返回 `0x80090331 SEC_E_ALGORITHM_MISMATCH`
    （官方 `docs/Platforms.md`：Schannel 需 Windows Server 2022 / Windows 11 才有 TLS 1.3；本机注册表无 TLS 1.3 键）。
  - OpenSSL flavor 回环握手 + 双向流 echo 在真机 PASS（`M527-S0-REALMACHINE.md`）。
- 分发：发行包带 `msquic.dll` 单件（OpenSSL 已静态编入）+ 许可证文本（MIT + Apache 2.0），
  写进 `PROVENANCE` 与发行说明（判据 3 的前置）。不提供静态 `.lib` 分发以外的自编路径。
- 真机上 **不带** wine workaround（见 §2）。

## 2 wine 台架结论

- **wine 8.0 不可用**：`unimplemented function IPHLPAPI.DLL.GetCurrentThreadCompartmentId`（msquic 初始化即 abort）。
- **wine 10.0 可用**：`localhost/wine-px:10.0`（`PXWIN_IMAGE=localhost/wine-px:10.0 pxwin`）3/3 PASS，
  需要 3 个「wine 专用 workaround」（**只许出现在测试入口/探针，不进产品路径**）：
  1. 前缀 registry `CurrentBuildNumber=17134`（< 17763 ⇒ 跳过 `SIO_ACQUIRE_PORT_RESERVATION`，wine 报 10045）；
  2. `QUIC_PARAM_GLOBAL_EXECUTION_CONFIG` 的 `ProcessorCount=1`（跳过 `SIO_CPU_AFFINITY`，wine 报 10045）；
  3. `QUIC_PARAM_GLOBAL_DATAPATH_DSCP_RECV_ENABLED=1`（走 `IPV6_RECVTCLASS` 分支，避开 wine 不支持的 `IP_ECN`）。
- 覆盖缺口：workaround ① 意味着 wine 台架**看不到 port reservation 分支**；该分支只在真机跑 ⇒
  M529 的 e2e 必须有真机一条（机型 84RM-UR2N · Win10 19045 · `ssh win`）。
- 编译口径（mingw-gcc）：`-DQUIC_API_ENABLE_PREVIEW_FEATURES`、`-include sal_compat.h`、
  `-Wno-incompatible-pointer-types`、`msquic.lib` + `-lws2_32`；mingw 的 `mstcpip.h` 缺
  `RtlIpv6StringToAddressA` 声明（S0 坑 5，探针里 `#ifdef __MINGW32__` 自补）。

## 3 接口面映射表（27 `quic_*` + 22 `h3_*`）

**边界先说清**：`h3_*` 22 个是 HTTP/3 层，建在 **nghttp3 + `px_quic_raw_*`**（`runtime_h3.c` 只调
`px_quic_raw_*`，不碰 ngtcp2）⇒ **msquic 后端只需要实现 `px_quic_raw_*` 家族**（`runtime.h` 声明），
`h3_*` 22 个与 `h3_qenc/qdec/huff/unhuff/frame` 一律**原样不动**。下面表里「→ msquic」指语言层内置
落到 msquic API 的哪一段；「阻塞桥」= msquic 只有回调/事件，`quic_*` 是阻塞语义，S2 必须搭线程+事件桥。

| `quic_*` 内置 | msquic API / 事件 | 语义差 / 备注 |
|---|---|---|
| `quic_listen` | `RegistrationOpen`+`ConfigurationOpen`+`ConfigurationLoadCredential`+`ListenerOpen`+`ListenerStart` | 证书走 `QUIC_CREDENTIAL_TYPE_CERTIFICATE_FILE`（PEM） |
| `quic_accept` | `QUIC_LISTENER_EVENT_NEW_CONNECTION` → `ConnectionSetConfiguration` + `ConnectionStart` | 阻塞桥：事件入队 → 等 |
| `quic_connect` | `ConnectionStart` + `QUIC_CONNECTION_EVENT_CONNECTED`（`0x703e5` = PENDING 非错） | 握手完成判据 = CONNECTED 事件 |
| `quic_open_stream` / `quic_open_uni_stream` | `StreamOpen`（uni 加 `QUIC_STREAM_OPEN_FLAG_UNIDIRECTIONAL`）+ `StreamStart` | 先 `StreamStart` 再 `StreamSend`（S0 坑 3） |
| `quic_send` / `quic_send_stream` | `StreamSend`（FIN 走 `StreamShutdown` 或带 FIN 的 send） | **发送缓冲在 `SEND_COMPLETE` 前必须有效**（S0 坑 2：栈上 QUIC_BUFFER ⇒ 对端收到 16 字节全 0） |
| `quic_recv` / `quic_recv_stream` | `QUIC_STREAM_EVENT_RECEIVE` 事件 → 缓冲队列 | 阻塞桥；FIN = `PEER_SEND_SHUTDOWN` |
| `quic_poll` | 等「任一活跃流有数据/FIN」 | 事件桥上的多流等待（现有 `px_quic_raw_poll` 语义） |
| `quic_pool_stats` | 无对应池 API | **自有记账**（槽位/峰值/失败数）+ 可取 `QUIC_STATISTICS` |
| `quic_close` | `StreamShutdown`/`ConnectionShutdown` + `ConnectionClose` | 必须真的发 CONNECTION_CLOSE（M295 口径） |
| `quic_close_listener` | `ListenerStop` + `ListenerClose` | |
| `quic_h3_listen` | 同 `quic_listen`（h3 层不变） | |
| `quic_connect_resume` / `quic_session_save` / `quic_conn_resumed` | `QUIC_PARAM_CONN_RESUMPTION_STATE`（get/set） | 恢复判据待 S2 逐条对齐（`resumed` 需自记） |
| `quic_0rtt_save` / `quic_connect_0rtt` / `quic_0rtt_rejected` | `QUIC_PARAM_CONN_RESUMPTION_STATE` + `QUIC_STREAM_OPEN_FLAG_0_RTT` / `QUIC_CONNECTION_EVENT_RESUMED` | 0-RTT 拒绝事件面需 S2 实测（wine 台架盖不到，真机） |
| `quic_conn_handshake_done` | `QUIC_CONNECTION_EVENT_CONNECTED` 置位 | 无独立 API |
| `quic_migrate` / `quic_conn_path` / `quic_conn_local` | 无显式迁移 API；`QUIC_PARAM_CONN_REMOTE_ADDRESS` / `QUIC_PARAM_CONN_LOCAL_ADDRESS` | **真缺口**：msquic 路径验证内建、不暴露「从指定本地地址拨出」⇒ S2 要先实测能否用 `QUIC_PARAM_CONN_LOCAL_ADDRESS` 实现 |
| `quic_set_max_client_streams` / `quic_extend_max_streams` / `quic_streams_left` | `QUIC_PARAM_CONN_PEER_BIDI_STREAM_COUNT`（S0 坑 1：**必须设**，默认 0 ⇒ 永远无 PEER_STREAM_STARTED）；`QUIC_PARAM_CONN_PEER_UNIDI_STREAM_COUNT` | `extend`/`streams_left` 无一一对应 ⇒ 用自有计数 + 对端 MAX_STREAMS 事件 |
| `h3_*` ×22（`h3_qenc/qdec/huff/unhuff/frame` · `h3_serve_*` · `h3_client_*` · `h3_conn_*` · `h3_server_listen*`） | **不动**（nghttp3，建在 `px_quic_raw_*` 之上） | 只要 msquic 后端满足 `px_quic_raw_*` 契约，22 个自动通 |

**`px_quic_raw_*` 家族（M528 要实现的契约面，`runtime.h`）**：
`listen` · `accept` · `connect` · `send` · `recv` · `open_stream` · `open_uni_stream` · `send_on` ·
`recv_on` · `poll` · `first_stream` · `close` · `close_listener` · `h3_listen` · `h3_listen_cb` ·
`peer_addr` · `conn_epoch` · `stream_fin` · `set_conn_recycle_cb` · `h3_set_conn_cb`。

## 4 S1 平台层抽离（本期已做）

- 口径：QUIC 状态机（`quic_pump` 等）**只调平台层**；平台差异收在平台层实现里，
  **不许**把 `#ifdef _WIN32` 渗进状态机（`docs/QUIC_WINDOWS_GAP.md` 陷阱 8）。
- 两个平台函数（`runtime/runtime_quic.c`）：
  - `quic_plat_mono_ns()` —— 单调时钟（ngtcp2 时间单位），Linux 侧 = `clock_gettime(CLOCK_MONOTONIC)`；
  - `quic_plat_wait_readable(fd, timeout_ms)` —— 等可读，Linux 侧走 `px_io_poll`（EINTR 重试 + 本地超时预算，与 M256 同口径）。
- 原裸 `poll()`（`quic_pump` 非托管分支）与 `recvfrom` 改为 `quic_plat_wait_readable` / `px_io_recvfrom`。

## 5 M528 / M529 边界确认（本期不做）

- **M528**：msquic 后端（实现 `px_quic_raw_*` 家族 + 阻塞桥）+ `tools/px --with-quic`（默认仍 `--no-quic`）。
- **M529**：门⑭ 翻转（①②③④ 按新语义，不许删门）+ wine/真机 e2e + 默认开。
- 本期结束时 **Windows 仍 `--no-quic`**，门⑭ 四条负控原样。

## 6 复现 / 产物

- 真机：`/data/autodrive/M527-S0-REALMACHINE.md`（探针 `/data/autodrive/m527-probe/`）
- wine：`/data/autodrive/M527-S0-WINE.md`（镜像 `localhost/wine-px:10.0` · Dockerfile `/data/autodrive/wine-env/Dockerfile.wine10`）

## 7 S2 实现（M530 · 2026-12-22）

- `runtime/runtime_quic_msquic.c`（新）—— msquic 2.6.5 OpenSSL flavor 后端，与 `runtime_quic.c`（ngtcp2）**并存**：
  - 同契约：`px_quic_raw_*` 家族 + `px_register_quic()`（27 个 `quic_*`）；`runtime_h3.c`（22 个 `h3_*`）**未改**。
  - 阻塞桥：msquic 回调只写 C 级接收缓冲/标志（`g_mu`+`g_cv`）→ 语言线程阻塞等；托管 listener 每连接一个 pthread 连接线程。
  - 空 cert/key → mbedtls 3.6 生成 P-256 自签 PEM 临时文件 → `QUIC_CREDENTIAL_TYPE_CERTIFICATE_FILE`。
  - 关键坑：`StreamStart` 后才有 `QUIC_PARAM_STREAM_ID`；`QUIC_STATUS_PENDING`(0x703e5) 算成功；
    **关连接前要等 fin_sent 流 `SHUTDOWN_COMPLETE`**（`SEND_COMPLETE` ≠ 对端已收）；NULL ctx 回调要忽略。
  - 未覆盖（响亮降级）：0-RTT · quic_migrate · quic_extend_max_streams · quic_streams_left。
- 构建：`tools/px --target x86_64-windows --with-quic`（**默认仍 `--no-quic`，M531 才翻**）；链接 `msquic.lib`，产物同目录复制 `msquic.dll`。
- 门：`m530_win_quic`（`examples/m530_win_quic/verify.sh`）· 负控 `PX_MSQ_SENDFAIL=1` · wine 台架开关 `PX_MSQ_WINE_WORKAROUND=1`（真机不带）。
- 证据：`/data/autodrive/20261222-M530-S2-REAL.md`（含真机 84RM-UR2N 正/负控实测）。

## 8 S3 构建开关联动（M530 · 2026-12-22）

口径：**默认包（发行资产）仍不链 QUIC**；带 QUIC 的 Windows 包 = 手动 `--with-quic`（M531 才翻默认）。

- `tools/px --with-quic`（S2 落）：仅 `--target x86_64-windows`；Windows 缺省仍 `--no-quic`。
- `tools/win32/pick_rtdir.sh` 新增 `--quic` / `--no-quic`（**默认 `--no-quic`**）：
  - 默认档**拒** QUIC 对象目录：含 `runtime_quic_msquic.o` 或 `runtime_h3.o` 的目录一律跳过。
    为什么：本机同时有 `--with-quic --full` 缓存时，「mtime 最新」可能选中 QUIC 档 ⇒
    默认发行包悄悄带 QUIC；且 `build_pxc_win.sh` 会链该目录**全部** `.o`，缺 `msquic.lib` 直接链接失败。
  - `--quic` 档要求 `runtime_quic_msquic.o`（`nm` 见 `T px_register_quic`）+ `runtime_h3.o` 在位。
- `tools/win32/make_wintool_pkg.sh --with-quic`（手动开关）：
  - 包名 `PuXianWin-<ver>-x86_64-quic.zip`，**不占发行资产名**（`PuXianWin-<ver>-x86_64.zip` 仍默认 no-quic）；
  - 缺省（不传）= no-quic 原样；`--skip-build` 与普通构建均适用；
  - `lib/` 取 `pick_rtdir.sh --quic` 的 rtdir，另加 `msquic.lib`；`bin/msquic.dll`；`include/msquic/*`；
    `lib/objs.rsp` 追一行 `lib/msquic.lib`；
  - `px.cmd`：链接后若 `bin\msquic.dll` 在位 ⇒ 拷到产物同目录（命令行 `-o` 也按产物目录）；doctor 打 quic 行。
- `tools/make_release.sh`（RELEASE.md）同口径：`runtime/` 行记 msquic；常用选项记
  `px build --target x86_64-windows --with-quic <app.px>`（手动开关，缺省仍 `--no-quic`）。
- 资产清单：发布资产不变（只有默认 `PuXianWin-<ver>-x86_64.zip`）；QUIC 包本段**不进发行**
  （M531 S6 才翻默认 + 体积/许可证进 PROVENANCE）。
- 门：`examples/m530_win_quic/verify.sh` 补 S5（静态：三处接线）与 S6（实打：--with-quic 包 ↔ 默认包
  正/负控 —— 前者含 msquic.lib/dll + `objs.rsp` 有 `lib/msquic.lib`，后者一件都没有）。
