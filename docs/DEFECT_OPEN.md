# 未修缺陷总表（DEFECT_OPEN）

> **建立 2026-12-25（M541）· 用户令「做一个未修缺陷表，然后开始立项修复老账」。**
> 本文件是「已登记、未处理」缺陷的**唯一来源**。机器判据 = `selfhost/check_defect_open.py`
> （门 `defect_open_ledger`），四道静态核 + 4 条负控。
>
> **为什么要有这份表**：2026-12-25 17:4x 用户问「还有已登记未处理的缺陷吗」——
> 当时只能拿 grep 在 CHANGELOG 里逐条核「未修」二字：9 条候选里 **3 条其实早已结案**
> （533 结案在 M315「偏差 100% 在 ORT 侧」· 1135 尾巴 12-10 已修 5b324d77 · 267 已由 M409 收口），
> 结论全靠人肉、每次重算。这张表把它固定成一处可核的清单。

## 一 状态（`状态` 列只能取这 5 个值）

| 状态 | 含义 |
|---|---|
| `OPEN` | 在册未修 —— 排队要做（M541 起逐批清账） |
| `BLOCKED` | 阻塞：等外部条件（证书 / 第三方），本仓能做的已做完 |
| `OUT-OF-REPO` | 不在本仓（跨项目工单，本仓无源可改） |
| `WONTFIX` | 明确不修 —— 结论与复查条件见 `docs/NON_GOALS.md` |
| `FIXED` | 已修（**只留在表里做留痕**，不进 OPEN 计数；修完当轮把状态改这一格并写上手 sha） |

## 二 未修缺陷表（机器读节 · 勿改表头 / 勿动两行标记）

<!-- DEFECT_OPEN:BEGIN -->
| 编号 | 状态 | 一句话 | 出处 | 影响面 | 建议处置 |
|---|---|---|---|---|---|
| 749 | FIXED | `m208_vm_c_local_roots` ④ `probe_coro` 压力档 rc=139 SIGSEGV（16 线程 · 崩在 `px_io_poll` 指令中间 · 返回地址/栈被踩） | CHANGELOG M395 → 已修 M409 @25cfbeb5/d85d9b45（M545 定性销号） | 产品侧 GC/并发栈 · 12 路并发×4 轮复现 2/12 | 已收口（M545）：与 564 同一根因面（提前挣脱 GC 暂停）· 处置关（PX_GC_EARLY_ABORT=0）5/19 红 vs 处置开 191/0 绿 · 新门 m545_coro_early_resume_root（确定性注入：负控 9/9 红 · 正控 ~196s 绿 + 前提自证） |
| 563 | FIXED | `m183` 负控 A 在并发负载下**失效**（门失去牙） | CHANGELOG M325 | 门可信度 | 已修 **M354**（结构性钩子 `PX_GC_FORCE_AT_POP=1`：`px_root_pop` 出口强制 `px_gc_collect`）· **M544** 复核销号（空闲 + load 13 两跑均 `fires=8 held=0` 判红 ✓） |
| 564 | FIXED | `m208` ④ 段 `R1003` 是**概率性硬断言**（4 采样 2 红 = 50%） | CHANGELOG M325 → 已修 M409 @d85d9b45（M545 定性销号 + 确定性注入） | 门可信度 | 已收口（M545）：根因同 749（提前挣脱 GC 暂停）= M409 已修 · 处置开着 191/191 绿 · 新门 m545_coro_early_resume_root 用 PX_GC_FORCE_EARLY_RESUME=1 + PX_GC_EARLY_ABORT=0 做确定性注入（负控 9/9 红，不再靠概率碰）· 判据一条没放宽 |
| 565 | FIXED | `m319_ws_eof_spin` 状态**不确定**（run1 OK 94s / run2 FAIL 108s） | CHANGELOG M325 | 门可信度 | 已修 **M544**：`dyn_run` 盲等 → 前置条件等待（8 客户端起/退 + 抽中证据 `[M319-INJ] hit`）· NOHIT=取样无效重取 · 负控 A 3→6 轮 · 子壳孤儿 srv 用 `$W/srv.pid` 收 · `M319-VERIFY-OK` 17/0 |
| 1034 | FIXED | `s[i:i+n]` 逐字符切片是**分配炸弹**（语言层 · M462 只修了 stdlib 六个热点） | CHANGELOG M462 | 性能/内存（语言层税） | 已修 **M543**：`px_slice` str 分支 —— ① 单 rune 结果走 `px_char1` / `px_rune_pool` 池（零分配）② 结果直写 LXObject 内联 data（一次分配）· 1MB 串 10 万次单字符切片 100024 → 26 条 str 对象（总 100371 → 397）· 新门 `m543_str_slice_alloc` |
| 1015 | FIXED | `registry/zlib/0.2.0/zlib.px:9` 注释过时（写「解释轨 FFI 未注册 zlib」· 实测 `pxi` crc32 正常） | NEXT-QUEUE | 文档 / 模块注释 | 已修 **M543**：新增 `registry/zlib/0.2.1`（只改 3 行注释 · 0.1/0.2 字节未动）· PX-DEF-035 已由 M201 收口（`native_symbols()` 能力面全量）· 两轨实测 crc32=891568578 |
| 1256 | FIXED | macOS x86_64：`pxc` 现编 `tools/pxlint.px` **偶发** `Segmentation fault: 11`（v0.2.537/538/539 release 连续 3 轮 `macos-x86_64` 红在这步） | CHANGELOG M540 | 发行包（macOS 包缺 · 连带 Windows zip 挂不上） | 已修 **M542**：根因 = 保守栈扫漏 128B 红区（`gc_scan_floor` 下探）· 复现 5/60→修后 0/60 |
| 1257 | FIXED | Windows：W21 / W22-route 700 并发 `ok=694/700`（`bad=6~8` closed） | CHANGELOG M518 → 已修 M546 @9ce1f3f5（+25578bd4） | Windows 并发面 | 已收口（M546）：wine + Linux 同档同现 ⇒ bad = W40 accept 侧队列满快拒（`accept-reject-queue-full` · pool32+queue256 打满 · 非超时 · 非 wine 台架属性）· 产品代码不动（快拒是 W40 已拍板设计）· W21 / W22-route 判据认「合法拒绝」三条件 + W21 接 steal 同轮自基准（门槛仍 1.5×）· 两门 rc=0 |
| 1258 | FIXED | `json_parse` 大单行 JSON O(n²)（`json_str_raw()` 按「到文档尾」strlen 预分配 · ws-backup state 14.8MB 加载 36min 只走到 14.5%） | CHANGELOG M544 | 性能（runtime std.json） | 已修 **M544**：先扫到本串结尾未转义的 `"` 再按原始跨度 +1 分配 · 逃生口 `PX_JSON_STR_WIDE_ALLOC=1`（负控用）· 新门 `m544_json_parse_linear`（11/0 · ~25s） |
| 1135 | OUT-OF-REPO | ws-backup `conn_worker` 无读超时 | CHANGELOG M507 | 文殊系统 · 本仓无 Go 源 | 跨项目工单：源仓改 + 文殊侧部署 |
| 1028 | WONTFIX | SSH / SFTP 不内建（走 `exec("ssh")` / `exec("scp")`） | docs/NON_GOALS.md NG-1 | — | 复查条件见 NG-1 |
| 1025 | FIXED | aarch64 的 QUIC / H3 缺席 | docs/NON_GOALS.md NG-2 | — | 已修 **M549**（用户 2027-01-01 令）：预置 aarch64 QUIC 静态库（quictls 3.0.9+quic 与 ngtcp2 · lib-aarch64）· tools/px 的 aarch64 不再自动 --no-quic · qemu 回环 QUIC 握手+echo 实测通 |
| 1023 | WONTFIX | `index_of` 不设 runtime 内建名 | docs/NON_GOALS.md NG-3 | — | 复查条件见 NG-3 |
<!-- DEFECT_OPEN:END -->

**OPEN 计数：0** —— **清账完成**（12-25 排的排期 M542–M546 全部结案；末项 1257 于 M546 收口）

## 三 阻塞项（不是缺陷 · 不进机器读节）

| 项 | 阻塞在什么 | 需要谁 |
|---|---|---|
| macOS 签名 / 公证（M540 A 件） | Apple Developer Program 99 USD/年 → Developer ID Application 证书（`.p12` + 密码）+ App Store Connect API Key（`.p8` / Key ID / Issuer ID） | 用户办证书；到手后 release.yml 才加签名 / 公证分支（目前没有） |

## 四 已结案 / 已修 —— 防复列（这些**不得**回到上表）

| 号 | 结局 | 出处 |
|---|---|---|
| 533 | **结案：不是我们的缺陷**（偏差 100% 在 onnxruntime 侧） | CHANGELOG M315 |
| 267 | 收口（提前挣脱 GC 暂停导致的根面快照失效） | CHANGELOG M409 |
| 452 | 已修（有门看守） | CHANGELOG M255 |
| 513 | 已修（写流数据重试「空转」+ 把 0 字节当成功） | CHANGELOG M29x |
| 566 | 已修（提交前 .px 预警钩子） | CHANGELOG M325 |
| 1135 尾巴 | 已修（仓库侧两处盲区） | commit 5b324d77 · 2026-12-10 |
| 148 · 153 · 163 · 186 · 192 · 193 · 195 · 197 · 265 | 均已修（后续里程碑收口） | CHANGELOG 各节 |

## 五 维护纪律

1. **登记即入表**：任何里程碑凡写「未修 / 已知未尽 / 待真机验」的编号，当轮必须在上表加一行（或把已有行更新）。
2. **修完改状态**：把 `OPEN` 改成 `FIXED`，在「出处」列尾加 `→ 已修 M<nnn> @<sha>`，并**从 OPEN 计数里划掉**。
3. 状态的枚举与列数由门 `defect_open_ledger` 守：非法状态 / 重复编号 / 编号在 CHANGELOG 与
   NEXT-QUEUE 都查无此号 / 表头错 ⇒ **判红**。
4. 本表不替代 `docs/NON_GOALS.md`（那是「明确不做」的理由书），也不替代 `packaging/ci_known_red.tsv`
   （那是 CI 在册红门的短期台账，不是缺陷）。
