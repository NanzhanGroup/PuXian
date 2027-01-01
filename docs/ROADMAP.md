# PuXian 路线图（ROADMAP）

> 定位：PuXian 主线公开路线图。展示已实现能力与规划方向，保持单一事实源。
> 原则：每个里程碑完成后，更新本文档 + `CHANGELOG.md`，一次 commit 推送。
> ⚠️ **现状如实说明**：本文件的「能力基线 / 验证体系」于 **M550（2027-01-01）校订**（数字均为当时值，可复核）；
> 「已完成主线」表**逐条维护至 M183**，其后的里程碑记录在 `CHANGELOG.md`（根 `README.md` 有按波次归并的年表）。

## 一、能力基线

| 能力 | 状态 |
|---|---|
| 语言自举 | ✅ 编译器由 PuXian 自身编写：**C 轨**（A.c == B.c == B2.c 逐字节一致）+ **BC 轨**（`compiler.bc.dump` **52,948 行**逐字节对拍；C 轨基准 `golden/compiler.c` **24,836 行**）双证明；15 件静态 ELF（+ `bootstrap/win32` 9 件 Windows 工具）带**源码链指纹门**（`rebake_bin.sh --check-all`，`PXSRC-…`/`PXRT-…`） |
| 工具链 | ✅ `tools/px`（build/run/lex/parse/fmt/lint/doc/test/bench/lsp/mcp/refs）+ `bootstrap/` 15 件自举二进制，零外部语言依赖（`pxc` 为兼容别名） |
| 三轨执行 | ✅ tree-walking 解释轨 + **VM 字节码轨（`px build` 默认）** + C 文本轨（`--c`），**三轨行为一致**：diffcheck 六路 + 逐里程碑专属门逐字节对拍 |
| 类型系统 | ✅ Result/Option（`?`/`!`）、不可变（E3002）、空安全（E3003）、定义级泛型 |
| 语义一致性 | ✅ **M159 起持续收口（至 M550）**：求值顺序 = 词法左→右 · 迭代期间改容器 ⇒ `R1003`（长度快照）· 解包严格 · 字典键严格（构造位置 ⇒ `R1002`）· `sorted` 值比较 + 稳定 · 闭包按引用 / 生成器按值快照 · 帧内绑定「未初始化即读」⇒ `R1001` · 真值性表 · 索引/切片族 · 运算符 × 类型全量矩阵（详见 spec §17 与 `docs/ERROR_CODES.md`） |
| 多架构 | ✅ x86_64 / aarch64 / armv7 / riscv64 四档（CI 矩阵）；**aarch64 官方通道**（M159：`native_bootstrap.sh` gcc-only 自举 + 自证 · CI `native-arm64` 真机 job · Release 并列资产）；**aarch64 自 M549 起默认带 QUIC/H3**（与 x86_64 同档）；**macOS 版 2026-12-31 起暂停**（发布与 CI，见 `docs/PORTING_MACOS.md`） |
| 回归体系 | ✅ **全量门 434 门**（单一注册源 `selfhost/gates.registry.sh` + 运行器 `run_gates.sh`；**六机联跑**：先四十四门 preflight ⇒ 再全量门）+ capability + 双轨自举证明 + **每里程碑专属门（三轨一致 + 负控各自独立判红）** |
| **判据基础设施** | ✅ **98 个结构守卫**（`selfhost/check_*`：82 个 `.sh` + 16 个 `.py`门注册一致性 ⇄ CI 双向 · 路径卫生 · 负控**打桩锚点在位** · 判据串**在场** · 门前提自证 · 嵌套密钥 · native 名册/覆盖面 · 锁内可失败分配 · 包架构卫生 · 二进制可移植性 · 门间 `/tmp` 隔离 · 孤儿门 …）+ **编排链入仓**（`packaging/chain/`：全量门裁决器 + 通用观察器） |
| WebServer | ✅ HTTP/1.1/2/3、HTTPS、WebSocket、SSE、路由/中间件/限流/日志/vhost/SNI/S3 |
| HTTP/3 | ✅ QUIC 传输 → HTTP/3 语义 → QPACK（Huffman/静态表/动态表/SETTINGS/多路复用/解码器流 ack）→ **px_serve 三栈合一（M53）+ aioquic 外部互操作** → **生产化（M54：1-RTT resumption / 0-RTT early data / 连接迁移 / BLOCKED_STREAMS）** |
| 边缘设备层 | ✅ M57：fd 原语（`open`/`close`/`ioctl`/`os_errno`，ioctl arg 三形态 int/bytes 就地 buffer）+ `read`/`write` 数据通道 + **mmap/munmap 活映射**（MAP_SHARED 帧缓冲/共享内存直访，GC 自动 munmap）+ GPIO/I2C 示例 + **aarch64 交叉编译**（+ qemu 验证）——Linux 边缘设备层（树莓派/网关/盒子）单静态二进制 |
| 生态 | 仓库外私有生产应用（dogfood）+ **382 个示例目录 / 120 个单文件 `.px`**（docs/ECOSYSTEM.md 能力导航）+ **AI 速查包**（PUXIAN_CHEATSHEET，**native 440 项**单一事实源 `docs/native_index.json`）+ **28 个标准库**（其中 14 个公开库）+ **registry 195 个包 / 338 个版本目录**（13 官方 + **182 第三方**来自 `registry-px` · Apache-2.0 · **316 个上游用例 × 双轨**回归）· pxpkg（init/add/install/list/remove）· `px.pkg.lock` 可复现（**`pxpkg sync` 见 §三 已立项**） |

## 二、已完成主线（里程碑记录，详见 CHANGELOG.md）

> ⚠️ **本表逐条维护至 M183 为止**（更早 M0–M40 / M-B / M41–M67 为压缩行）。
> **M184 之后的 100 个里程碑**（生态引入 → 逐值/逐型全量度量 → 判据基础设施）见
> `CHANGELOG.md` 逐节，或根 `README.md` §里程碑 的「主线年表」（按波次归并）。

| 里程碑 | 主题 |
|---|---|
| M0–M40 | 语言内核 / 标准库 / AI 工具链 / LSP/MCP / GC / 加密 / 网络 / WebServer 生产化 / HTTP2 / Result 错误处理 / 字符串插值（首版实现，已归档） |
| M-B1→M-B9 | 自举：能力门禁 + Mini 子集 + 对拍框架 → lexer/parser/value/codegen/interp 逐组件 PuXian 重写 → 自举证明 → Rust 退役 → CI |
| M41 | 类型系统欠账清零：edition / 不可变 / 空安全 / 泛型 |
| M42 | 显式 C 库 import（FFI 平台杠杆）：`import "c/xxx"` + `extern def`，双模式统一走 C 桥 |
| M43 | 文件即路由（PHP 式框架形态）：routegen 构建期生成路由注册 |
| M44 | 语言糖：简化枚举（`type X const (...)`）+ 列表追加简写（`<-`） |
| M45 | registry 版本化：semver 库 + `tools/pxpkg` + px.pkg.lock 可复现构建 |
| M46 | HTTP/3 应用验证：QUIC 传输级 API（ngtcp2 + quictls 静态编译，回环端到端） |
| M47 | HTTP/3 语义层：QPACK（无动态表 codec）+ HEADERS/DATA 帧 + 请求/响应对拍 |
| M48 | QPACK 完整 codec：RFC Huffman + 静态表 99 项索引压缩 |
| M49 | QPACK 动态表 + SETTINGS 控制帧（RFC 9204/9114 连接级完整化） |
| M50 | HTTP/3 多路复用：QUIC 多双向流并发请求/响应（per-stream 缓冲） |
| M51 | QPACK 会话接入线上：控制/编码器/解码器三单向流 + SETTINGS 协商 |
| M52 | QPACK 解码器流 ack 线上化（RFC 9204 §4.4 闭环 + 编码表驱逐安全化） |
| M53 | HTTP/3 三栈合一 WebServer：`px_serve` opts.http3（HTTP/1.1+HTTP/2+HTTP/3 共用公共 HTTP 管道）+ Alt-Svc 通告 + **aioquic 外部互操作打通** + pxi 重建解释同能力 |
| M54 | **HTTP/3 生产化**：TLS 1.3 会话恢复（1-RTT resumption）+ **0-RTT early data**（含收包路由 DCID 修复、H3 静态表子集）+ 连接迁移（client 换源 + server path 跟随 + PATH_CHALLENGE）+ BLOCKED_STREAMS 流上限协商（-206 阻塞 / MAX_STREAMS 放行）；语言 API 12 项；S5 全量回归（pxi 重建 + capability 双模式 + diffcheck + 自举 + 14 项端到端） |
| M57 | **边缘设备层支持（Linux 用户态）**：fd 原语 `open`/`close`/`ioctl`/`os_errno`（ioctl arg 三形态：int 直传 / bytes·str 就地 in/out buffer，`_IOR` 内核直接填充）+ fd 数据通道 `read`/`write` + **mmap 活映射** `mmap`/`munmap`/`mem_write`（MAP_SHARED，GC 自动 munmap）+ GPIO/I2C 示例 + 真内核替身验证（lo ifreq/PTY）+ **aarch64 交叉编译 + qemu 验证 + `--no-quic` 裁剪** + pxi 重建解释同能力（capability 双模式 253 PASS + diffcheck + 自举证明）；裸机 MCU 明确不做，通用动态 FFI（dlsym）等真需求再上 |

| M58 | **首个 dogfood 真实应用：pxhwmond 硬件健康守护 daemon**（examples/m58_hwmond）：多文件 import 工程（每文件 <500 行）+ M57 fd 通道采 /proc（CPU 差值/内存/负载/uptime/net + 温度条件降级）+ **mmap MAP_SHARED 活映射 IPC**（快照区 + 控制区，外部 dump 活读 / 命令通道双向可见）+ 手写最小 HTTP 状态页（/healthz JSON + / HTML + 404，显式响应头自验 M57-S7）+ run.sh 崩溃自愈 + 阈值告警/webhook dry-run + aarch64 交叉 qemu 验证；dogfood 暴露语言欠账 8 项（http_post 失败即 panic 最优先，MINI_SUBSET §十三） |

| M59 | **数学与随机补齐（游戏/边缘两条线公共地基）**：C libm 内置 14 函数 + 2 常量——`sin`/`cos`/`tan`/`atan2(y,x)`（弧度）+ `floor`/`ceil`/`round`（返回 float，与 sqrt 一致）+ `log`/`log10`/`exp` + `random`/`random_int`/`random_seed`（splitmix64 确定性、跨平台可复现）+ `pi`/`e` 全精度常量；域错误 NaN/inf 透传不终止、参数错误终止（编程契约）；pxi 解释器白名单 +15 双模式同步（含补平 sqrt 不对称）+ `bootstrap/pxi` 重建；编译/解释/qemu-aarch64 三态断言 + splitmix 序列 x86==aarch64（examples/m59_math + verify_s1~s4） |
| M60 | **边缘设备深化（树莓派线，收敛 GAP §三 #1–#5）**：5 个 C 小内置——`sleep_us`/`now_us`（CLOCK_MONOTONIC 微秒）/`fcntl`/`tty_config`（串口 termios raw+波特率）/`fd_wait`（内部 poll 暴露，GPIO 边沿/多 fd 等待）+ 第 4 个 stdlib **`std.edge`**（GPIO V2 line 请求/读写/边沿事件、I2C 寄存器、serial_open、PWM sysfs，纯语言零新 C）+ 示例（m60_serial_pty **x86 实跑 PTY 真内核串口 loopback** / m60_gpio·i2c·pwm 真板段 SKIP 通道）+ GPIO V2 592B 布局 C offsetof 单测；pxi 白名单 +5 双模式同步 + bootstrap/pxi 重建 + aarch64 交叉 qemu 三态一致（examples/m60_dev + examples/m60_*.px） |
| M61 | **外部库 FFI proof（zlib）+ 纯语言 2D 游戏内圈（无真板期，游戏线 0→1 地基）**：A = 外部系统库绑定全链路——zlib 1.3.1 源码自编两版静态 .a 入库（runtime/third_party/zlib/{lib,lib-aarch64}，tools/build_zlib.sh）+ pxc `--zlib-lib` 自动架构探测 + 薄胶水 runtime_zlib.c（`zlib_crc32`/`zlib_compress`[uLongf* 长度指针]/`zlib_uncompress`[inflate 渐进扩容]，纯语言 CRC32 查表互证 + nm 实证符号 + aarch64 qemu 输出 diff 一致）；B = 第 5/6 个 stdlib **`std.gfx`**（Bresenham/中点圆/blit/5x7 字形 text，画布 list[int] 0xRRGGBB）**`std.png`**（纯语言 PNG stored 编码器：CRC32+ADLER+zlib stored block，零 FFI）+ demo（**Mandelbrot 640x480** / 合成场景 / **raw 终端可玩贪吃蛇** dogfood M60 设备组）+ **FFI 压缩 PNG 联动**（zlib_compress 出 IDAT，python 独立解码全验）+ pxi 重建（zlib extern 双模式一致）+ gfx 整数路径 PNG 跨架构 sha256 一致；图片落盘（QQ 富媒体通道暂拒）；SDL2/raylib 真窗口结论留档（无屏不实装） |
| M62 | **语言面欠账修复 L1–L7**（MINI_SUBSET §十三；该轮计划文档从未入库，见 CHANGELOG.md M62 节）：L1 浮点打印 `.0` 对齐 + L5 codegen 块作用域 hoist（if/for/while 内变量提升，B.c 全量同步）+ L6 split 保留空段回归 + L7 pxi bytes 族白名单补齐（+14 双模式同步）+ L2/L3/L4 不改语义留档 |
| M63 | **语言面欠账修复 L8–L11**（docs/archive/M63_PLAN.md）：L8 pxi 网络真实 API 白名单（http/s3 + Result 透传，双模式一致）+ L9 float→str 最短 roundtrip 全精度（fmt_num 定点/科学舒适区）+ L10 编译期浮点字面量全精度（自举重建内嵌）+ L11 bootstrap/pxc --version |
| M64 | **工具链自举恢复**（fmt/lint/test/bench/doc，docs/archive/M64_PLAN.md）：keep-lexer 底座（fmtlexer.px 保留行结构，不碰 pxlexer）→ `pxc fmt`（确定性格式化/幂等）→ `pxc lint`（L001–L008 AST 驱动）→ fmt 全仓收敛（selfhost+tools+stdlib 净 -318 行，B.c==golden 逐字节 + capability 253 PASS）→ `pxc doc/test/bench`（## 注释→Markdown / 顶层 test_xxx 子进程编排 / N×R 计时）+ 收尾欠债清理（CI 质量门、stdlib 收敛、QUIC/H3 内建白名单、TypeConst 收集、L007 noqa） |
| M65 | **LSP / MCP 自举**（spec §12 收官 + §12.1 AI agent 协议，docs/archive/M65_PLAN.md）：jsonrpc_core.px JSON-RPC/Content-Length 底座（粘包/半包自测）+ runtime `os_spawn_capture`（唯一补丁，LSP 诊断与 MCP 工具子进程化共用）→ `pxc lsp`（生命周期/文档同步/publishDiagnostics 子进程 pxcheck 深度诊断 + completion/definition/hover，lsp_core 符号层）→ `pxc mcp`（tools/list 8 工具 + tools/call 崩溃隔离）→ spec §12 8 工具全自举勾选全绿 |
| M66 | **自举 wsAgent runtime 原语补全 + stdlib 收编**（qg-issue 01–06 全量合入，docs/archive/M66_PLAN.md）：L0 11 项 native —— unix_connect（AF_UNIX 裸连接）+ os 五件套（os_exec 进程替换 / os_rename 原子覆盖 / os_remove_all 递归删防删根 / os_random_hex / os_file_sha256）+ os_capture（双管道分离捕获，G6 which 用法覆盖）+ os_popen（双向管道）+ os_kill group 组杀 + write_file/append_file mode + zip_unpack 密码（zipcrypto + WinZip AES-256），pxi 白名单三处同步重建 → L1 收编第 7/8/9 个标准库：std.yaml（YAML 子集）/ std.pxml（PXML 规范进 docs/PXML.md，dogfood 闭环）/ std.lunar（1900-2100 公农历互转，农历生日卖点，ws-todo lunar:M-D 落点）→ spec §8.20 + ROADMAP/README/CI 生态收口 |
| M67 | **多架构一等支持：aarch64 交叉 + GC 架构抽象 + armv7/riscv64**（qg-issue 07 两阶段，docs/archive/M67_PLAN.md）：阶段一 aarch64 一等（README 中英「交叉编译」章节 + CI aarch64 job + examples/m67_aarch64 hello/http/sqlite 三用例 qemu 全绿）→ 阶段二 runtime GC 架构抽象（3 处架构 #if 迁出为 `runtime/arch.h` 统一接口 arch_read_sp/arch_scan_registers/arch_uc_sp + 分架构头 x86_64/aarch64 原样迁出 + 新增 **armv7(armhf)/riscv64** mcontext，GC 主逻辑不再见 #if）+ `pxc` riscv64 自动 -no-pie + zlib 探测三架构 + `cross_multiarch.sh`（--arch 三件套现编，cross_aarch64 薄包装）→ CI **四档矩阵**（x86_64 native 含 gc_stress 并发 GC 压力 + aarch64/armv7/riscv64 qemu 各 hello/http/sqlite）→ 真机侧 qemu-user 并发 GC 限制留档 |
| M68 | **pxi 一致性收官：解释器 native 可达性根治**（docs/archive/M68_PLAN.md）：根因 = 编译产物默认可达 runtime `px_set_global` 全局 native 281，pxi 只认 interp.px 白名单 129 → 差集 155（sqlite/aes/rsa/xml/zip/tcp/udp/ws/sse/cron/session/bus/http_serve/os_pid/now_ms…）pxi 裸脚本 R1001 → 根治 = C 侧 `ffi_call` **双表兜底**（ffi 注册表 → 新增 `px_global_native()` 全局 PX_NATIVE 单源）+ pxi `i_eval_call` env 未命中自动回退 + 未注册返回可辨 Err（typo 仍 R1001）→ **零 extern def 裸脚本 pxi 与编译产物一致**（t_native 19/19、capability 253 双模式逐字节一致、diffcheck --all 全绿、m66 stdlib verify 双模式 PASS）→ spec §9.3 / MINI_SUBSET §十三.0 / README 已知限制收敛 |
| M69 | **生态启动：资产化 + AI 速查 + registry 拉取闭环**（docs/archive/M69_PLAN.md）：S1 生态资产化 —— docs/ECOSYSTEM.md（9 库一览/119 dogfood 能力导航/消费路径）+ tools/gen_ecosystem.px 机器索引 + CI 防漂移；修复 stdlib collections.group_by 历史 bug（{} 字面量 = null + 无 d[k]=v）；S2 AI 速查包 docs/PUXIAN_CHEATSHEET.md + tools/gen_native_table.sh（runtime 注册表 281 全量单一事实源）+ AI 自测 3/3；S3 registry 拉取闭环 —— registry/ 9 官库 0.1.0 随库入库 + pxpkg fetch→import 双模式端到端（examples/m69_registry verify 11 断言）+ spec §8.6.3；S4 写库评估 docs/ECOSYSTEM_GAPS.md（缺口 G1-G4 入档，修复拆 M70 候选 A/B）；S5 全链回归（capability 253 双模式逐字节一致 + diffcheck --all 全绿）+ tag v0.1.0-m69 自动发布 |
| M70 | **语言缺口修复：表达式跨行 + 模块顶层状态**（docs/archive/M70_PLAN.md）：S1 parser 括号上下文换行容忍（新增 skip_expr_ws —— 多行 list/dict/调用参数（含尾部逗号）/元组/索引切片/推导全支持，brace_looks_like_dict 跨行 dict 判定修正；**不动 lexer token 流 → 现有 golden 零漂移**；s15_multiline + cases_bad b11/b12）→ S2 fmt 多行验证收口（fmt_core token 流架构**零代码改动**天然支持 + verify_fmt_multiline.sh 全过）→ S3 模块顶层状态（cg_module 导出非 Const 顶层 VarDecl —— import 合并模块级状态槽 + 主程序顶层 VarDecl 初始化注册 px_set_global，双模式共用 cg_resolve_modules 一处修复；v04_module_state 9 断言双模式 + 自举证明 B.c==A.c）→ S4 全能力重建 bootstrap 链（pxi/pxc/pxpar 带 quic，与 M68/M69 发布物对齐）+ 全链回归（capability 253 双模式逐字节一致 + diffcheck --all/--errors 全绿 + stdlib/m62-m64/m69_registry/m70 verify + fmt/lint 0 错）→ S5 文档收口（spec §4.1 表达式跨行规则 / §5.1 顶层 let·var 全局状态槽语义 / §8.4 import 导出边界 + MINI_SUBSET §四·八·九·十三 + ECOSYSTEM_GAPS G1/G2 标记已修 + CHEATSHEET + README(.en) 里程碑行）→ S6 tag v0.1.0-m70 自动发布 + 产物二次冒烟 + 本机留档 + 发布指引更新 |
| M71 | **build 管线现代化 + AI 交付一条龙**（docs/archive/M71_PLAN.md）：S1 `pxc build` runtime 预编译 `.o` 增量缓存（等价 Go build cache —— key=runtime源×cc×no_quic，命中只编 base.c+链接：二次 build quic 14.7s→0.94s / no-quic 11.6s→0.41s；改源/换cc/切quic 自动重建）→ S2 `pxc build --target <arch>` 高层交叉开关（自动折叠 cc/mbedtls-lib/sqlite-obj/zlib-lib/--no-quic + riscv64 -no-pie；显式 flag 优先）→ S3 **MCP 第 9 工具 `build`**（pxmcp spawn tools/pxc —— file/code/target/no_quic 返回产物路径；cmd_mcp 注入 PX_PXC → **写→验→交付一条龙闭环**；m65 verify 8→9 + m71_mcp_build 全绿）→ S4 分发安装（Release 资产附 `sha256sums.txt`（make_release 生成 + release.yml 上传）+ `tools/install.sh` 一键安装：--prefix/PX_PREFIX/root→/usr/local、sha256 强校验失败中止、aarch64 提示 --target 交叉；`tools/pxc` argv0 自发现（readlink 软链→真实包根）+ PX_STDLIB 自动注入 → **安装后任意目录免环境变量**；实测 /tmp/pxinst + 软链含 stdlib 程序运行 OK）→ S5 文档收口（ECOSYSTEM_GAPS F4 归因更正：慢的是 pxi 解释器非语言 —— **pxc build 编译版扫 13578 行 runtime.c 仅 0.055s（≈ grep 14×）**，工具选型更正为：重文本/大文件编译版毫秒级可胜任，真重负载走 pxc build 产物） |
| M72 | **AI 调试回路 + runtime bytes 增强**（docs/archive/M72_PLAN.md，qg-issue 9/10/13-R1 一批 runtime）：S1 print 即时可见（Issue 9 —— `bi_print` 行尾 fflush：print/println 管道/journald 下逐行实时，现有 .px 零改码；新原生 `flush()`/`print_err()`（stderr 出口）；native 281→283）→ S2 编译产物运行时错误源行号（Issue 10 D1 —— cg_stmt 每语句插 `px_srcline` + 函数入口 `px_srcfunc`：`运行时错误 [函数 行N]: msg`；pxi 路径本就带行号）→ S3 spawn 协程错误隔离 + 崩溃现场（Issue 10 D2 —— px_error setjmp/longjmp：协程内错误打印现场后安全退线程宿主继续；`PX_SPAWN_ISOLATE=0` 回退 exit 向后兼容）→ S4 runtime bytes native（Issue 13 R1 —— GAP-BIN-1 `aes_gcm_encrypt_bytes/decrypt_bytes` + CBC bytes 版：去 utf8/NUL 限制、GCM 输出 密文||tag 原始 bytes 与 Go 互通；GAP-BIN-2 `http_request` body 收 str|bytes 长度感知 + body 独立发送；native 283→287；实测 577KB 二进制 roundtrip + HTTP 上传 sha256 一致）→ S5 重建链 + 回归收口（golden/compiler.c + codegen golden 重生成、自举证明、diffcheck、Issue 9/10 归档 done、Issue 13 R1 ✅ R2→M73） |
| M82 | **unix socket HTTP 服务端 native `http_serve_unix`**（qg-issue 15，GAP-SRV-1，A1 新原生形态）：补全 AF_UNIX **服务端**半侧（http_unix/unix_connect 是客户端）——ws-approve serve .px 化前置缺口（token-cache fail-closed 直连 unix socket HTTP）；L0 runtime 新原生复用 http_conn_worker 同管道，差异点 = 自动 unlink 残留 sock + chmod 0600 + accept 错误容忍；worker remote 判族兼容（AF_UNIX → "unix"，TCP 不变）；native 287→288；examples/m82_http_serve_unix verify 8 项全绿（进程内 http_unix 自检 + curl --unix-socket + TCP 同 handler 双跑）；spec §8.22 |
| M83–M103 | **服务端 / 网络 / VM / 并发深化主线 + qg-issue 29/30 能力收官**（2026-08-24→09-11 连续 20 里程碑；逐一细节见 CHANGELOG.md 与 docs/M8X·M9X_PLAN.md，本行合并概括防表断裂）：M83 SSE 同端口流式（Issue 19）+ M84 DNS + M85/M86 px 裁剪与命令正名（Issue 24/25）→ M88 runtime 并发演进（A 线程池止血 → B 服务端事件驱动 epoll 空闲照看 → C 档协程立项，Issue 27）→ **M89 显式帧字节码 VM**（compiler.px 自举 bc_emit + runtime/vm.c 单一执行引擎 + 并发 GC 根面 + vm_ab 38 例对拍，tag v0.2.0-m89）→ M90 F1 bc_emit 默认参数 + F3 http_serve 长压修复 → **M91 默认轨切 VM**（px build 默认 = BCModule 镜像，C 轨退 --c 逃生舱）→ **M92 精确 GC 终极项**（precise 根 = 全局 + VM 帧槽 + 登记根栈，退役整栈保守扫描，tag v0.2.0-m92）→ **M93 帧协程 M:N**（px_spawn VM 函数 → 用户态帧协程 + worker 池 + chan/mutex/rwlock/sleep 阻塞让出，tag v0.2.0-m93）→ **M94 协程调度完备性**（D8 二期-A：抢占时间片 PX_CORO_QUANTUM_US + 定时器并入调度循环退役 timer 线程 + 逃生舱边界决策，tag v0.2.0-m94；D8 二期 ①② 网络 IO / handler 协程化编排 M95/M96）；→ **M95 服务端 handler 协程化**（D8-②：http_serve/http_serve_unix 活跃请求 handler → 帧协程，VM handler 完成回调投回续处理，fserve worker 释放，长业务占协程不占线程；pending 表独立锁修 GC STW 死锁，tag v0.2.0-m95）→ **M96 客户端网络 IO 协程化**（D8-①：C 层阻塞客户端网络 native 外包执行器 offload —— http_get/post/unix + s3_* + ws_* + tcp/udp + dns 慢上游在协程内不卡 worker（M95 handler 协程化后的真实死角），外包线程池 + 登记等待让出 + 完成唤醒取结果，语义零变；S4 顺带修 M93 潜伏并发 print 行交错缺陷（g_print_mu 整行原子锁），tag v0.2.0-m96）→ **M97 连接复用生命周期修复**（qg-issue 31/32：客户端 h_exchange 协议感知 keep_alive（HTTP/1.0 死连接不回池）+ 池死连接复用失败自动新建重发（奇偶失败根治）；服务端 px_send_all 非阻塞全量写 + 响应全量入内核才交还 IDLE（http_serve_unix 长连大响应截断/悬挂根治，token-cache fail-closed 误报闭合）；原 M97 px_serve route/vhost handler 协程化**顺延 M98**（M95_S5_PLAN.md 保持有效），tag v0.2.0-m97）→ **M98 px_serve route/vhost handler 协程化**（D8-② 收官：px_serve g_pool 每连接常驻线程 → 连接堆化注册表（PxPend fd→堆 PxConn，TLS 会话/读缓冲跨 worker 存活）+ px_http_dispatch async 拆段内核（route/vhost VM handler 命中 → 登记挂起 + px_coro_spawn_ex 帧协程让出 + 完成回调投回 g_pool，段2 normalize/respond/日志续处理）+ px_route_respond/px_vhost_respond 公共段2（async/sync 响应逐字节一致）+ vhost null 回退续管道（skip_pre 重入不重复 CORS/限流/vhost）+ 挂起 req/resp GC 根（px_pxserve_pend_gc_mark）；长业务占协程不占线程，慢 handler 不饿死快路径；H3/非 VM 同步路径零变化，tag v0.2.0-m98）→ **M99 px_serve 连接级事件化 IDLE**（D8-② 并发模型收尾：keep-alive 空闲连接交既有全局事件循环 px_evc/px_ev_loop 照看 —— 响应写完 + 无下一请求在途（在途判定含 TLS PxConn rbuf 缓冲残留 roff&lt;rlen，mbedtls 残留对 epoll 不可见防悬挂）→ 交 IDLE 释放 g_pool worker（fd 保持阻塞 + SO_RCVTIMEO，零 EAGAIN/TLS WANT），事件循环 detect 可读投回 g_pool 续读；FSERVE_KIND_PXSERVE 分派（可读/tick 15s 超时/断开 close 均走 px_pxpend_close 清 PxConn+TLS+inflight）；px_pxpend_close 前置 px_evc_detach 防 fd 复用串扰；px_pxserve_ev_close_all 优雅关闭清 IDLE 归零在途；max_conn=4 并发 40 keep-alive 全成功 0.01s（事件化前 36 悬挂）+ 40 空闲连接 0 占 worker（线程峰值 14≤20）+ TLS 空闲事件化（20 并发续请求 0.00s）+ 15s tick 超时回收，tag v0.2.0-m99；既有缺陷先于 M99（qg 二期）：px_serve 并发 TLS 握手 CertificateVerify 签名错/EOF）→ **M100 middleware 链协程化**（二期候选第 2 项，M98 遗留清单第 4 项闭环：px_serve route 命中后 middleware 链从 g_pool worker 内同步逐个 px_call → 链状态机 defer —— PxPend kind 扩 2（链 defer 运行中）/3（middleware 短路段2）+ mw 字段（mw_i/mw_n/mw_chain[32] 链快照/mw_handler/mw_params 入 GC 根跨协程保活）；px_pxserve_mw_defer 登记 + spawn 首段，px_serve_mw_done 逐段推进（null → 下一 middleware / 全 null → handler 段（kind 复位 0 = route handler 段2）/ 非 null → 短路段2 px_route_mw_short_respond，同步/异步短路文案逐字一致）；px_route_try_dispatch 分流（链非空且每段 middleware + handler 全 VM 且 async_ok → 链 defer 返回 2；含 C 闭包段 / 非 VM handler / async_ok=0 / 无协程内核 → 原同步链零变化）；middleware 内 chan/sleep 长业务占协程不占 g_pool worker（examples/m100 11P/0F：并发 20×/slow-mw middleware sleep600 wall=0.60s（同步占 2 worker 需 ~6s+）+ fast 30 不饿死 0.01s + 短路 401/403 + 多段链 null 推进 + keep-alive + 线程峰值 12≤20；px_serve 管道/协程内核 suites 26 套全绿），tag v0.2.0-m100）→ **M101 px_serve 并发 TLS 握手修复**（qg 二期候选 A，M99 记档缺陷清账：mbedtls 3.6.2 预编译库 MBEDTLS_THREADING_C 关（库内无锁）+ g_pool 多 worker 并发握手共享全局私钥/session cache → data race（examples/m101_s2 复现：RSA-TLS1.3 142/144 'invalid signature by the server certificate: crypto/rsa: verification error'（RSA CRT 签名写共享 ctx）+ RSA-TLS1.2 144 全 EOF + EC(P-256)-TLS1.3 140/144（4 EOF = cache 无锁竞争））；修复 = ①per-连接 RSA 私钥 clone（mbedtls 3.6.2 无 pk_copy → pk_info_from_type+pk_setup+mbedtls_rsa_copy 深拷贝独立 rsa ctx；px_sni_cb p_ctx→PxConn* 锁内 clone SNI key → c->own_pk/own_pk_sni，px_conn_close 释放）②session cache 加锁包装（自定义 get/set 包 g_srv_cache_mu 替代库函数直传）③全局握手串行锁 g_srv_hs_mu 包整个握手（clone+cache 锁后 RSA-TLS1.3 仍残余 ~1% MBEDTLS_ERR_ERROR_CORRUPTION_DETECTED(-110)+偶发堆损坏 = 并发特有（串行 300 次零失败）、TLS1.3 服务端深层共享无法枚举 → 串行锁根治；锁序 hs_mu→tls_mu 无死锁，keep-alive 连接握手仅一次不受影响；clone+cache 锁保留双保险）④px_conn_close 泄漏修复（释放条件 is_tls→owned && ssl，握手失败路径原泄漏 ssl/conf/drbg/entropy）；验证：三轮并发握手（RSA-TLS1.3/1.2、EC-TLS1.3）144×3 全 0 失败 + 独立 864 连发 0 失败 0 崩溃 + SNI 并发 30/30 + m99_s2 verify_tls 8P/0F + 回归 suites 全绿 + vm_ab 38P + diffcheck rc=0 + 双自举 + pxi/pxi_vm 重链，tag v0.2.0-m101）→ **M102 .px 子进程池协程化（语言层 px_exec offload）**（二期候选 B/C 侦察驱动：h2 handler 协程化关闭记录（最小 h2c 帧循环无 VM handler + M-B9b ALPN 固定 http/1.1）+ .px 子进程池成立 —— px_exec（bi_px_exec → px_pool_run 阻塞等常驻 px --worker 结果）纳入 M96 offload 名单，协程 ctx（route/vhost/middleware handler、spawn）内调 px_exec 自动外包执行线程池，worker 释放取下一协程；语言层 .px 慢执行占协程不占线程（examples/m102_s2 5P/0F：PX_CORO_WORKERS=1 单次 ≈500ms vs 3 并发 ≈505ms = 外包并行铁证）；URL 直达 .px 管道 defer 评估需 offload C 闭包执行器 + PxPend 扩展 ≈独立里程碑 → 记录二期；vm_ab 38P + diffcheck rc=0 + 双自举 + pxi/pxi_vm 重链，tag v0.2.0-m102）→ **M103 清歌 Issue 29/30 语言层缺口收官**（ws-ddns/api-server PuXian 化阻塞清零，qg-issue 29/30 归档 done：Issue 29 = dns_txt（手写 DNS UDP TXT 查询，getaddrinfo 只 A/AAAA、libc res_query musl/mingw 不可靠 → resolv.conf nameserver UDP wire QTYPE=16，无 TXT/NXDOMAIN 空 list 非报错，多段合并对齐 Go net.LookupTXT）+ ed25519_keygen（tweetnacl seed32 → sk64=seed||pub，PKCS8/SPKI RFC8410 与 Go x509 逐字节互通）；Issue 30 = std.yaml yaml_stringify（纯 .px 写回，parse 对称，Go yaml.v3 双向互认）+ 图片 img_decode/img_scale/img_encode_jpeg（stb_image v2.30 + stb_image_write v1.16 public domain，avatar「解码→≤512 等比→JPEG q70」解锁，--no-img 裁剪模块）；native 301→306；examples m103_s2a-d 全绿（dns_txt 9P+Go LookupTXT 对拍/keygen 14P+Go x509 字节互通/yaml 46P+Go yaml 双向/img 21P+Go image.Decode 验 px JPEG 合法）+ m66/m83_s3/m84_s3_dns 零回归 + vm_ab 38P + diffcheck rc=0 + 双自举 + pxi/pxi_vm 重链，tag v0.2.0-m103）→ **M104 VM 性能增强（真机实测 · 结论修正）**（D0 native 预研裁定路线 ①：不动语言语义/发射器/golden，只打运行时与工具链 —— **O3 类型特化快路径**（ADD/SUB/MUL/DIV/IDIV/MOD/EQ/NE/LT/LE/GT/GE/BITAND/BITOR/BITXOR/SHL/SHR/SHRU/NEG/BITNOT/NOT/JMPT/JMPF/INDEX 的 INT⊗INT 分支内联构造 LXValue，其余一律回落原 px_*）+ **O1/O2 源位置追踪线程局部镜像去重**（精确等价：runtime tracker 在 VM 轨仅由 vm.c 写 → 值变才跨 TU 调用）+ **O4** 帧槽指针提到局部 + **O7 LTO 构建档** `px build --lto` / `PX_BUILD_LTO=1`（全链 -flto + rtcache 键含 lto 位隔离，默认关）。**实测（CPU 时间 min）：VM 轨 while_sum 1.07x / fib26 1.10x / field_while 1.06x / loop_sum 1.02x / 真实负载 compiler_vm bc stdlib/yaml.px 1.04x（dump 逐字节一致）；C 轨 LTO 负载相关（while_sum 1.39x / fib26 0.88x）**。按计划 §六 判据（2/3 微基准 ≥1.25x）**未达成**：实验证伪「优化解释循环分派可得 1.2~1.5x」，印证 D0 判据「成本主体是动态值层而非分派层」——O5 内联缓存 / O6 计算跳转 / O8 超指令转**二期候选**（归因与优先级入档 docs/archive/M104_PLAN.md §七）；vm_ab 38P/0GAP/0F + diffcheck --all rc=0 + 双自举（C 轨 + BC 轨）+ pxi 9,622,128→9,626,368B / pxi_vm 9,455,952→9,460,200B 重链，tag v0.2.0-m104）→ **M105 运行时热点路径重构（S1 量化先行 · 真机累计 1.88~1.90x）**（承接 M104 §7.3 归因「真瓶颈在 runtime 侧名解析与锁路径」—— **S1 零侵入量化**（插桩件不入库）锁定真实负载 `compiler_vm bc stdlib/yaml.px`：动态指令 5,302,670 条（`GETG` 13.7%）· `strcmp` **262,956,746** 次**其中 95.0% 来自全局表线性扫描** · **平均每次 GETG 探测 331.6 项**（`g_len≈537`，扫过全表 62%）· `sigmask` 屏蔽对 **343~372ns/次 × 4,384,444**；**数据否决立项第一直觉**（字段/字典名解析缓存实测仅 ≈0.1s）→ **S2 全局表名解析 O(1)**（64 位名哈希开放寻址索引 `GHASH_CAP=2×GLOBAL_CAP`，`px_get_global`/`px_global_native`/`px_set_global`/`px_method` 四处线性扫描改哈希 + 1 次 strcmp 兜底；**锁语义/GC 根面/插入点唯一性/溢出与错误文案全不变**：真实负载 **5.080s→3.600s = 1.41x**，`strcmp` **−99.6%**，产物 dump 逐字节一致）→ **S3 GC 同步瘦身「软屏蔽 + 延迟暂停」**（临界区不再真屏蔽 `SIG_GC_STOP`，改置 TLS 标志 `g_gc_crit`；暂停信号处理器**首行**查标志即**延迟暂停**（立刻返回，交 executor 既有 200us 重发 + 5s 兜底）；**thread-local 层栈**保证 block/unblock 嵌套判定唯一（防「临界区内 spawn → 谓词翻转」）；谓词 `g_active_threads==0` 与 executor 发送闸门同判据 ⇒ 单线程下**可证明的空操作**；`pthread_atfork` 复位层栈；**真屏蔽分支原样保留 ⇒ 并发零行为变化**；实测 **3.69~3.94s→2.84~2.99s = 1.30~1.33x**，`pthread_sigmask` **4,384,444→0**，距「无任何保护」理论上限仅 **2.2%**；**对抗性验证**：/tmp 变体强制并发下也走软屏蔽 ⇒ 延迟暂停真被触发（deferred 0→2→24→26 / 0→10→95）且并发 GC 压测 **3/3 PASSED** 零崩零 UAF）；**M105 累计 5.35~5.40s→2.84~2.99s = 1.88~1.90x**（~1 天）；vm_ab 38P/0GAP/0F + diffcheck --all rc=0 + 双自举（C 轨 15060 行 + BC 轨 30581 行逐字节一致）+ pxi 9,626,368→9,626,960B（C 轨）/ pxi_vm 9,460,200→9,460,784B（VM 轨）重链 + 生态索引无漂移；S4 容器/字段写路径 mutex 粒度复评留二期（S3 已消 sigmask 一半，`mutex_lock` 2,932,655 次/负载仍在），tag v0.2.0-m105）→ **M106 字符串下标原语 O(n)→摊还 O(1)（qg-issue 33-A 语言层主修 · 真实负载 1.78~1.89x）**（Issue 33 用户可见现象是审批链路的 fail-closed 统一文案，根因**不在连接**（Issue 31/32）而在 **`s[i]`/`len(s)` 为 O(n)/次**：`px_index` 的 PX_STR 分支先全串扫一遍拿 rune 数、再从 byte0 走到第 i 个 rune ⇒ 逐字符扫字符串天然 O(n²)，ws-approve 纯 .px `json_valid`（`/check` 调两次）64KB 放大到 11.6s 越 fail-closed 阈值；**S1 量化先行**（零侵入采样剖析 `ITIMER_PROF` 500µs + `nm -n` 区间归因 + `/proc/<pid>/maps` 解析 libc + v2 调用者归因，插桩件不入库）：基线 **3080 样本中 `px_index` 独占 46.43%**，补丁后 **1663 样本中 `px_index` 0.06%**，且 `3080−1430=1650≈1663` ⇒ **差值恰好是这一项、零新热点**，采样计数比 1.85x 与计时实测互证；同一次量化顺带归因出补丁后第一大户（`xmalloc` 95%←`px_str_len`、`slab_reclaim_empty` 100%←`px_gc_collect` 对上 libc `munmap`/`mmap` 19.4%、`strace` 系统调用时间 mmap 53.94%/munmap 43.31%）= **M107 方向（字符串分配抖动 + GC 页回收风暴）**；**S2 实施**（`runtime/runtime.c` +70/−23、`runtime/runtime.h` +13/−1）：`LXObject.str` 加惰性 `rune_len` + `rune_offs`/`offs_cnt`（`PX_STR_OFFS_MIN=1024` 仅 ≥1KB 建表），接入 `px_index`/`px_len`/`px_slice`（覆盖 C 轨 `for i<px_len(x)` 与 VM 轨 `len`+`INDEX` 两种 `for ch in s` 形态），**语义红线 9 条**逐条对齐（`rune_len` 存原 `px_unicode_len_n` 结果**非**建表步数、偏移表同步进规则、`i ≥ 表步数` 回落原走查连越界读都保留、单字符判长/负索引/内嵌 NUL/M89-S3-C1 不变、str 不可变 ⇒ 无失效逻辑、缓存纯数据不扫 union 且 `LXValue` 尺寸不变 ⇒ 精确 GC 路径逐字不变、建表 `__atomic_*` 先数据后发布指针；实证无任何就地改写 `as.str.data[]`/`.len` 的站点）；实测静默态 4 组（同旗标同源仅 runtime 差异、逐项 md5 核验）**2.730~2.870s → 1.510~1.610s = 1.78~1.89x**，语言层微基准 64KB `s[i]` 逐字符扫 **4.740→0.030s（158x）**、`while i<len(s)` 形态 **8.250→0.040s（206x）**（修复前规模 ×2 耗时 ×4 = 标准 O(n²)，修复后平坦），等价性对拍 16 输入（ASCII/CJK/emoji/CRLF/6 类畸形 UTF-8/2KB 长畸形/NUL 头/NUL 中/混合，覆盖建表与回落两路径）+ 负索引 + 3 越界用例**逐字节一致**；vm_ab 38P/0GAP/0F + diffcheck --all rc=0 + m89_s3d 9P/0F + m93_s3 6P/0F + m96_s2 8P/0F + m103_s2d rc=0 + 双自举（C 轨 15060 行 + BC 轨 30581 行逐字节）+ pxi/pxi_vm 重链吸收 M106 runtime + 生态索引无漂移 + hello 四方一致；已知边界：`LXObject` +8B/串、偏移表 4B×字节且**暂无上限**（建议二期加 `PX_STR_OFFS_MAX`），tag v0.2.0-m106） |
| M107–M123 | **运行时内存/性能主线 + 真实模块 .px 化暴露缺陷清零**（细节见 CHANGELOG.md）：M107 VM 全局名稳定指针槽 + slab/页回收（真负载 5.6× / mmap+munmap −97.8%）、M108 服务端连接生命周期族（TLS 握手不再拖死整端口）、M109 响应头「白名单→拒绝名单」、M110 serve 分配 13.5× 放大根因、M111 解释器字符串下标去物化、**M112–M114 VM 轨（用户面默认轨）语义/FFI 收口 + 门判退出码 + 入库件重烘进 CI + 内置名册单一事实源**、M115 服务进程/环境原语补全、M116 静默错/致命错五条、M117 ws-install 三类缺陷、M123 `http_conn_alive`（对端断开感知） |
| M125–M148 | **runtime 内存安全三连 + 生产应用全 PuXian 化 + Go 保真族**：M125–M128（分配失败降为请求级 5xx · 信号处理器内错误不再带走进程 · 隔离点回卷锁审计 · 扩容分配移出临界区）+ **M129–M137 api-server / token-cache 全 PuXian 化**（语言侧缺陷 15–102 全修）+ M138–M148 Go 保真（正则 · `encoding/json` Indent/Compact/HTMLEscape 逐字节 · HTTP 客户端失败成因分类 + IPv6 · 大请求体 + chunked · 循环引用值比较/渲染/JSON · float64 位模式 + NaN · 定点小数文本 + `-0.0` · `/` 完全 IEEE-754 + Go `%v` 浮点文本） |
| M149–M158 | **服务化前提族 + ONNX + 解释轨桥**：M149 TCP「带超时 + 可辨别失败」族（token-cache L2 Redis 移植前提）· M150 摘要/密钥派生 + TLS 客户端族（PG 驱动前提）· M151 `tls_upgrade`（同 fd 升级 TLS）+ `tcp_send*` 认 bytes · M152 整图发射去平方级 + GC 字节盲区 · M153/M154 分配率两刀（字面量池化 · 编译器热路径）+ `join` 字节口径 · M155 含内嵌 NUL 的字符串 · **M156/M157 零依赖 ONNX**（解析面 → 张量 + 64 算子 + 拓扑执行器）· M158 解释轨函数值 → runtime native 桥（缺陷 114/161 根治） |
| M159 | **aarch64 官方通道**（第 45 轮）：`selfhost/native_bootstrap.sh`（只需 gcc 的原生/交叉自举 + **自证**）· `tools/px` 宿主架构自适应（`lib-<arch>` / 默认落 C 轨 / 自动 `--no-quic` / `--print-plan`）· CI 新增 **`native-arm64` 真机 job** · Release 并列资产 `puxian-bootstrap-aarch64-<tag>.tar.gz`；顺带修 `runtime_ed25519.c` 缺 `<stdio.h>`（Clang 系编不过） |
| **M160–M169** | **语义一致性收口主线（三轨同一真相）**——共同病灶：宿主语言留空 / 各家实现不同 ⇒ 三轨必然分叉。收口方式是**定一条可预测、可诊断、三轨可同的规则**，而非跟随某一家：<br>· **M160** 词法闭包 / 函数体内 `def` ⇒ 捕获**按引用**（缺陷 159/160）<br>· **M161** 生成器（GenExp）捕获 ⇒ **按值快照**（缺陷 163/164）<br>· **M162** `sorted` ⇒ **值比较 + 稳定排序**（缺陷 166/167）<br>· **M163** 字典构造位置非字符串键 ⇒ `R1002`（此前 VM/C 轨**静默丢数据**；缺陷 168/169/171）<br>· **M164** 迭代位置语义与用户索引分离（`d[int]` 一律 `R1002`；缺陷 170/174/175）<br>· **M165** **求值顺序 = 词法左→右**（C 标准未定义，此前 C 轨随 gcc 右→左；缺陷 178/179）<br>· **M166** 迭代期间修改容器 ⇒ `R1003`（进入循环时**长度快照**；缺陷 176）<br>· **M167** 解包统一：语句形式 `for a, b in xs` + `dict.items()`，形状不符 ⇒ `R1002`（缺陷 180/182）<br>· **M169** **模块体 / 闭包帧的「绑定归属」**：模块体（含嵌套块）绑定 = 模块级全局 · 帧捕获按引用 · 闭包体也是帧（hoist + 装箱）· 帧内声明式/赋值式绑定归属（缺陷 181/183/184）<br>规则细节见 spec §17 / `docs/DICT_STRICT_MIGRATION.md`；每里程碑配三轨逐字节一致门 + 负控 |
| **M170** | **运行期 GC 根面收口（用户报障驱动）**：precise GC 声明「不扫整条 C 栈」⇒ native 桥里只活在 C 局部的对象必须自己登记，而**没有任何门在看这件事**。收口：① 桥容器**紧跟创建登记**（sqlite/xml/onnx/rsa/h3/qpack）；② **隔离点 longjmp 野根** —— `px_error` 不展开 C 帧 ⇒ 被跳过的登记指向已释放对象、之后每轮 GC 都标记它（缺陷 188）⇒ 新增 `px_root_depth`/`px_root_restore`，5 个 setjmp 落点全接；③ native 建表期禁回收（缺陷 189）；④ QPACK 解码 `val` 未登记 ⇒ **值退化成名字**（缺陷 190）。**新检测器 `PX_GC_STRESS=1`（每次分配即 GC）**把「靠阈值凑巧发作」（报障那颗跑了 **16388 轮**）变成「必然发作」⇒ 可批量筛漏登记的桥。门 `examples/m170_gc_bridge_root/`：5 层正判据 + **4 道负控**（各自独立判红）；诚实边界：**未逐桥人工审计**，判据是「能跑到的语料全绿」 |
| **M183** | **根栈「交棒窗口」+ native 桥漏登记收口（第 61 轮）**：M170 立「容器创建后必须登记」、M182 补「登记要早于第一个跨分配窗口」之后，**登记本身还有一条缝** —— native 桥惯用法 `px_root_push(); PX_KEEP(x); …; px_root_pop(); return x;` 的**收帧**瞬间，返回值 `x` 既不在被调用方帧、也未进调用方帧，而 `px_root_pop()` 的出口（`gc_unblock_stop` → `gc_pause_if_requested`，M110-S2 协作式安全点）**恰是暂停点** ⇒ 并发 GC 在此暂停即可把它收走。收口：① **根栈收缩延迟**（`g_px_trunc_pending` —— 收缩推迟到调用方 `PX_KEEP`，且由本帧逻辑基钳制 ⇒ 窗口内物理根栈是超集，只多标不少标；峰值有界：实测 2，去掉即 121）⇒ **缺陷 197**（`bi_http_request` 的 `headers` 被回收后槽被 `px_dict()` 复用 ⇒ `d["headers"] = d` 自引用环 ⇒ 响应头静默丢，修前 1/6 → 修后 10/10）；② `bi_s3_list` 的 list 局部从未登记 ⇒ **缺陷 198**（写坏 slab 空闲链表，崩点远在服务端 worker；修前 3/3 SIGSEGV → 0/6）；③ `bi_px_exec` 的 `env`/`srv` 裸局部 ⇒ **缺陷 199**（新检测器筛出；修前 3/3 → 0/4）。**三个新检测器**：`PX_GC_UAFDET=1`（空闲链表 UAF · 带归属类型的响亮报错）· `PX_GC_LIVECHK=1`（读写已回收对象 · 抓「只读不写」型静默错值）· `PX_GC_TRACE=1`（硬不变量：回收仍登记在本轮根栈里的对象）。门 `examples/m183_gc_root_handover/`：5 层正判据 + **4 道负控**（各自独立判红）。规矩见 spec §17.10 第 4 条 |
| **M168** | **分发可移植性收口（用户报障驱动）**：`install-rpm.sh` 从「写死白名单 + `$releasever`」改为**显式映射表**（openEuler 22.03/24.03 官方支持 + 不支持组合给可执行替代路线）+ 离线矩阵自测 **45 用例**（含 3 负控）+ release 铺 `rpm/openeuler/<ver>` 别名仓库 + `rpm-verify-openeuler` 真容器终验；二进制侧 `native_bootstrap.sh --portable` + 新门 `check_bin_portability.sh`（自带 4 负控自证；**对官方 m167 aarch64 包实测判红**）+ 入库 14 件**全静态**（含用户面默认轨 `pxc_vm`）+ `tools/px` 判据由「架构不符」放宽为「**本机执行不了**」+ `px build` 静态 libc / C11 工具链预检；三条纪律沉淀：**失败必须给出可执行的下一步** · **发布资产的依赖必须可判定** · **门红了却读不到原因 = 没有门**（job 日志外部不可读 ⇒ 注解是唯一通道，故新增 `packaging/annotate_failure.sh` 合一条富注解） |
> **主线外已占用编号**（非 ROADMAP 功能里程碑，已记录于 CHANGELOG/packaging，勿复用）：
> **M55** = issue #2 并发安全 hotfix（修复 · M55）；**M56** = 外部生产应用配套 runtime
> `http_unix` 内建（新增 · M56）；**M73–M81** = RPM/dnf·yum 分发闭环打包线
> （el9 → el7 全兼容 + 专用主密钥轮换，见 `packaging/README.md`，功能主线从 M72 直达 M82）。

## 三、远期方向

### 已立项 · `pxpkg sync`（registry 在线分发）—— 规划见 `docs/PXPKG_SYNC_PLAN.md`

> **令源**：用户 2026-10-05「pxpkg sync 立项」。需求输入：晨曦《请给 pxpkg 加 `pxpkg sync`》（7,507 B）。
> **问题**：用户 `rpm install puxian` 后有 `pxpkg` 但**没有包源**（`registry/` 不在发布物里）；
> 现有两条取包路径（本地 `PX_REGISTRY` 目录 / 单文件 `add <url>#sha256`）都到不了「一条 URL 拿全部」。
> **重评估 M69**（「registry 目录级远程明确不做」）—— 当年缺的是分发站，现在对端**已就绪**
> （`soft.wsai.chat/puxian-registry/` + 广州边缘双活，归档 230,720 B，含 `version.json` / `files.sha256`）。
> **上游要做**：W1 `pxpkg sync` 客户端 · W2 发布物含 `registry/`（**待拍板**）· W3 `pxrepo_mirror.sh` 的
> registry 支持（现发布段 `rsync -a --delete --exclude=/rpm/` 会删掉 `DEST` 下其它内容）· W4 门。

### 候选主线排期（由 docs/GAP_ANALYSIS.md 驱动，按建议顺序）

> 定位：未来主线的候选池。立项流程：出 `docs/M*_PLAN.md` 规划供审 → 审批后按子步落地
> （verify 回归 + 文档收口，见「六、执行约定」）。
>
> **⚠️ 2026-10-12（M303）更新**：本节原写「候选池仅剩 FFI 绑定验证与真板物理回归 ⇒ **无真板前提下候选池即空**」。
> 现补一条**已立项**的主线：**ONNX 内核线（S1–S5）** —— 口径见 `docs/PERF_BASELINE_V2.md` §十二。
> 它同时解决两件事：「候选池为空」与「**ONNX 性能此前没有任何判据看得见**」。
>
> | 步 | 内容 | 状态 |
> |---|---|---|
> | **S1** | 性能门接 ONNX（512³ 常规区 + 1024³ 跨页崩塌区） | ✅ M303 |
> | **S5** | 一次性基准机流程（租 → 跑 → 存 → 销毁；GPU / ARM 真机） | ✅ M307（3 台一次性机：Neoverse-N2 / Xeon Gold 6462C / Xeon 6982P-C；档入 `examples/m267_perf/baselines/`，脚本 `s5_remote_baseline.sh`） |
> | **S2** | 补 `DequantizeLinear` / `QuantizeLinear`（量化算子缺口） | ✅ M306（并顺带补 `DynamicQuantizeLinear` / `MatMulInteger` ⇒ 真实 int8 模型可端到端跑） |
> | **S3** | MatMul 分块 + B 预转置（对症「跳页 TLB 崩塌」） | **暂缓**（2026-10-15 用户指示「机器名的事暂时不做了」）—— 前置：须先指定「在哪台机器上度量收益」（判据 = 崩塌比 ≥1.5×，否则如实判「不值得做」）· ⚠️ **M305 实测：收益预期须下调**（EPYC 崩塌 3.75× ⇒ Xeon 仅 **1.34×**，疑为 EPYC 架构特性；见 §十三.4） |
> | **S4** | RMSNorm / SiLU / GELU → KV cache / RoPE | ✅ M308（6 算子 + `Trilu` 规范名别名；**KV cache 增量 ⇄ 全长逐值等价** · RoPE 复合式；口径与覆盖边界见 `docs/ONNX_INFER_OPS.md`） |
>
> ⚠️ **定位要说清**：这条线**不是**「用 PuXian 重写模型」（模型主体是**权重=数据**，
> 用 `.px` 表达它没有意义），而是 **PuXian 写引擎 / 服务 / 调度，模型仍以 ONNX 格式喂进来**。
> 也**不该**去跟 CUDA 拼算力，或把「比 onnxruntime 快」当卖点 —— 语言在这一层的胜负手是
> **部署形态（零依赖单二进制，已具备）/ 胶水层数 / 可审计**三条（详见 §十二.4）。
>
> ✅ **顺序理由（已兑现）**：S5 排在 S2–S4 **之前** —— 没有基准机，那三步的收益都**量不准**
> （依据 = M266 立的规矩：性能绝对值不可跨环境，**但对照实验必须同机**）。
> S5 已于 **M307** 完成（3 台一次性机档入仓）⇒ 后续子步的收益度量**已有同机对照基线可用**。

| 里程碑 | 主题 | 规模 / 前置 |
|---|---|---|
| 候选 | 真板物理回归（树莓派 + LED / 按键 / 温湿度） | 需硬件；一切边缘能力的最终裁决 |

> FFI 外部库绑定验证候选已由 **M61 闭环**（zlib proof 打通「外部 .a 入库 → C 胶水注册 →
> pxc 链接 → 语言调用 → 跨架构」全链路，立任意外部库模板；见上表 M61 + spec §8.19）。
> 无真板前提下候选池即空 → 下一主线候选：Mahesvara 侧（独立仓）或语言面欠账（MINI_SUBSET
> §十三）按需立项。

> 差距细节见 docs/GAP_ANALYSIS.md；语言面欠账另见 MINI_SUBSET §十三（M58 dogfood 暴露，
> 其中 §十三.1/.2 HTTP/S3 网络失败→Err 已修复）。

### 搁置 · HTTP/3 / QUIC 健壮性加固（可靠性生产化）

> 曾列为 M57 候选主线；评估后降级：H3 目前 **无真实用户**（自签证书下 Chrome/Firefox 直接
> 退回 HTTP/1.1，不走本栈），给无人使用的栈做 fuzz / 并发审计价值前提不成立（1→1.01 而非
> 0→1）。待 H3 出现真实用户（如生产应用配真证书公网/局域网浏览器实测）再捞回。

- 协议 fuzz：QUIC / H3 / QPACK 解析器模糊测试（畸形包 / 超大帧 / 恶意 SETTINGS），零崩溃
- 并发 / 内存安全审计：race + ASAN 全量回归；fd / 缓冲 / 会话生命周期核查
  （M55 issue#2 一类问题的系统性修复）
- 资源边界：慢客户端 / 半开连接 / 流与连接上限的拒绝与回收；OOM 与超长响应边界
- 互操作健壮性扩展（可选并入验证）：aioquic 畸形 / 边界场景回归

### 搁置 · HTTP/3 深度生产化剩余项（RFC 完备性洁癖，价值低）

> 评估：三项均无真实用户场景，不建议主线排期；待出现明确需求再捞回。

- 0-RTT + QPACK 动态表前缀（RFC 9204 深度语义）—— Chrome 2021 起禁用 QPACK 动态表
  （容量=0），业界普遍跟随；收益被队头阻塞与复杂度抵消，前缀语义 ≈ 纸面
- 服务端主动迁移 / immediate migration —— 现实服务端换址直接断连重开，无迁移等待场景；
  immediate migration 连 ngtcp2 上游也未实现（带断言），属「等别人」
- 0-RTT / 迁移 / 流控的深度第三方互操作扩展 —— 边际收益递减（M53/M54 已各验一次真实互操作）

### 平台 / 生态（按需排期）

- WASM 多后端：解释器 + C 转译双后端已就绪，加 WASM 后端让 .px 跑浏览器——暂不排期，等生态需求
- 更多 C 库绑定（`import "c/xxx"` 生态扩展，SDL2/raylib 游戏线等）
- 明确不做：3D（OpenGL/Vulkan，绑定工程量大）；异常 try/throw（Result + `?` 是唯一错误通道）
- 明确不做：**为 gcc < 4.9 提供回退、runtime 对 glibc 2.17 的额外兼容**（2026-09-21 最终裁定：
  `runtime` 的 C11 原子是硬需求 ⇒ **请用户自行升级 gcc ≥ 4.9**，el7 走 SCL `devtoolset-9` 或升级发行版；
  `tools/px` 的能力预检 + 指引是这条裁定的用户出口，见 `packaging/README.md` / `docs/RELEASE_PROCESS.md`）

## 四、语言面已知欠账（写编译器/生态代码需规避）

见 `docs/MINI_SUBSET.md` §三「明确排除」与 §八~§十二「已知限制」（自举编译器语言面锁定，持续更新）。

## 五、验证体系（每个里程碑通用）

| 验证 | 命令/方式 | 门槛 |
|---|---|---|
| 三轨一致（六路对拍） | `./selfhost/diffcheck.sh --all` / `--errors` / `--codegen`；`./selfhost/engine_parity.sh` | 全绿（含新增用例），逐字节 |
| 能力自检 | `pxi selfhost/capability.px` + 编译模式 | 双模式 PASS 一致 |
| 自举不回归 | `bootstrap_prove.sh`（C 轨 B.c == `golden/compiler.c`）+ `bootstrap_prove_bc.sh`（BC 轨镜像逐字节） | 逐字节一致 |
| **入库件 = 当前源码** | `./selfhost/rebake_bin.sh --check-all`（15 件指纹）+ `--check`（55 例行为）+ `--check-vm`（字节码镜像） | 全绿；改源码后需重烘 |
| **发射冻结** | `./selfhost/emitc_freeze.sh` | 类别 B（既有产物漂移）为空，或逐行核对「变化全属本次改动族」后重定基 |
| **全量门** | `./selfhost/run_gates.sh`（旧名 `m116_gates.sh` 兼容转发） | 失败 0 项（本地跑负控；CI 用 `--neg-skip`）· 清单在 `gates.registry.sh`（**单一注册源**，与 `ci.yml` 双向一致由门守） |
| **语义门 + 负控** | `examples/m<NNN>_*/verify.sh`（M159 起每条规则/每个面一门） | 三轨 stdout 逐字节一致 + 严格性用例 `rc≠0` 同码同文 + **负控各自独立判红** |
| **结构守卫族** | `selfhost/check_*.sh` / `*.py`（98 个） | 各自 `--self-test` 通过 + 真仓 0 违例 + **规模锚点**（防判据静默变窄） |
| **编排链** | `packaging/chain/gate_verdict.sh`（三路求交裁决）· `watch_chain.sh` | `VERDICT=GREEN/RED/INCONSISTENT`；**判红必须列得出红门** |
| 跨架构 | `examples/m67_multiarch/verify.sh`（四档）/ `selfhost/native_bootstrap.sh`（真机 aarch64 自举 + 自证） | 一致 / 自证通过 |
| 端到端示例 | examples/ 新增用例编译运行 | 输出符合预期 |

## 六、执行约定

- 多步骤里程碑用 task_checkpoint 记录子步进度（网关重启后可续）。
- 完成一个里程碑：更新本文档状态 + CHANGELOG.md + README.md（示例/能力表）+ **docs/README.md（若新增文档）** + spec.md（若语义有变，**须落进 §17**）+ 一次 commit 推送。
- **改语言语义/发射路径的硬约束**（M159 起持续积累，以下为**实测教训成文**）：
  1. **先定规则再看代码**：规则要能一句话说清、三轨可同（「跟随某一家」不算规则）；
  2. 三轨一致 + **专属门 + 负控**（负控必须各自独立判红 —— 同时验证「门本身有牙」）；
  3. **重定基三件套**：`golden/compiler.c` / `compiler.bc.dump` / `selfhost/golden/*.c`（`cg_*.px` 改动查 `diffcheck --codegen`）+ 冻结门 `--freeze`；
  4. 重定基前**逐行核对差异是否全部属本次改动族**（非本族 0 行才覆盖，否则会把真回归一起「重定基」掉）；
  5. 入库件重烘（`rebake_bin.sh`）+ `--check-all` 指纹复核；改 `selfhost/*.px` 后先 `px fmt`（内容变 ⇒ 必须重烘）；
  6. **动手改某几行前，先 `grep -rn "patch_one\|run_neg" examples/*/verify.sh`** 看是否撞了旧门负控的锚点文本（改动会让旧门静默失效）。
