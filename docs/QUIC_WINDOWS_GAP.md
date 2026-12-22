# QUIC / HTTP3 在 Windows 上（W42 缺件清点 → M527–M531 已补齐）

> **结论先说（2026-12-22 · M531）**：Windows 上的 QUIC/H3 **已经可用**，且从 M531 起是
> **默认档**（`px build --target x86_64-windows` 不再 `--no-quic`）。
> 路线 B（msquic）：M527 抽平台层 → M530 写 `runtime/runtime_quic_msquic.c` 后端 →
> M531 翻默认 + 翻门⑭ + 真机/wine e2e。要裁掉 QUIC 用显式 `--no-quic`（仍响亮报错）。
>
> 本文的 §1–§5 保留立项期（2026-12-12）的缺件清点与决策记录（历史），
> 实施结果见 §6。**§0 是现状**。

## 0 现状（可复核的事实 · 2026-12-22）

| 事实 | 证据 |
|---|---|
| Windows 目标**默认带 QUIC/H3** | `tools/px` 的 `target_defaults x86_64-windows` → `no_quic=0`（M531 翻转；`--no-quic` 显式裁，`--with-quic` 保留兼容） |
| 后端 = msquic 2.6.5（OpenSSL flavor） | `runtime/runtime_quic_msquic.c`（`px_quic_raw_*` 家族 + `px_register_quic`；`runtime_h3.c` 22 个 `h3_*` 原样复用） |
| 库材料在库 | `runtime/third_party/msquic/{include,lib,dll}`（许可证/来源见该目录 `README.md` + `docs/QUIC_WINDOWS_MSQUIC_PLAN.md`） |
| `msquic.dll` **运行期动态加载**（M531） | `runtime_quic_msquic.c`：`LoadLibraryA("msquic.dll")` + `GetProcAddress("MsQuicOpenVersion")`；**不链导入库** ⇒ 不碰 QUIC 的产物无硬 DLL 依赖；`px build` 仍把 `msquic.dll` 复制到产物同目录 |
| 23 个 `quic_*` / 22 个 `h3_*` 内置在 Windows 产物里**存在** | 同一份 `px_register_quic` + `runtime_h3.c` |
| 门⑭ 四条按新语义翻转 | `tests/win32/run_w25_quic_cut.sh`（① Windows 默认档 `px_serve opts{http3}` → `HTTP/3 listening udp/`；② 默认档 `quic_listen` 成功；③ Linux 正控；④ mingw 链 msquic 符号**必须成功**；⑤ `--no-quic` 仍响亮 R1002） |
| 打包默认带 QUIC | `tools/win32/pick_rtdir.sh` 默认 `NEED="quic"`；`make_wintool_pkg.sh` 默认带 msquic（`--no-quic` 才出 `-noquic.zip`）；`tools/make_release.sh` 同口径 |

## 1 原缺件清点（2026-12-12 · 历史）与补齐方式

| # | 原缺件 | 怎么补的（M527–M531） |
|---|---|---|
| 1 | libngtcp2 只有 Linux ELF | **不走 ngtcp2**：走路线 B msquic（见 §2），Windows 轨换 `runtime_quic_msquic.c` |
| 2 | ngtcp2_crypto 适配层 | 同上，不需要 |
| 3 | OpenSSL 3.5 QUIC API | msquic **OpenSSL flavor 2.6.5**（OpenSSL 静态编入 dll）；Windows TLS 其余路径仍 mbedtls |
| 4 | libnghttp3 | `runtime_h3.c` 本来就不依赖 nghttp3 的 PE 版（M527 映射表实证：只要 `px_quic_raw_*` 契约，22 个 h3 自动通） |
| 5 | 平台底座（poll.h / clock_gettime） | M527 S1：`quic_plat_mono_ns()` / `quic_plat_wait_readable()` 抽平台层 |
| 6 | 证书/随机/路径 | M530：空 cert/key → mbedtls 生 P-256 自签 PEM → `QUIC_CREDENTIAL_TYPE_CERTIFICATE_FILE` |
| 7 | 交叉开关联动 | M530 加 `--with-quic`；**M531 翻默认**（本文 §0） |

## 2 两条路线（2026-12-12 选型 · 历史）

| 路线 | 做法 | 结论 |
|---|---|---|
| A. 移植 ngtcp2 栈 | 自编 ngtcp2 + nghttp3 + OpenSSL(quic) 三件套到 PE | 未选（成本高、等价性难保证） |
| B. msquic | 微软原生 QUIC 实现重写 `runtime_quic.c` 后端 | **已选并落地**（M530 后端；映射表见 `docs/QUIC_WINDOWS_MSQUIC_PLAN.md`） |

## 3 判据（M531 验收）——**全部满足**

1. 门⑭ `run_w25_quic_cut.sh` 的①②③④ **按新语义翻转并通过**（不是删掉门）+⑤ `--no-quic` 仍响亮；
2. `px_serve opts{http3:true}` 在 **wine 10.0 台架 + 真机 84RM-UR2N（Win10 19045 · ACP 936）** 都能
   `HTTP/3 listening udp/`，且有客户端 `h3_client_*` 端到端交换（`examples/m530_win_quic` 门 W3 正控）；
3. `bin/` 体积变化、`lib/` 新增库的许可证与来源写进 PROVENANCE 与发行说明；
4. 真机报告标明机型 / codepage / 目录（`/data/autodrive/20261222-M531-REAL.md`）；
5. 负控：msquic 后端写错一处（`PX_MSQ_SENDFAIL=1`）⇒ 端到端门必红。

## 4 一句话给用户（M531 版）

> Windows 版**有** QUIC/HTTP3：默认档即带（msquic 2.6.5 后端），`px_serve opts{http3:true}`
> 直接 `HTTP/3 listening udp/…`；`msquic.dll` 随产物复制、运行期动态加载（不碰 QUIC 的 exe 不依赖它）。
> 要更小的产物用 `--no-quic` 显式裁（照旧响亮报 `R1002`）。Linux 侧不变（ngtcp2）。

## 5 决策记录（2026-12-12「暂不立项」—— **已被 2026-12-20 用户令推翻**）

> 保留原文以备追溯。2026-12-20 03:06 用户令「下一步完善方向：1、Windows 侧 QUIC/HTTP3 …」
> ⇒ 触发条件 1 成立，立项（M527/M530/M531 三期）。

### 5.1 当时结论
**不立项**（2026-12-12）。不写代码、不改编译开关、不动门⑭。

### 5.2 当时理由
Windows 版定位 = 开发机 + 本地服务；H3 价值在对外服务；「响亮失败」已合格。

### 5.3 触发条件（2026-12-20 已满足第 1、3 条）
1. 出现「PuXian 在 Windows 上对外提供 Web 服务」的真实需求 → **2026-12-20 用户令成立**；
2. 客户/上游明确要求 Windows 侧 h3 源站；
3. msquic API 稳定性与许可证有确定工程结论 → **`QUIC_WINDOWS_MSQUIC_PLAN.md`（MIT + Apache 2.0 · OpenSSL flavor）**。

### 5.4 届时怎么做（已照此执行）
- 选路线 B（msquic）✓
- 门⑭翻转不许删门 ✓（M531 四条翻转 + ⑤ 负控）
- 禁止「先改文档说支持、再补实现」✓（先实现、真机验过、再改口径）

### 5.5 与 M516 的关系
H2 已编入（跨平台），QUIC 是真缺件 —— 两条工作线不共用（仍成立）。

## 6 实施记录（M527 → M530 → M531）

- **M527**（12-20）：S0 预研 `docs/QUIC_WINDOWS_MSQUIC_PLAN.md`（许可证/分发/wine 结论/27+22 映射表）；
  S1 平台层 `quic_plat_mono_ns` / `quic_plat_wait_readable`。
- **M530**（12-22）：`runtime/runtime_quic_msquic.c`（1613 行 · msquic 2.6.5）· `tools/px --with-quic` ·
  `pick_rtdir --quic` · `make_wintool_pkg --with-quic` · PX_MSQ_SENDFAIL 负控 ·
  `examples/m530_win_quic` 门（wine 10.0 e2e + 真机 `20261222-M530-S2-REAL.md`）。
  门 m530_win_quic 可代跑：`bash examples/m530_win_quic/verify.sh`。
- **M531**（12-22）：
  - 默认翻：`target_defaults x86_64-windows` `no_quic=0`；`pick_rtdir` 默认 `quic`；`make_wintool_pkg` 默认带
    QUIC（`--no-quic` → `-noquic.zip`）；`make_release.sh` 口径同步；
  - `msquic.dll` 改运行期**动态加载**（不链 `msquic.lib`；`objs.rsp` 不加 `lib/msquic.lib`）⇒ 非 QUIC 产物零 DLL 硬依赖；
  - 门⑭ `tests/win32/run_w25_quic_cut.sh` 四条翻转（+⑤ 负控）· 探针 `tests/win32/probe/w25_msquic_link.c`；
  - 门 `m530_win_quic` 判据翻到新语义（S3/S5/W1/S6）；
  - 真机 84RM-UR2N（Win10 19045 · ACP 936 · `D:\tmp\m531\`）e2e：见 `/data/autodrive/20261222-M531-REAL.md`；
  - 负控：msquic 后端写坏一处 ⇒ e2e 门必红：见同报告；
  - 体积：默认档 `w25_h3_opts.exe` 2,215,936 B vs `--no-quic` 2,093,056 B（+122,880 B ≈ +6%）· 另随包 `msquic.dll` 4,196,136 B；
  - PROVENANCE：`runtime/third_party/msquic/README.md`（许可证 MIT + Apache 2.0 · 来源 NuGet 2.6.5）+ 发行说明（`make_release.sh`）。
