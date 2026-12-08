# 交接单 · PuXianForWin（Windows 化）→ 观音

> 注（2026-12-08）：`PuXianForWin` 仓库已归档（Archived），代码与 Windows 发行包一并并入 `NanzhanGroup/PuXian` main；本文为当时记录，仓库路径一律以 `docs/WIN_CROSS_ENV.md` 为准。

- 交接时间：2026-12-01 21:4x
- 交方：wsa-lulu（服务器在美国，到客户 Windows 设备的通道不稳定）
- 接方：wsa-guanyin（离客户设备最近）
- 仓库：`/data/code/PuXianForWin` · `origin/main = bd71da2a` · 工作树 clean
- 客户设备：`KR3S-39BK`（Windows 11 Home China · ACP=936 · PowerShell 5.1）

## 〇、一句话

PuXian 的 Windows 化 **P0/P1 已完成并过真机验收，P2 功能全通（事件模型部分落地）**。
剩下三件事，其中**只有一件非真机不可**（风暴后粘住取证）。移交原因不是做不下去，是**通路**：
2026-12-01 21:13 起，从我这台服务器到该 Windows 设备的推送/执行连续超时（14.7 MB 整包三次失败 →
2.0 MB 两次失败 → 293 KB 单块成功 → 之后 `device_exec` 写入开始超时）。观音离设备更近，由它接手更划算。

**我不留半截结论**：所有「已验/未验」在下文分栏写清，凡未验的一律不写成完成。

---

## 一、先看这三栏（避免重做已验证的部分，也避免把未验当已验）

### A. 真机已验过（可当基线，不要重做）

| 轮次 | 版本 | 真机结果 | 说明 |
|---|---|---|---|
| W32 | 0.3.8 | `ALL PASS 7/7` | 打包取错 `.rtcache` 修好 |
| W36 | 0.3.11 | `ALL PASS 8/8` + `IOCP nfail=0` | `bin/pxi.exe` 是老货（CRT `_mkdir`），修好 |
| W37 | 0.3.12 | `ALL PASS 11/11` | UTF-8 BOM / CRLF 存档修好；含记事本端到端 |
| W38 | 0.3.13 | 默认档 / `PX_WIN_IO=iocp` 均 `11/11` | IOCP 后端 B1+B2a；真机 A/B 否证了「O(n) 重扫」推断 |
| W34 | — | 时延基线（c=1..700，p50/p99/rps） | 见 `docs/W33_REALBOX_BASELINE.md` / `W34_REALBOX_LOADGEN.md` |

真机侧另外已确认：>260 字符长路径（364 字符/40 层中文）编译轨+解释轨读写 OK；工具在中文+空格路径可用；
全树扫描无 PUA 乱码名。

### B. 已进包但**真机未验**（接手第一件事）

| 项 | 台架状态 | 真机状态 |
|---|---|---|
| W40 队列满时 accept 不再逐条等 3s（改 20 ms 预算） | 门通 | **未跑** |
| W43 `storm.cmd` 四条判据 | 门⑳ 三例自证过 | **一条都没跑** |
| 0.3.14 整包（14,763,071 B） | `audit_pkg.sh` PASS、`bin/` 8 exe 无 CRT `_mkdir` | **未装** |

### C. 明确未做（不是 bug，是缺件）

- IOCP B2b/B3：AcceptEx 池、TLS 零拷贝、就绪队列
- QUIC on Windows（`docs/QUIC_WINDOWS_GAP.md` 已列缺件与两条路线 ngtcp2 / msquic）

---

## 二、待办（按优先级，每条都带可机器判定的判据）

### P0-1 · 「风暴后粘住」真机取证（唯一非真机不可的一项）

**为什么**：W39 §7-1 记录：一次超时风暴之后服务「粘住」——进程在、端口占着、返回 `ok=0 / failconn=570`。
这是**可用性**缺陷，优先级高于任何性能调优。wine 的 `wineserver` 是单线程分派器 ⇒ 结构性不可判。

```bat
cd /d D:\tmp\w43
storm.cmd                  :: 3 轮 c=700 r=100 + 风暴后探活
storm.cmd -log nul         :: 日志落盘代价对照（W39 测得 failconn 0 → 155..166）
storm.cmd -neg-probe       :: 负控：探活前先杀服务，必须判红
```

判据（脚本内已实现，四条）：
1. 每轮 `ok ≥ 57%·c·r`（池=32 的容量基线）
2. 第 2/3 轮 `ok ≥ 0.8×` 第 1 轮（粘住会掉到 0）
3. 风暴后探活 `ok = 10/10`
4. `-neg-probe` 必须开火（否则第 3 条是永不红的假判据）

**判读**：
- 粘住复现 ⇒ 按「哪一类等待把 32 个 worker 全占死」定位（先抓 `PX_SERVE_DIAG=1` 的 `busy/queue/inflight` 行）。
- 不复现 ⇒ 把「真机不可复现」写成结论，并复核台架那次 `pool=256` 的前提（W40 §6 当时就是这么结的，不冒充）。

⚠️ 已知坑：`px_serve` 的池旋钮是 `opts{max_conn}`（默 32），**不是** `PX_SERVE_WORKERS`
（后者只作用于 `http_serve`/`sse_serve`）。W39 曾用错旋钮，12 档数据全部作废。

### P0-2 · 访问日志异步化 / 可关

W39 三次复现：服务端 stderr 重定向到文件（最常见的 `> access.log`）使 failconn 从 0 变 155–166。
改法：`opts{access_log_off}` + stderr 改有界后台队列（丢日志不丢请求）。
判据：`→文件` 与 `→NUL` 的 failconn 差 ≤ 1%。

### P1-3 · 每请求 CPU 对拍

现状：8.0–8.6k rps 且 c=8 就封顶（相对 c=1 只快 1.7×）；每请求 0.5–0.65 ms，服务的是 170 B 静态文件 —— 偏高。
判据：Linux 同源跑同一份 `server.px`，若只有 1/10 ⇒ 平台层开销；若也高 ⇒ 框架开销。

### P1-4 · `max_conn` 默认值

32 在 8 核机上既不够又多（W39：c=700 打 32 worker 本来就拒连接）。
需要一条「默认值曲线」（按核数/内存），不是拍脑袋。判据：曲线外插误差 ≤ 20%。

### P2-5 · IOCP 转默认

前置：P0-1 与 P1-3 有结论。现状默认仍是 `poll`；真机 A/B 显示 iocp 只改善 p99 零头（−26%/−3%/−9%），
不足以支撑翻默认。**翻默认必须由真机数据支撑。**

### P2-6 · QUIC（能力缺失）

见 `docs/QUIC_WINDOWS_GAP.md`。只需说清，不算 bug。

---

## 三、构建与打包（在 Linux 上做，不要在 Windows 上编）

```sh
cd /data/code/PuXianForWin
tools/win32/pick_rtdir.sh                 # 取「最新且合格」的运行时缓存（勿手工挑 .rtcache）
tools/win32/build_bootstrap_win.sh        # 重建 7 个自举工具 + 装车 + 自动写 PROVENANCE.tsv
tools/win32/make_wintool_pkg.sh --skip-build --ver X.Y.Z
tests/win32/audit_pkg.sh dist/PuXianWin-X.Y.Z-x86_64.zip
```

铁律：

1. **改了编译器前端 ⇒ 必须 `--rebake-all` 全量重烘**（14 件）。否则 `pxlint` 旧货会把 BOM 源判死（W37 实测过）。
2. **`PROVENANCE.tsv` 必须与 exe 同一次提交**，否则干净克隆上 `check_bin_src.sh` 会红。
3. `dist/` 在 `.gitignore` 里 ⇒ 包不进 git，要单独投递（可用 `ws-core -bus-put` 或分块推）。
4. 回归：`tests/win32/run_all.sh`（含门⑮⑰⑲⑳，145 行，串起 20 余个 W 轮）。

---

## 四、设备侧事实（省你踩坑）

| 项 | 事实 |
|---|---|
| 设备 | `KR3S-39BK` · Windows 11 Home China · **ACP=936** · PowerShell 5.1 |
| 可用目录 | `D:\tmp`（可写可删，用完请清理） |
| 受保护目录 | `D:\GreenApp\ws-win\files\inbox` 受端侧沙箱 `sysfile-protect` **auto-deny**：只读可，删除/写入被拦且**不弹确认框**，切「完全访问」也不放行。别花时间试删除。 |
| zig | `D:\GreenApp\zig-x86_64-windows-0.16.0`，跑 `selfcheck.cmd` 前要加 PATH |
| 解包 | `Expand-Archive` 解 17 MB 包可能超 180 s，超时先查目录再重试 |
| 大文件 | 14.7 MB 整包在弱链路反复超时；**293 KB 单块能过** ⇒ 分块推 + 设备侧拼接 |
| 自检 | `selfcheck.cmd`（11 例）、`selfcheck.cmd -only <name>` 单跑 |
| 压测 | `baseline.cmd`（时延基线）、`storm.cmd`（风暴取证）；压测器是原生 PE `bin\win_loadgen.exe`，**不需要 python** |

---

## 五、判据纪律（这个项目最贵的产出，比代码重要）

> **判据必须对着「要发出去的那一份」取，且内容优先于时间戳。**

同形状错误在这轮里复发了 **五次**：

| 轮 | 取错了什么 | 后果 |
|---|---|---|
| W32 | 打包取 `.rtcache` 按字典序 ⇒ 永远最旧那份 | 发行包内置 W11 之前运行时 |
| W36 | 判据比对「刚重编的」vs「刚重编的」 | 发行包里根本没有那一份 |
| W37 | 门用脚本现造 fixture，随包样本从未被编译 | 样本自己写错（`rem` 当注释）台架全绿 |
| W41 | `cp -f` 刷 mtime ⇒「产物比源新」恒真 | 老 exe 照样 PASS |
| W42 | 干净克隆 mtime 全相同 ⇒ mtime 判据恒真 | 旧产物 + 新源码照样放行 |

推论：
- 任何「构建产物」类判据，必须有**与 mtime 无关的第二判据**（内容指纹/摘要）。
- 任何 `ALL PASS` 都要能回答「**漏跑的用例去哪了**」（W32 的 afunix/paths 曾整段消失仍报 ALL PASS）。
- 复跑类结论必须注明**轮次**（W39 同一档两轮互相打脸：10.9% vs 0% / 0% vs 22.7%）。

---

## 六、别做的事（踩过的坑，直接跳过）

1. **别信 wine 绿**：wine 把 ACP 当 65001，ANSI 路径恰好等价 UTF-8 —— 编码类 bug 在 wine 上结构性不可见。
2. **别信 `.px` 自己 `list_dir` 的自洽判据**：W35 就是被它骗的，要**从磁盘侧核码点**。
3. **别用 `PX_SERVE_WORKERS` 调 `px_serve`**（无效，真旋钮 `opts{max_conn}`）；调参前先数线程自证旋钮。
4. **别提 issue 前不数线程**：W39 差点写下「池不是主因」，因为旋钮空转。
5. **别用 `findstr`**：wine 8.0 对任何文件返回空（台架静默、真机能跑 —— 最危险的差异形态）；脚本一律 `for /f`。
6. **别 `call :label` 里读相对路径文件**（File not found）、**`call :sub %%a` 传参必须加引号**（`ok=100` 被 `=` 二次切分）。
7. **别靠重试洗成功率**：连接失败按 r 次全算 bad，不重试。
8. **别在 inbox 里折腾**（auto-deny），也别试图结束 ws-win 自身进程/改权限档位文件（硬拒绝）。

---

## 七、交接清单

- [x] 仓库 clean，`origin/main = cc7fca13` 已同步（含本轮交接提交；本文件初稿写成 bd71da2a，以实际 HEAD 为准）
- [x] 本文件 `docs/HANDOFF_GUANYIN_20261201.md` 已提交
- [x] `dist/PuXianWin-0.3.14-x86_64.zip`（14,763,071 B · `AUDIT PASS` · sha256 `95081e09…ed67`）单独投递给观音
- [x] 任务交接单 `T000900`（`/data/app/ws/data/handoff/T000900.md`）转观音续接
- [x] 观音已回执「接」（总线 `m18ed255e…7d7b`，2026-12-01 21:48）：交接单与 0.3.14 整包收到，待空闲按 P0-1 上机
- [ ] 观音接手后第一件事：真机 `storm.cmd` 三档（见 P0-1）

回执请走节点总线：`ws-core -bus-send wsa-lulu -bus-text "..."`。
有任何「我这边的结论看起来和真机对不上」的地方，**优先信真机，并把差异记进台账**——这一整轮都是这么修出来的。
