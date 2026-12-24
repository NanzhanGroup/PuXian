# 非目标清单（能力缺口 · 明确不做或不做内建）

> 目的：把「不是缺陷、是设计决定」的边界写死在文档里，避免反复立项。
> 每条 = 结论 + 理由 + 替代做法 + 复查条件。新增条目要带日期与里程碑号。

## NG-1 SSH / SFTP 内建（D1028 · 2026-12-25 · M539）

**结论：不做内建 SSH/SFTP 客户端（不引 libssh2）。**

| 候选 | 取舍 |
|---|---|
| (a) 引 libssh2 | ❌ 否决：新增三方依赖 ⇒ 交叉编译（aarch64 / armv7 / riscv64 / macOS / Windows 9 件）全要跟；libssh2 还要配 OpenSSL/mbedTLS 后端，链上游已有 mbedtls 3.6.2 但版本契约要另钉 |
| (b) **明确非目标 + 外部命令范式** | ✅ **采用** |

**替代做法（CLI 工具链已能 `exec` 外部命令，见 `exec` / `spawn` / `system` 族）**：

```px
// scp 上传 / 下载（走系统 ssh 密钥，零新增依赖）
let r = exec("scp", ["-q", "-P", "9322", "/data/a.bin", "user@host:/tmp/a.bin"])
// 远程执行
let r2 = exec("ssh", ["-o", "BatchMode=yes", "-p", "9322", "user@host", "uptime"])
// ssh 走管道读流
let r3 = exec("ssh", ["user@host", "cat /var/log/x.log"])
```

- 需要长连接 / 交互式会话 ⇒ 用 `spawn` + 伪终端原语（`tty_config` / `pty_*` 族，见 `docs/PUXIAN_CHEATSHEET.md` §native）。
- 需要 SFTP 协议语义 ⇒ `scp` 等价；要目录同步用 `rsync -e "ssh -p <port>"`。
- **SSH 协议本身不适合内建**：会话多路复用 / 密钥协商 / known_hosts 策略都需要主机侧策略决定 ⇒
  交回系统 `ssh` 才是正确边界（策略在 `/etc/ssh/ssh_config`，不在应用进程内）。

**复查条件**：出现「不能起外部进程」（纯沙箱）的真实产品场景 ⇒ 重新立项，按 (a) 走，并把
交叉编译矩阵（6 目标）与门（本机 loopback sshd 对拍）一起写进计划。

## NG-2 aarch64 的 QUIC/H3（D1025 · 2026-12-25 · M539）

**结论：aarch64 固定 `no-quic` 口径（合法缺席，不是缺陷）。**

- 唯一缺件 = `quic_*` / `h3_*` 整族 66 名（实测见 `docs/AARCH64_GAPS.md`）；x86_64 全平台都带。
- `tools/px` 在 aarch64 目标上**自动 `--no-quic` 并明确提示**（不静默）：
  `提示: 宿主机 <arch> —— QUIC/H3 预编译静态库（ngtcp2/openssl-quictls）仅 x86_64 提供 ⇒ 本次自动 --no-quic`。
- 逃生舱：自备 ngtcp2/nghttp3/openssl-quictls 库设 `PX_HOST_QUIC=1` 可保留（不随仓库分发）。
- 口径文档：`docs/HTTP3_STANCE.md`（构建档行）、`docs/AARCH64_GAPS.md`（差集实测）。

**复查条件**：aarch64 上出现真实生产需求 ⇒ 走「交叉编译预置库 + sha256 钉死」路线（`tools/cross_aarch64.sh` 现成）。

## NG-3 `index_of` 不设 runtime 内建名（D1023 · 2026-12-25 · M539）

**结论：不把 `index_of` 加进 native 全局表（能力不缺，只缺一个名字）。**

- 已有三条等价路径：方法面 `"abc".find("b")` · native `str_index_of(s, sub)` · `import std.strings` 的 `index_of`。
- 加全局内建名会与用户/应用里常见的同名函数（`def index_of(...)`）**撞名**，收益为零、风险为「静默覆盖」。
- 需要 Go 风格名字的代码：`import std.strings` 即可（`docs/PUXIAN_CHEATSHEET.md` 已有速查）。

**复查条件**：语言层给出「内建名优先于用户定义且带警告」的规则时再考虑。
