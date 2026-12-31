# PuXian 速查包（PUXIAN_CHEATSHEET）

> **给 AI 的一句话**：把本文件 + [`docs/ECOSYSTEM.md`](ECOSYSTEM.md) 整包喂进上下文，即可写出**语法正确、native/库调用正确**的 PuXian（普贤）`.px` 程序。生成后务必用 `tools/px run <f>.px` 验证；编译模式 `tools/px build <f>.px`。
> 版本基线：M69（2026-09-05）· 三轨（解释 `px run` / VM `px build` 默认 / C `px build --c`）行为一致（M68 起 native 零 extern def 可达；M159–M167 起语义收口，见下）。
> **读前必看（2026-09-21）**：文档总览 [`README.md`](README.md)（docs 索引）· **规范条文** [`spec.md`](spec.md) **§17 语义一致性收口**（求值顺序 / 迭代长度快照 / 解包 / 字典键 / `sorted` / 闭包与生成器捕获）+ **§11.2 错误码真值表**（R1001–R1011）· **迁移指引** [`DICT_STRICT_MIGRATION.md`](DICT_STRICT_MIGRATION.md)。
> 工具链（M71，2026-09-06）：`px build` 已增量缓存（**二次 build ≈0.4–0.9s**）+ `--target <arch>` 交叉；`px mcp` 含 **build** 工具（AI 一条 MCP 写→验→交付）；安装 `tools/install.sh`（sha256 自动校验 + argv0 自发现，装完任意目录免 PX_STDLIB）。重文本/大文件处理：px build 编译版毫秒级 ≈ grep（ECOSYSTEM_GAPS F4 M71 更正）。
> M85（2026-09-06）：`px build` 模块裁剪开关集 —— `--no-sqlite`/`--no-ws`/`--no-zip`/`--no-xml`/`--no-aes`/`--no-rsa`/`--no-ed25519`/`--no-route`/`--no-zlib`/`--no-h2` 与 `--no-quic` 正交可任意组合，`--min` 聚合为最小化 profile；产物 9.0M → 2.7M；裁剪态调用缺的 native → 运行时明确报错（R1001，与裁剪编译产物一致）。
> M86（2026-09-06）：**官方命令名 `px`**（pxc 兼容别名，等价可用）；`px build` **默认按引用集自动最小**（编译期自动收集被引用 native，未引用模块自动去除；hello → ~2.7M / sqlite 用户自动保留 ~3.8M；`--full`/`--max` = 全能力逃生舱 ≈9.0M；显式 `--no-xxx`/`--min` 优先级 > 自动；解析失败自动退全量保编译成功）；`px refs <file>` 输出被引用全局/native 名集合。
> M88（2026-09-07，qg-issue 27）：**服务端并发止血** —— http_serve/http_serve_unix/sse_serve accept
> 不再每连接 spawn，接入**常驻连接池**（队满阻塞背压，服务进程不因连接数/spawn 槽满退出）；GC 线程槽
> 固定 64 → 动态上限。env `PX_SERVE_WORKERS`（池容量，默认 256，夹取 [8,4095]）/ `PX_MAX_THREADS`
> （spawn 线程上限，默认 1024，夹取 [64,4096]）。并发 100×500 压测全 200、0 失败、进程不崩。B 档（M88-B）起**空闲连接事件驱动**（Linux epoll）：http keep-alive / SSE 长连接 handler 返回后交还 IDLE 由事件循环照看，**空闲连接不占 worker**（池 8 挂 1 万 idle keep-alive / 1000 SSE 线程恒 10；SSE 空闲不超时，keep-alive 15s 超时语义保留）。env 追加 `PX_MAX_CONNS`（ConnCtx 连接登记上限，默认 16384，夹取 [1024,131072]）/ `PX_MAX_SSE_CONNS`（服务端 SSE 注册表容量，默认 4096，夹取 [64,65536]）。
> M117（2026-09-14，qg-issue 72）：**真实模块 ws-install PuXian 化暴露的三类缺陷修复** ——
> ① `read_file` 对 **st_size==0 的伪文件**（`/proc`、`/sys`）此前返回**空串**（Go `os.ReadFile` 不受影响）⇒
>    现按块读到 EOF（`/proc/sys/kernel/hostname`、`/proc/uptime` 正常）；
> ② `http_request` 的 `opts.timeout_ms` 此前**只约束收发、不约束 connect** ⇒ 对不可达对端挂到内核重传超时
>    （实测 >45s 不返回）⇒ 现连接阶段走**非阻塞 connect + poll**，且 `http_get`/`http_post` 等无 opts 入口
>    的路径统一受默认上限 **30s** 约束；
> ③ 正则字符类**不认识 POSIX 类** `[[:space:]]` ⇒ **静默不匹配**（返回 null、不报错）⇒ 现支持
>    `space/digit/alpha/alnum/upper/lower/xdigit/blank/punct/print/graph/cntrl`，**未知类名报错**。
> 另修文档漂移：`http_request` 签名（§2 曾写反为 `(method, url)`）、native 计数（311→312）。
> M158（2026-09-20，qg-issue 87 第 40 轮）：**解释轨函数值 → runtime native 桥（缺陷 114 根治）** ——
> 解释轨把用户函数包装成 dict（`__ufn__`/`__builtin__`），而 runtime native 按 `PX_FUNC/PX_NATIVE`
> 校验函数参数 ⇒ 直接转发会 `px_error`（**不可捕获**）终止进程：`R1002: set_interval: 第一个参数必须是函数`
> （传**顶层命名函数**同样报错，不只是闭包）。受影响的是**整族**（`set_timeout`/`set_interval`/`signal`/
> `http_serve`/`http_serve_unix`/`http_stream`/`sse_serve`/`ws_serve`/`udp_serve`/`route`/`middleware` …）。
> 现建立双向桥（`interp_bridge_install` 注册调度器 + `bi_ffi_call` 对参数列表**自动桥接**）⇒
> 一处修复全族生效；桥对象复用 M129 的 `env` 字段承载原函数值（GC 可达、不泄漏）。
> 同轮修 **`type(函数值)` 三轨口径**（解释轨 `"fn"` → 编译轨口径 `"function"`）。门 `examples/m158_interp_fn/`。
> 闭包缺口**已收口**（第 46 轮 M160）：VM 轨 upvalue + 函数体内 `def`（缺陷 159）、C 轨嵌套 `def`
> 捕获（缺陷 160）—— 三轨一致（按引用捕获）；实现纪律与坑见事实 185–189。
> M141（2026-09-18，qg-issue 87 第 22 轮）：**墙钟纳秒 + unix 服务端 remote 对齐 Go** ——
> ① 新增 native **`now_ns()`**（CLOCK_REALTIME 的 `sec*1e9+nsec`，与 `now_sec`/`time_format`
>    同一时间轴）。此前语言里**没有墙钟纳秒**：`now_ms()`/`now_us()` 是 CLOCK_MONOTONIC
>    （自 boot 起算，测量语义）、`now_sec()` 只到秒 ⇒ Go 的 `time.Now().UnixNano()`、
>    `time.Now().Format("20060102-150405.000000000")`（纳秒目录名 / 日志时间戳）**表达不出来**；
>    拿单调钟冒充时**值与数量级都完全不同**（墙钟 ~1.8e18 vs 单调 ~1.2e11）。
> ② `http_serve_unix` 的 `req["remote"]` 由 `"unix"` 改 **`"@"`**（Go `net/http` 在 unix socket 上
>    `r.RemoteAddr` == `"@"`：未 bind 的对端 `RawSockaddrUnix.path` 为空 ⇒ Go 的 autobind 占位符；
>    Go 1.26.6 实测）。AF_INET 仍 `ip:port`，形状未变。
>    门 `examples/m141_now_ns/`（VM+C 双轨）；native 计数 330→331、内置名册 344→345。
> M145（2026-09-19，qg-issue 87 第 26 轮）：**循环引用值的比较/渲染/JSON 不再段错误** ——
> ① `==` 对齐 Go `reflect.DeepEqual`（环上「已访问对象对」再遇 ⇒ 相等）；② `str()`/`print` 按
> **路径**判定（共享而非环的对象完整渲染，环上渲染 `...`）；③ `json_stringify`/`json_stringify_go`
> 环上 `px_error`（`encountered a cycle via dict`，受控 rc=1 而非 139）；④ 解释轨 `ival.px`
> 的 `i_eq`/`i_to_str` 同批加环保护（三轨输出逐字节一致）。新 native **`object_id(v)`**（对象
> 同一性，`==` 是结构相等 ⇒ 指针语义移植/环检测必需）；native 计数 336→337、内置名册 350→351。
> 门 `examples/m145_cycle_safe/`（VM/C/解释轨 + 2 负控）。详见事实 117。
> M146（2026-09-20，qg-issue 87 第 27 轮）：**float64 位模式族 + 比较运算的 NaN 语义** ——
> ① 新增 native **`float64_bits(x)` / `bits_to_float64(u)`**（对应 M143 的 32 位一对；无它则读不出
>    float64 位模式、也**造不出** NaN/±Inf/非规格化数/−0.0）；native 计数 337→**339**、
>    内置名册 351→**353**；② 顺带根治 **缺陷 126**：`NaN != NaN` 曾为**假**、
>    `NaN <= x` / `NaN >= x` 曾为**真**（`compare_values` 三态器把 NaN 落进"相等"分支），
>    现为 IEEE754「四路皆假」且**容器**里 NaN 判不等（对齐 Go `reflect.DeepEqual`）；
>    ③ 门 `examples/m146_float64_bits/`（577 行语料 × Go 本尊逐字节 × VM/C 双轨 + 54 自断言 + 3 负控）。
>    详见事实 118 / 119。
> M148（2026-09-20，qg-issue 87 第 30 轮）：**`/` 完全 IEEE + Go `%v` 浮点文本 + `str()` 往返根治** ——
> ① **缺陷 118 根治**：`/` 是浮点除法 ⇒ **完全 IEEE-754**（`x/±0.0` → ±Inf、`0.0/0.0` → NaN、
>    溢出 → ±Inf、下溢 → ±0.0），**永不报错**；对齐 Go 的**整数**除零 panic 由 `//`（`px_idiv`）
>    与整数 `%` 守护（仍 `px_error`）。**浮点 `%` = `fmod`**（÷0 → NaN），注意它取**被除数**符号
>    （`-5.0 % 3.0` = `-2.0`），与整数 `%` 的**欧几里得**余数（`-7 % 3` = `2`）不是一回事。
> ② **新增 native `go_float_text(x[, bits])`（缺陷 132）**：Go `fmt.Sprint` 的浮点文本
>    （= `strconv.FormatFloat(f,'g',-1,bits)`）—— 最短往返、**不带尾随 `.0`**（250.0 → `"250"`）、
>    **十进制指数 ≥ 6 即科学计数**（1234567.0 → `"1.234567e+06"`）、指数**至少两位且带符号**
>    （`"1e+06"` / `"1e-05"`）；`bits=32` 走 float32 最短往返（1/3 → `"0.33333334"`）。
>    与 `str()` 的语言约定**并存不覆盖**。
> ③ **缺陷 133 根治**：`str()` 的**定点分支**上界写死 `dec <= 17`，而 `x ∈ [-4,-1]`（`0.000…`
>    形态）需要 `17-x` 位小数 ⇒ 落到**不可往返**的文本（静默丢精度：
>    `0x3f2d1ac1aeaf35e2` → `"0.00022204984938272"`）⇒ 上界改为 `17 - x`（钳 1..21）。
> ④ **`str()` 的非有限值是语言约定**：`inf` / `-inf` / **`nan`（NaN 一律 `nan`，不看符号位）**
>    —— 这一族有 `golden/s09_unicode_edge` 钉着，**不要动**；Go 的文本口径走 ②/`fmt_float_dec`。
>    NaN 的符号位归一顺带收口了一条潜伏缺陷（`cg_fmt_float` 的白名单缺 `-nan`）—— 见事实 127。
>    门 `examples/m148_ieee_div/`（1176 行语料 × Go 本尊 × **VM/C/解释轨三轨** + 44 断言 +
>    **往返性质** + **5 道负控**）。详见事实 124–127。

> M157（2026-09-20，qg-issue 87 第 39 轮）：**ONNX 执行面 —— 张量 + 64 算子 + 拓扑执行器（零依赖、无 dlopen）** ——
> 语言侧：`onnx_run(id, feeds)` → `{ok,nodes,outputs:{名:{dtype,dims,nbytes,data}},stats:{nodes,by_op}}`；
> `onnx_op_names()`（运行时算子表，64 个）；张量字节助手 `f32_bytes/f32_at/f32_count`、
> `i64_bytes/i64_at/i64_count`。`feeds` 的每个值形如
> `{dims:[…], dtype?:"float"|"int64"|…, data?:bytes | f32?:[…] | i64?:[…] | i32?:[…] | f64?:[…]}`。
> 交付：`runtime/onnx_tensor.{h,c}`（张量/广播/搬运类算子）+ `runtime/onnx_ops.c`（逐元素广播引擎、
> MatMul、Softmax、归约、LayerNormalization、erf 双路径）+ `runtime/onnx_exec.c`（**"输入齐了就执行"**，
> 不依赖节点顺序、能报出环与缺失来源；`PX_ONNX_TRACE=1` 打节点/形状轨迹）。
> 门 `examples/m157_onnx_exec/`：**三方对拍**（C ↔ 独立参考 ↔ 手算真值）· **算子覆盖**（注册表 64 个
> 必须全被执行过）· 执行器行为负控（乱序可跑 / 未知算子·环·广播·缺 feed 必报错）· erf 1001 点精度
> （实测 max abs err **4.1e-8**）· 真模型端到端（MiniLM 780 节点 → 均值池化 → L2 归一化，
> **13.5s/次**，与 768 维写死的 Go 侧不同：**维度从输出形状取 = 384**）· C 侧负控 2 道。
> 事实 167–172。
> M156（2026-09-20，qg-issue 87 第 38 轮）：**零依赖 ONNX 解析面（覆盖表最后一行）** ——
> token-cache 的 embedding 引擎在 Go 侧是 `embedding_engine_onnx.go`（`//go:build embed_onnx`），
> 靠 **cgo + dlopen** `libonnxruntime.so`（生产二进制是**空桩**）。本轮在语言运行时内自己解
> **protobuf wire**，**不 dlopen 任何外部库**。语言侧：`onnx_model_open(path)` /
> `onnx_info(id)` / `onnx_initializer(id, name)` / `onnx_initializer_names(id)` /
> `onnx_model_close(id)`（`--no-onnx` 可裁剪）。实测解析 90MB 的 MiniLM：**0.09s**、
> 780 节点 / 101 initializer；`embeddings.word_embeddings.weight` 46,881,792 字节与
> 独立参考实现 head16 逐字节一致。事实 163–166。
> M155（2026-09-20，qg-issue 87 第 37 轮）：**含内嵌 NUL 的字符串：字面量 → 常量池 → 渲染 → 输出** ——
> ① **缺陷 148 根治**（第 35 轮登记）：`"\u{0}"` 字面量此前在三轨被**静默丢弃**（`len("\u{0}") == 0`）。
>    两层成因咬在一起：**发射层**（`cg_escape_str` 明确「NUL 丢弃」+ `px_str()` 按 C 串重造）与
>    **编译器自身源码里也有 `"\u{0}"` 字面量**（旧编译器把它编成空串 ⇒ `_out.append("")`、`c == ""`
>    ⇒ 三轨「**一致地错**」）。修法：编译器源码改**运行时构造** `nul_char()`（`bytes_to_str(int_to_bytes(0,1))`
>    —— 旧编译器编新源码也正确，**自举安全**）；发射侧含 NUL 的常量改 `PX_STR_LIT(lit)`（C 轨）/
>    `PXK_STR_LIT(lit)`（VM 轨 K 表），长度由 C 的 `sizeof(lit) - 1` **编译期**给出；`vm_loadk` 用
>    K 项 `i` 字段走 `px_str_const_n`（复用指针键常量池 ⇒ LOADK 仍零分配）。**不含 NUL 的常量发射文本
>    一字不变**（257 件 `emitc_freeze` 门守着）。
> ② **缺陷 150 根治**：`print`/`print_err`/`px_fmt_value` 此前一律 `strlen` 收尾 ⇒ `print("A\0B")`
>    只写 `A`（Go 的 `fmt.Print` 写 3 字节）。新增 `px_fmt_value_n(v, &len)` 全长出长度；dict 渲染的
>    排序项改成「文本 + 长度」随行（qsort 用 `PxDisp`）；`bi_str` 的容器分支改 `px_str_len`。
> ③ **缺陷 151 根治**：`$BUILD` 里的**陈旧 runtime.{c,h} 副本**会遮蔽 `#include "runtime.h"`
>    （`#include "x.h"` 先搜**包含者目录**）⇒ 用旧头编译新 C（实测 pxfmt/pxdoc 失败：新宏不可见；
>    此前 10 件"成功"只是没发射新宏，**坑一直在**）。重烘前清掉同名副本。
> ④ **缺陷 152 根治**：`json_stringify`（语言自有变体）按 C 串走 ⇒ NUL 处**丢尾巴**，与文档化的
>    「控制字符**裸输出**」契约不符（契约说的是裸输出、不是截断）⇒ 改长度感知（NUL 也裸出）。
>    **要 Go 口径就用 `json_stringify_go`**（NUL → `\u0000`、0x01 → `\u0001`，M129 已对齐）。
> 门 `examples/m155_nul_bytes/`：三轨逐字节（41 断言 × 3 轨）+ **stdout/落盘原始字节**逐字节
>    （`cmp`，不是人眼看）+ 发射形状（`PX_STR_LIT("\000…")` 恒 3 位八进制）+ 词法/AST 面
>    + 自举安全不变式 + **4 道负控**（长度退回 strlen / print 退回 printf / 长度多算 1 / VM 忽略 K 长度）。
> M154（2026-09-20，qg-issue 87 第 36 轮）：**分配率第二刀（编译器自身热路径）+ `join` 字节口径** ——
> M153 把 runtime 侧三条"每次执行都新建对象"清掉后，插桩归因（`gc_register` × PuXian 源行）显示
> 剩下 **301 万次分配**里绝大部分在**编译器自己的循环**：① `bc_emit_c_program` 每条指令的
> **7 段 `+` 链**独占 **108.9 万（36%）**；② `rust_unescape` 逐字符 `out += …` 36.3 万；
> ③ `rust_str_debug` 19.0 万；④ `skip_comment` 18.4 万；⑤ `scan_ident_token` 的 `s += advance()` 17.6 万；
> ⑥ `g_src[g_pos]` 的**多字节 rune** 分支每次新建（中文语料里 peek/advance/ppos 合计 24 万）。
> 修法四类：**a)** 逐字符累积改「片段列表 + 一次 `join`」（`join` 是 M152 的游标 memcpy、单次分配，
> 列表元素还是 M153 池化过的单字符对象）；**b)** 新增 **多字节 rune 短串池**（2..4 字节，内容键）
> 与 **小整数 `str()` 文本池**（[-64,4096]，文本口径与 `px_fmt_value` 的 `%lld` 分支逐字节相同）；
> **c)** 常量池改**按指针哈希**（键本来就是指针 ⇒ 免掉每次求值的 strlen + 全串 FNV）；
> **d)** 比较器加**对象同一性快路径** + 钉住表去重改**哈希集合**（线性扫描在池化把表推到数千条后
> 变成 O(n²)，实测占 10.0% 采样）。**顺带根治缺陷 149**：`join` 的项与分隔符改按**显式字节长**
> 拼接 —— 旧实现 `strlen` 会在**内嵌 NUL** 处静默截断，于是 `join` 与 `+`（`px_add` 按 `str.len`）
> 对同一数据给出**不同**结果，也与 Go `strings.Join` 不一致（这正是 `out +=` 改 `join` 的**前提**）。
> 结果（token-cache 整图 73 模块 / 16936 行）：分配 **2,990,601 → 1,200,544（−59.9%）**、
> 字符串 **2,496,944 → 476,406（−81%）**、字节 619MB → 289MB、`--emit-c` **9.51s → 7.91s**（−17%）；
> 发射文本**逐字节不变**（255 件冻结门 + 本门 golden 双证）。新门 `examples/m154_alloc2/`
> （三轨语义 57 断言 · 预算硬阈值 · 输出冻结 · **3 道负控**）。详见事实 152–157。

> M153（2026-09-20，qg-issue 87 第 35 轮）：**分配率：字面量/空串/单字符池化 + 分配统计可观测** ——
> 上一轮把「发射平方级」拆掉后，`--emit-c` 仍**每次编译分配 284 万个对象**（其中 **96.4% 是字符串**、
> 513MB）。插桩 runtime 做**三级归因**（按类型 / 调用点 / **PuXian 源行**）后定位到三条"每次执行都
> 新建对象"的路径：① VM 的 `PXOP_LOADK` 每次**复制**常量（`vm_loadk` → `px_str`）；② `s[i]` 每次
> 新建一个单字符对象（Go 的 `s[i]` 是零分配字节）；③ `px_str_len(s,0)` 每次新建（Go 里空串零分配）。
> 修法：**常量池**（按**指针**缓存静态字面量；`vm_loadk` 的 `PXK_STR` 改走它）+ **空串单例** +
> **ASCII 单字符串表**（按字节值索引 256 项，零哈希）；三者都是"同内容共享**不可变**对象"，依据是
> `px_str_len` 的既有语义不变量（PX_STR 的 data 恒不可变、全仓无就地改写）⇒ 可观测语义零变化
> —— **255 个用例的 `--emit-c` 输出逐字节不变**即其证据。三者必须**永久存活** ⇒ 新增**钉住表**，
> 在两条 GC 标记路径与全局表同批标记。
> 结果：分配 **2,840,232 → 483,635（−83%）**、字符串 **−86%**（513MB → 75MB）、**GC 次数 3 → 0**；
> `--emit-c` 4000 语句 **1.94s → 0.83s**、**token-cache 整图 34.38s → 9.81s（3.5×）**。
> 另：新增观测 `PX_GC_ALLOC_STATS=1`（分配计数**完全确定** ⇒ 可做硬阈值门）、新门
> `examples/m153_alloc/`（三轨语义 + 预算 + 冻结 + 3 负控）与常驻门 `selfhost/emitc_freeze.sh`
> （255 件发射冻结）；顺带根治**缺陷 147**（重烘门"取不到判据就跳过"是退化放行暗门）。
> 详见事实 147–151。

> M152（2026-09-20，qg-issue 87 第 34 轮）：**整图发射的平方级爆炸 + GC 的「字节盲区」** ——
> token-cache 整图（73 模块 / 17k 行 / 913 函数）在**用户面默认轨** `tools/px build` 上跑不完：
> 实测 3:37 时 RSS **8.1GB**、零输出（再跑到 4:45 涨到 8.35GB，把整机拖进 swap，同机 gcc 卡 D 态）。
> 这正是 2026-09-19 那 9 次**全机 OOM**（QQ 网关被 systemd stop+restart ⇒ 闪断）的枪。
> 三段实测定位：① 语料放大曲线 2000/4000/8000/16000 语句 ⇒ 3.0s/9.9s/32.5s/**114.2s**、
> RSS 125MB/450MB/1769MB/**7196MB**（时间 ~N^1.7、**内存 ~N²**）；② `perf`：**70% 时间在 GC**
> （`gc_mark_obj` 44.6% + `px_gc_collect` 25.7%），`vm_run_loop` 只 2.9%；③ `PX_GC_DEBUG=1`：
> 单次编译 **339 次 GC**（后 200+ 次「回收 0 个」）、累计分配 ≈ **3400 万对象**。根因两条线：
> **发射线** `out += chunk`（`px_add` 每次整串重分配 + `px_str_len` 再深拷）平方级 + `join` 自身
> 也是 `strcat` 平方级、还漏一个总长缓冲；**回收线** `g_gc_trigger_bytes` 是**死代码**
> ⇒ GC 只认对象数（`str`/`bytes` 的载荷**已**计入 `est`，只是阈值永不启用）。修法：块表 + 一次
> `join`（`bc_emit_c_program` 61 处 + `cg_generate` 三处）· `join` 游标 memcpy + 归还缓冲 ·
> `GC_TRIGGER_BYTES_DEFAULT=512MiB`（`PX_GC_TRIGGER_BYTES` 覆盖）· `GC_THRESHOLD_DEFAULT`
> 10 万 → **100 万对象**。**硬判据**：改前/改后对 **253 个 `.px`** 取 `--emit-c` sha256 **逐条相同**；
> 语料曲线 func 1000：19.61s/3620MB → **9.32s/133MB**（内存 27×↓）；整图真身：**跑不完 → 153.44s /
> 236MB / rc=0**。详见事实 141–143。
> ↳ 同轮**顺带照出并根治缺陷 146**：字节阈值一打开，m144 门的 VM 轨就稳定报
> `net: http_unix 请求失败: 连接关闭 (4)`（4 = **EINTR**）—— **阈值本身没坏**，是它把
> 「`recv`/`send` 不重试 EINTR ⇒ stop-the-world GC 的暂停信号把在途请求打成网络错误」这条
> 潜伏路径照了出来（`PX_GC_TRIGGER_BYTES=0` ⇒ 全绿，最小差分定死）。修后同一门在默认阈值下
> `PASS=115 FAIL=0`。详见事实 146。


> M151（2026-09-20，qg-issue 87 第 33 轮）：**`tls_upgrade`（同一 fd 上升级 TLS）+ 三处根治** ——
> PostgreSQL 驱动的线上行为比 Redis 多一道**协商**：lib/pq 在 `sslmode != disable` 时先在**明文**上发
> 8 字节 `SSLRequest`（`int32(8) + int32(80877103)`）→ 读 1 字节 `'S'` → **再在同一个 fd 上**做 TLS
> 握手。而 `tls_connect`（M150）**自己建 socket** ⇒ 这条路**表达不出来**（"先明文发协商包"与
> "从握手开始"不在同一个 socket 生命周期里）。新增 **`tls_upgrade(fd[, opts])`**：返回 dict 与
> `tls_connect` **同形**，`opts = {"verify"（**缺省 false**）, "servername", "host", "read_timeout_ms"}`；
> **所有权**：成功 ⇒ 句柄表**接管 fd**（此后**不要再 `tcp_close`**）；失败 ⇒ fd **仍归调用方**。
> 与 `tls_connect` 共用 100% 的"配置 + 握手"代码（`px_tls_session_alloc` / `_config` / `_handshake`
> 三段式）—— 不给"两份实现必然漂移"留机会。
> 三处根治：**缺陷 137** `tcp_send` / `tcp_send_ex` 不认 `bytes` ⇒ 把 `str(bytes)` 的占位符
> `"<bytes N>"` 发上线（**载荷一个字节都没发，却返回成功**）—— 二进制协议静默损坏，对齐 `sse_write`；
> **缺陷 138** 解释轨的"模块缺失"诊断本身把进程打挂（`cg_pwarn` 未定义 —— `cg_module.px` 被两条轨以
> 不同 import 闭包加载）⇒ 诊断在 `cg_module.px` 内**自足**（`cgm_perr` / `cgm_pwarn`），且 **`px run`
> 不再合并 stderr**（与 `pxc` 同口径：诊断走 stderr、不污染数据流）；**缺陷 139** 负控门被打断 ⇒
> `runtime/*.c` 会**静默**留在**篡改态**（本轮开工实测 md5 与门内快照不一致 —— 差一步就带着它上库）⇒
> `NEGCTL` 残留标记 + 开门预检 + 全门预检 + 信号兜底。
> 门 `examples/m151_pg_tls_bytes/`（① 二进制安全 ② `tls_upgrade` 与 **Go `crypto/tls`** 同一服务端对拍
> ③ 解释轨诊断 ④ **3 道负控**）⇒ `M151-VERIFY-OK`；不依赖外网。详见事实 **137–140**。

> M150（2026-09-20，qg-issue 87 第 32 轮）：**摘要/密钥派生族 + TLS 客户端族** —— 移植
> PostgreSQL 驱动（lib/pq v1.12.3）时撞到的两块硬缺口：
> **① 认证面**：`AuthenticationMD5Password` 的应答是一条**嵌套 MD5**
> （`"md5" + hex(md5(hex(md5(password||user)) || salt))`），而语言里只有 `sha256`/`hmac_sha256`；
> `SCRAM-SHA-256`（PG 14+ 服务端默认认证）的 `SaltedPassword = Hi(pw, salt, i)` 就是
> **PBKDF2-HMAC-SHA256**，手搓只能用 `hmac_sha256`（返回 **hex 文本**）做每轮 hex↔bytes 往返。
> 新增 `md5(data)`（32 位小写 hex）/ `md5_bytes(data)`（16 字节）/
> `pbkdf2_sha256(password, salt, iterations, dklen)`（**原始字节**；`iters<1→1`、
> `dklen<1→32`、`dklen>4096→4096`）。
> **② 客户端 TLS**：语言此前**只有服务端 TLS**（`tls_server`），客户端 TLS 只存在于
> `http_get`/`http_post`/`s3_*` 的**内部**（`https_connect_t`）⇒ 任何"自己的协议跑在 TLS 之上"
> 的客户端都写不出来。而 lib/pq 的 `sslmode` **缺省即 `require`**（`ssl.go` 的 `mode == ""`
> 分支），require 的语义是 `InsecureSkipVerify = true`（**加密但不校验证书**）—— 没有这一族，
> PG 客户端只能靠 `sslmode=disable` "装得像"。新增四个 native（与 `tcp_*_ex` 逐条同构，
> 一律返回结果 dict、**永不杀进程**）：
>   · `tls_connect(host, port[, opts])` → `{ok, id, fd, peer, version, version_num, cipher, cipher_id, verify, stage, errno, err}`；
>     `opts = {"timeout_ms": int, "verify": bool（**缺省 false** = libpq 的 require 语义）, "servername": str, "read_timeout_ms": int}`；
>     `version_num` = **Go `tls.VersionTLS13` 口径**（0x0304）；`cipher_id` = IANA 套件号
>     （= Go 的 `tls.CipherSuite` 常量值）；`cipher` = **Go `tls.CipherSuiteName` 口径**
>     （`TLS_AES_256_GCM_SHA384`，不是 mbedtls 的 `TLS1-3-AES-256-GCM-SHA384`）；
>     `stage ∈ ""|"resolve"|"socket"|"connect"|"tls"`。
>   · `tls_send(id, data)` → `{ok, n, err}`（失败时 `n` = 已写出字节数）。
>   · `tls_recv(id, maxlen)` → `{ok, data, n, eof, timeout, err}`（`close_notify`/FIN ⇒ `eof=true`，**非错误**）。
>   · `tls_close(id)` → bool（幂等；重复关闭返回 false）。
> 门 `examples/m150_tls_crypto/`：`corpus.txt` **148 条**（md5 47 + pbkdf2 81 + PG md5 认证 20）
> ⇒ 与 **Go 本尊**（crypto/md5 + crypto/hmac·sha256 手写 PBKDF2）**195 行逐字节**对拍 ×
> **VM+C 双轨** + 自断言 **26 条** + 解释轨冒烟 11 条；TLS 侧用**受控 Python TLS 服务端**
> （自签证书）把 PuXian 与 **Go `crypto/tls`** 放**同一个服务端**上跑同一套动作（实现无关子集
> 逐字节一致 + `tls.CipherSuiteName(px_cipher_id) == px_cipher` + 服务端 `sni_callback`
> 确实收到显式 `servername` + IP 字面量**不发** SNI）+ **3 道负控**（md5 只取 15 字节 /
> pbkdf2 钳位改 2 / TLS 缺省改校验证书 ⇒ 全判红）。
> M149（2026-09-20，qg-issue 87 第 31 轮）：**TCP「带超时 + 可辨别失败」族** —— 旧 `tcp_*` 的**失败面**
> 表达不出 Go 的 `net`（连接失败**杀进程**、无连接超时、`tcp_recv` 把 EOF/超时/出错**都返回 ""**），
> 于是「网络是常态故障源」的客户端（Redis / PostgreSQL / 任意带 deadline 的协议）**无法移植**。
> 新增四个 native（与旧 `tcp_*` **并存不覆盖**，一律返回结果 dict、**永不杀进程**）：
>   · `tcp_connect_ex(host, port[, opts])` → `{ok, fd, addr, peer, stage, errno, err}`；
>     `opts = {"timeout_ms": int, "nodelay": bool}`；`stage ∈ ""|"resolve"|"socket"|"connect"`；
>     **默认 setsockopt(TCP_NODELAY,1)**（Go `net.Dial` 对 TCP 默认开启）；成功时 `peer` = Go
>     `RemoteAddr()` 形态（`ip:port`），`addr` = 数字地址（IPv6 带方括号，与失败路径同形）。
>   · `tcp_opt(fd, opts)` → `{ok, nodelay, keepalive, read_timeout_ms, write_timeout_ms, errno, err}`：
>     **改完回读（getsockopt）并返回生效值** ⇒ 超时配置**可编程验证**（否则只能"相信"）；
>     缺键=不改；`*_timeout_ms = 0` = **无限**（`SO_RCVTIMEO`/`SO_SNDTIMEO` 清零）。
>   · `tcp_recv_ex(fd, maxlen)` → `{ok, data, n, eof, timeout, errno, err}`：`n==0 ⇒ eof=true`
>     （对端 FIN，**非错误**）；`EAGAIN/EWOULDBLOCK ⇒ timeout=true` + `err="i/o timeout"`
>     （Go `os.ErrDeadlineExceeded` 文案）。**EOF / 超时 / 出错三者可辨别**。
>   · `tcp_send_ex(fd, data)` → `{ok, n, timeout, errno, err}`：循环写完（EINTR 续写），
>     失败时 `n` = **已写出**字节数（对齐 Go `Conn.Write` 的 `n`）。
> 门 `examples/m149_tcp_deadline/`：**受控服务端**（独立进程，按首行 mode 扮演沉默/问候即关/
> 分段/大包/收取/立即关）⇒ VM+C 双轨各 **53 断言**（连接超时 300ms 被真正遵守、黑洞地址 errno=110、
> refused=111、解析失败 stage=resolve、`nodelay` 默认 true、读超时 ≥250ms 且 errno=EAGAIN、
> EOF≠超时、分段无帧边界、100000 字节收发、对端关闭后写 EPIPE）+ 解释轨冒烟 9 断言 +
> **3 道负控**（去掉连接超时 / 关掉 NODELAY 默认 / 把 EOF 报成非 EOF ⇒ 全判红）。详见事实 128–130。


---

## 0. 三件套先记住

1. **`.px` 文件 = 程序/模块**；注释 `#`；`##` 开头为文档注释（px doc 生成 API 文档）。
2. **运行**：`tools/px run hello.px`（解释，秒起）· `tools/px build hello.px`（生成 C→gcc 静态二进制，`<目录>/build/hello`）。
3. **import**：`import std.collections` / `from std.collections import unique` / `import "rel/path.px"`；import 只注册定义**不执行**模块其它顶层语句——但模块顶层 **let/var/const 声明随合并导出**（M70-S3：初始化表达式在 import 方程序启动时执行一次 = 模块级状态槽）。

## 1. 语言速查

### 类型与字面量

| 类别 | 写法 |
|---|---|
| int / float / bool / null | `42` `3.14` `-5` `true` `false` `null` |
| str | `"双引号"` 支持 `${expr}` 插值、转义 `\n \t \"`；多行 `"""..."""` |
| list | `[1, 2, 3]`（**M70：括号内可换行** `[\n1, 2,\n3]`；追加 `.append(x)`） |
| dict | `{"k": "v"}`（**键限 str**） |
| bytes | `bytes("abc")` 二进制视图，配 `bytes_*` 族 |

### dict / list / str 操作（易错重点）

```px
var d = {}                      # 空 dict：M129 起可直写（此前 {} 是 null，旧写法 json_parse("{}") 仍可用）
d.set("a", 1)                   # 写键：.set(k, v)（无 d[k]=v 语法）
if d.has("a"):                  # 查键 .has(k)
    var v = d["a"]              # 读键 d[k]
var xs = []
xs.append("x")                  # list 追加 .append
print(len(xs), xs[0])           # 多参 print 空格分隔
var parts = split("a,b", ",")   # str 工具：split/join/trim/to_upper/to_lower/
                                #   contains/replace/starts_with/ends_with/切片 a[1:3]
```

### 控制流 / 函数 / 错误 / 并发

```px
# if/elif/else · for/while/break/continue · match/case
for i in range(5):
    if i % 2 == 0:
        print("even", i)

def add(a, b):                  # 函数 def（可默认参数 def f(a, b=1)）
    return a + b
var doubler = fn (x): x * 2     # 匿名函数 fn
var r = map([1, 2, 3], fn (x): x + 1)     # 高阶：map/filter/reduce/sorted

# 错误通道（唯一）：Result/Option
def div_safe(a, b):
    if b == 0:
        return Err("div by zero")
    return Ok(a / b)
var x = div_safe(4, 2)          # Ok(v)；is_ok()/is_err()/unwrap()/v? 解包
# ⚠️ `?` **仅函数内可用**（顶层用即 R1004）；`!` 强制解包（Err/null ⇒ R1004）

# 并发：spawn 真并发 + channel 阻塞通信 + select 声明顺序优先（M523）
# ⚠️ M115 实测更正：通道收发是**方法**写法 `ch.send(v)` / `ch.recv()`；
#    速查包旧版写的 `send(ch, v)` / `recv(ch)` **不存在**（直接报 E2001 意外的 token: send）。
var ch = chan(2)
spawn fn ():
    ch.send("hi")
print(ch.recv())

# 列表推导/切片/字符串插值/管道
var sq = [x * x for x in range(5)]
var s = "val=${x}"
print("upper=" + to_upper("px"))
```

### ⚠️ 语言事实与坑（写代码前必读）

1. **`{}` 字面量 = 空 dict（M129 起；qg-issue 87 缺陷 15）** —— 此前求值为 `null`（导致「空字典字面量」在语言里没有写法，只能 `json_parse("{}")`）。旧写法仍可用、行为一致；空 dict 与空 list 一样是**假值**。
2. **无 `d[k] = v` 赋值**；dict 写用 `.set(k, v)`、查 `.has(k)`、读 `d[k]`。
3. **表达式可跨行（M70 起；M116 修好"闭合行缩进"）**：list/dict/调用参数/元组/索引在括号（`[` `(` `{`）内可换行（含尾部逗号），语义与单行等价；**括号内续行完全不受缩进栈约束** —— 闭合括号比语句更深（`return [1,\n            2]`）或顶格（`2]` 对齐第 0 列）都合法（M116 前：续行更深会在行尾多弹一级缩进，**把外层代码块提前结束**，报错行号还指向下一行行首）。但 `=` 后、二元/一元运算符后仍**不能**换行（语句边界以换行为准，需续行用括号包裹，如 `let x = (\n  a + b\n)`）。
4. **dict 键限定 str**；键非 str 先 `str(k)`。
5. **`let` 不可变**（重新赋值报错），要改的用 `var`。
6. **顶层 `var`/`let` = 全局状态槽（M70-S3）**：主程序与 import 模块的顶层 var/let 声明均可跨函数访问/读写（var 可写、let 只读报 E3002；import 方启动时初始化一次，同名冲突用户值优先）；写**纯函数库**仍建议显式传参（确定性优先）。
7. **import 无副作用**（不执行模块顶层函数调用/裸赋值等语句）；仅模块顶层 var/let/const **声明**随合并导出并初始化一次（M70-S3，模块级状态槽的必要初始化，非任意副作用）。
8. **编译模式全功能**（native **387** 全部可调，名册见 `docs/native_index.json`；`--no-xxx` 裁剪后不可达的 native ⇒ `R1001`）；**解释模式（pxi）M68 后同样零 extern def 可达全部 native**——但极端底层（ffi/指针）语义以编译产物为准。
9. **stdlib 内参数名不用 `fn`**（`fn` 是匿名函数关键字），用 `f` 等。
10. 注释/字符串里长行可加 `# noqa` 供 `px lint` 跳过。
11. **pxi（解释器）为 Mini 子集：不支持 `spawn`/`chan` 等并发关键字** → 并发/服务端（http_serve/ws_serve 等常驻回调）程序用 `px build`；纯计算与客户端脚本 pxi/编译双模式皆可。
12. **pxi 的脚本参数必须在最后一个**（`selfhost/interp.px`：`let f = a[len(a) - 1]`）：直接调 `bootstrap/pxi` 要写 `pxi [数据文件...] script.px`；**写反会把数据文件当源码编译**，报 `未定义变量: 'xxx'` / `读取文件失败`，与真实病因（参数顺序）毫不相干。`tools/px run`（M106-S4 起）已自动把脚本置于末尾，`px run script.px [args...]` 可放心用。
13. **性能红线（写热循环前必读，M107-S0 实测）**：
    - **全局名访问 ≈40~50 ns/次**（顶层 `var`/`let`、native、`def` 皆然）。百万级热循环把**循环体内用到的全局名**（含循环上界、累加器、被调函数）先取到 `var` 局部：VM 轨 1MB 实测 **195 ms → 105 ms（1.9×）**（C 轨 97 ms → 20 ms）。小循环无感，大循环建议照做。
    - `s[i]` / `len(s)` / `for ch in s` 对 `str` 自 **M106** 起为**摊还 O(1)**（修复前 O(n²)：64KB 逐字符扫 4.74s→0.03s）。但**大文本逐字符**仍优先 `bytes(s)` 视图 + `bytes_get` / `b[i]`（bytes 下标本就是 O(1)，且无 rune 解码开销）。
    - **`{n,}` 无上限量词正则有 O(n²) 风险**（64KB 命中输入 8.8 s；固定 `{20}` / 纯字面 0 ms）——M107-S1 修。此前对**大文本**做密钥/敏感串扫描，先用**字面前缀预筛**（如 `contains(s, "sk-")` 为假即跳过该正则）。
14. **保留字坑（M115 实测，ws-ddns PuXian 化当场踩）**：`self` / `pub` / `send` / `recv` / `capture` / `trait` / `impl` / `match` … 都是**关键字**，
    不能当变量名（`var self = …` / `var pub = …` → `E2001 期望变量名，实际得到 self|pub`）。写端口/系统代码时 `self` 是高频命名，请改用 `exe` / `this` / `srv` 等。
    **M128 补充**：`from` 同样是保留字（`var from = ""` → `E2001 期望变量名，实际得到 from`；api-server 移植 `handlers_session.go` 的变量名 `from` 当场踩到，改名 `src`）。
15. **`args` 必须写成 `args()`**（M115 修）：此前解释轨**未注册**该内置名 ⇒ `px run` 下裸写 `args` 报 `R1001 未定义变量: 'args'`（仅编译产物可用）；
    且两轨形状不一致（解释轨给的是宿主 argv `[<path>/pxi, 用户参…, 脚本]`）。现已规范化：`px run s.px a b` 与编译产物同为 **`[程序, a, b]`**。
16. **`env_set` 的遮蔽坑（M115）**：解释器内置分发层 `selfhost/ibuiltin.px` 与编译器内部的 `selfhost/env.px`（变量环境）**同处一个编译单元**，
    而 `env.px` 里有同名 PuXian 函数 `def env_set(env, name, value)` ⇒ 在 ibuiltin 里直接写 `env_set(a, b)` 会**静默绑到内部辅助函数**上
    （报 `运行时错误 [env_set 行40]: 期望整数，实际是 string`，行列完全指不到病根）。新增宿主 native 若与 `selfhost/*.px` 内部函数同名，分发层**必须走 `ffi_call("名字", [...])`** 按名调用。
17. **`def main()` 是自动入口，别再手写 `main()`（M115 实测）**：定义了 `def main()` 时，**程序会在所有顶层语句之后自动调用它一次**（编译轨/解释轨一致）。
    若在文件末尾再显式写一行 `main()`，**整个程序会跑两遍**（实测：服务端日志重复、签名器会 spawn 两个守护进程、写文件写两次）。
    仓库内 `tools/gen_ecosystem.px`、`examples/repro_h2_vhost.px` 曾踩此坑（M115 修正）。
    **M116 起 `px lint` 会报 `L009` 告警**（只告警不改语义），见到就删掉那行。
18. **dict 缺键：两条轨都报 R1008（M116 统一）**：`d["缺的键"]` / `d.缺的字段` 在**编译轨与解释轨都**是运行时错误
    `R1008 字典没有键 'xxx'`（进程以非零码退出）。M116 前编译轨**静默返回 null**、解释轨才报错 ——
    实测后果：`str(r["role"])`（键缺失）在编译轨下得到字符串 `"null"` 并**被写进数据库**，是"静默数据损坏"。
    正确写法是**先守卫**：`if d.has("k"): ... d["k"] ...`（`{}` 自 M129 起是空 dict，见第 1 条）。
19. **服务端 handler 出错 → 500（M116）**：`px_serve` / `http_serve` 的 handler / middleware 内抛运行时错误时，
    客户端收到 **`500 Internal Server Error`**（body 说明现场在服务端 stderr），**服务继续可用**。
    M116 前：VM 轨（协程化 handler）客户端收到 **`204 No Content`**（= 成功语义，客户端与监控全部误判、现场只在 stderr）；
    C 轨/同步轨更糟 —— 错误直接打穿到进程级，**整台服务器退出**（后续请求 Connection refused）。
    写 handler 请把"可能失败"的路径显式 `return {"status": 500, "body": ...}`，别指望它自己变成 500。

20. **`/` 是浮点除（int/int → float）**：`7/2 = 3.5`、`6/3 = 2.0`，`type(7/2) == "float"`。
    从 Go/Java/C 移植时**照抄 `a / b` 会静默算出小数**（实测：ws-install 的八进制权限位转换、
    人类可读大小格式化当场算错）。整除写 `int(a / b)`（向零截断）或 `floor`。
    另：超过 2^53 的整数经 `/ 1` 会丢精度（`9007199254740993/1` → `9.007199254740992e+15`）。
21. **`join(sep, list)` 分隔符在前**，与 `split(s, sep)` 相反（M117 实测：写错时错误信息是
    "join 分隔符需要 string"，指不到病根）。速查包此前未标签名 —— 本表已补。
22. **`env(name)` 变量不存在返回 `null`**（Go `os.Getenv` 返回 `""`）：`str(null) == "null"`，
    直接拼进配置就是**静默污染**；请先判 `null` 再取值。
23. **`str(bytes)` 返回占位符 `"<bytes N>"`**（不是内容、也不报错）—— bytes→str 用 `bytes_to_str`；
    `len(bytes)` 不支持（用 `bytes_len`）。
    **写盘面（M469 起）**：`write_file` / `write_file_opt` / `append_file` / `append_file_opt` / `write_at`
    接受 bytes 并**原样写出**（二进制安全、内嵌 NUL 原样）；`write_bytes` 仍是无 mode 场景的入口（返回 bool）。
    M469 之前同五个入口把 bytes 串化成 9 字节 `<bytes N>`（静默数据损坏，缺陷 1027），已修。
24. **`read_file` 支持伪文件（M117 修）**：`st_size==0` 的 `/proc`、`/sys` 文件此前读出**空串**
    （`/proc/sys/kernel/hostname` 读不到主机名）；现按块读到 EOF。补充：`read_file` 读不存在路径是**报错**，不是返回空串。
25. **HTTP 客户端返回类型不是统一的**（M117 起连接阶段也受超时约束）：
    - `http_get(url)` 成功 → **str**（body），失败 → **Result(Err)**；`http_request(...)` 成功 → **dict**，失败 → **Result(Err)**；
    - 因此**不能**直接 `.is_err()`（成功时抛 `R1007 dict/string 没有方法 is_err`），正确写法是先 `if type(r) == "result":` 再判；
    - `opts.timeout_ms`（默认 30000）**含连接阶段**（M117 前只管收发，对不可达对端会挂到内核重传超时）。
26. **正则支持 POSIX 字符类（M117 起）**：`[[:space:]]` / `[[:digit:]]` / `[[:alpha:]]` / `[[:alnum:]]` /
    `[[:upper:]]` / `[[:lower:]]` / `[[:xdigit:]]` / `[[:blank:]]` / `[[:punct:]]` / `[[:print:]]` /
    `[[:graph:]]` / `[[:cntrl:]]`。**M117 前**这些写法**静默不匹配**（`regex_search` 返回 `null`，不报错）；
    现未知类名（`[[:nope:]]`）**直接报错**。注意 `\s` 系列一直是支持的。

27. **字符串插值里可以写转义引号了（M118）**：`print("v=\${d[\"k\"]}")`、`print("\${contains(s, \"x\")}")` 两轨都合法。
    M118 前报 `E1001 非法字符: '\'`（位置指向反斜杠，与病根"插值扫描不认转义"无关）。
    注意：插值内的嵌套字符串仍以 `\"` 为定界符书写。
28. **匿名函数支持多行体（M118）**：`var f = fn (x):` + 换行缩进块；**调用实参位**同样支持
    （`map(ys, fn (x):` + 换行语句体，括号内 lexer 不产 INDENT/DEDENT，parser 按换行解析到 `)`/`]`/`,`）。
    M118 前这两处都报 `E2001 意外的 token: 换行`——**速查包 §1 自己的示例就编译不过**。
29. **`spawn` 只支持直接函数调用（`spawn f(args)`）**；`spawn fn (): …` / `spawn <闭包>` 现在是
    带源位置的 `E2011`（含两种可用写法）。M118 前 VM 轨把**编译器内部函数名 + AST dump** 抛给用户，
    C 轨甚至把错误文案当 C 代码返回。
30. **`int_to_hex(n, width)` 是「取低 width×4 位」，不是「转十六进制」**：`int_to_hex(12345678901, 1) == "5"`、
    `int_to_hex(255, 4) == "00ff"`。移植 Go 的 `%x` 请用 `int_to_hex(n, 16)` 再去前导零。
31. **Result 没有「取错误值」原语**：只有 `is_ok/is_err/unwrap`（`unwrap` 在 Err 上 panic）。
    移植 Go 的 `(val, err)` 双返回时只能从 `str(Ok(v)) == "Ok(v)"` / `str(Err(e)) == "Err(e)"` 剥壳。
    （原生缺口：建议补 `unwrap_err`/`expect`。）
32. **`fn` 也是保留字**：`var fn = json_parse("{}")` → `E2001 期望变量名，实际得到 fn`（改用 `fndef` 等）。
33. **括号内可跨行续行（M119，Go/Python 语义）**：`(` `[` `{` 内，长表达式可在**运算符处**换行，
    以下都合法 —— 运算符放行尾：`print("a" +` ⏎ `"b")`；运算符放行首：`print("a"` ⏎ `+ "b")`；
    多行字典**不需要尾逗号**：`{"k": "v"` ⏎ `}`。
    M119 前：行尾 `+` → `E2001 意外的 token: 换行`；行首 `+` → `E2001 期望 ')'，实际得到 +`
    ⇒ 长表达式只能挤成一行（**编译器自身源码亦被迫如此**，supervisor 加一行日志就撞上）。
    边界：**括号外行尾**运算符自 M129 起同样续行（见第 43 条，Go 自动分号插入语义），
    **括号外行首**运算符仍报错；括号内**行首**的一元运算符
    （`-` `~` `not`）不参与续行（与「新语句以一元运算符开头」歧义）—— 把运算符写到行尾即可。

34. **缺键 = 运行时错误 `R1008`（M116 起三轨统一；M120 起配套完善，口径=「保持严格」）**：
    `d["缺失键"]` 不返回 `null`，直接报错杀进程（非协程路径 rc=1）。**可选键必须显式守卫**：
    `if st.has("k"): … st["k"] …`（嵌套逐层守卫）。`d.get(k, 默认)` 的默认值**只覆盖「键不存在」**，
    键在而值为 null 仍返回 null。（`{}` 自 M129 起是空 dict，见第 1 条 —— 此前是 null。）
    迁移指引（逐条错误码表 + 存量扫法 + ws-core 案例）：**`docs/DICT_STRICT_MIGRATION.md`**。
35. **索引/字段/方法族的错误码三轨一致（M120）**：dict 缺键 `R1008: 字典没有键 'k'` · 结构体缺字段
    `R1008` · 其它类型缺字段/无方法 `R1007: 类型 <t> 没有方法 'm'` · 索引越界 `R1003` ·
    键/参数非字符串 `R1002: 方法 has 参数 1 需要 string`。
    修前编译轨这批错误**不带错误码**、且文案用「对象」而非「类型」（按码匹配的工具会漏）。
36. **协程内运行时错误不再静默（M120）**：隔离语义保留（宿主继续；handler 出错给客户端 500），但
    ① 隔离时打印 `[px-coro] 协程运行时错误已隔离（第 N 次…）`；② **进程正常退出时返回 1**
    （修前 rc=0 = 假成功：顶层工作全在协程里的服务/守护崩了也报「成功」）；
    ③ `PX_SPAWN_ISOLATE=0`（立即终止语义）修前**在 VM/px-coro 轨无效**，M120 起两条隔离路径都生效。
37. **编译轨实参类型不校验会段错误（M120 修 dict 五方法）**：`d.has(1)` 修前编译轨
    **SIGSEGV rc=139**、解释轨友好报 `R1002`；现编译轨同样 `R1002`。**同族**（`startswith` 等内建）
    尚未收口 —— 键/参数来自外部数据（`json_parse`）时先用 `type()` 判型。

38. **JSON 序列化有两个原语，别拿错（M129，qg-issue 87 缺陷 16）**：
    - `json_stringify(v)` —— **插入序**、不做 HTML 转义、控制字符**裸输出**（可产出非法 JSON）、浮点 `%g`（6 位有效数字，**会丢精度**）。
    - `json_stringify_go(v)` —— **对齐 Go `encoding/json`**：dict 键**递归按字节序排序**、`<` `>` `&` → `\u003c \u003e \u0026`、
      控制字符 → `\u00XX`、U+2028/9 → `\u2028/9`、非法 UTF-8 → `\ufffd`、浮点走**最短往返**、
      `bytes` 按 Go `[]byte` 出 **base64**。
      可选第二参：`json_stringify_go(v, {"sort_keys": false, "escape_html": false})` ——
      Go 侧 **map 排序 / 结构体保声明序**，而 PuXian 里二者都是 dict，故排序必须可关：
      遇到"map 里嵌结构体"的响应（如 `{"agents":[ExternalAgent…],"ok":true}`）用
      `{"sort_keys": false}` 并**手工按字母序 set 外层键**。
    凡"移植 Go 代码"或"要输出给人/机器对齐的 JSON"（响应体、落盘配置文件）一律用 `json_stringify_go`；
    `json_stringify` 保留给"内部紧凑编码、不关心键序"的场景。**两者不可混用比较**。
39. **`type()` 对字符串返回 `"string"`，不是 `"str"`**（M129 实测）：`type("a") == "string"`、
    `type([1]) == "list"`、`type(json_parse("{}")) == "dict"`、`type(1) == "int"`、`type(null) == "null"`、
    `type(true) == "bool"`。与 native 报错文案里的 `str` **不一致** —— 写类型分派时用错会**恒 false**
    （不报错，静默走错分支）。
40. **`sqlite_query` 的 dict 键 = SQLite 返回的**列名**（M129，qg-issue 87 缺陷 20）**：
    `SELECT COALESCE(base_url,'') FROM ...` 的键是字符串 `"COALESCE(base_url,'')"`，
    `r["base_url"]` 取不到（返回前先 `r.keys()` 看一眼最省事）。
    移植 Go 的 `rows.Scan`（**按位置**取值）时**必须写 `AS` 别名**，否则字段恒空 —— 且写库路径会把空值写回去（静默清库）。
41. **闭包捕获：轨间语义分叉（M129，qg-issue 87 缺陷 21）**：
    - **字节码 VM 轨（`px build` 默认）**：闭包为 M89-S3 **P1「无捕获」**版 —— 闭包体里引用**外层函数的参数/局部**
      会退化成全局名查找 ⇒ 运行期 `未定义变量` 或取到 null。**只能捕获模块级全局**。
    - **C 轨（`px build --c`）**：M129 起**真词法捕获**（upvalue cell，按引用）。
    - **解释器轨（`px run`）**：env 链，一直是真捕获。
    ⇒ 写**需要捕获外层局部**的回调（`with_db(cfg, fn(db): …)` 这类）时，字节码轨会报"未定义变量"。
    规避写法（P2 落地前）：把事务体**内联展开**，或把所需值作为**显式参数**传入；
    同时注意 `for` 循环里创建的闭包在解释轨是**每次迭代新绑定**。
42. **`os_capture`/`os_spawn_capture` 的 opts**（M129，缺陷 7）：`{"stdin_data": "…"|bytes(), "stdin": "/path", "cwd": "/tmp", "env": {...}, "group": true, "timeout_ms": 3000}`；
    `os_capture` → `{rc, stdout, stderr}`（分离），`os_spawn_capture` → `[rc, output]`（合并）。
    ⚠️ `os_popen` 的 stderr **未重定向**（会漏进宿主 stderr，缺陷 14 待修）。


43. **「行尾运算符续行」（M129，qg-issue 87 缺陷 33）**：长表达式**可以**这样写 ——
    ```px
    var s = "a" +
            "b"
    var ok = x == "ab" and
             y == 3
    ```
    规则 = Go 的自动分号插入：**上一 token 是双目运算符**（`+ - * / // % ** == != < > <= >=
    and or & | ^ << >> >>> ?? |> = += …` 以及 `.` `?.` `=>` `,`）时，换行**不是**语句分隔符，
    且下一行的缩进**不参与缩进栈**（等价括号内续行）。
    ⚠️ **仍是错误**的写法：把运算符放到**下一行行首**（`a` 换行 `+ b`）—— Go 也不接受；
    `not` 是一元前缀，不在续行表内；`:` 是块头终止符，**绝不**参与续行（否则吞掉所有缩进块）。
44. **`json_parse_opt(s) → Ok(v) | Err(msg)`（M129，缺陷 38）**：**解析外部 JSON 必须用它**。
    裸 `json_parse` 遇到畸形输入会 `px_error` —— 在 `http_serve` 里表现为 **500**
    （而 Go 的 `json.Unmarshal` 只是返回 error，由调用方按零值处理，这是 HTTP handler 的常态）。
    失败**不打印、不退出、不污染 stderr**；不支持嵌套调用（捕获点只有一个）。
    配套 stdlib 便捷函数：`px/util.px::json_parse_safe(s)`（失败返回 `null`）。
45. **`hex_to_bytes("")` 返回零长度 `bytes`（M129，缺陷 34）**：与 Go `hex.DecodeString("")` 一致。
    此前返回 `null` ⇒ `bytes_len` 直接 R1002 杀进程。顺带登记**宽容差异**（缺陷 36）：
    本实现会先剥掉空白字符再解码，Go 对空白**报错**。
46. **`null` 字符串化为 `"null"`（M129，缺陷 35）**：`str(null)` 与 `val_cstr(null)`
    （`sha256`/`base64_encode`/`hex_to_bytes` 等 native 的入参转换）现已一致。
    此前 `sha256(null)` = `sha256("0.0")` —— **静默错误结果**。仍建议：**别给 native 传 null**。
47. **`def main(): …` 会被运行时自动调用（缺陷 37）**：**不要**在文件末尾再写 `main()` ——
    会**静默执行两遍**（Go 移植里 `func main(){…}` + 顶层 `main()` 是高频写法，务必删掉后者）。
48. **`bytes` 可以直接当 HTTP 响应体（M129）**：`http_serve` 的 handler 返回
    `{"status":…, "body": <bytes>, "headers":…}`，`runtime_route.c` 支持 `PX_BYTES`。
    ⚠️ **M129 二次修订（缺陷 49）**：`http_serve(port, fn)` 这条最常用的路径走的是
    `runtime.c::px_http_build_response`，而它**原先没有 `PX_BYTES` 分支** ⇒ 返回 bytes 体时
    **响应体恒为空**（`Content-Length: 0`），状态码/其它头一切正常、**无任何报错**。
    同族另外两处（`runtime_route.c::route_normalize`、`runtime.c::px_vhost_normalize`）本来就有。
    现已补齐（顶层 + dict 两处），并加最小复现断言。**凡二进制响应必跑一次端到端 curl 自查**。
    返回**二进制**（zip/图片/音视频）**必须**用 `bytes`：走 `str` 会因「str 不能承载内嵌 NUL」
    在第一个 `0x00` 处**静默截断**。
49. **stdlib `url.px`（M129，缺陷 32）**：`url_query_escape` / `url_values_encode`（键字节序排序）/
    `url_query_unescape` / `url_parse`（`path` 为**解码后**值，`+` 不当空格）。native 表里
    **没有**任何 URL 编码原语，签名类代码务必用本模块而非手搓。
50. **`fn` 是保留字（缺陷 4 补充）**：`fn` 不能当变量名/循环变量/参数名（`for fn in …` → E2001）。
    另注意 `t`、`s` 这类短名极易**遮蔽**项目里的同名函数（如 i18n 的 `t()`）—— 遮蔽后调用会 500。

51. **`int(str)` / `float(str)` 是「严格」解析（M184 收口 · 第三方 registry-px 的 PX-DEF-002）**：
    trim（space/\t/\n/\r 四种，与 `trim()` 同集）后必须**整体合法**，否则
    `R1002 无法将 '<原文>' 转为 int/float`（三轨同码同文；对齐 Python `int()/float()` 与 Go `strconv`）。
    · `int` 仅十进制 `[+-]?[0-9]+` ⇒ `int("12ab")` / `int("abc")` / `int("")` / `int("1e3")` /
      `int("0x10")` / `int("1.5")` **全部报错**（修前分别给 12 / 0 / 0或报错 / 1 / 0 / 截断）；
    · `float` 十进制 + 指数，另有 `inf`/`infinity`/`nan` 白名单（可选符号、大小写不敏感）；
      `strtod` 会吃的 `0x10` 十六进制浮点被**显式拒绝**（Python 亦拒绝）。
    ⚠️ 字符→数字**不要**用 `int(c) - int("0")`：十六进制逐位转换的惯用写法
    `int(c) - int("a") + 10` 在 `c` 非数字时**现在是报错**（修前静默算成 10 ——
    `stdlib/yaml_lex.px::yl_hexv` 曾因此把 YAML `\uXXXX`/`\xNN` 解错，只要含字母 a-f）。
    **正确姿势 = 查表**：`index_of("0123456789abcdef", to_lower(c))`。
    ⚠️ 历史口径（M130 缺陷 60 与缺陷 47 的旧记载本条已合并）：修前**两轨不一致** ——
    编译轨 `atoll/atof` 宽容前缀（`int("12ab")=12`、`int("abc")=0`），解释轨对空串单独报错；
    M184 起统一为**响亮拒绝**（静默错值正是"响亮优于静默"要消灭的一类，同 M163/M166/M179）。

52. **文件锁 / 权限 / `open` 原始 flags（M130，缺陷 56/57/58）**：
    - `flock(fd, op)` → `0` 成功 / `-1` + `os_errno()` 失败；
      op = `LOCK_SH=1 / LOCK_EX=2 / LOCK_NB=4 / LOCK_UN=8`（可按位或，如 `2|4`）。
      **BSD 锁语义**：进程退出或关闭 fd 即释放 ⇒ 无 stale 锁文件（PID 锁的正确基础）。
      对照：`fcntl(fd, cmd[, arg])` 的 arg **只收 int/bool**，**传不了 `struct flock*`**，
      POSIX 记录锁（`F_SETLK`）**表达不了** ⇒ 要锁文件用 `flock`。
    - `chmod(path, mode)` → bool（= Go `os.Chmod`）；失败 `false` + `os_errno()`。
    - `open(path, flags_int[, perm])`：**原始 flags** 形态（新增）。
      `open(p, 0o100|2, 0o644)` 即 Go `os.OpenFile(p, O_CREATE|O_RDWR, 0644)`（**不截断**）——
      字符串形态（`r/w/a/rw/w+`）表达不了"有则开、无则建、不截断"（`w+` 带 `O_TRUNC`），
      也表达不了 `O_EXCL`。字符串形态**行为零变化**。
      ⚠️ 第三参只在第二参是 int 时可用。
## 2. native 内置速查（**387** 全量见 `docs/native_index.json`，本表为常用）

### 核心 / 值
`print` `len` `range` `type` `str` `int` `float` `bool` `assert` `input` `exit` `sleep` `abs` `sqrt` `min` `max` `pow` `sorted` `reversed` `sum` `map` `filter` `reduce` `contains` `env`（⚠️ **变量不存在返回 `null`**，不是 `""` —— `str(null)` 会得到 `"null"`，取值请先判 null） `args()`（**调用式**：`px run s.px a b` 与编译产物同形 `[程序, a, b]`——M115 修；见 §1.1 事实清单）
· 易错：`join(sep, list)` 分隔符在前（见下）· `/` 是**浮点除**（见 §1.1 事实 20）`gc` · 数学（M59）：`sin/cos/tan/atan2/floor/ceil/round/log/log10/exp/random/random_int/random_seed` + 常量 `pi/e`
> **M72 诊断（Issue 9/10）**：`print/println` 已**逐行实时**（管道/journald 下不再攒 8KB）；`flush()` 显式刷 stdout/stderr；`print_err(...)` 输出到 **stderr**（渲染同 print）。**编译产物运行时错误带 .px 源位置**：`运行时错误 [函数 行N]: 消息`（pxi 解释器本就带 `错误 [code] 行:列`）。**spawn 协程内运行时错误默认隔离**（打印现场后宿主继续；`PX_SPAWN_ISOLATE=0` 关 → 回退原 exit 语义）。

### 文件系统
`read_file(path)` → str · `write_file(path, s[, mode])` · `append_file` · `exists` · `list_dir`（不存在/非目录 ⇒ **终止进程**，响亮）· `list_dir_opt(path)` → `Ok(list) | Err(msg)`（**M184 新增**安全变体 · 第三方 PX-DEF-014；`Err` 文本形如 `fs: 读取目录失败 <path>: No such file or directory (os error 2)`）· `mkdir(path[, mode])` → **bool**（M184：成功**或**已存在且确实是目录 ⇒ `true`；同名**非目录**（普通文件）或任何一层失败 ⇒ `false` —— 修前恒 `null`，`if mkdir(d):` **永远为假**。mode 作用于**所有新建层级**，对齐 Go `os.MkdirAll`）· `remove` · `read_at/write_at`（随机；**read_at**：`offset > file_size` ⇒ 响亮 `io: 读取越界`，`offset == file_size` 或部分越界仍截断返回（顺序读合法形态）· M520 缺陷 1102）· `file_size` · `fsync_file` · `truncate_file` · `read_bytes/write_bytes`（bytes 读写）

### JSON / 编码
`json_parse(s)` → dict/list/标量 · `json_stringify(v)` → str · `json_path(d, expr)` / `json_path_set` · `base64_encode/decode` · `int_to_hex/hex_to_int` · `bytes_to_hex/hex_to_bytes`

### bytes 二进制
`bytes(s)`（⚠️ **`str(bytes)` 得到的是占位符 `"<bytes N>"`，不是内容**，也不报错 —— bytes→str 必须用 `bytes_to_str(b)`；`len(bytes)` 不支持，用 `bytes_len(b)`）`bytes_len` `bytes_get/set`（⚠️ **`bytes_set(b,i,v)` 是 COW：返回新 bytes，`b` 本身不变** —— 逐字节改写循环退化成 O(n²)；大 buffer 改写用 `write_at`/`mem_write`）`bytes_slice`（⚠️ **半开区间 `[start, end)`，第三参是结束下标不是长度**：`bytes_slice(b,1,3)` 得 2 字节；负/越界一律 clamp，`start>=end` ⇒ 空 bytes）`bytes_concat` `bytes_to_str` `int_to_bytes` `bytes_to_int` `bytes_to_dec`（**精确十进制，≤16 字节**，见事实 227）`bytes_base64` `bytes_find` · **运算符（M397 起）：`a + b` 拼接 → bytes · `x in b` 子串判定**（`bytes + string` **不隐式转换**，响亮 R1002；见事实 267）· `bit_count` `bit_length`

> **M475 四条口径（此前是静默错答案，现已响亮；改代码前先看这里）**：
> · `bit_length(n)` 按 **uint64 位模式**计数：`bit_length(0)=0`、`bit_length(-1)=64`、`bit_length(-256)=64`
>   （与同一按位域的 `bit_count(-1)=64` 同域；修前负数一律给 0，与「值就是 0」不可区分）
> · `abs(-9223372036854775808)` ⇒ `R1003`（结果不可表示；修前**返回负数**）
> · `int_to_bytes(n, size[, endian[, signed]])` **值域越界 ⇒ `R1003`**（修前静默 `null`，下游
>   `write_bytes(p, null)` 会把 ASCII `"null"` 写进文件并返回 `true`）；负值无符号 ⇒ 同样 R1003
> · `bytes_find(b, sub[, start])` 的 `sub` 只收 **bytes / string**；`null`/整数/布尔 ⇒ `R1002`
>   （修前走「任意值→文本」兜底，`bytes_find(bytes("anull"), null)` 会凭空搜 `"null"` 四字节并命中）

> **M522 十条口径（静默错数据族 · 2026-12-18；改代码前先看这里）**：
> · `abs(-0.0)` ⇒ `0.0`（解释轨修前给 -0.0，与 C 轨 +0.0 分叉；现按位清符号位）
> · `json_parse("1e999")` 等越界数值 ⇒ **R1006**（修前静默 +inf，再序列化产出非法 JSON）
> · `json_stringify_go(±Inf/NaN)` ⇒ **R1006**（修前静默 null —— 与 Go `encoding/json` 的 error 相反）
> · `hex_to_bytes` 畸形输入（奇数长度 / 非 hex）⇒ **R1002**（修前静默 null；空串仍返回 0 字节）
> · `pow(int,int)` 溢出 / 指数 > 63 ⇒ 走 float（修前回绕：pow(2,63) 为负、pow(2,64)=0；且大指数挂死）
> · 写盘族 `write_bytes` / `write_at` / `write_file` / `append_file` 的 data 只收 str|bytes，其余 ⇒ **R1002**
>   （修前静默 str() 串化：write_bytes(p,null) 落 "null"）
> · `bytes_concat` 实参只收 **bytes**（str/int/null ⇒ R1002；修前静默串化）
> · `sv_satisfies` / `sv_best` 范围语法不认识 ⇒ **panic R2001**（修前静默 false；子集 ^ ~ 精确 * x 不变）
> · 子进程 exec / chdir / open 失败 ⇒ rc 仍 127，**stderr 带** `px: exec 失败(<cmd>): <strerror>`
> · `time_parse`：支持 `%I`（1..12）/`%p`（AM/PM，12AM⇒0 点、12PM⇒12 点）· `%z` 必须出现在输入里 ·
>   秒 60 拒（闰秒不折叠；尾部多余文本仍 null）

### 时间 / 定时 / 调度
`now()`（**本地时间字符串** `YYYY-MM-DD HH:MM:SS`）`now_ms()` `now_us()` `now_sec()`（M115：Unix 秒，配 `time_format`）**`now_ns()`**（M141：**墙钟** Unix **纳秒** = `sec*1e9+nsec`；⚠️ `now_ms`/`now_us` 是 **CLOCK_MONOTONIC**（自 boot 起算），**`now_ns` 才是墙钟** —— 移植 Go 的 `time.Now().UnixNano()` / `Format("...000000000")` 必须用它，拿 `now_us()*1000` 冒充得到的是完全不同的值与数量级）**`sleep(ms)`**（⚠️ M128 实测更正：参数是**毫秒**不是秒！runtime `bi_sleep` 按 ms 换算；`sleep(1)`=1ms、`sleep(1500)`=1500ms。移植 Go `time.Sleep(30*time.Second)` 若写成 `sleep(30)` 会少睡 1000 倍。**M195 起接受小数**：`sleep(0.5)` = **真的睡 0.5 毫秒**（纳秒精度；修前走 `int_val` 截断成 0 = 不睡））`sleep_us`（微秒） `time_format(t, fmt)` `time_parse` `tz_offset` · `set_timeout(f, ms, ...)` `set_interval` `clear_timer` · `cron("分 时 日 月 周", f)`（6 字段）

### HTTP（客户端/服务端）
客户端：`http_get(url)` `http_post(url, body[, headers])` ·
**`http_request(url, method[, body[, headers[, opts]]])`**（⚠️ **url 在前**；opts = `{timeout_ms, retries, proxy}`，
timeout_ms **含连接阶段**，默认 30000；`http_get`/`http_post` 无 opts 入口时同样受这 30s 上限约束）· **`sse_connect(url[, opts])`（M118 起支持 Unix socket + POST）**：`opts = {reconnect_ms, sock, method, body, headers, content_type}` —— `sock` 非空则走 AF_UNIX（`url` 只作请求路径），配 `method`/`body`/`headers` 即可表达「POST + JSON 体 + 鉴权头的 SSE 流」（LLM 补全的标准形状；M118 前只有 GET/TCP，这条通路无法表达）· `http_get_stream` · 服务端：`http_serve(port, handler)`（TCP 每请求回调）· `http_serve_unix(sock_path, handler)`（**Unix socket 服务端**，M82；自动清残留 + 0600）· `px_serve(port, docroot[, tls, opts])`（静态 + .px 应用服务器，opts 可 {http3:true, max_body_size, rate_limit...}）· `px_exec`（语言内嵌 .px）· `http_unix(sock, path, ...)`（Unix socket 客户端，M56）
> **M116：handler/middleware 内抛运行时错误 → 客户端收 `500`（含说明 body），服务继续可用**（此前 VM 轨收 204 静默成功、C 轨整台服务器退出，见 §1.1 事实 19）。

### WebSocket / SSE
`ws_serve(port, onmsg)` `ws_connect(url)` `ws_send` `ws_recv` `ws_close` `ws_ping` `ws_heartbeat(conn, ms, cb)` `ws_broadcast(server, msg)` `ws_connect_auto(url, ...)` · SSE：`sse_serve(port, cb)` `sse_send` `sse_close` `sse_connect(url)` `sse_read` · **M83-S6 同端口流式（http_serve/http_serve_unix）**：`http_stream(path, on_connect)` 把同端口某 path 注册为流式 SSE（on_connect(req) 内 `sse_send(req["conn"], chunk)` 逐块推、可 `sse_send` dict {event,data,id,retry}，on_connect 返回自动关闭；普通 JSON handler 同端口共存，流式路由优先；明文 HTTP/HTTP-over-unix，px_serve 面暂不接入）

### TCP / UDP / TLS
`tcp_listen/accept/connect/send/recv/close` · **`tcp_connect_ex` `tcp_opt` `tcp_recv_ex` `tcp_send_ex`（M149：带超时 + 失败不杀进程 + EOF/超时可辨别；新代码优先用这一族）** · `udp_open/send/recv/close` `udp_serve(port, cb)` · TLS：`tls_server(cert, key[, hostname])`（注册后 px_serve/WS/SSE 支持 HTTPS/WSS/TLS）

### DNS（域名解析）
`dns_lookup(domain)` → list[str]（**M84-S3**，A+AAAA 全量返回，getaddrinfo；顺序即解析器返回序）——失败（NXDOMAIN/超时/无地址记录）返回 **Err("dns: ...")**，调用方可 `is_err()`/`?` 判定（区别于空 list）。守护域名解析（bs-safeip resolve_ips 类）不再依赖 getent 外部命令代偿。
`dns_txt(domain)` → list[str]（**M103-S2a**，手写 DNS TXT 查询，**M116 起 UDP 截断自动回退 TCP**）——多记录/长 TXT 域名（`google.com` 17 条、`cloudflare.com` 28 条）此前因 TC 截断直接 Err，现按 RFC 1035 §4.2.2 自动 TCP 重发。**语义注意**：无 TXT 记录 **与 NXDOMAIN 都返回空 list（非报错）** —— 与 Go `net.LookupTXT`（NXDOMAIN 报错）**不同**，移植 Go 代码时按"空 = 无记录"处理。

### SQLite
`sqlite_open(path)` → conn · `sqlite_exec(conn, sql[, params])` · `sqlite_query(conn, sql[, params])` → list[dict] · `sqlite_close` · `sqlite_escape` · `sqlite_last_insert_rowid` · `sqlite_changes(conn)`（M439）
> **M439（缺陷 919）：`sqlite_exec` 的返回值契约 —— 千万别拿它判 DML 成败。**
> 两参调用（`sqlite_exec(db, sql)`）**成功恒返回 `0`**、**失败返回 `null`**、**不给受影响行数**；
> 三参调用（带 `params`）才返回受影响行数。⇒ 判失败**只能判 `== null`**（或 `!= null` 判成功），
> 判 `== 0` 一律是 bug —— Ma v0.20.14 就是这样把刚 rename 的 `.body` 删掉、ma-cache 失效 22 天的。
> 要行数用 **`sqlite_changes(db)`**（= `SELECT changes()`：新行 1 / 未命中 0 / 多行 N）。

### 加密 / 哈希 / 压缩 / XML / ZIP
AES：`aes_encrypt(data, key, iv)` / `aes_decrypt`（CBC-PKCS7）· `aes_gcm_encrypt/decrypt`（hex 文本版）· **bytes 版参数序同为 `(data, key, iv)`**（M253 更正：此处此前写作 `(key, iv, data)`，与实现和错误消息**都不符** —— 实测 `aes_encrypt("A","0123456789abcdef","abcdefghijklmnop")` = `3d2563c01803626cc2da598bb7a558f9`，与 Go crypto/aes-cbc-pkcs7 逐字节一致），返回 `密文||tag`（nonce 要调用方自己拼，才能与 Go `aead.Seal(nonce, nonce, pt, nil)` 互通）· **M72 bytes 版（二进制安全，含 \0/非 UTF-8，GCM 输出 密文||tag 原始 bytes 与 Go crypto/aes-gcm 互通）**：`aes_gcm_encrypt_bytes/decrypt_bytes` `aes_encrypt_bytes/decrypt_bytes` · **M83-S2 ECB（PKCS7 无 IV，微信网关媒体 AES-128-ECB）：hex 版与 openssl enc -aes-128-ecb 逐字节一致，bytes 版供二进制媒体** `aes_encrypt_ecb/decrypt_ecb` `aes_encrypt_ecb_bytes/decrypt_ecb_bytes` · **M83-S2 gzip 通用**：`gzip_compress(bytes)`→bytes（标准 gzip 容器，与系统 gzip/Go compress/gzip 互通）`gzip_uncompress(gz)`→bytes|null · RSA：`rsa_gen_key(bits)` `rsa_encrypt/decrypt/sign/verify` · **M83-S4 标准签名（PKCS1v15-SHA256 + DigestInfo，与 Go `rsa.SignPKCS1v15`/openssl 互通；PEM 入参 `pk_parse` 自动 PKCS8/PKCS1/SPKI；msg str\|bytes 二进制安全、超长自动 sha256 无长度限制；不支持加密 PEM）**：`rsa_sign_pkcs1v15_sha256(pem_priv, msg)`→sig_hex `rsa_verify_pkcs1v15_sha256(pem_pub, msg, sig_hex)`→bool · **M83-S3 ed25519（RFC8032，与 Go crypto/ed25519 互通，确定性签名同 seed 同 msg 逐字节一致；PEM 收 Go x509 PKCS8/SPKI）**：`ed25519_sign(priv, msg)`→sig_hex（priv 收 hex seed32/sk64 或 PKCS8 PEM；msg 收 str|bytes）`ed25519_verify(pub, msg, sig)`→bool（pub 收 hex 或 SPKI PEM）· **M84-S2 HMAC-SHA256（RFC4231 官方向量 / 腾讯云 TC3 / SigV4 / webhook / JWT HS256；key/msg 均 str\|bytes 二进制安全可含 NUL，key>64B 自动先哈希）**：`hmac_sha256(key, msg)`→hex · `sha256(s)`（M84-S2 增强：收 str\|bytes 含 NUL 全哈希，不再 strlen 截断）`xxhash(s)` · 压缩/解压（zlib，M61 FFI）：`zlib_compress` `zlib_uncompress` `zlib_crc32` · XML：`xml_parse(s)` `xml_escape` `xml_unescape` `xml_build` · ZIP：`zip_pack(files_dict, out)` `zip_unpack(bytes[, password])`（M66 支持 zipcrypto/AES-256 密码）

### Web 应用平台
Session：`session_open()/session_id/get/set/del/destroy` · `basic_auth(user, pass)` · `route(method, pattern, fn)`（:id 参数 / * 通配）· `middleware(fn)` `rate_limit` `vhost` `sandbox_enter` · 上下文 `ctx_set/get/clear` · 消息总线 `bus_new/subscribe/publish/unsubscribe` · `event_bus` · `gen_next`（生成器取下一项）· `list(xs)`（生成器→list）

### 进程 / 系统（M66 五件套 + M42+）
`os_pid()` · `os_exec(cmd, args)`（替换进程）· `os_spawn(cmd, args[, group|opts])` / `os_spawn_capture(cmd, args[, opts])`（group=true 子进程 setpgid 自成组，M83-S2）· `os_wait(pid)` · `os_wait_timeout(pid, ms)`（超时 → SIGKILL → 返回 -9，M523 · D1075）· `os_kill(pid[, sig[, group]])`（group 组杀）· `os_capture(cmd, args[, opts])`（双管道**分离**捕获 stdout/stderr）· `os_popen(cmd, args)`（双向）· `os_rename` `os_remove_all`（防删根）· `os_random_hex(n)` `os_file_sha256(path)` · `unix_connect(sockpath)` · `signal(sig, fn)` · `gc()`
> **M115 服务进程/环境补全**（ws-center / ws-ddns PuXian 化实测缺口）：`env_set(name, value)` / `env_unset(name)`（进程环境**可写**，子进程可继承）· `os_self_path()`（当前可执行文件绝对路径，守护化/自升级用）· `isatty(fd)`（TTY 判定，交互式提示只在终端弹）· `now_sec()`（Unix 秒，与 `time_format` 同轴 —— `now()` 是**本地时间字符串**，喂 `time_format` 会类型报错）。
> **`os_spawn` opts dict（M115）**：`os_spawn(cmd, args, {"group":true, "setsid":true, "stdout":"/log/x.log", "stderr":"…", "stdin":false, "cwd":"/tmp", "env":{"K":"V"}})`（⚠️ M128 实测更正：键**必须带引号** —— `{k: v}` 的键是**表达式**，`{group:true}` 会当成变量 `group` 求值 ⇒ `R1001 未定义变量`；非字符串键 ⇒ `R1002 字典键必须是字符串`。旧文档示例是无引号写法，照抄必踩。另：`stdin` 只接受**路径**，不能直接喂字符串数据） —— 守护化不再需要 `/bin/sh -c "setsid … >>log 2>&1 &"`（旧法拿不到真实 pid）。`stdin:false` = `/dev/null`；`opts.env` **不污染父进程**；第 3 参传 bool 时语义不变（零回归）。
>
> **`os_capture` / `os_spawn_capture` opts dict（M129）**：`{"stdin_data": "…"|bytes(), "stdin": "/path", "cwd": "/tmp", "env": {"K":"V"}, "group": true, "timeout_ms": 3000}`
> —— 补齐 Go 侧最常见的三种子进程形状（原先语言里各缺一角，`qg-issue 87` 缺陷 7）：
> - **`"stdin_data"`：把内存里的数据喂给子进程 stdin**（建管道写入，写完即关 = EOF；空串也建管道 ⇒ 子进程立刻 EOF）。这是 `cmd.Stdin = bytes.NewReader(s)` 的等价物 —— 旧文档只有 `stdin` **路径**，无法表达"参数走 stdin"的工具协议。与大输出并发时用 **poll 双工**驱动（既写 stdin 又读 stdout），**不会互锁**。
> - **`"timeout_ms"`：超时 SIGKILL 整组**（需配 `"group": true`；工具常自己再 fork，只杀父会留孤儿）。超时后 rc = **137**（=128+SIGKILL），并**继续读尽残余输出**（不是丢弃）。
> - `"env"` 与 `environ` **合并**（同名覆盖、其余继承）⇒ 等价 Go `os.Environ()` + `append`；`"cwd"` 同 `os_spawn`。
> - 区别只在输出形状：`os_capture` → `{rc, stdout, stderr}`（分离，= Go `cmd.Output()`）；`os_spawn_capture` → `[rc, output]`（**合并**，= Go `cmd.CombinedOutput()`）。
> - ⚠️ `os_popen` 的 stderr **未重定向**（会落进宿主进程的 stderr）—— 要"只要 stdout"请用 `os_capture`（已知缺陷，见 `qg-issue 87` 缺陷 14）。
>
> **HTTP 状态行 reason（M129 补全）**：runtime 的状态码→reason 表已**全表对齐 Go `net/http`**（含 307 `Temporary Redirect`、308、4xx/5xx 全量）。此前只有 22 项且未知码回退 `"OK"` ⇒ 307 会被写成 `HTTP/1.1 307 OK`。未登记码现按 Go 的字面值输出 `status code NNN`（**不再伪装成 OK**）。

### fd / 边缘设备（Linux）
`open(path, flags[, perm])`（M130：第二参给 **int** 即原始 flags，如 `64|2` = `O_CREAT|O_RDWR`；字符串形态 `r/w/a/rw/w+` 不变）`close(fd)` `read(fd, n)` `write(fd, data)` `ioctl(fd, req[, arg])` `os_errno()` · **`flock(fd, op)`（M130）** · **`chmod(path, mode)`（M130）** · `mmap/munmap/mem_write`（活映射）· `fcntl` `tty_config` `fd_wait`（poll）· GPIO/I2C/串口/PWM 走 `import std.edge`

### QUIC / HTTP/3（完整编译含 64 项；`--no-quic` 裁剪不含）
`quic_listen/accept/connect/close/close_listener` · `quic_open_stream/open_uni_stream/send_stream/recv_stream/poll` · `h3_server_listen` `h3_serve_read_request(_stream)` `h3_client_*` · QPACK：`h3_huff/unhuff` `h3_qenc/qdec/qs_*` `h3_settings_enc/dec` `h3_conn_*` —— 生产路径推荐直接 `px_serve(..., {http3: true})`（HTTP/1.1+2+3 三栈合一）。

## 3. 标准库速查（27 库，纯语言 .px，双模式一致；下表为常用）

| 库 | import | 核心函数（一行式） |
|---|---|---|
| collections | `import std.collections` | `unique(xs)` 去重 · `flatten(xs)` 展平 · `group_by(xs, fn)` 分组 → dict · `chunk(xs, n)` 分块 · `zip_lists(a,b)` 拉链 · `sort_by(xs, fn)` 按键排序 |
| semver | `import std.semver` | `sv_parse("1.2.3-a.1+b5")` → {major,minor,patch,pre,build,raw} · `sv_cmp(a,b)` -1/0/1 · `sv_satisfies(ver, "^1.2.0")` bool · `sv_best(list, rng)` 最高满足版 |
| webroute | `import std.webroute` | `wr_parse_file("get_healthz.px")` → {method:"GET", pattern:"/healthz", fnname}（main.px → null） |
| yaml | `import std.yaml` | `yaml_parse(text)` → {ok:true, value:node} / {ok:false, error:"line N: ..."} |
| pxml | `import std.pxml` | `pxml_parse(text)` → `Ok(dict)` / `Err(str)`（Result；M381 起；旧 0.1.0 字典契约已冻结在 registry，规范 docs/PXML.md） |
| lunar | `import std.lunar` | `lr_solar_to_lunar(y,m,d)` → {ok,year,month,day,leap} · `lr_lunar_to_solar(y,m,d,leap)` · `lr_leap_month(y)` 等（1900-2100） |
| gfx | `import std.gfx` | `canvas_create(w,h)` → [w,h,pixels] · `set_px/get_px/line/rect/fill_rect/circle/fill_circle/blit/text/text_size`（像素 0xRRGGBB） |
| png | `import std.png` | `png_encode(w, h, pixels)` → bytes（PNG stored，配 gfx 画布） |
| edge | `import std.edge` | `gpio_request/input/output/read/write/wait/event` · `i2c_open/read_reg/write_reg` · `serial_open` · `pwm_setup/enable/set_duty`（失败返回 -1/false + os_errno） |
| html | `import std.html` | `html_parse(text)` → DOM（容错，坏标签自动纠正）· `html_text(dom)` 剥标签正文（script/style 跳过）· `html_query(dom, "p.a#id")` 简单选择 → [node] · `html_children/attr/tag` · `html_escape` |
| cookiejar | `import std.cookiejar` | `cj_new()` → jar · `cj_update(jar, resp_headers)` 解析 Set-Cookie · `cj_header(jar, url)` → "n=v; n2=v2"（domain/path/secure 匹配，会话保持）· `cj_clean` / `cj_len` |
| multipart | `import std.multipart` | `mp_encode(fields, files)` → {body: bytes, content_type: "multipart/form-data; boundary=…", len}（files 值 {filename, data: str\|bytes, type}）· `mp_boundary` |
| smtp | `import std.smtp` | `smtp_send(host, port, from, to, msg, opts?)` → bool（msg {subject, text\|html}；opts {user, password, helo} AUTH LOGIN）· `smtp_try` → {ok, err} 诊断 |
| go_json 族 | `import std.go_json_indent` | **Go `encoding/json` 保真族**（M142）：`go_json_widen_numbers(v)`（int→float 的 interface{} 语义）· `go_json_indent(src, prefix, indent)` → str\|null（`json.Indent` 逐字节）· `go_json_indent_ex` → {ok,out,err,offset} · `go_json_compact(src, escape)` → str\|null（`json.Compact` / `Marshal` 转义路径）· `go_json_htmescape(src)` → str · scanner 层 `gjs_new/gjs_step/gjs_eof/gjs_byte0/gjs_hexd/gjs_quote_char` |

> 完整 API 文档：`tools/px doc stdlib/<name>.px`；用法示例见 `docs/ECOSYSTEM.md §2`。

## 4. 高频模式（可直接抄）

### 4.1 HTTP 服务端（http_serve 回调式 · 编译模式运行）

```px
# ⚠️ http_serve 常驻服务 + spawn → 用 `px build`（pxi Mini 子集无 spawn）
def handler(req):
    # req: {method, path, query, headers, body, form, files, file_fields, ...}（dict）
    #   form       —— 非文件段的「字段名 → 值」
    #   files      —— 文件段的「**文件名** → 内容」（历史语义，保持不变）
    #   file_fields—— 文件段的「**文件名 → 字段名**」（M129 新增，qg-issue 87 缺陷 10）
    #     ⇒ Go `r.FormFile("avatar")`（按**字段名**取件）的等价物：
    #       `for fn in req["files"]: if req["file_fields"][fn] == "avatar": data = req["files"][fn]`
    #       此前 files 只以文件名为键，多文件且字段名不同时**无法区分**（单文件只能"取唯一项"近似）。
    if req["path"] == "/" and req["method"] == "GET":
        return "hello"                        # str → 200 text/plain body
    if req["path"] == "/json":
        return {"status": 200, "body": "{}",
                "headers": {"Content-Type": "application/json"}}  # dict → 自定义
    if req["path"] == "/gone":
        return 404                            # int → 状态码（空 body）
    return {"status": 404, "body": "not found"}
spawn http_serve(18080, handler)
sleep(300)   # 等服务线程完成 bind
```

**Unix domain socket 服务端变体（M82 http_serve_unix）**：同 handler 契约、同解析管道，
仅监听面换成本地 sock 文件（本地 HTTP-over-unix 服务端，如 ws-approve serve / token-cache 网关）：

```px
# ⚠️ 编译模式（pxi Mini 子集无 spawn）
spawn http_serve_unix("/tmp/approve.sock", handler)   # 自动清理残留 sock + chmod 0600
# 客户端即 http_unix(sock_path, path, method, ...)（M56）
```

### 4.2 HTTP 客户端 + JSON

```px
var r = http_request("http://127.0.0.1:18080/json", "GET")  # → dict {status, headers, body}
print(r["status"])                                          # 200
var d = json_parse(r["body"])                               # body 为 str
var b = http_get("http://127.0.0.1:18080/")                 # → body str（网络失败返回 Err(result)，可 is_err()/? 处理）
var r2 = http_post("http://127.0.0.1:18080/", "payload")    # → body str
```

### 4.3 SQLite（CRUD）

```px
var db = sqlite_open("/tmp/app.db")
sqlite_exec(db, "CREATE TABLE IF NOT EXISTS t(id INTEGER PRIMARY KEY, name TEXT)")
sqlite_exec(db, "INSERT INTO t(name) VALUES(?)", ["pu"])
var rows = sqlite_query(db, "SELECT * FROM t")
for row in rows:
    print(row["name"])
sqlite_close(db)
```

### 4.4 文件读写

```px
write_file("/tmp/out.txt", "line1\nline2\n")
var s = read_file("/tmp/out.txt")
for ln in split(s, "\n"):
    if len(ln) > 0:
        print(ln)
```

### 4.5 px_serve 应用平台 + .px 脚本（文件即路由）

```px
px_serve(18085, "/srv/webroot")   # 静态 + .px 应用（get_healthz.px → GET /healthz）
```

### 4.6 WebSocket 服务端

```px
ws_serve(19090, fn (conn, msg):
    print("recv:", msg)
    ws_send(conn, "echo:" + msg)
)
```

### 4.7 pxpkg 建项目三步（registry 拉取，M45/M69）

```bash
pxpkg init myapp && cd myapp
pxpkg add semver@^0.1.0           # registry/<name>/<version>/<name>.px
pxpkg install                      # 生成 px.px.lock（可复现）
# 然后 import std.semver 直接可用
```

### 4.8 FFI：extern def 调用 C（M42，编译模式）

```px
import "c/sqlite3"
extern def sqlite3_open_v2(path: str, db: ptr, flags: int, z: ptr) -> int
# 编译模式全功能；pxi 亦经 FFI 桥支持已注册 C 函数
```

### 4.9 定时 + cron

```px
set_interval(fn (): print("tick"), 1000)
cron("*/5 * * * *", fn (): print("every 5 min"))   # 6 字段
set_timeout(fn (): print("once after 2s"), 2000)
```

## 5. 防漂移与源

- **native 清单**（**387**，单一事实源 = runtime 注册表）：`bash tools/gen_native_table.sh` → `docs/native_index.json`；CI 重跑 diff 防漂移。**本表计数必须 == count**（现 **387** · 由 `bash tools/gen_native_table.sh` 生成后核对）。
- **stdlib 索引**：`tools/px run tools/gen_ecosystem.px` → `docs/ecosystem_index.json`。
- 规范：`docs/spec.md`（§8 模块/import、§9 双模式、§12 AI 协议）· `docs/MINI_SUBSET.md`（子集边界）· 缺口与写库规范：`docs/ECOSYSTEM_GAPS.md`。

---

## 移植 Go 代码的**静默漂移**清单（M129 第 7 轮补齐，逐条实测）

51. **`/` 是浮点除法，`//` 才是整除（缺陷 42）**：`16640 / 3600` → `4.622222222222222`（float），
    `16640 // 3600` → `4`。Go 的 `int/int` 是整除 ⇒ 移植 `estTokens := totalBytes / 2`、
    `h := h * maxSize / w`、`sx := x * srcW / newW` 这类表达式**必须写 `//`**。
    症状：结果变 float ⇒ `str()` 打出 `"8.0"`（不是 `"8"`）、比较/切片下标全歪，**不报错**。
52. **`len(s)` / `s[i:j]` / `s[i]` 是「字符（rune）」语义，Go 是「字节」（缺陷 45）**：
    `len("中文ab") == 4`（Go 8）、`"中x"` 的 `index_of(x) == 1`（Go 3）、`s[0:3] == "中文a"`。
    移植 `s[:n]` 截断、`len(s) > N` 长度校验、`strings.Index` 后切片时，**凡涉及非 ASCII 必分叉**。
    ⇒ 用 `stdlib/go_strings.px`：`byte_len` / `go_slice` / `go_prefix` / `go_truncate` / `go_index`。
53. **`bytes == bytes` 按内容比较，但解释器（`px run`）曾恒 false（缺陷 43）**：解释器 `i_eq` 是
    白名单实现、`bytes` 落到末尾 `return false`；编译轨按 memcmp。已修（两轨一致）。
    历史影响：所有 `px run` 下的自检脚本里 `bytes == bytes` 恒否 —— 静默跳过断言分支。
54. **字符串→数字的畸形输入：M184 起统一为「运行时错误」（缺陷 47 + PX-DEF-002 一并收口）**：
    `int("12ab")` 报 `R1002`（http_serve 下 500），而 Go 的 `strconv.Atoi` 只返回 err
    ⇒ 要"不杀进程"的解析用 `stdlib/go_strings.px::go_parse_i64(s) → Ok/Err`。
    同理 `hex_to_bytes("zz")` 仍报错 ⇒ 先判 `is_hex(s)`。
    （M184 之前的口径见事实 51 的历史注：当时**编译轨静默给错值、解释轨报错**，两轨分叉。）
55. **`is_dir(path)`（缺陷 44）**：Go 的 `fi.IsDir()` 等价物。`exists("/tmp")` 对目录返回 **true**
    （与文件不可区分）、`file_size("/tmp")` 返回目录项大小。`read_file_opt(dir)` 虽报 EISDIR，
    但 EACCES 同形 ⇒ 分不出。
56. **`stdlib/time_go.px`（缺陷 41）**：Go 参考布局（`time.RFC3339` / `"2006-01-02 15:04:05"` …）。
    ⚠️ 别用 strftime 手搓 RFC3339：`time_format(..., "%z")` 给的是 `+0800`（**无冒号**）、
    `%Z` 给 `UTC`，而 Go 是 `+08:00` 且**偏移为 0 时输出 `Z`**。用 `go_rfc3339(ts)` / `go_format(ts, layout)`。
57. **`img_scale` 的滤波（缺陷 39）**：默认双线性；`{"filter":"nearest"}` 才是 Go 手写缩放
    （`x*srcW/newW` 整数除法 + 取样）的等价物。实测 6/6 组尺寸 RGBA 逐字节一致。
58. **multipart 文件内容：`req["file_bytes"]` 才是二进制安全的（缺陷 50）**：
    `req["files"]` 的值是 **str**，**遇首个 `\x00` 静默截断**（实测 8 字节 PNG 魔数+NUL → 7~8 字节，
    `type()` 仍是 "string"）。凡二进制上传（图片/附件/S3）一律用 `file_bytes`；
    `file_fields` 给「文件名 → 字段名」（缺陷 10），二者配合才等价 Go 的 `r.FormFile("name")`。
59. **`json_stringify_go` 的 opts 是 TLS（缺陷 51）**：`{"sort_keys": false}` 曾经是**进程全局**，
    在 `http_serve`（多线程）+ `spawn` 并发下会互相污染（响应键序偶发错乱、无报错）。现已 `__thread`。
    写代码时仍建议：**同一线程内序列化前不要依赖跨调用的 opts 状态**。
60. **「未注册路径」在 Go 是 404（先于认证），不是 401（缺陷 48）**：`http.ServeMux` 无匹配即
    `404 page not found`，任何认证包装都没机会跑。移植时若把认证判定内联进 dispatch，
    未注册路径会落到认证分支 ⇒ 状态码与 Go 相反。
61. **`tz_offset(tz)` 现在接受 `"local"`（缺陷 40）**：与 `time_format(ts, fmt, "local")` 同轴
    （此前 `tz_offset("local")` 返回 `null`，一个入口有一个没有）。
62. **保留字清单再补**：`fn`（缺陷 4）、`from`（缺陷 12）、**`pub`**（第 7 轮实测：
    `def f(pub):` → `E2001 意外的 token: pub`）。参数名/循环变量避开这三个。
63. **不支持单行 `if cond: stmt`（第 10 轮实测 · 缺陷 63）**：Python 习惯的
    `if n == 2: return "x"` 会被解析器拒（`E2001 期望 换行，实际得到 return`）——
    `:` 后**必须换行 + 缩进块**。同一函数里混写（有的单行有的多行）时，报错位置会落在
    **入口文件**的某个无关行号上（本例报 `main.px:100`，真凶在 `token_cache.px`），**看行号会误导**。
64. **`index_of`/`last_index_of` 是「rune」下标 —— 与 `len` / `s[i]` / `s[i:j]` **全程同轴**
    （第 10 轮记为"字节下标"，**第 63 轮 M185 复测更正**）**：
    实测 `index_of("中文ab","b") == 3`、`index_of("中x","x") == 1`、`last_index_of("中中中","中") == 2`
    （`stdlib/strings.px` 的实现是 `len(s)` + `s[i:i+m]`，两处都是 rune 轴 ⇒ 自洽）。
    ⇒ 所以 `s[index_of(s,"(") : len(s)]` 这类写法**是安全的**（旧版这条说它会错位，已不成立）。
    需要 **Go 的字节下标**时用 `stdlib/go_strings.px`：`go_index` / `go_slice` / `go_prefix` / `go_truncate`
    `byte_len`（缺陷 45 一族 —— `len("中文ab") == 4` vs Go 的 8）。
65. **`http_stream(path, cb)` 只在 GET 上接管（第 10 轮实测）**：runtime 的分流条件是
    `if (strcmp(method, "GET") == 0)` 才查流式路由表 ⇒ **POST 的 SSE 端点无法走流式接管**
    （Go 的 `handleStream` 正是 POST）。POST 只能走普通 handler 一次性返回，**失去逐块 flush**。
66. **`http.Error` 会给响应补 `X-Content-Type-Options: nosniff`（第 10 轮实测）**：
    移植 `http.Error(w, msg, code)` 时除了 `text/plain; charset=utf-8` + 尾缀 `\n`，
    还要**同时补 nosniff 头**，否则逐字节不符（404/405 一律如此）。
67. **Go 里「裸 `json.NewEncoder(w).Encode(...)`、从不 Set Content-Type」的端点，
    Content-Type 是**嗅探**出来的 `text/plain; charset=utf-8`（第 10 轮实测）**：
    `handleToolsExec` / `handleTaskNotify` 即此类。移植时**不要顺手补 `application/json`**
    （用 `json_res_sniffed`）；判据很简单：**Go 源里有没有 `w.Header().Set("Content-Type", ...)`**。
68. **map 键序不是「看着像字母序」就算**：`server` 块里 `tls` < `token_cache`
    （'l' < 'o'，第 10 轮实测照出/修正）；写死插入序时**务必按键的 ASCII 逐字比较**，
    别凭语感（`token_cache` 会被误以为在 `tls` 前面）。
69. **`http_stream` 现在支持 POST / 自定义响应头 / 手写响应头（第 11 轮 · 缺陷 65 已修）**：
    第三参 opts（全部可选）—— `{"methods": ["POST", ...]}`（默认 `["GET"]`，**按方法掩码**命中，
    未列出的方法落普通 dispatch）、`{"headers": {...}}`（按名大小写不敏感**覆写**默认 SSE 三头，
    未消费的按原序追加）、`{"manual": true}`（接管时**不写任何响应头**）。
    配套两个 native：**`sse_start(conn, status, headers)`**（语言层自写响应头；headers 里若声明
    `Transfer-Encoding: chunked`，本连接后续写出自动分块，收尾自动补 `0\r\n\r\n`）、
    **`sse_write(conn, data)`**（**原文**写出，不做 SSE 分帧；`sse_send` 会按 SSE 规则加 `data: ` 前缀）。
    ⚠️ 为什么需要 manual：Go 的 handler 是「**先校验、后 Set 头**」——400/405 必须在响应头发出**之前**
    返回普通 HTTP 响应；auto 模式会先写 200 + SSE 头，之后就回不了头了。
70. **`sse_read_line(conn)` —— 上游 SSE 的**逐行原文**读取（第 11 轮新增）**：返回下一行
    （不含行尾 `\n`；行尾 `\r` 一并去掉），EOF 返回 `null`。语义 = Go 的 `bufio.Scanner` 循环
    （`line := scanner.Text(); fmt.Fprintf(w, "%s\n", line); flusher.Flush()`）。
    **透传上游 SSE 时不要用 `sse_read`**：它把事件解析成 dict 再重新分帧，会多出 `event:` 行、
    打乱字段序、丢掉注释行 —— 关心语义用 `sse_read`，关心字节用 `sse_read_line`。
    本函数**不做**断线重连（透传语义下重连会把内容重发一遍）。
71. **SSE 客户端原先**没有**解码 chunked**（第 11 轮实测 · 缺陷 69 已修）**：上游用
    `Transfer-Encoding: chunked`（Go 的 SSE handler「写头 + 边写边 Flush」必然如此）时，
    分块帧会原样进缓冲 —— `sse_read` 的 `\n\r\n` 事件分隔**恰好**把块长行当成"无冒号行"丢掉，
    于是**只在块边界与事件边界重合时侥幸可用**；块边界落在 data 行中间时内容被块长行污染，
    且终结块处会多出空事件（实测：4 块 → 多 2 个空事件）。现在 `sse_read` / `sse_read_line`
    共用**唯一**解码点（RFC 7230 §4.1），三种切法（1 字节/块、13 字节/块、不分块）输出逐字节一致。
72. **`sse_close` / `sse_send` / `sse_write` 的 conn 是两套 id（第 11 轮实测 · 缺陷 70 已修）**：
    服务端连接（`sse_serve` / `http_stream` 接管）与客户端连接（`sse_connect`）**原先各自从 1 自增**，
    命名空间重合；而 `sse_close(conn)` **先查服务端表、再查客户端表** ⇒ 同进程里
    「`sse_close(上游客户端 conn)`」在 id 撞上**下游服务端 conn** 时**关掉的是自己的下游连接**
    （症状：响应缺收尾块、连接提前关，且只在 id 相同时复现，极难定位）。
    现已把客户端 id 起点移到 `1<<40`（不相交区间）。**同进程同时持两类连接时务必注意这条**。
73. **`file_stat(path)` —— 文件元信息（第 12 轮 · 缺陷 71 已修）**：返回
    `{size, mtime, mtime_ns, is_dir, mode} | null`（**失败返回 null，不杀进程**；跟随符号链接）。
    ⚠️ 此前只有 `file_size`（失败**px_error 杀进程**）与 `is_dir`，**没有 mtime** ——
    Go `os.Stat()` 的「先看存在性、再看年龄」这个常态写法（缓存/快照过期判定）表达不出。
74. **`go_errno_string(errno)` —— errno → 文案（第 12 轮 · 缺陷 72 已修）**：返回 **Go**
    `syscall.Errno.Error()` 的文案（**小写**、表驱动、表外回落 `errno N`）。
    ⚠️ **不要用 libc `strerror`**：glibc 给 `"No such file or directory"`，Go 给
    `"no such file or directory"` —— 移植 `*PathError.Error()`（`stat <p>: <errno>`）必然分叉。
    表由 `tools/gen_go_errno_table.go` 从 Go 自身导出（勿手抄）。
75. **`ord(s)` / `chr(n)` —— 码点 ↔ 字符（第 12 轮 · 缺陷 73 已修 · 落实缺陷 29）**：
    `ord` 取**首字符**码点（空串 0；非法 UTF-8 按 Go `utf8.DecodeRune` 给 `0xFFFD`）；
    `chr` 非法码点（<0 / 代理区 / >0x10FFFF）→ `U+FFFD`。**项目内不应再手写 UTF-8 解码**。
76. **`regex_valid(pattern) → bool` —— 只编译不匹配（第 12 轮 · 缺陷 74 已修）**：
    ⚠️ native 表里的 `regex_match/regex_find/...` 对坏正则一律 **`px_error`（杀进程）**，
    Go 侧常态的「探测合法性」（`if _, err := regexp.Compile(p); err != nil`）**表达不出**。
    探测用 `regex_valid`，别用 `regex_match(p, "")` 去试。
77. **`url.Parse` 的文案面（第 12 轮 · 缺陷 75 已修，见 `token-cache/px/go_urlerr.px`）**：
    ① `Parse` = 「先切 `#frag` → `parse(主体)` → `setFragment(frag)`」，两段失败时
    **`parse "<串>"` 里引用的串不同**（前者是去片段的主体，后者是完整原始串）；
    ② host 段的 `%XX` 只允许**解码后非 ASCII**（`%25` 例外）⇒ `http://a%41.com/` 报错、
    `http://x/%41` 合法（path 段只查十六进制）；
    ③ **端口取最后一个冒号**（Go ≤1.25；Go 1.26 的 GODEBUG `urlstrictcolons` 按模块
    `go` 版本门控 —— 本仓库 `go 1.25.0` ⇒ 用旧行为）；
    ④ query/fragment/userinfo **不做转义校验**（`?q=%zz` 合法）。
78. **顶层 `def` 没有模块命名空间：跨文件重名 = 静默覆盖（第 12 轮 · 缺陷 77 已修+加门）**：
    ⚠️ 多文件合入同一作用域，**后 import 的赢**，且**无任何告警**。实测事故：新增的
    `stats_inc` 撞了 `client.px` 里带守卫的同名函数 ⇒ `/stats` 的 `sets` 行为随 import 顺序变化。
    **写新文件前先跑 `python3 px/tools/symcheck.py main.px`**（门已纳入常驻集）。
79. **`open` 的三参形态两轨同形（第 12 轮 · 缺陷 78 已修）**：`open(path, flags_int[, perm])`
    在**解释轨**同样可用（`px run` 与编译产物行为一致；此前解释轨只收 1–2 参而直接 `R1002`）。
    另记：**解释器不支持 `mutex`（Mini 子集排除，缺陷 79 未修）** ⇒ 像 token-cache 这种
    "启动即建 mutex"的程序**跑不了 `px run`**，验证请用编译轨。

80. **`http_unix` 的第 6 参 `opts.timeout_ms` —— 总时限（第 13 轮 · 缺陷 80 已修）**：
    `http_unix(sock, path, method[, body[, headers[, opts]]]])`，`opts = {"timeout_ms": N}`。
    `N > 0` 时**连接阶段**也受该时限（非阻塞 connect + poll），收发用 `SO_RCVTIMEO/SNDTIMEO`。
    ⚠️ 修前 RCVTIMEO **固定 180s** ⇒ 对"accept 了但不回包"的对端要挂 180s；
    Go 的 `http.Client{Timeout}`（总时限）在这条通路上**表达不出**（不是慢，是语义缺失）。
    ⚠️ 边界：这是"**每次 IO** 的上限"，Go 是"**整个请求**的上限" —— 对端匀速滴数据时二者不同。
    门：`examples/m133_http_unix_timeout/`（VM+C 双轨 · 含"不同 timeout 必须成比例"的负控）。
81. **网络原语失败后的 `os_errno()` 有了语义（第 13 轮 · 缺陷 81 已修）**：
    `http_unix` / `http_request` 失败时把**成因**留在 errno 上（修前被之后的 `close()` 覆盖）：
    `0` = 对端干净关闭（EOF）· `11`(EAGAIN) = 读超时 · `111`(ECONNREFUSED) = 连不上 ·
    `2`(ENOENT) = 路径不存在 · `104`/`32` = 对端 reset / broken pipe · `90` = 响应头过大。
    用途：区分「连不上」（可重试）与「超时/对端断开」（重试会放大对端 CPU）——
    token-cache 审批重试策略的分类重试**正是**靠它（`px/approval_retry.px`）。
82. **import 关系必须与实际依赖一致：跨文件的"顺手用"会在**单模块导入**时炸（第 13 轮 · 缺陷 82 已修）**：
    PuXian 顶层符号**无命名空间**（见第 78 条），于是"某个文件定义了 X"就够——只要**有人**
    把它 import 进来。`approval_cfg.px::expand_ws_path` 用了 `expand_env`（定义在 `config.px`），
    但 `approval_cfg.px` 只 import 了 `config_fields.px`；主程序 main.px 恰好 import 了 config.px
    ⇒ 一直"看起来正常"，**单独 import 审批子系统**（探针）时报 `未定义变量: expand_env`。
    修法：把 `expand_env` 迁到双方都 import 的 `config_fields.px`。
    ⇒ **写探针/子模块是检验隐式依赖的最省事手段**（探针自带那份 import 闭包）。
83. **`http_request` 成功时返回 `dict`，失败才返回 `Err(result)`（第 13 轮 · 缺陷 83 已修）**：
    ⚠️ 直接 `var r = http_request(...); if r.is_err():` 会在**成功**路径抛
    `R1007 类型 dict 没有方法 'is_err'` **把进程打挂**。必须先 `if type(r) == "result":` 再判。
    实测事故：告警上报**成功**时（ws-alertd 可达）把 token-cache 打挂 —— 越正常越先死。
    同类语义：`http_get`/`http_post`（成功 → str）、`/set`/`ssl` 等"成功值 + Err 失败"的 native。
84. **`\b` / `\B` 零宽断言：Go RE2 有，PuXian 正则引擎没有（第 13 轮 · 未修 · 已登记）**：
    `regex_valid("\\bsecret\\b") == false`（`rp_parse_escape` 的 default 分支 → "未知转义"）。
    影响面：**凡用 `regex_valid` 做"能编译就用、不能编译就整体禁用"的项目侧判定**，两侧会分叉。
    token-cache 本地快判：规则快照的 `secret_patterns` 里只要有一个 `\b…\b`，PuXian 就会把
    **整个本地快判禁用**（Go 保持启用）⇒ 全部改走远程（**fail-safe 方向**，但行为不同）。
    门：`px/tools/diff_approval.py::fastpath_wordboundary`（断言"分叉形状正确"而非假装全绿）。
    ⟹ 根治要在引擎里加零宽断言节点（含 M107/M110 前缀预筛路径的适配），留单独一轮。
85. **就地改写脚本必须断言"结束锚点已找到"（第 13 轮 · 我自己踩的坑）**：
    `j = s.find(marker); s2 = s[:i] + s[j+1:]` —— 当 `find` 返回 **-1** 时 `s[j+1:]` 就是
    `s[0:]`（整份文件），结果是**前半段 + 整份原文**（配置类文件会静默变成两份，
    编译期表现为顶层符号重名）。修法：`if j < 0: raise`；改完**必须**跑符号查重门
    （`symcheck.py` —— 这次正是它抓到的）。
86. ★ **「是否为堆对象」**绝不能是 switch 白名单 —— 漏项 = GC 误回收 = 悬垂（第 15 轮 · 缺陷 86 已修，P0）**：
    `runtime.c::px_value_is_obj()` 决定 **GC 根标记**（全局表 / 帧槽 / 容器递归 / TLS 根栈全走它）。
    它原来是 `switch (v.type)` 白名单，**漏了 `PX_MUTEX` / `PX_RWLOCK` / `PX_GEN`** ⇒
    这三种值放进 `list/dict/struct/tuple/gen/chan`，**或**作为全局/帧槽的**直接值**时都不被标记
    ⇒ 对象被 sweep 回收（悬垂）。
    实测症状（token-cache 生产链路，**最凶的一类：静默永久挂死**）：同一进程内第 6 个
    「走审批判定」的请求起，连接**被 accept 但 handler 永不执行**、客户端收 0 字节，此后全部挂住；
    `fds/线程数`都不变、无任何日志。gdb 栈：`__lll_lock_wait ← pthread_mutex_lock ← px_mutex_lock
    ← vm_run_loop` —— `pthread_mutex_lock` 阻塞在**已回收内存的 `__lock`** 上（`__lock=2` 但
    无持有者、无唤醒源）。同一把锁在 `px_coro_mutex_wait`/`px_mutex_try_lock` 上也一样。
    修法：改成 `static const bool g_type_is_obj[PX_TYPE_MAX]` **位置表**（逐项表态）
    ＋ `_Static_assert(sizeof(...) == PX_TYPE_MAX)` ⇒ **LXType 新增成员而不表态 = 编译失败**。
    同族历史缺陷 43（解释器 `i_eq` 白名单漏 `bytes` ⇒ `bytes == bytes` 恒 false）——
    ⇒ **纪律：凡"按 LXType 分类"的函数一律用位置表 + 尺寸断言，不用 switch 白名单。**
    回归门：`examples/m134_gc_obj_roots/`（17 断言 × VM/C 双轨 + 静态门 + 两个负控）。
87. **测"对象会不会被误回收"：把它放进容器/全局/帧，然后 `gc()`（第 15 轮）**：
    `gc()` 是 naitive，**强制整轮 mark+sweep**（不等阈值），比"造 10 万垃圾逼 GC"确定性高得多：
    ```
    var g = []
    g.append(mutex())
    var fmu = rwlock()        # 帧槽也要试
    gc()
    g[0].lock(); g[0].unlock()   # 悬垂 → 立即 abort 并打印 obj/type
    ```
    runtime 侧配套：`px_dbg_obj_check()`（`px_mutex_lock/try_lock/unlock`、
    `px_rwlock_*`、`px_coro_mutex_wait` 入口）——标签是锁但对象头 type 不是 ⇒ 打印
    `[FATAL-obj] 位置 obj=0x… type=…（期望 …）` 后 abort。**把"静默永久挂死"变成"立刻可见的崩溃"**。
88. **"卡死"类问题的 gdb 取证套路（第 15 轮实战，10 分钟定位）**：
    ```
    gdb -p <pid> -batch -ex 'thread apply all bt 14' > bt.txt
    # ① 按帧签名聚合（几百个线程秒看出谁是异常）：把每线程的 `in <fn>` 拼成签名计数
    # ② 只看异常线程：`thread N` + `frame 2` + `info registers rdi` → 取被锁对象地址
    # ③ 读对象内存：`x/6wx <addr>` → `__lock=2` + 其余字段是垃圾 ⇒ 悬垂/被复用；
    #    若 `__owner` 是真 TID，再按 TID 找持有者线程（才是真互斥等待）
    ```
    判别要点：**阻塞在 `pthread_mutex_lock` ≠ 等锁**；`futex` 的 `__lock` 词被写坏时，
    它是"等在垃圾上"，任何超时/重试都不会救回来 —— 这类必须先证明"对象还活着"。

89. **`str(x)` 对**含内嵌 NUL 的字符串**曾静默截断（第 16 轮 · 缺陷 92，已修）**：
    `PX_STR` 本身是**长度感知**的（`px_str_len` 带显式 len，`len()`/切片/JSON 转义都按长度走），
    只有 `str()` 这一跳走的是 `px_fmt_value()` → `char*` → 在首个 `0x00` 处断掉。
    ```
    var b = bytes("AB"); b = bytes_concat(b, int_to_bytes(0,1)); b = bytes_concat(b, bytes("CD"))
    byte_len(bytes_to_str(b))     # 5 ✓（本来就对）
    byte_len(str(bytes_to_str(b))) # 修前 2 ✗ / 修后 5 ✓
    ```
    ⇒ **纪律：二进制体不要经 `str()` 中转**；必须转就把长度一起带走（`bytes` / `px_str_len`）。
    HTTP 响应体若用 `str` 承载，运行时按 `.len` 写出（`px_http_build_response`），NUL 安全。
90. **JSON 解析的三个「Go 保真」坑（第 16 轮 · 缺陷 93/94/96，已修/已补）**：
    · **整数溢出**：`strtoll` 溢出返回 `LLONG_MAX` 且 `end` 越过全部数字 ⇒ 旧实现当"整数解析成功"，
      `12345678901234567890` 静默变成 `9223372036854775807`。修法：`errno==ERANGE` 时回落 `strtod`。
    · **`\u0000` 截断**：JSON 字符串解码出的 0x00 在重造时被 C 串截断（同 89）⇒ 解析侧改为长度感知。
    · **Go 的 `interface{}` 把数字全变 float64**：`json.Unmarshal` 到 `map[string]interface{}` 后
      Marshal，`9223372036854775807` → `9223372036854776000`、`9007199254740993` → `9007199254740992`。
      PuXian 的 `json_parse` **保留整数**（语言语义）⇒ 需要 Go 那一侧语义时必须显式加宽：
      ```px
      import std.go_json
      json_stringify_go(go_json_widen_numbers(json_parse(text)))
      ```
91. **浮点转字符串的「最短往返」要用数字串，不是精度扫描（第 16 轮 · 缺陷 95，已修）**：
    对 `1.2345678901234567e19`，`%.0f` 给的是**精确值** `12345678901234567168`，
    而 Go 的 `strconv.FormatFloat(f,'f',-1,64)` 是**最短往返数字**再按 'f' 展开 ⇒ `12345678901234567000`（差 168）。
    正确做法：先用 `%.*e` 递增精度扫出**最短数字串**（首个能 `strtod` 回读相等者），再按
    Go 的 `|x| ∈ [1e-6, 1e21)` ⇒ 'f' 否则 'e' 规则渲染该数字串（'e' 还要做 `e-0d` → `e-d` 收敛）。
    回归门：`examples/m136_go_json_fidelity/`（23 行语料与 **Go encoding/json 本尊**逐字节 diff + 24 断言 × VM/C 双轨 + 双负控）。
92. **HTTP 头的「多值」与「原始查询串」（第 16 轮 · 缺陷 88/90，已修）**：
    · 响应头 dict 的值可以是 **list**（同名多头，如 `Set-Cookie`）—— 修前 `px_http_build_response`
      与 `http_request` 的请求头拼接都把非 `str` 值 `continue` 掉 ⇒ **整条头静默消失**（透传上游时必踩）。
    · 服务端请求 dict 现在提供 **`req["raw_query"]`**（= Go `r.URL.RawQuery`，**不解码**）；
      旧字段 `req["query"]` 是**整体解码后**的串 ⇒ `?key=a%26b` 会被解码成 `key=a&b`，再按 `&` 切分**必然切错**。
      取值一律 `url_parse_query(req["raw_query"])`（`stdlib/url.px`，含 `+`→空格与非法转义的 Go 语义）。
    · 新增 `url_path_escape`（= Go `url.PathEscape`：`,` `;` `/` `?` `!` `'` `(` `)` `*` 都要转义）。
93. **`http_request` 的透明 gzip 解码可关（第 16 轮 · 缺陷 89，新增）**：
    `http_request(url, method, body, headers, {"decode_gzip": false})` ——
    Go 的 `Transport` **只在调用方未自带 `Accept-Encoding` 时**才自己加头并透明解压；
    调用方自带时 Go 原样透传压缩体。要复刻后者（如媒体/文件代理逐头逐体透传）就必须关掉本开关。
94. **`pass` 不是关键字 ⇒ 现已**编译期报错**（第 17 轮发现 · 第 19 轮根治 · 缺陷 101）**：
    `if cond:` 下写 `pass` 会被解析成"求值标识符 `pass`"的**表达式语句** ⇒ `px build` 通过、
    `px lint` 报 `E L002: 未定义变量: 'pass'`（**编译期唯一的线索**）、跑到那条分支才炸。
    空块请用合法空语句 **`0`**（实测：lint 0 错 0 警、编译通过、分支真空转）。
    实测现场：token-cache `llm_resp.px` 7 处 + `llm_msgs.px` 1 处写了 `pass`，上游 JSON 里
    出现任何 `null`（`"created": null` / `"tool_calls": null` / `"function": null` …）即整进程死。
    **第 19 轮根治（E2012）**：解析器对**裸标识符语句**直接报编译错误
    `E2012 裸标识符语句没有效果：<名>（调用需要括号 ()；若想要空语句请写 0）`，
    恰好叫 `pass` 的另给一句提示。规则只在**语句位置**生效（match/select 的 case 体是值，不受影响），
    裸字符串字面量语句仍允许（不是标识符）。
    · 为何不把 `pass` 关键字化：本仓库确有 `var pass = 0`（pass = 通过计数）作变量名，
      关键字化会**静默改变**这些程序的含义。
    · **同族的"沉默"**：`examples/*.px` 里 228 处 `assert <expr>`（无括号）此前被解析成**两条语句**
      （`assert` 空转 + 表达式无效果）⇒ 这些断言**从未执行**；改成 `assert(…)` 后立刻查出 3 处
      失效期望（`hex_to_bytes` 返 bytes 不是 str / base64 语料注释与实解不符 / `zh[::-1]` 少一个字）
      与 **1 处真 bug**（见 100）。门：`examples/m139_bare_ident_stmt/`。
    ⇒ **改了 .px 先跑 `px lint <file>`**：缺 import、缺定义（删函数漏删引用）仍由 lint 兜（L002）。
95. **`sse_connect_ex(url, opts)` —— SSE 客户端"失败可分类"版（第 17 轮 · 缺陷 97，新增 native）**：
    `→ dict{ok, conn, status, ctype, retry_after, body, errno, stage}`；`stage` = 1 参数 / 2 连接 /
    3 发送 / 4 读头 / 5 状态码 / 6 CT 不符 / 7 槽位耗尽。`opts={method, body, headers, sock,
    content_type, require_ct, timeout_ms, reconnect_ms}`。
    · `require_ct: false`（**ex 模式默认**）⇒ 200 即接通，**不管 Content-Type**
      （Go 的 `forwardStream` 就只看行）；`sse_connect` 保持旧语义（要求 `text/event-stream`）。
    · 非 200 时 `status`/`ctype`/`retry_after`/**`body`（已解码 chunked）** 都有值 ⇒
      可以像 Go 那样分流"可重试（429/5xx/408 → 换候选）"与"不可重试（400 → 原样报错）"。
    · `timeout_ms` ⇒ `SO_RCVTIMEO/SNDTIMEO`（**每次 IO** 上限；0=不设=永久阻塞，旧行为）。
    · `req_headers` 里已给的同名默认头（UA/Accept/Connection/Cache-Control）**不再重复发**。
96. **真流式代理的两个"必须照抄 Go"的点（第 17 轮）**：
    ① **分帧边界 = Flush 点，不是 write 点** —— 逐行 `sse_write` 会得到"每行一块"，
       与 Go 不同；正确做法是非 `data: ` 行**只攒不写**、到 `data: ` 行把攒下的字节
       **一起**写出，**流末**再刷一次（Go 在 handler 返回时刷 bufio）。
    ② 上游响应**收齐再给**与**边到边给**在"字节内容"上完全一样 ⇒ **必须测时序**
       （记首字节到达时刻 TTFB）：本机实测 Go 0.002s / PuXian 0.005s（上游 1.5s 分两段），
       收齐再给的话 TTFB 必然 ≥1.5s。门见 `px/tools/diff_stream_inc.py`。
97. **正则引擎的「Go 保真」（第 19 轮 · 缺陷 84 根治 + 一族静默错值，必记）**：
    · **字符类内的转义表照 Go 实测**：修前 `[\D]` `[\W]` `[\S]` 被当**字面量** D/W/S、
      `[\b]` 被当字面量 b（Go 一律报 `invalid escape sequence`）—— 静默错值。
    · 新增 `\b` `\B`（**ASCII** 词边界：`\w` 一侧、`\W/\A/\z` 一侧）· `\A` `\z`（文本首尾，
      等价 `^` `$`）· `\Q…\E`（字面引用）· `\xHH` / `\x{H…}` / 八进制 `\0`..`\777`。
    · **八进制入口条件是 Go 的**：首位 `0` 一律合法；首位 `1`-`7` **必须**后面还有一位八进制
      （`\77` 合法 = 0o77，`\7` 非法 —— Go 视单字符 `\1`..`\9` 为不支持的反向引用）；
      `8`/`9` 非法。字面量转义 = **除 ASCII 字母/数字与非 ASCII 外皆可**（含空格与控制字符）。
    · `\s` == `[\t\n\f\r ]`（**不含 `\v`**），而 POSIX `[[:space:]]` == `[\t\n\v\f\r ]`（**含**）——
      两处此前都写成"含 \v"⇒ 已按 Go 拆开。
    · **零宽断言上的量词**：`\b{2} \b+ \b{3,} \B{2} ^{2} $+` ≡ **断言本身**；`\b{0} \b* \b? $*` ≡
      **恒匹配（零宽）**（旧实现：BFS 的"end 必须前进"去重守卫把 level ≥ 1 全丢 ⇒ `\b{2}` 永不匹配）。
    · **空匹配迭代规则**（`regex_find_all` / `regex_replace`，照 Go `allMatches` / Rust `find_iter`）：
      非空匹配 ⇒ 下一个搜索位置 = 尾部；空匹配 ⇒ 位置 +1，**且若其起点恰为前一次匹配的尾部则丢弃**
      （`a*` 在 "baab" 上：Go `[[0,0],[1,3],[4,4]]`；旧实现多产出 `[3,3]`）。
    · **`(?:…)` 非捕获组**：旧引擎把 `?:` 当**字面量** ⇒ `(?:api[_-]?key|apikey…)`（= 现网
      `secret_patterns` 的写法）**永不匹配且不报错**；其余 `(?…)` 形式（命名组/内联标志/环视）现在
      **显式报错**，绝不静默降级（宁可不匹配也不静默错值）。
    · **已知边界（引擎按字节，Go 按 rune）**：非 ASCII 文本上位置/条数/匹配片段都会不同
      （`\b*` 在 "中文abc中文" 上：本引擎 16、Go 8）；`regex_split` 只在**非空**匹配处分割
      （Go 的空匹配也分割）；无 Unicode 表 ⇒ `\p…` 报错（Go 合法）；类内多字节码点（`[\x{4e2d}]`）
      报错（字节类表达不了）。
    · 门：`examples/m138_regex_go_parity/` —— **775 行**与 Go regexp 本尊逐字节 diff（穷举 0x20–0x7e
      的 `\c` 与 `[\c]`、含 15 组文本 × 40 模式 × find/find_all/search+groups/全匹配、替换/分割），
      VM+C 双轨 + 自断言（含上述每条边界）+ 双负控。
98. **`px_gzip_decompress`：**输出缓冲不够不是错误**（第 19 轮 · 缺陷 107，已修）**：
    miniz 在 `MZ_FINISH` 下满载即返 `MZ_BUF_ERROR`（且入口 `avail_in == 0` 时**无法续跑**）⇒
    必须**换更大缓冲重来**（容量翻倍，均摊 O(n)），不能当失败。旧实现按 `inlen*3 + 4096` 一次定容、
    把"非 OK/非 STREAM_END"一律当失败 ⇒ 返回 NULL ⇒ 调用方（`h_exchange`）**静默保留压缩体**：
    686 字节的 gzip（解压 327680 字节，压缩比 477×）经 `http_request` 得到的是**682 字节 gzip 流**而不是文本。
    实证：`examples/m24_http_adv` 那条 `assert(len(r.body) == len(big))` 修前必红、修后必绿
    （而它此前是**死断言** —— 见 94）。负控：截断/非 gzip/空 仍返回 null（语义不变）。
99. **门自己写错了也是缺陷（第 19 轮 · 复现三次）**：
    · 逗号运算符式的 `run_px() { env "$@" "$PX" build; }` ⇒ 文件名落到了命令**前面**，
      5 个"正例"全报 `env: 'x.px': No such file or directory` —— 而**负例**照样"通过"（因为报错）。
      教训：负例不能只看"有没有报错"，要 **grep 具体诊断片段**（否则门在自欺）。
    · 一次 `pkill -f <脚本名>` 又把自己那一行命令行匹配上了（第 10 轮同款）⇒ 用 `ps|grep "[x]"` 形态。
100. **HTTP 客户端连接失败的成因分类（第 21 轮 · 缺陷 108，M140）**：`http_request` / `http_get` /
    `http_post` / `s3_*` 的底层连接函数是同一个 `px_tcp_connect_timeout`。修前它的失败路径是
    `freeaddrinfo(res); close(fd); return -1;` —— **`close()` 会覆盖 errno**，于是函数对
    「域名解析失败 / socket 建不出来 / connect 被拒 / 网络不可达 / 无路由 / 被丢包超时」一律只回 -1，
    语言层只剩一句 `net: 连接 <host>:<port> 失败`，**成因不可编程获取**。
    现行为（失败文案即分类，`out_stage`/`out_errno`/`out_addr` 位参回给调用方）：

    | 阶段 | 文案 | `out_errno` |
    |---|---|---|
    | 解析（getaddrinfo） | `net: 解析主机失败 <host> (eai=<码>)` | `EAI_*`（负码，如 `-2` = EAI_NONAME） |
    | socket(2) | `net: 创建 socket 失败 <地址>:<端口> (<errno>)` | errno |
    | connect(2) | `net: 连接 <地址>:<端口> 失败 (<errno>)` | errno（超时用 `ETIMEDOUT=110`） |
    | TLS 握手 | `net: TLS 握手失败 (<mbedtls 码>)` | mbedtls 返回码 |

    · 同轮把 `hints.ai_family` 由 `AF_INET` 改成 **`AF_UNSPEC`**（Go 的 `dial tcp` 是双栈）⇒
      「仅 AAAA 的上游」能连上了；返回前逐个地址尝试，**顺序 = getaddrinfo 返回序，全部失败时
      返回第一个地址的成因**（Go 的 `dialParallel`/`dialSerial` 也是给首选地址的错 ——
      Go 1.26 实测：`localhost:P` 双栈皆拒时 Go 打 `dial tcp [::1]:P: connect: connection refused`）。
    · 失败文案里的地址是**数字地址**（Go 亦然：给解析结果而非主机名；IPv6 加方括号）。
      故 `http://localhost:1/` 的 Err 是 `... 连接 [::1]:1 失败 (111)` 而**不是** `localhost:1`。
    · **URL 里的 IPv6 字面量**（`http://[::1]:8080/`）此前解析不出来（`hparse_url` 把 `[` 当主机名
      起点、端口解析成 `atoi(":1]")` = 0）。现在 `hparse_url` / `px_http_once` /
      `sse_cli_connect_slot` 三处都按方括号取主机（host 保留括号：Host 头与 Go 的 dial 文案都用
      带括号形式），去括号后才交给 `getaddrinfo`。
    · **`sse_connect_ex` 顺带对齐**：明文连接从「`gethostbyname`（IPv4-only）+ **无 connect 超时**
      的阻塞 connect」改为同一个 `px_tcp_connect_timeout`（获得双栈 + 连接期超时 + 同一套 errno）。
      它的 `stage` 枚举（1 参数/2 连接/3 发送/4 读头/5 状态码/6 CT/7 槽满）**新增 `8` = 域名解析**
      —— `px_tcp_connect_timeout` 自己的 stage 码（1/2/3/4）**不能**直接透传（它的 `3` 是 connect，
      而 sse 的 `3` 是发送）。
    · 门：`examples/m140_http_conn_errno/`（VM+C 双轨 9 断言 ×2 + 逐字节一致；不依赖任何外部服务：
      `127.0.0.1:1` 必拒、`.invalid` 必不解析、`2001:db8::/32` 无路由时必 `ENETUNREACH`）。
      项目侧门：`diff_llm_go.py` 的 `up-refused` / `up-dns` / `up-v6-noroute`（含流式），
      **负控实测**：把分类关掉 ⇒ `up-dns`/`up-v6-noroute` 判红。
    · 已知边界：`stage >= 3`（发送/读头）时 Go 的 `*url.Error` 含**本端地址**
      （`write tcp 127.0.0.1:41234->…`），本实现取不到（仍按 dial 形状输出）；`TLS 握手失败`
      只有 mbedtls 码，Go 的证书/握手文案依赖 x509 细节 ⇒ 消费方**原样透传**，不再谎称 refused。
101. **语言里没有「墙钟纳秒」（第 22 轮 · 缺陷 109，M141 新增 native `now_ns`）**：三个时间原语各有其轴 ——
    `now()` = 本地时间**字符串**、`now_sec()` = 墙钟**秒**、`now_ms()`/`now_us()` = **CLOCK_MONOTONIC**
    （自 boot 起算，**测量语义**）。所以「纳秒时间戳」在语言里**没有来源**。移植 Go 的
    `time.Now().UnixNano()` / `time.Now().Format("20060102-150405.000000000")`（token-cache 的
    ContextDebug 目录名 / `CacheLogEntry.Timestamp`）时若拿 `now_us()*1000` 冒充 ⇒ **值与数量级都不同**
    （墙钟 ~1.8e18 vs 单调 ~1.2e11；门内负控断言量级差 > 1e11）。**判断口径**：要「与 `time_format`
    同轴、可与墙钟互换」就用 `now_ns()`；要「测流逝（不受系统时间调整影响）」才用 `now_ms`/`now_us`。
102. **unix socket 服务端的 `req["remote"]` 是 `"@"` 而不是 `"unix"`（第 22 轮 · 缺陷 110，M141）**：
    Go `net/http` 在 AF_UNIX 上 `r.RemoteAddr` == `"@"`（**未 bind 的客户端**对端地址为空 ⇒
    `syscall.RawSockaddrUnix.path` 空 ⇒ Go 的 autobind 占位符；Go 1.26.6 实测）；本运行时原给 `"unix"`
    ⇒ 移植 Go 代码时「来源地址」字段（ContextDebug `up.md`、audit 日志）无法对齐。现 AF_UNIX → `"@"`，
    AF_INET 仍 `ip:port`。⚠️ 判据要**三面**齐：形态独占（无 `:`、长度 < 40）+ TCP 面**没被误伤**
    （服务端看到的是**客户端源端口**而非监听端口）+ 负控（`!= "unix"`）。

103. **`len(s)` / `s[i]` / `s[a:b]` 的「字符」定义必须唯一（第 23 轮 · 缺陷 111/112，M142 根治）**：
    修前运行时里有**三套**判定 —— `len()` 数「非连续字节」、`px_index` 按前导字节的**声称**长度走查、
    `px_slice` 走 1 字节再跳续字节。**合法 UTF-8 下三者同值**（所以长期没人发现），**畸形 UTF-8 下互相矛盾**：
    `len("A\x80B") == 2`（孤立续字节被 len 忽略）却 `s[1]` 能取到 0x80；`len("{\xe4}") == 2`（尾部截断的
    前导字节**吞掉**后面的 `}`）⇒ `for i in range(len(s))` **访问不到全部字节**，逐字符扫描器（JSON/HTTP 解析）
    在畸形输入上索引错位。现统一为 `px_utf8_step(p, rem)`：**合法序列 → 其长度；ASCII / 孤立续字节 /
    尾部截断 / 后继不是续字节 → 1**。⇒ `len(s) == 走查步数`、`offs[len] == bytes_len`（无字节被吞），
    合法 UTF-8 **零行为变化**。缺陷 112（同轮）：单字符提取原按「声称长度」`memcpy` ⇒ **越读 `str.len` 尾界**
    （把相邻内存的垃圾当字符返回）；现在长度由构造保证 ≤ 剩余字节，越读不可能。
    判据：`len(bytes_to_str(int_to_bytes(0x80,1,"little"))) == 1`、`len("{\xe4}") == 3`（= 字节数），
    且**双轨一致**（VM+C；门 `examples/m142_go_json_indent/` 的 N 段断言）。
104. **`json.Indent` 不是「格式化器」——它是在原文上按 scanner 分类**插入/删除**（第 23 轮 · M142）**：
    ① 字符串内字节**原样搬运**（`1.50` 不变成 `1.5`、`\u4e2d` 不变成 `中`、非法 UTF-8 也不重新编码）；
    ② 空对象/空数组**不成行**（Go 的 `needIndent` 延迟缩进语义；`{}` → `{}` 而不是 `{\n}`）；
    ③ 顶层值**之后**的空白：Indent 保留、Compact 丢弃；最大嵌套深度（10000）属 **scanner** 行为，
    Compact/Indent 同源。⇒ 复刻必须**连 scanner 一起复刻**（`std/go_json_scan.px`），不能自己写美化器。
    ⚠️ **Go 的语义陷阱**：`json.Compact` 返回的 `*SyntaxError.Offset` **恒为 0**（`appendCompact` 从不递增
    `scan.bytes`，实测 12 例全 0），而 `Indent` 给真实的 **1 基字节偏移** —— 两者**不是一个口径**，别照抄。
    现成 API：`go_json_indent(src, prefix, indent)` → str|null（错则调用方回退原文，正是 token-cache
    `ContextDebug.prettyJSON` 的用法）· `go_json_indent_ex` → {ok,out,err,offset} · `go_json_compact(src, escape)`
    （escape=true = `Marshal` 的 `<`/`>`/`&`/U+2028/29 转义路径）· `go_json_htmescape(src)`。
    门：`examples/m142_go_json_indent/`（88 例 × 4 面 + `quoteChar` **全 256 取值** = 696 行与 Go 本尊逐字节 diff
    + 31 断言 × 双轨 + 三道负控）。
105. **源码里不能写 `\xNN`；Unicode 转义是 `\u{XXXX}`（第 23 轮实测）**：`"\x80"` 报
    `词法错误 E1005: 非法转义序列 \x`；`"\u2028"` 报 `E1005: Unicode 转义须为 \u{XXXX} 形式`。要造含
    **非 ASCII 单字节**的串（测错误文案、构造二进制头）必须
    `bytes_to_str(int_to_bytes(b, 1, "little"))`（`bytes(list)` **不是**字节缓冲 —— 它是 `str(list)`！）。
106. **同一文件用两种 import 写法引入 ⇒ C 轨重复定义（第 23 轮 · 新的「双轨不一致」面）**：
    `stdlib/go_json_indent.px` 原写 `import "./go_json_scan.px"`，而门里又 `import std.go_json_scan`
    ⇒ C 轨把两边都发射 ⇒ `error: redefinition of 'fn_gjs_step'`（**编译期暴露，好**）；
    **VM 轨按顶层符号名覆盖、静默通过**（坏）。修法：**一律用规范路径**（`std.<name>`，stdlib 之间互
    import 也照此，与 yaml/yamlx 同惯例）。
107. **门自己写错（第 23 轮 · 又一次）**：M142 首跑 6 条断言红，**全部是我把期望值写错**，不是实现错 ——
    `[1,]` 在 Go 的 scanner 里是**语法错误**（`invalid character ']' looking for beginning of value`，
    尾随逗号**不**被接受：逗号后进的是 `stateBeginValue` 而不是 `stateBeginValueOrEmpty`）；
    `["中文中文"]x` 的偏移是 **17**（1 基**字节**）；0x80 的上下文是 `looking for beginning of value`
    而不是 `after array element`。⇒ 纪律：**期望值只能从真值产**（本门最终形态：696 行真值 diff 为准，
    断言只钉"不变量 + 已实测常量"）。

108. **float32 值族：语言里只有 float64，float32 必须 `f32()` 逐步收口（第 24 轮 · M143 · 缺陷 115）**：
    原语三件套 —— `float32(x)`（舍入到最近的 float32，IEEE754 round-to-nearest-even，以 float64
    **精确**承载）· `float32_bits(x)`（`math.Float32bits(float32(x))` 的 uint32，int 承载）·
    `bits_to_float32(u)`（`math.Float32frombits(uint32(u))`，只取低 32 位）。
    **纪律**：float32 的 + - * / sqrt，其**精确结果**在 float64 里可精确表示（53 ≥ 2\*24+2 位）
    ⇒ `f32(a op b)` 与 Go 的 float32 直接算**逐位相同**（无二次舍入），不必为每种运算造原语；
    但**循环累加必须每步收口**：`f32(acc + b)` 而非「float64 累加、最后窄化一次」——
    实证 `1.0f 每次 +1e-8f × 1000` ⇒ 每步收口停在 `3f800000`(1.0)，float64 累加后窄化 = `3f800054`(1.00001)。
    ⚠️ 另两处实测：`float32(1e40)` = `+Inf`（位模式 7f800000，**不报错**）；`int → float32`
    必须走 C 的直接转换（先 double 再 float 会**二次舍入**）。
109. **Go `encoding/json` 的浮点数文本按**位宽**分两套（第 24 轮 · M143 · 缺陷 117）**：
    `strconv.AppendFloat(f, 'f'|'e', -1, bits)` —— `bits=64` 给 float64 最短往返，
    `bits=32` 给 **float32 最短往返**（`1/3` → `0.33333334` 而非 `0.3333333333333333`；
    `0.1` → `0.1`）。科学计数阈值也按位宽比较（`float32(abs) < 1e-6 || >= 1e21`）。
    口岸值（Go 1.26.6 实测）：`1e-7`→`"1e-7"`（`e-0d`→`e-d` **收敛**）· `1e-6`→`"0.000001"`
    （**阈值不含**）· `1e20`→`"100000000000000000000"`（定点）· `1e21`→`"1e+21"`（`+0d` **不**收敛）·
    `-0.0`→`"-0"`（Go **不**把负零写成 0；注意源码字面量 `-0.0` 会被常量折叠成 +0，真值须用
    `math.Copysign(0,-1)` / `-1.0*0.0` 造）· `MaxFloat32`→`"3.4028235e+38"` · 最小次正规→`"1e-45"`。
    现成 API：`json_num_str(x[, bits])`（非有限值 → **null**，对应 Go 的 `UnsupportedValueError`；
    `json_stringify_go(v[,opts])` 已按 bits=64 走同一条渲染路径）。**注意**：语言自有的
    `json_stringify` 仍走语言习惯（`1e-07`、`-0`）—— 需要 Go 兼容时**必须**用 `json_stringify_go` /
    `json_num_str`；两者不是同一个口径，这是**已登记边界**（不是缺陷）。
    ⚠️ **已登记边界**：`str(某 float32 值)` 走的是 **float64** 最短往返（运行时只有 float64
    值，无从得知"它原本是 float32"）⇒ 与 Go 的 `fmt.Sprint(float32)`（32 位 'g' 最短）**不同**；
    需要 Go 文本时用 `json_num_str(x, 32)`。
110. **浮点除零：Go 是良定义（±Inf / NaN），PuXian 目前 `px_error` 杀进程（缺陷 118，未修）**：
    `px_div` 对**任何**零除数（含 `0.0`）都报「除零错误」⇒ Go 里合法的 `x/0.0`（Inf）、
    `0.0/0.0`（NaN）、向量归一化的退化分支若写成除法就会**打挂进程**。本轮的浮点门语料
    **刻意不含零除数**（避免把语义分歧混进保真门），该分歧按独立里程碑跟踪（改语义要配
    双轨负控门 + 全仓回归）。判据：`float(1.0)/float(0.0)` 在 Go 给 `+Inf`，在此报错。
111. **float32/float64 混用表达式必须逐项核对 Go 源码的「窄化位置」（第 24 轮 · 缺陷 119）**：
    `embedding_types.go::CosineSimilarity` 写的是 `dot += float64(a[i] * b[i])` ——
    **乘积先在 float32 里算**再拓宽累加；而 `vector_util.go::DotProduct` 写的是
    `sum += float64(a[i]) * float64(b[i])` —— **乘积在 float64 里算**。同一个文件里两种写法并存，
    「看起来等价」，在**恰好是 float32 精确值**的语料（0.5/2.0/1024.5）上**完全同值**
    （第 23 轮的 G 段因此全绿），换 0.1 / 1÷3 / 1e-8 语料后当场分叉
    （实测 `CosineSimilarity` Go 给 `0`，float64 乘积版给 `3.0000000590866564e-21`）。
    ⇒ 纪律：**语料里必须混入 float32 不能精确表示的值**（0.1 / 1÷3 / 1e-8 / 次正规），
    否则窄化面等于没测。
112. **`append_file_opt(path, content[, mode])`（第 24 轮 · 缺陷 115 收口）**：`append_file` 的
    **Result 版** —— `Ok(null) | Err("io: 追加写入失败 …: No such file or directory (os error 2)")`。
    Go 侧 `os.OpenFile(..., O_APPEND|O_CREATE|O_WRONLY, 0644)` 的 err 通道是「只记日志、不阻塞主流程」
    （token-cache LogWriter），而 `append_file` 失败即杀进程 ⇒ 磁盘满/权限不足会**整服务死**。
    与 `write_file_opt` 同款纪律：**不** fchmod（Go 的 perm 只在**创建**时生效）·
    `+ append_file_opt` 也进了解释轨名册（转发层 + names 两处同步，见第 22 轮教训）。

113. **HTTP 服务端（`http_serve` / `http_serve_unix`）的请求体两条通路**（第 25 轮 · 缺陷 121–124）：
    `Content-Length`（定长）与 **`Transfer-Encoding: chunked`**（分块）**都支持**，handler 都从
    `req["body"]` 取**解码后**的体。上限默认 256MB（`PX_HTTP_BODY_MAX` 可改），超限回 **413**
    并关闭连接（两条通路同语义）。⚠️ 此前 chunked **静默丢体**（handler 拿到空串却回 200）——
    客户端发 chunked 体时必须走本修正后的 runtime。**边界**：`req["headers"]` 保留
    `Transfer-Encoding` 原文（Go 的 `net/http` 会把它从 `r.Header` 删掉放进 `r.TransferEncoding`
    —— 这一条是**已登记分叉**）。
114. **HTTP 客户端的大请求体**：`http_request` / `http_unix` / `http_post` / `s3_put` 的体
    **不再 memcpy 进栈缓冲**（修前 >16KB / >3.9KB / >4KB 直接**段错误**，而服务端却收到完整请求
    —— 典型「看起来成功」的内存安全 bug）。除 `http_post`（`px_http_once`，HTTP/1.0 短连接）外
    都支持**任意大小**体（体由 `h_exchange` 独立发送，`Content-Length` 按字节长度计算）。
115. **`http_unix(sock, path, method, body, headers, {"chunked": true})`**：用
    `Transfer-Encoding: chunked` 发送体（**不发** Content-Length），分帧 **32768/块**
    —— 与 Go `net/http`（未知长度 Reader ⇒ `io.Copy` 32KB 缓冲）**逐字节同形**。
    `opts` 与 `timeout_ms` 同字典共存（`{"chunked": true, "timeout_ms": 2000}` 合法）。
116. **HTTP 管道化 / 连接级余留缓冲**（第 25 轮 · 缺陷 124）：同一 TCP 段里读进来的**下一请求**
    字节不再被丢弃（存 `PxConnCtx.pbuf`，跨 worker 调用 / handler 协程续写存续），
    管道化的第二个请求**照常应答**；余留字节在响应后若存在，本 worker **不再交还 IDLE**
    （否则字节随 worker 栈一起丢）。判据不能用 `fd 可读`：那些字节早在用户态缓冲里。
117. **循环引用值的「比较 / 渲染 / JSON」三层语义（第 26 轮 · M145 · 缺陷 125）**：M145 前
     `var g = {}; g.set("me", g)` 之后 `g == g` / `str(g)` / `json_stringify(g)` **一律段错误**
     （三条通路各自无界递归 ⇒ C 栈溢出；VM/C 双轨同源，实测 rc=139）。现语义：
     · **`==`**：环上「已访问对象对」再次出现 ⇒ 视为**相等**（对齐 Go `reflect.DeepEqual`）；
       非环的**共享**子对象不受影响（`{"p":a,"q":a}` 与 `{"p":{…},"q":{…}}` 照常按内容比）。
     · **`str()` / `print()`**：**路径**上的对象再次出现 ⇒ 渲染 `...`
       （`str(g)` == `{me: ..., n: 1}`）；**共享而非环**的必须完整渲染 —— 所以用**路径栈**
       而不是累积集合（后者会把 `{"p":a,"q":a}` 的第二处误渲染成 `...`，改坏既有合法输出）。
     · **`json_stringify` / `json_stringify_go`**：环上 **`px_error`**
       `json: unsupported value: encountered a cycle via dict`（Go `json.Marshal` 同族文案）
       ⇒ 受控退出 rc=1（**不是** 139）。解释轨（`px run`）同三条契约（`ival.px` 同步修）。
     · 新 native **`object_id(v)`**：对象**不透明**标识（同一性）。堆对象 → 地址（存活期内恒定，
       mark-sweep 非移动 GC）；非堆值（int/float/bool/null）→ 0。用途：解释轨环检测、
       以及**移植带指针语义的 Go 代码**（`child == leaf` 这类判断 —— PuXian 的 `==` 是结构相等，
       做不到「是不是同一个对象」）。
     门：`examples/m145_cycle_safe/`（三轨 VM/C/解释轨输出逐字节一致 + 环上 JSON 受控报错 + 2 负控）。
118. **float64 位模式族：`float64_bits(x)` / `bits_to_float64(u)`（第 27 轮 · M146）**：M143 补了 32 位的
     一对（`float32_bits` / `bits_to_float32`），**64 位的对应项一直缺失** —— 后果不是"少个糖"：
     · **读不出** float64 的位模式 ⇒ 跨语言/跨机器对拍 float64（SS / 半径 / 置信度 / 距离 /
       `time.Duration`）时没有**无损指纹**，只能靠"最短往返文本实现一致"这个弱前提；
       M143 的 `json_num_str(x, 64)` 是替代品，但它要先约定文本格式。
     · **造不出** NaN / ±Inf / **非规格化数** / −0.0 —— 这四类**没有十进制字面量**：
       `bits_to_float64(0x7FF0000000000000)` 才有 +Inf，`bits_to_float64(1)` 才有 4.9e-324。
       移植任何"按位构造浮点"的 Go 代码（`math.Float64frombits`）时这是**唯一入口**。
     语义与 Go 一一对应（`math.Float64bits` / `Float64frombits`）：返回的 uint64 以 **int64
     二进制补码**承载 ⇒ ≥2^63 的位模式是**负值**（= Go `int64(math.Float64bits(f))` 的再解释口径），
     取十六进制文本用 `int_to_hex(v, 16)`（"取低 64 位"，对负值同样给正确的补码文本）。
     `bits_to_float64` 只取**低 64 位**（负值 = 回绕）。
     ⚠️ **`-0.0` 字面量是 +0.0**（与 Go 一致）：Go 的常量是无符号零，`var a = -0.0` 后
     `math.Signbit(a)` 为 **false**；PuXian 同。要 −0.0 只能 `bits_to_float64(0x8000000000000000)`
     或 `float("-0.0")`（`strtod` 保号）。同理 **±0 的 `==` 相等**，只有位模式能区分。
     门：`examples/m146_float64_bits/`（577 行语料 = 十进制口岸 + 整数 + 512 个伪随机 64 位模式
     + 21 个位模式口岸，与 Go 本尊逐字节 diff × VM/C 双轨 + 54 条自断言 + 3 道负控）。
119. **比较运算的 NaN 语义：IEEE754「四路皆假」（第 27 轮 · 缺陷 126，M146 根治）**：这是 M146
     补出 `bits_to_float64` 后**当轮就被门照出**的真缺陷（此前语言里造不出 NaN ⇒ 通路不可达）：
     · 修前：`NaN != NaN` → **假**、`NaN <= 1.0` → **真**、`NaN >= 1.0` → **真**
       （`NaN < x` / `NaN > x` / `NaN == x` 恰好是对的）。
     · 根因：`compare_values` 是**三态**比较器（-1/0/1），数值分支是
       `x < y ? -1 : (x > y ? 1 : 0)` —— NaN 两个判断都假 ⇒ **落进 else 被当成"相等"**；
       而 `px_ne` / `px_le` / `px_ge` 都借道它。
     · 修法：`px_eq/ne/lt/le/gt/ge` 对**数值**直接走 C 的浮点比较（IEEE 原生正确），
       非数值仍走 `compare_values` ⇒ 容器 / 字符串 / 枚举的**全序**（`sorted` / `sort_by` /
       `min` / `max`）语义**零变化**；`compare_values_raw` 的数值分支里 NaN 返回**非零**
       （三态器只能以"非零"表达"不可比"）⇒ `[NaN] == [NaN]` 为**假**，
       与 Go `reflect.DeepEqual`（`v1.Float() == v2.Float()`）一致。
     · ⚠️ **INT-INT 必须保留整数比较**（不绕 double）：否则 `9007199254740993 == 9007199254740992`
       会因丢精度误判为真。修后全表：`==`假 `!=`真 `<`假 `<=`假 `>`假 `>=`假（6 条自断言钉住）。
     · 解释轨（`px run`）的 `Ne` 走 `not i_eq`，本就对；修 runtime 后两轨一致。

120. **定点小数文本 `fmt_float_dec(x[, dec])`（第 29 轮 · M147 · 缺陷 127）**：Go 的
     `fmt.Sprintf("%.*f", dec, x)` 口径。**dec 缺省 6**（= Go `%f` 的默认精度）；`dec<0` 钳 0、
     `dec>64` 钳 64（⚠️ **不是** `strconv.FormatFloat` 的 `-1`="最短往返" 语义 —— 那用
     `json_num_str` / `str()`）。非有限值给 Go 文本 **`NaN` / `+Inf` / `-Inf`**（libc 给 `nan`/`inf`
     ⇒ 必须显式分支）。其余交 libc `snprintf("%.*f")`：与 Go 一样按**二进制精确值**做正确舍入、
     **并列取偶**。
     · 判据（反例即断言）：`fmt_float_dec(0.125, 2)` = `"0.12"`（不是 `"0.13"`）、`2.625` → `"2.62"`、
       `fmt_float_dec(3.5, 0)` = `"4"`、`fmt_float_dec(4.5, 0)` = `"4"`、`-0.5 @0` → `"-0"`、
       `1e20 @2` → `"100000000000000000000.00"`（精确整数展开，不是 `1e+20`）。
     · **别再用 `int(x*10^d + 0.5)` 手搓**（四舍五入-半向上）：只要语料里出现可精确表示的 `.x5`
       就**必然**与 Go 分叉。回归门：`examples/m147_fmt_dec/`。
     · 与另两个浮点文本族**不混**：`str()`（语言最短往返，带 `.0` 补丁）· `json_num_str(x[,bits])`
       （`encoding/json` 的浮点文本）。要哪个口径就用哪个，别互相"近似"。
121. **`-0.0` 的符号位在三段管线**上都可能丢**（第 29 轮 · 缺陷 128/129/130，M147 根治）**：
     症状只有一条 —— VM 轨 `float64_bits(-0.0)` 给 `0000000000000000` 而 C 轨/解释轨给
     `8000000000000000`（双轨不一致）。成因三层，各自独立、**修完上一层门还是红的**：
       ① **负字面量折叠**写成 `0 - v`（IEEE `0 - 0` = **+0.0**）⇒ 必须翻**符号位**
          （`bits_to_float64(float64_bits(v) ^ (0 - 9223372036854775807 - 1))`）；
       ② **常量池去重**按 `e["f"] == f` 比较 ⇒ `-0.0 == 0.0` 为真、负零被并到正零 ⇒ 浮点常量
          一律**按位模式**比（顺带：NaN 的 `==` 恒假 ⇒ 按 `==` 比会每次新增常量）；
       ③ **C 源码里的字面量**：把 `"-0.0"` 的 `.0` 去掉得 `"-0"`，而 C 的 `-0` 是**整型 0**
          ⇒ `-0` 时**保留 `.0`**（C 按浮点常量解析才得到负零）。
     ⇒ 教训：**"改一处就好"在这条管线上不成立**；断言要写"三轨逐位一致"，别只看数值。
122. **`type()` 对字符串返回 `"string"`（不是 `"str"`）；三轨一致**（第 29 轮实测）：写移植代码时
     若按别处习惯写 `type(v) != "str"`，它**永远为真** ⇒ 正常输入被判"类型不符"而静默跳过
     （本轮就是这么让 7 条 miss 记录全被丢掉的，症状是"语料非空但计数为 0"）。
     容器/标量名：`"dict"` `"list"` `"int"` `"float"` `"bool"` `"string"` `"null"` `"bytes"` `"function"`。
123. **没有行续接符**（第 29 轮实测）：行尾 `\` 折行会报 **`E1001 非法字符: '\'`**。
     长表达式只能**拆成临时变量**分段赋值，或写在**括号内**（`print(...)` 的实参表里可换行）。
     同族提醒：字符串里**没有 `\\` 转义**（写不出"反斜杠字符"的字面量）；`\"` / `\n` / `\r` / `\t` 都有。

124. **`/` 是浮点除法 ⇒ 完全 IEEE-754，永不报错；`//` 与整数 `%` 才守除零**（第 30 轮 · M148 · 缺陷 118）：
     —— Go 的浮点换算是良定义的：`x/0.0` = ±Inf、`0.0/0.0` = NaN、`math.Mod(x,0)` = NaN。
     修前 PuXian 的 `/` 对零除数**一律 `px_error` 杀进程** ⇒ 移植 Go 的比值/余弦/成功率/均值
     都得先手写零判断，**表达不出**「÷0 → Inf/NaN」这条路。
     · **规则**：`/` **整数操作数也走浮点除法**（`5/2` = `2.5`、`1/0` = `+Inf`）——
       因为 `/` 的定义就是浮点除法；要整数除**商**用 `//`，要整数余数用 `%`。
     · `//`（`px_idiv`）与**整数** `%`（`px_mod` 整数分支）**除零仍然 `px_error`** —— 对齐
       Go 的整数除零 panic（`integer divide by zero`）。浮点 `//` 无 Go 对应物 ⇒ 保持 fail-fast。
     · **浮点 `%` = `fmod`（IEEE）**：`x % 0.0` → NaN、`±Inf % y` → NaN；余数取**被除数**符号
       （`-5.0 % 3.0` = `-2.0`）—— 与**整数** `%` 的**欧几里得**余数（`-7 % 3` = `2`，Rust
       `rem_euclid`）**不是一回事**，别把两者当同一个算子。
     · 三轨（runtime `px_div`/`px_mod`、VM `PXOP_DIV`/`PXOP_MOD`、解释轨 `i_bin_numeric`）同批改。
     · **`str()` 的非有限值不受影响**：仍是语言约定的 `inf` / `-inf` / `nan`（有 golden/s09 钉着）。
       本轮一度改成 Go 的 `+Inf`/`-Inf`/`NaN`，被三道 golden 拦下并暴露出".0 补丁只查小写
       `i`/`n`"的通路不一致 ⇒ 回滚。**要 Go 的文本用 `go_float_text` / `fmt_float_dec`。**
     回归门：`examples/m148_ieee_div/`（`corpus_div.txt` 792 行含 ÷0、0/0、±Inf、NaN、非规格化、
     上下溢 × Go 本尊逐字节；负控 C = 把零检查加回去 ⇒ 门必须红）。
125. **要 Go 打印浮点，用 `go_float_text(x[, bits])`，别指望 `str()`**（第 30 轮 · M148 · 缺陷 132）：
     `str()` 的浮点文本是**语言自身约定**：定点舒适区是十进制指数 `x ∈ [-4,15)`、整值补 `.0`
     （`250.0` → `"250.0"`、`1e15` → `"1e+15"`）。而 Go 的 `fmt.Sprint`（`%v`）是另一套：
     · **不带尾随 `.0`**：`250.0` → `"250"`、`100000.0` → `"100000"`；
     · **指数 ≥ 6 就转科学计数**：`1234567.0` → `"1.234567e+06"`（`999999.0` 仍是 `"999999"`）；
     · 科学计数的指数**至少两位且必带符号**：`"1e+06"` / `"1e-05"`（**不是** JSON 的 `"1e-5"`）；
     · `bits=32` 走 float32 最短往返：`go_float_text(1.0/3.0, 32)` = `"0.33333334"`。
     ⇒ 移植 Go 的日志/文本输出（`fmt.Sprintf("%v", f)`）时用这个 native；**两族并存、互不覆盖**
     （改 `str()` 是**破坏性**变更，会动到全仓 golden —— 不做）。
     四个浮点文本族的分工：`str()` **语言约定**（有限值定点区 `[-4,15)`+补 `.0`；
     **非有限值是 `inf`/`-inf`/`nan`**）· `json_num_str(x[,bits])` `encoding/json` ·
     `fmt_float_dec(x[,dec])` Go `%.Nf` · `go_float_text(x[,bits])` Go `%v`。
     ⚠️ **别把 `str()` 当成 Go 的 `%v`**：`str(250.0)` = `"250.0"` 而 Go 给 `"250"`——
     移植 Go 文案时前者会**逐字节不同**（本轮就是这么发现这条口径的）。
126. **`str()` 必须能往返 —— 定点分支的位数上界要按有效位数算**（第 30 轮 · M148 · 缺陷 133）：
     症状：`str(0x3f2d1ac1aeaf35e2 的值)` 给 `"0.00022204984938272"`，而 `float()` 读回来**已不是**
     原值（Go/Python 给 `"0.00022204984938271806"`）—— **静默丢精度**，比报错更糟。
     成因：定点分支的候选精度写死 `for (dec = 0; dec <= 17; dec++)`；定点文本的"位数"是**小数点后**
     的位数，而 `x ∈ [-4,-1]` 的 `0.000…` 形态需要 `17 - x` 位才够 17 位有效数字 ⇒ 循环跑到底
     仍未回读相等，`num_buf` 就留下了最后一个候选。
     修法：上界改 `17 - x`（钳到 1..21）。**判据**（写进 m148 门）：对每个有限值断言
     `float(str(f)) == f`（`M148_RT: checked=189 bad=0`）；负控 E = 退回 `dec <= 17` ⇒ 必红。
     ⇒ 教训：**"最短往返"这类性质要写成可执行的断言**，光靠"实现注释里写了 roundtrip"不算数。

127. **NaN 的文本**归一为 `nan`（第 30 轮 · M148 · 缺陷 134 潜伏项收口）：
     · 原先 `str(±NaN)` 走 libc `%g`：glibc 对**负 NaN** 给 **`-nan`**（符号位来自位模式），
       而 `0.0/0.0` 在 x86 上**就是负 NaN** ⇒ `str()` 的文本**依赖平台与运算**：
       同一个 NaN 可能印成 `nan` 或 `-nan`。
     · **更糟的是编译器侧**：`selfhost/codegen.px::cg_fmt_float` 的**非有限值白名单**只列了
       `"inf" / "-inf" / "nan"` ⇒ 真出现 `"-nan"` 时**漏过**该分支，继续走去掉 `.0` 的逻辑
       （与缺陷 130 同族的手法）⇒ 可能产出错误字面量。
     · 修法：**从源头归一**（`fmt_num` 里 `isnan(f)` → `"nan"`，丢符号位），
       并给 `cg_fmt_float` 的白名单补 `"-nan"` 作**纵深防御**（`str()` 已不会再产出它）。
     · 约定（记牢）：**`inf` / `-inf` / `nan`** 是 `str()` 对非有限值的文本；`+inf`/`-inf`
       由 `%g` 给出（各 libc 一致），NaN 一律 `nan`（**不看符号位**）。

128. **要用 TCP 就得用 `tcp_*_ex` 族 —— 旧 `tcp_*` 的失败面会杀进程、也没有超时**（第 31 轮 · M149）：
     · 旧接口三个硬伤：`tcp_connect` 失败 `px_error` **杀进程**、**无连接超时**（SYN 被丢就永久挂起）、
       `tcp_recv` 把 **EOF / 读超时 / 出错** 一律返回 `""`（三者不可分辨）；`tcp_send` 出错同样杀进程
       且拿不到"已写出多少字节"。
     · Go 的对应物：`net.DialTimeout` / `SetReadDeadline` / `Conn.Write` 的 `(n, err)` ⇒
       **没有这一族，"网络是常态故障源"的客户端（Redis/PostgreSQL/任何带 deadline 的协议）就移植不了**。
     · 用法（拿结果 dict，**永不杀进程**）：
       `d = tcp_connect_ex(h, p, {"timeout_ms": 300})` → `d["ok"]` / `d["fd"]` / `d["stage"]` / `d["errno"]`；
       `tcp_opt(d["fd"], {"read_timeout_ms": 300, "write_timeout_ms": 300})` → **回读生效值**；
       `r = tcp_recv_ex(fd, 65536)` → `r["eof"]`（对端关）/ `r["timeout"]`（读超时）/ `r["errno"]`（其它错误）三者可分辨。
     · **`nodelay` 默认 true**是刻意的：Go `net.Dial` 对 TCP 连接**默认开** `TCP_NODELAY`，
       不设就让小请求撞 Nagle + 延迟 ACK（request/response 形态最吃亏）。
     · 边界：`getaddrinfo` 阶段**不受 `timeout_ms` 约束**（libc 解析无异步取消入口）。
     门：`examples/m149_tcp_deadline/`（VM+C 双轨 53 断言 × 2 + 解释轨 9 断言 + 3 道负控）。

129. **`tcp_opt` 的"回读"不是装饰**（第 31 轮 · M149）：超时若只"设"不回读，测试就只能断言
     "调用没报错" —— 那等于什么都没验。`tcp_opt(fd, {...})` 改完立刻 `getsockopt` 并返回**生效值**
     （`nodelay` / `keepalive` / `read_timeout_ms` / `write_timeout_ms`），于是门可以断言
     `400ms 设进去、400ms 读回来`；`0` 的语义 = **无限**（timeval 清零）。

130. **"对端关闭后写"的 errno 是 `EPIPE(32)` 或 `ECONNRESET(104)`，不是"发送失败"这一句话**
     （第 31 轮 · M149）：首个写往往**成功**（进本地发送缓冲），要对端 RST 回来后的**第二次**写才失败
     ⇒ 断言要写成"循环写到失败为止"（门内实测第 1 次就拿到 `EPIPE`）。
     另：运行时**已忽略 `SIGPIPE`**（M88-S2），所以这条路径是**拿到 errno**而不是进程被信号打死。

131. **`mbedtls_ssl_conf_read_timeout` 必须配 `mbedtls_net_recv_timeout` 才生效**（第 32 轮 · M150）：
     `mbedtls_ssl_set_bio(ssl, net, send, recv, recv_timeout)` 的**第 5 个参数**是 `f_recv_timeout`；
     传 `NULL` 时 mbedtls 退回**阻塞** `mbedtls_net_recv`，读超时**完全不生效**（表现为 `tls_recv`
     永久挂起，而不是报错）。⇒ `read_timeout_ms > 0` 时必须换上 `mbedtls_net_recv_timeout`。
     到期返回 `MBEDTLS_ERR_SSL_TIMEOUT`，本族归成 `timeout=true` + `err="i/o timeout"`。
132. **服务端读不到 `SSLSocket.server_hostname` —— 那是客户端属性**（第 32 轮 · M150 的**夹具**教训）：
     Python 侧服务端要拿到对端 SNI 只能挂 `SSLContext.sni_callback`。第一版用 `server_hostname`
     打印，于是"客户端根本没发 SNI"与"服务端不会读 SNI"两种成因**看起来一模一样**（都是空）
     ⇒ 差点把运行时判成 SNI 没生效。**夹具自己也会撒谎，先证夹具。**
133. **`bytes_set(b, i, v)` 是写时复制、返回新 bytes，不是原地改**（第 32 轮 · M150）：
     要"逐字节改一个缓冲"必须写成 `b = bytes_set(b, i, v)`。同一族的 `bytes_get`/`bytes_concat`
     同理。用 `hmac_sha256`（返回 hex 文本）手搓 PBKDF2 时，`hex_to_bytes(...)` 往返是必须的语法。
134. **Go 的 `hex.EncodeToString(...)` 结果再入哈希时是 32 字节 ASCII**（第 32 轮 · M150 的**门**教训）：
     PostgreSQL md5 认证链是 `md5( hex(md5(pw||user)) || salt )` —— 内层摘要以 **hex 文本**（32 字节）
     参与外层哈希，**不是** 16 字节原始摘要。门的第一版写成 `hex_to_bytes(h1)`（= 16 字节），
     pgauth 20 行整段与 Go 分叉（**门当场照出**）。注意 `hex_to_bytes(md5(x))` 与 `md5_bytes(x)`
     是**同一串 16 字节**，拿它们互比是恒真的假断言。
135. **IP 字面量不发 SNI**（第 32 轮 · M150）：`tls_connect` 的 `servername` 缺省用 `host`，但
     `host` 是 IPv4/IPv6 字面量（含 `[::1]`）时 **不发 SNI** —— 与 RFC 6066 及 Go
     `crypto/tls` 的 `hostnameInSNI` 同口径。要强制发就给 `servername`。
136. **TLS 套件的"名字"与"数字"两套口径都要给**（第 32 轮 · M150）：`cipher_id` 是 IANA 号
     （Go 的 `tls.CipherSuite` 常量），`cipher` 是 Go `tls.CipherSuiteName` 的**文本**；
     mbedtls 自己给的是 `TLS1-3-AES-256-GCM-SHA384` 这种**带横线**的 IANA 名 —— 运行时做了
     `-`→`_` 与 `TLS1_3_`→`TLS_` 两步映射（对 mbedtls 支持的全部套件都成立），
     **不是**有损近似。但**不要**拿套件名去跨实现比：Go 与 mbedtls 的**偏好序**不同
     （本机实测 Go 选 `0x1301`，mbedtls 选 `0x1302`）—— 比 `version_num` / 收发字节 / EOF 这些
     实现无关量，套件名只与**同一 id 的 Go 文本**比。
       要 Go 的口径（`+Inf` / `-Inf` / `NaN`）用 `go_float_text` / `fmt_float_dec`。

137. **`tcp_send` / `tcp_send_ex` 只认 str 时，二进制载荷会静默变成占位符**（第 33 轮 · M151 · 缺陷 137）：
     `args[1]` 只判 `PX_STR`，其余一律走 `px_to_string()` —— 而 `str(bytes)` 是占位符 `<bytes N>`
     ⇒ `tcp_send_ex(fd, b)` 把 10 字节的 `"<bytes 7>"` 发出去，**载荷一个字节都没发**，而且**返回成功**。
     同族 `sse_write` 早就两种都认 ⇒ **同一 runtime 里两种口径就是漂移源**。
     门内实证：受控回显服务端收到 `3c6f626a6563743e`（= `"<object>"`）而不是 `410042ffc3285a`。
     教训：**`px_to_string()` 对 bytes 是给日志看的占位符，永远不要让它碰线协议。**

138. **同一文件被两条轨以不同 import 闭包加载时，「靠邻居提供」的依赖会在另一条轨变成未定义变量**
     （第 33 轮 · M151 · 缺陷 138）：`cg_perr` / `cg_pwarn` 定义在 `codegen.px`，而 `cg_module.px`
     **同时**被 `interp.px` 直接 import（解释轨里没有 `codegen.px`）⇒ 解释轨走到「找不到模块」这条
     **诊断**路径时抛 `运行时错误 [cg_stdlib_dir 行203]: 未定义变量: cg_pwarn` —— **诊断本身成了崩溃源**
     （`px run` 一个 `import "./nope.px"` 的文件退出码 1，用户看到的是内部符号名，而不是「找不到模块」）。
     修法：在 `cg_module.px` **本文件内**实现 `cgm_perr` / `cgm_pwarn`（文案与 `codegen.px` 逐字节相同），
     调用点改走 `cgm_*`。**诊断代码必须与被诊断对象同自足性。**
     ↳ 同族纪律：**`px run` 不再 `2>&1` 合并 stderr**（改成与 `pxc` 同口径，Issue 45：诊断走 stderr、
       不污染数据流）—— 否则「诊断走了 stderr」这件事**断言不出来**（会被混进 stdout 里看起来一样）。

139. **负控门被打断 ⇒ `runtime/*.c` 会「静默」留在篡改态**（第 33 轮 · M151 · 缺陷 139）：
     负控靠"改字面量 / 改条件再重建"来验红，改动**语法合法、语义反向** ⇒ 编译器不报错、`pxc` 照常构建；
     而门自己带着未提交改动时，`git diff` 也判不出来（本轮开工实测：`runtime/runtime.c` 与门内快照
     **md5 不一致**，差异正是 M150 负控 C 的 `MBEDTLS_SSL_VERIFY_REQUIRED` 篡改体
     —— **差一步就带着篡改态提交上库**）。三道防线：
     · **残留标记 + 开门预检**：负控写入 `/* NEGCTL-<门>-<项> */` 注释；门开头查 `runtime/{runtime,vm}.c`
       是否含 `NEGCTL` ⇒ 命中立刻退出（"上一轮门被中断？先还原再跑"）；**还原之后再查一次**。
     · **全门预检**：`m116_gates.sh` / `m117_gates.sh` 开头同样 `grep -l 'NEGCTL' runtime/*.c` ⇒
       不让**整轮全门**建在脏源上（否则一轮几十个门全白跑，还看不出为什么）。
     · **信号兜底**：`cp runtime.c <快照>` + `trap restore_rt INT TERM HUP`。
       ⚠️ **局限（本地实测）**：bash 的 trap 在**当前前台命令结束之后**才执行（`kill -TERM` 后文件是在
       `sleep` 跑完那一刻才被还原），对 **SIGKILL 无效** ⇒ 真正的兜底是"标记 + 预检"。
     教训：**能"自动还原"的东西，也要能"自动发现没还原"。**

140. **`tls_upgrade(fd, opts)` 的所有权是「成功即接管」**（第 33 轮 · M151）：在**已连接**的 fd 上做 TLS
     握手（PG 的 `SSLRequest` 协商必需 —— `tls_connect` 自己建 socket，表达不出「先明文发 8 字节、
     再在同一 fd 上升级」）。成功 ⇒ 句柄表**接管 fd**（此后 **不要再 `tcp_close`**，否则 mbedtls 的 BIO
     会读到已关闭的 fd）；失败 ⇒ fd **仍归调用方**（可继续明文用或关闭）。返回 dict 与 `tls_connect`
     **同形**，且两者共用 100% 的「配置 + 握手」代码（`px_tls_session_alloc` / `_config` / `_handshake`
     三段式）—— 不给「两份实现必然漂移」留机会。

141. **字符串 `out += chunk` 是平方级，且「少量大对象 + 海量字节」会绕过 GC 阈值**（第 34 轮 · M152 · 缺陷 141/142）：
     `px_add` 对 str 是「xmalloc 新缓冲 + 两段 memcpy + `px_str_len` **再深拷一次**」⇒ 逐段拼文本
     （编译器整图发射！）时间与分配都是 **O(块数 × 文本长)** 平方级；而回收只由**对象数**阈值触发
     （`g_gc_trigger_bytes` 是**死代码**：全仓无赋值点、无环境变量）⇒ 拼文本这种"块多、对象少"的相位
     永远打不到阈值，垃圾不回收。实测：16000 语句 → 114s / **7.2GB**（2000 语句只要 3.0s / 125MB）；
     `perf`：**70% 时间在 GC**（`gc_mark_obj` 44.6% + `px_gc_collect` 25.7%），`vm_run_loop` 只 2.9%。
     修法：① 发射改**块表 + 一次 `join`**（`bc_emit_c_program` 61 处 + `cg_generate` 三处）；
     ② `bi_join` 自身改**游标 memcpy**（旧实现每项 `strcat` 从头上重扫）+ 归还拼装缓冲
     （旧 `px_str(out)` 是复制 ⇒ **整段泄漏**）；③ 补 `GC_TRIGGER_BYTES_DEFAULT=512MiB`
     （`PX_GC_TRIGGER_BYTES` 覆盖，<=0 关闭）。**对象数阈值管不住字节。**
     ↳ 硬判据：改前/改后对 **253 个 `.px`** 取 `--emit-c` 输出 sha256 ⇒ **逐条相同**。

142. **GC 阈值调小 = 白跑**（第 34 轮 · M152 · 缺陷 143）：`GC_THRESHOLD_DEFAULT` 原为 **10 万对象**
     ≈ 8MB 堆 —— 对 16GB 机器荒谬地小。GC 次数 = 分配量 / 阈值，而每次 GC 的代价是 **O(全堆)**
     ⇒ 阈值越小、白跑越多（实测 4000 语句语料：`PX_GC_DEBUG=1` 显示 **339 次 GC**，后 200+ 次
     「回收 0 个」；10 万 ⇒ 10.45s/97MB，**100 万 ⇒ 2.03s/292MB**）。内存下界交给**字节**阈值
     （见 141），故对象阈值放大到 100 万。两个旋钮一起才是「时间 ↔ 内存」的显式取舍。

143. **解释轨/VM 轨的"每语句 8500 次分配"是下一层瓶颈**（第 34 轮 · M152 登记 · 缺陷 145 候选）：
     4000 语句的整图编译累计分配 ≈ **3400 万对象**（339 次 GC × ~10 万）。本轮把"跑不完"变成
     "2.5 分钟出产物"，但**没有**收敛分配率本身。候选排查方向：`px_srcline` 上下文对象、dict 键串、
     AST/字节码的保留期、K/N 池的重复建串。**先量出"谁在分配"，再谈"少分配"。**

144. **重烘会「静默链上别的 runtime」**（第 33 轮 · M151 发布流程中实锤 · 缺陷 144）：
     `rebake_bin.sh` 的 `check_cache` 挑缓存目录的口径是"**目录 mtime 最新**"（M114-S3 治的是"挑 .o
     最多的"），而 **缓存命中不刷新目录 mtime** ⇒ 当前源码对应的 `rt_key` 目录若不是"最后写入的那个"，
     就链上**另一份 runtime**。实锤：以 M151 源码重烘的 `bootstrap/pxc` 里
     `strings | grep -c PX_GC_TRIGGER_BYTES` = **1**（该串只存在于**未提交的 M152** `runtime.c`），
     而 `PXSRC-…` 指纹 / `--check` / `--check-vm` **全绿**。三道修法：
     ① `tools/px rtcache` 直接输出**当前源码 rt_key** 的目录（不再猜 mtime），`check_cache` 用它；
     ② 缓存目录放一枚 `__rtfp.o`（`PXRT-<key>` 常量，随 `$CACHE/*.o` 自动链进产物；旧缓存就地补写）；
     ③ 三道门**读回产物里的 `PXRT-…` 与当前 rt_key 比对** ⇒「链对没有」可自动发现。
     教训：**能"自动挑选"的东西，也要能"自动核对挑对没有"** —— 把"挑 .o 最多的"改成"挑最新写入的"
     只是**换了一种猜法**；正确判据是"按当前源码算出的 key"。
     ↳ 同族陷阱（本轮实测）：`"$CACHE"*.o` 的 glob 在 `$CACHE` **无尾斜杠**时会拼成 `dir*.o` ⇒ 不展开
       （`ld: cannot find …*.o`）；而 gcc **链接失败会删掉输出文件** ⇒ `bootstrap/pxc` 被删（有
       `/tmp/pxc.bak-*` 兜底可恢复）。"选目录"和"拼路径"是两处都必须自洽的契约。

146. **`recv`/`send` 必须重试 EINTR —— 否则一次 GC 就能把在途请求打成"连接关闭 (4)"**（第 34 轮 · M152）：
     多线程/协程模式下 stop-the-world GC 会向工作线程投递**暂停信号**（`SIG_GC_STOP`）⇒ 阻塞在
     socket 上的线程被中断，系统调用返回 `-1/EINTR(4)`。`conn_recv` 的**明文分支**是裸 `recv()`，
     `sock_send_all` / `bi_tcp_recv` 也没有重试 ⇒ 旧实现把 EINTR 当"连接关闭"。
     **实锤**：m144 门 VM 轨在大请求体 + 字节阈值触发 GC 时稳定报
     `net: http_unix 请求失败: 连接关闭 (4)`（4 = EINTR）；`PX_GC_TRIGGER_BYTES=0` 则全绿
     —— **阈值本身没坏，是它把这条潜伏路径照出来了**。修法：四处加 `EINTR` 重试（对齐既有
     `px_tcp_recv_ex`）。教训：**"谁的错"要用最小差分定死**（关掉阈值 ⇒ 绿；打开 ⇒ 红），
     否则会把"GC 暴露的 I/O 缺陷"误判成"GC 自己的缺陷"而回滚掉正确的修复。


147. **字面量/空串/单字符都是「每次执行都新建对象」——分配率的第一大头**（第 35 轮 · M153 · 缺陷 145）：
     数字（4000 语句的整图编译）：总计 **2,840,232 次分配**，其中**字符串 2,739,131（96.4% / 513MB）**、
     列表 100,447、其余 < 700。热点调用点 `px_add`/VM-ADD **2,101,250（74%）**、`px_index` 270,038。
     微探针（200k 次迭代，基线 378）：`let s = ""` **+1/次**；`s[i%10]` **+1/次**；`c != ""` **+2/次**；
     `c >= "0" and c <= "9"` 各 **+1/次**；`"a" + str(i) + ", " + …`（5 段链）**+11/次**；
     `join("", parts)` **+7/次**（比链式省，但不是零）。三条根因与修法：
     · **VM 的 `PXOP_LOADK` 每次复制常量**（`vm_loadk` → `px_str(k->s)`）⇒ 新增 `px_str_const()`：
       按**指针**缓存（**仅限地址恒定的静态字面量** —— BC 镜像 K 表 payload；传栈/堆缓冲会取到旧值，
       接口注释里是红线）；`vm_loadk` 的 `PXK_STR` 改走它 ⇒ 每个字面量全进程只物化一次。
     · **`s[i]` 每次新建单字符对象** ⇒ `px_index` 的字符串分支在 `clen == 1` 时走 **256 项字节表**
       （零哈希零探测）；**多字节 rune 不走表**（回落普通分配）。
     · **`px_str_len(s, len<=0)` 每次新建** ⇒ **空串单例**。
     依据：`px_str_len` 的语义不变量「PX_STR 的 data 恒不可变，全仓无任何就地改写 `as.str` 的站点」
     ⇒ 同内容共享对象**不改变**相等/序/长度/索引任何语义（Go 的字面量合并同理）。
     **必须永久存活**（池里留悬垂指针比不池化更糟）⇒ 新增**钉住表** `g_pinned`，在**两条** GC 标记
     路径（并发 / 单线程）与全局表同批标记。效果：分配 **−83%**、字符串 **−86%**、**GC 3 次 → 0 次**；
     4000 语句 `--emit-c` **1.94s → 0.83s**、**token-cache 整图 34.38s → 9.81s**。
     边界：`object_id()` 对**同内容的短串/字面量**从此返回同一 id（契约只对容器/结构断言"不同对象
     不同 id"）；**C 轨（`px_str`）的字面量仍每次新建** —— 要走常量池得改发射器（改生成的 C 文本）；
     常量池**按指针**缓存 ⇒ **红线**：只允许地址恒定的静态字面量，传栈/堆临时缓冲会取到旧值；
     "物化 → 钉住"之间存在极短窗口，与既有单槽 `g_tmp_root` 的保护窗口同级（单线程/协程路径无影响）

148. **`PX_GC_ALLOC_STATS=1`：分配计数是「确定量」，可做硬阈值门**（第 35 轮 · M153）：
     `[px-alloc-stats] total=… bytes=…MB` + 按类型计数打到 stderr（进程退出时）。为什么必须有：
     本轮判据本身就是"分配率"，**没有这个数字就只能看时间** —— 而时间是受负载影响的伪判据；
     分配计数**完全确定**（同源码 + 同实现 ⇒ 同数字）⇒ 可以写死阈值（`examples/m153_alloc/`
     用 `total ≤ 800000`，实测 276；关闭池化的负控 1,200,263 ⇒ 判红）。

149. **`--emit-c` 输出冻结门（255 件）**（第 35 轮 · M153 建立）：`selfhost/emitc_freeze.sh --check`
     对 `selfhost/cases/*.px` + `examples/*/*.px` 逐个算 `--emit-c` 的 sha256，与
     `selfhost/golden/emitc_freeze.sha` 逐行比。为什么必须有：`--check` / `bootstrap_prove` 判的都是
     **compiler.px 自己**的产物 ⇒ "改了 runtime/优化了发射路径，却顺手**动摇了别的程序**的发射结果"
     这一类回归**没有任何门看得见**（第 34 轮起靠临时脚本手查）。**纯性能/runtime 改动 ⇒ 本门必须全绿**；
     有意改发射 ⇒ `--freeze` 重定基并在同一提交里说明原因。

150. **门里「取不到判据就跳过」是退化放行暗门**（第 35 轮 · 缺陷 147）：`rebake_bin.sh` 的 runtime
     缓存指纹门（M152 建，防缺陷 144）在"取不到当前 rt_key"时 `return 0` ⇒ 实测踩中：`runtime.c` 有
     **编译错误** ⇒ `tools/px rtcache` 失败 ⇒ 门打印"⚠️ 取不到当前 rt_key ⇒ 跳过 runtime 缓存核对"，
     **却仍输出"✅ 全件源码链一致 · runtime 链错 0 件"** —— 而当时入库件其实链的是**旧 cache 里的
     runtime**（正是 M152 要防的事，只是换了个入口）。修法：① 新增 `tools/px rtkey`（**只算 key 不编译**）；
     ② 门的"取不到"从**跳过**改为**判红**。教训：**门红不了，就不是门**；"判据取不到"与"判据不满足"
     在门里必须是**同一个出口**（都是红）。

151. **`"\u{0}"` 在字符串字面量里被静默丢弃**（第 35 轮登记 · **第 37 轮 M155 根治**，见事实 158–162）：
     实测 `len("\u{0}") == 0`、`"\u{0}a"` 长度为 1 且内容为 `a` —— **三轨一致**（VM / C / 解释轨输出
     相同），且 M153 改动前后一致 ⇒ 与池化**无关**。根因方向：K 表/M 表 payload 是 C 字符串 ⇒ 含 NUL
     的字面量在 `strlen` 语义下丢失。**要用 NUL 字符目前只能靠 `bytes()` 或运行期构造。**

152. **缺陷 149（本轮根治）：`join` 按 `strlen` 拼接 ⇒ 内嵌 NUL 处静默截断**（第 36 轮 · M154）：
     `bi_join` 旧实现 `sep_len = strlen(sep)` + 逐项 `px_to_string` 后 `strlen(ts)`，而 `+`
     （`px_add` 的 PX_STR/PX_STR 分支）与 Go `strings.Join` 都按**显式字节长**拼接 ⇒ 对含 NUL 的数据
     `join("", [s]) != s`（实测 `["A\0B"]` join 出 1 字节，`"A\0B" + ""` 得 3 字节；含 NUL 的**分隔符**
     同样被截）。**这不是纯风格问题**：本轮把编译器里 45 处 `out += x` 改成 `join`，若口径不同就是
     **行为变更**（改之前先修口径 = 让改写等价）。修法：`bi_join_item()` 统一取 (data, str.len)，
     仅非串类型回落 `px_to_string`（数字/布尔/null 无 NUL）。门里用
     `bytes_to_str(hex_to_bytes("410042"))` 造 NUL 串断言 `join` 与 `+` **逐字节一致**（负控 C：
     退回 `strlen` ⇒ 语义门 9 条 FAIL 必红）。
     **附口径备忘**：`len(s)` 是 **rune 数**（字符数）；字节数走 `bytes_len(bytes(s))`。

153. **小整数 `str()` 文本池**（第 36 轮 · M154）：`str(int)` 的常见入参是**下标/计数/操作数**
     （发射器每条指令 4 次），而 `px_fmt_value → xmalloc → px_str` 每次一条新对象（Go 的
     `strconv.Itoa` 同样每次分配）。新增 `px_str_int_pool()`：`[-64, 4096]` 区间按值索引、
     文本与 `px_fmt_value_raw` 的 `snprintf("%lld")` 分支**同一个格式串**（逐字节相同）、
     条目对象 `px_pin_obj` 钉住；域外走原路。**池化的是对象，字节语义零变化**；
     可见性边界与 M153 同款（同值 `str()` 返回同一对象 ⇒ `object_id` 相同）。

154. **多字节 rune 短串池**（第 36 轮 · M154）：M153 的单字节表只覆盖 ASCII，`s[i]` 落在**多字节
     rune**（中文/拉丁扩展/补充平面）时仍每次新建 —— 实测中文语料里 `peek`/`advance`/`ppos` 三处
     `g_src[g_pos]` 合计 **24 万次分配**。新增 `px_rune_pool(buf, clen)`：**2..4 字节**内容键（4 字节
     打包 + 长度）、4096 槽直接映射 + 4 探针、**不换出**（用尽即回落普通分配）；命中/未命中都返回
     可用对象（并发竞态下两线程可能各得一个，值语义不受影响）。**UTF-8 的 rune 最长 4 字节** ⇒
     该区间覆盖全部合法 rune，`\u{1d11e}`（4 字节补充平面）在门里已断言。

155. **常量池要按「指针」哈希，比较器要有「同一性」快路径**（第 36 轮 · M154）：常量池的键本来就是
     指针（`key == s`，且契约要求地址恒定），但哈希按**内容**做（每次求值一次 strlen + 全串 FNV）——
     `perf` 里 `px_str_const` 3.8% + `__strcmp` 3.3%。改指针乘性散列后查找**与内容无关**（桶分布还更好：
     同一内容不同地址的字面量不再挤一条探测链）。同理，池化之后「同一对象」是高频情形 ⇒
     `px_eq`/`px_ne` 的串类分支与 `compare_values_raw` 顶部加**同一性短路**（同对象 ⇒ 0/相等；
     长度不同 ⇒ 不等；其余才 memcmp）—— 这既是性能，也是把 M153/M154 的池化**收益兑现**的一步。

156. **钉住表的去重是线性扫描 ⇒ 池化把 O(n) 推成 O(n²)**（第 36 轮 · M154）：`px_pin_obj` 原本每次
     线性扫全表去重。M153/M154 的池化把钉住表从「几百」推到「数千」（字面量 + 256 单字符 + 4096 rune
     + 4161 小整数文本）⇒ 每次 pin 数千次比较。实测 `px_pin_obj` 占整图编译 **10.0% 采样**（榜第二，
     仅次于解释循环）。修法：开放寻址指针集合（16K 槽、128KB、惰性分配），集合满/探针用尽时**退化为
     直接追加**（数组里重复一项、标记同一对象两次无害）。改后该符号退出 `perf` 榜。
     **教训：任何"每次追加前全表查重"的结构，都要问一句"这张表会被谁推到多大"。**

157. **分配预算门的阈值必须贴着实测（1.2×），否则负控会漏网**（第 36 轮 · M154）：本轮首次开门
     实测基线 401,270、阈值取 65 万（1.6×）⇒ **负控 A（关掉 rune 池，+20 万 = 601,266）漏网**，
     门自己报了"未判红"。分配计数是**确定量**（同源码 + 同实现 ⇒ 同数字），所以阈值贴到
     1.2×（48 万）是安全的，且能拦住任一处退回（关 rune 池 601,266 / 关整数池 1,000,270）。
     **教训：给「确定量」留 1.6 倍余量，等于自己把门的判别力砍掉一半。**

158. **`"\u{0}"` 的两层成因与根治（第 37 轮 · M155 · 缺陷 148）**：① **发射层** —— `cg_escape_str`
     的 NUL 分支写的是 `_out.append("")`（M-B8 为与 Rust 版逐字节一致而立，那时 C 串按 strlen 重造，
     NUL 本就表达不出来），且常量一律 `px_str("…")`（C 串）⇒ 首个 0x00 即断。② **编译器自身源码**
     里的 `"\u{0}"`（`codegen.px`/`pxlexer.px`/`it_util.px` 共 5 处）也被**旧编译器**编成空串 ⇒
     `rust_unescape` 的 `_out.append("")`、`char_debug` 的 `c == ""` —— **三轨一致地错**。修法：
     （a）源码改**运行时构造** `nul_char()`（`bytes_to_str(int_to_bytes(0, 1))`）—— 不依赖被修的行为，
     **旧编译器编新源码也正确**（自举安全的必要动作）；（b）发射：含 NUL 的常量 → `PX_STR_LIT(lit)` /
     `PXK_STR_LIT(lit)`，长度 = `(int)sizeof(lit) - 1`（**编译期**算，发射器不需要字节长函数）；
     （c）`vm_loadk`：K 项 `i > 0` ⇒ `px_str_const_n(s, i)`（指针键常量池复用 ⇒ 热路径零分配）。
     **不含 NUL 的常量发射文本一字不变**（`i == 0` 仍走 `px_str_const`）。
159. **`\000` 必须写满三位八进制（第 37 轮 · M155）**：C 的八进制转义**最多吃 3 位** —— `"a\01"` 是
     `0x01` 而不是 `NUL` + `'1'`（实测语料 `"\u{0}1"` 正是这条的判据）。发射器恒写三位 ⇒ 后随数字
     **必停**。负控 C 用「长度多算 1」守长度判据，语料里 `lit.octal_amb.*` 三条守这条。
160. **`print` / 渲染族的长度口径（第 37 轮 · M155 · 缺陷 150）**：`px_fmt_value(v)` 只回 `char*`，
     调用方一律 `strlen`/`printf("%s")` ⇒ 内嵌 NUL 处截断（`print("A\0B")` 只写 `A`）。现分
     `px_fmt_value_n(v, &len)`（全长）与 `px_fmt_value`（兼容包装）；容器渲染里 **dict 的排序项**
     必须「文本 + 长度」随行（qsort 的比较器用 `PxDisp`，排序键仍是 `strcmp` ⇒ 口径不变）；
     `bi_str` 的非串分支用 `px_str_len(s, n)`。**判据要用 `cmp` 比原始字节**，别用 `grep` 看。
161. **`json_stringify` 与 `json_stringify_go` 是两条口径（第 37 轮 · M155 · 缺陷 152）**：
     `json_stringify_go` = **Go 保真**（NUL → `\u0000`、0x01 → `\u0001`、`<>&` → `\u003c…`、键排序、
     float 最短往返）；`json_stringify` = 语言自有变体（**控制字符裸输出**，可产出非法 JSON）。
     M155 前 `json_stringify` 还会在首个 NUL **丢掉整条尾巴**（`jout_escape` 走 C 串 + 尾串 `px_str`），
     与「裸输出」契约不符 ⇒ 已改长度感知（`jout_append_n` + `px_str_len(o.buf, o.len)`）。
     **要移植 Go 代码、要给别人解析的 JSON，一律用 `_go`** —— 本轮我的第一版语料就用错了函数
     （断言直接红），这类「选错函数」的错误在门里表现为**语义断言失败**而不是报错。
162. **`$BUILD` 里的陈旧 runtime 副本会遮蔽 `#include "runtime.h"`（第 37 轮 · M155 · 缺陷 151）**：
     `#include "x.h"` 的搜索顺序是「**包含者所在目录** → `-I` 列表」，而 `selfhost/build/` 里躺着
     一份 2025-09-05 的 `runtime.{c,h}` 副本（某次以该目录为输出的构建留下的）⇒ **盖过**
     `-I"$CACHE"`（按 rt_key 现生成的当前 runtime 源）⇒ 编译用的是**旧头**。实测症状：新发射的
     `PX_STR_LIT` 在生成的 C 里"未知"（pxfmt/pxdoc 直接编译失败）；此前 10 件"成功"只是因为它们
     的闭包里没有含 NUL 的字面量 ——**坑一直在，只是从未被照出来**。根治：重烘前删除同名副本
     （`shadow_clean`）。与缺陷 144（链错 runtime）同族：**「用哪一份运行时」必须可判定、可发现**。
163. **`onnx_model_open` 一族的形状与错误约定（第 38 轮 · M156）**：成功 → `dict{ok,id,ir_version,graph,nodes,initializers,inputs,outputs}`；
     失败 → **Err(result)**（用 `if type(r) == "result":` 判定，别直接 `.is_err()`）；
     `onnx_info(id)` → JSON 字符串；`onnx_initializer(id,name)` → `{name,dtype,dtype_id,dims,nbytes,data:bytes}`；
     `onnx_initializer_names(id)` → `[str]`；`onnx_model_close(id)` → bool（**幂等**：重复关返回 false；
     关闭后再用别的接口 → Err）。句柄上限 **8** 个同时打开（模型含权重，90MB 级）。
     三轨同候选（VM 默认轨 / C 轨 / 解释轨），解释轨需在 `interp.px` **名册**与 `ibuiltin.px` **分发**
     两处同步（缺陷 155）。
164. **protobuf 的两个坑（第 38 轮 · M156）**：① `int64`/`int32` 是**补码 varint** —— `-1` 编码成
     **10 字节**（`ff ×9` + `01`），无符号读出来是 `2^64-1`；② **窄类型**（int8/uint8/bool/fp16/bf16）
     在 `int32_data` 里**每元素一个 int32** ⇒ 必须取**低 elem_w 字节**（直接拷 4 字节会得到 4 倍长度
     且字节错位）。另：`raw_data` 规范即**小端**，解析一律显式按小端解释（四档目标架构都是小端，
     但代码不依赖这一点）。
165. **`len(bytes)` 不支持（登记项）**：语言约定是 `bytes_len(b)`（见事实 496 一带），与 Go 的
     `len([]byte)` 有差异 —— 本轮 ONNX 权重访问按既有约定走 `bytes_len` / `bytes_slice` /
     `bytes_to_hex`。**这是已知的语言与 Go 的差异，不是缺陷**（写入登记以免每次都要重新发现）。
167. **格式是「发射可见」的（第 39 轮 · M157 开轮自查）**：`px fmt` 只动空格/空行，但发射产物里带
     **`PXOP_SRCLINE`（源码行号）** ⇒ 删空行会移动行号 ⇒ `--emit-c` 逐字节变 ⇒ 发射冻结门**正确地红**
     （实测 `nul_io.px`：`36d89a3c` → `688d9349`）。第 37 轮末那个"只过 fmt"的提交因此让 CI 质量门红过一次。
     冻结基准现在每行带 **`src=<源文件 sha256>`**（诊断列，不算判据）：`src 变 + 产物变` ⇒ 类别 A（确认后
     `--freeze`）；`src 未变 + 产物变` ⇒ **类别 B = 发射回归**（先查）；`src 变而产物未变` ⇒ **判绿**只提示。
168. **`Gather` 的输出形状：indices 的维度插在 `axis` 位置（第 39 轮 · M157）**：ONNX 定义是
     `data.dims[:axis] + indices.dims + data.dims[axis+1:]`。若写成"追加到末尾"，在 **data 秩 ≥ 2 且 axis=0**
     时形状会从 `[2,3]` 变成 `[3,2]`（实测：真 MiniLM 的 `Gather` 之后第一个 `Add` 就广播失败）。
     ⚠️ 判据语料要挑**能区分**的：用 `Shape` 的输出（秩 1）当判据时前缀/后缀都为空、两种写法**形状相同**，
     负控观察不到 —— 于是补了 `e10_gather_rank2`（data 秩 2）当负控锚点。
169. **erf 级数不要再按 `x<0` 翻符号（第 39 轮 · M157）**：Maclaurin 级数含 `x^(2n+1)`，负 x 自然给负值；
     实现里多乘一个 `(x<0?-1:1)` 会把**整个负半轴翻号**（实测 1001 点网格 max abs err = **2.0**）。
     实现口径：`|x|<2.5` 走级数、`≥2.5` 走 erfc 连分式（Lentz），double 中间量 → float32 输出，
     实测 max abs err **4.11e-8**（阈值 1.5e-7）。比较/整数算术在整型 dtype 上走 **int64 路径**（不经 double）。
170. **ONNX 维度不要写死（第 39 轮 · M157）**：token-cache 的 Go `embedding_engine_onnx.go` 写死
     `dim = 768` / `outputShape = (1,512,768)`，而 `models/embed/model.onnx` 的真实隐藏维是 **384**
     ⇒ 一旦启用 `embed_onnx` tag 就会与模型不符。PuXian 侧一律**从输出形状取**（`o["dims"][-1]`）。
171. **数值口径与"优化位精确"（第 39 轮 · M157）**：算子中间累加一律 **double**、末步落 float32；
     MatMul 的快路径（float32 直指针访问）与慢路径在同一累加顺序下 **逐字节同结果**（优化后
     整机真模型 36.4s → **13.5s**，输出向量 sha256 不变）。
172. **写文件时 heredoc 不能嵌套同终止符（第 39 轮 · M157 我的错）**：用 `python3 - <<'PY'` 去生成
     **本身含 `PY` 终止符**的 shell 片段时，外层 heredoc 会提前终止 ⇒ 补丁**静默不生效**（现象是
     "改了脚本但跑的还是旧逻辑"）。修法：先把片段 `write_file` 落盘，再 splice；**改完必须回读产物**。
166. **门的三种真值缺一不可（第 38 轮 · M156 的方法论）**：构造性真值（生成参数直接给出）+
     独立实现（另一份手写解码器）+ 被测实现。**只做「两实现互拍」会漏「两侧在同一份错误输入上
     一致地错」** —— 本轮实踩两次（生成器漏包 `GraphProto.node` 的 field 1 / 漏包
     `NodeProto.attribute` 的 field 5，两次都是"事实集完全一致"而模型是错的）。同理：门自己的
     比较逻辑也要验证（缺陷 156：tuple/list 形状不一致 ⇒ 12/12 全判不一致）。


173. **`type(函数值) == "function"`（第 40 轮 · M158 统一口径）**：编译轨（VM/C）一直是 `"function"`
     （runtime `px_type_name`），而解释轨此前返回 `"fn"` ⇒ **三轨分叉**（违反事实 39/122 的"三轨一致"）。
     M158 起解释轨对齐 `"function"`（`"builtin"` → `"native"`）。`str(f)` 仍是 `<fn 名字>`（三轨一致）。
     ⚠️ 别写 `type(f) == "fn"` —— 那在**任何一轨**都恒 false。
174. **解释轨把「函数值」交给 runtime native 已可用（第 40 轮 · M158 · 缺陷 114 根治）**：
     `set_timeout(on_timeout, 10)` / `set_interval(ticker, 20)` / `signal(10, on_sig)` /
     `http_serve(port, handler)` 这类**接受函数参数**的 native，在解释轨（`px run` / `bootstrap/pxi`）里
     现在与你传顶层函数、闭包（`fn ():`）都一致工作 —— 此前一律 `R1002 …必须是函数`（不可捕获、直接终止）。
     机制：`bi_ffi_call` 把参数里的 `__ufn__`/`__builtin__` 包装**自动桥**成真 `PX_FUNC`，
     native 回调时回到解释器执行 ⇒ **闭包捕获（env 链）语义完整**。
     ⚠️ 边界：桥的调度器全局唯一（同进程多解释器实例不支持）；定时器/服务循环回调跑在**别的线程**，
     解释器状态非线程安全 —— 与编译模式"用户自负责"同级（回调里只碰自己的数据，别与主线程抢同一份）。
175. **VM 轨（用户面默认轨）闭包已打通（第 40 轮登记 · 第 46 轮 M160 收口 · 缺陷 159/160）**：
     此前 `def` 写在**函数体内** ⇒ 编译期 `bc_emit_stmt 未实现: [FuncDef, …]`；匿名 `fn ():`
     引用**外层局部** ⇒ 运行期 `无法相加: null + int`；C 轨函数体内 `def` ⇒ `未定义变量: hits`。
     **M160 起三轨一致（按引用捕获）**：C 轨走 `cg_gen_closure`（匿名 `fn` 与具名 `def` 同一条路径），
     VM 轨走 cell 四指令（`CELLGET`/`CELLSET`/`CELLNEW`/`MKCLO`）。**写法、边界与坑见事实 185–189。**
     （M158 门第 ⑤ 层已由"缺口 SKIP"升格为硬判据；新门 `examples/m160_closure/` 守正判据 + 3 道负控。）
176. **门里的负控要「跑得动」才算有（第 40 轮 · M158 我的错）**：第一版门的收尾步骤是
     `rebake --entries=pxi,pxi_vm`，而 `pxi_vm` 的重烘依赖 `selfhost/build/compiler_new`
     —— 恰好被门自己的清理 `rm -rf selfhost/build` 删掉 ⇒ **收尾必红**（正判据全绿 + 负控全判红，
     却整体 FAIL）。教训两条：① 清理要**精准**（删产物，别删目录）；② 门的收尾也要能解释自己为什么红。
177. **aarch64 自举现在是官方能力（第 45 轮 · M159 · 缺口 G1/G4）**：入库 `bootstrap/*` 从来
     只有 x86_64 件 ⇒ aarch64 原生上 `px build` 第一步就 `Exec format error`，用户只能自己
     搓自举链（第三方仓 `banshanhanfu/px-openEuler-bootstrap` 即为此而生）。现两条官方通道：
     ① `./selfhost/native_bootstrap.sh`（**只需 gcc**：编 runtime → 用入库基准
     `selfhost/golden/compiler.c` 编出原生 pxc → **自证**：该 pxc 编 `compiler.px` 与基准
     **逐字节一致**；`--install` 落成 `bootstrap/pxc-<arch>`）；
     ② CI 新增 **原生 arm64 job**（`native-arm64`）跑同一条链 + 裸 `px build` 冒烟；
     ③ 发布侧新增并列资产 `puxian-bootstrap-aarch64-<tag>.tar.gz`（arm64 runner 现编，含自证）。
     交叉档：`native_bootstrap.sh --target-arch aarch64`（本机 x86_64 也可产 aarch64 自举件，
     自动找 `/opt/aarch64-linux-musl-cross`，产物 **static-pie**；实测
     `ELF 64-bit LSB pie executable, ARM aarch64, static-pie linked`）。
178. **跨架构「跑不动」是一条可诊断的报错（第 45 轮 · M159 · 缺口 G2）**：非本机架构的
     `bootstrap/pxc` 此前以 `Exec format error` 收场（既没为什么也没怎么办）。现在 `px build`
     先做**可执行性预检**，报错点明「本机架构 ≠ 该二进制架构」并给出**两条修复命令**
     （`selfhost/native_bootstrap.sh` + `PX_PXC_BIN=…`）。逃生舱：`PX_PXC_BIN`（自备 C 轨件）/
     `PXC_VM_BIN`（自备 VM 件）/ `PX_BUILD_ENGINE=c`。**裸 `px build` 在 aarch64 上零参数可用**：
     宿主架构自适应会取 `runtime/mbedtls/lib-aarch64` + `sqlite3-aarch64.o` + `zlib/lib-aarch64`，
     且 aarch64 自 M549 起也预置 QUIC 库（`lib-aarch64`）⇒ 默认 `no_quic=0`；
     只有无库的架构（armv7/riscv64 等）才自动 `--no-quic`（逃生舱 `PX_HOST_QUIC=1`）。
     `PX_HOST_ARCH` 可覆盖宿主探测（测试用）；`PX_QUIC_LIBDIR_BASE` 可指定 QUIC 库根（自备库/测试用）。
179. **`px build --print-plan`（第 45 轮 · M159）**：只打印**解析后的构建计划**（`host_arch` /
     `cc` / `engine` / `target` / `mbedtls_lib` / `sqlite_obj` / `zlib_lib` / `no_quic` / `lto` /
     `pxc` / `pxc_sub` / `pxc_run`）后退出、不编译 —— 宿主架构自适应这类决策**无法在 x86_64 上
     端到端验证**（跨架构库装不进本机链接器），做成可断言输出就能在任意宿主上把关。
     等价 `PX_BUILD_PRINT_PLAN=1`；门 `examples/m159_hostarch/verify.sh`（8 层 + 2 道负控）据此判。
180. **VM 轨可用性按「能否在本机执行」判定（M159 建立 · M168 放宽）**：用户面默认 `engine=vm` 依赖
     `bootstrap/pxc_vm`。M168 起入库 `pxc_vm` 已**静态化**（14 件全静态），但判据仍保留
     「**本机执行不了 ⇒ 自动落 C 轨**」并**明确提示原因**（跨架构 / glibc 不够两种都覆盖 ——
     历史判据只看"架构 ≠ x86_64"，把 el7(glibc 2.17) 整类漏掉）。
     自备该架构 `pxc_vm` 时设 `PXC_VM_BIN` 保留 VM 轨；要它对失败**响亮报错**设 `PX_STRICT_VM=1`。
     依赖自检：`selfhost/check_bin_portability.sh <bin>`（全静态 / 最高 GLIBC 与基线比较）。
     另：`bootstrap/pxc-<本机架构>` 若存在且可执行，C 轨优先用它（自举件装上即用）。
181. **裁 QUIC 要连 H3 四件一起剔（第 45 轮 · M159 实测）**：`-DPX_NO_QUIC` 只守卫 `runtime.c`
     与 `runtime_zlib.c`；`runtime_quic.c` **没有**守卫（其 `ngtcp2/*.h` 非 x86_64 平台不存在），
     且 `runtime_h3.c` 依赖 `runtime_quic.c` 的 `px_quic_*` 符号（剔除不全 ⇒ 链接期
     `undefined reference to px_quic_raw_peer_addr`）。正确口径 = 与 `tools/px` 的 quic 裁剪
     **逐文件一致**：剔 `runtime_quic.c` + `runtime_h3.c` + `runtime_h3_qpack.c` +
     `runtime_h3_qpack_dyn.c`，并定义 `-DPX_NO_QUIC`。
182. **目录当文件读：`read_file(目录)` 的历史坑（第 45 轮 · 镜像 500 根因）**：`read_file` 只判
     `exists()` ⇒ **目录路径也落进 `read_file`**；在 m151 及更早，取不到长度时把 `-1` 当尺寸 ⇒
     `xmalloc(2^63)` 失败 ⇒ 协程被隔离、HTTP 层 500（**进程存活** ⇒ "页面崩了没人知道"）。
     m158 实测该路径已不再崩：`read_file(目录)` 三轨均返回**空串**（`type` = `string`）。
     ⇒ 写静态文件服务时**仍要显式分叉目录**（`is_dir` → 301/索引/404），别指望报错。
183. **`snprintf` 必须自己 include `<stdio.h>`（第 45 轮 · M159 真缺陷）**：`runtime_ed25519.c`
     用了 `snprintf` 却缺该 include —— **gcc 只警告**（`-Wimplicit-function-declaration`，入库件
     因此一直"看起来没事"），而 **clang ≥16 / zig cc 直接报错**
     （`error: call to undeclared library function 'snprintf'`）⇒ Clang 系的原生/交叉构建全编不过。
     教训：**"只在 gcc 下绿"不是绿**；跨编译器（clang/zig）与跨架构（aarch64）都是同一件事的
     两个面 —— 我方 CI 现在两边都有档（`native-arm64` + `multiarch-cross` 交叉自举档）。
184. **CI 日志读不到时的取证姿势（第 45 轮 · M159）**：GitHub 的 **job 日志下载要 admin 权限**
     （匿名 API 403），但 **check-run annotations 匿名可读**（
     `GET /repos/{o}/{r}/commits/{sha}/check-runs` → `/check-runs/{id}/annotations`）。故在
     workflow 里把失败细节打成注解即可远程定位：
     `if ! cmd > log 2>&1; then tail -30 log | sed 's/^/::error:: /'; exit 1; fi`
     ⇒ 「门红在哪一行」不再依赖 gh CLI / token。另：**另开一档**或用 `set -o pipefail`，
     否则 `cmd | tee` 会把退出码吃掉（本项目 §39/§40 已因同类问题吃过两次亏）。
185. **VM 轨闭包打通了（第 46 轮 · M160 · 缺陷 159 收口）**：闭包（匿名 `fn`）与**函数体内
     `def`** 现在都按**引用**捕获外层帧的绑定，三轨语义一致。机制：cell 四指令
     （`CELLGET`/`CELLSET`/`CELLNEW`/`MKCLO`）+ 帧入口按 `PxVMFunc.upvals` 序把 env 里的
     cell 绑回槽（槽 = 本帧参数数 + i）。写移植代码时可以放心用了：
     · `x = x + 1` 里 `x` 是外层局部 ⇒ 闭包**改的是外层那份**（不是新建局部）；
     · 捕获对**参数**同样有效（含**默认参数**：入口填充走 `CELLSET`，不冲掉 cell）；
     · **跨两层/三层**也成立（自由变量逐层上提：中间帧因自己的闭包出现了该自由变量而一并
       捕获）—— 门 `examples/m160_closure/closure_edge.px` 实测。
     ⚠️ **生成器**（`(x + k for x in xs)`）的捕获规则**不同** —— 那是**按值快照**，见事实 188。
186. **闭包捕获要"先装箱、再发射"（第 46 轮 · M160 的实现纪律）**：外层帧必须在**发射任何
     读/写之前**就把"被帧内闭包捕获的绑定"标记为 cell 并在入口 `CELLNEW` 原地装箱；否则
     先生成的读取点按普通值生成、而槽后来变成 cell ⇒ 语义全错（VM 轨实测
     `此类型不支持索引赋值: null`）。两条配套纪律：① 已是 cell 的名字（本帧 upvalue）
     **不得再装箱**（再包一层会读成 cell 本身）；② 默认参数填充、`VarDecl`、复合赋值
     （`+=`）都必须走 `CELLSET`/`CELLGET`。
187. **`bc_emit_push_lambda` 的下标要在"压入时"取（第 46 轮 · M160 · 缺陷 162）**：函数体发射
     期间还会压入**内层**闭包/函数体内 `def` ⇒ 用 `len(funcs)-1` 当返回下标会把外层闭包指到
     内层函数（实测三层嵌套捕获 ⇒「无法调用非函数: int」）。同源坑：lambda 自己的局部**没有
     hoist 预扫描** ⇒「闭包内的局部又被内层闭包捕获」漏装箱（实测「此类型不支持索引: function」）。
     两条都只在**嵌套闭包**里暴露 —— 单层闭包看不出来。
188. **生成器捕获 = 按值快照（第 47 轮 · M161 收口缺口 163/164）**：`(x + k for x in xs)` 里的
     `k`（外层局部 / 形参）在**创建生成器那一刻**取值快照 ⇒ **之后改 `k` 不影响已建的生成器**
     （实测 `g = (x + k for x in [1])` 后 `k = 7` ⇒ `gen_next(g)` 仍得 2，不是 8）。
     三轨同一条真相：解释轨 GenExp **创建时求值** · C 轨 `px_cell(px_cell_get(cv))` ·
     VM 轨 `bc_emit_caps_snapshot`（`CELLGET` 取值 + `CELLNEW` 造新 cell）。
     ⚠️ 与**闭包**相反（闭包按**引用**捕获 ⇒ 改外层局部闭包看得见）；同帧里两者并存时
     各按各的规则走（门 `examples/m161_genexp_capture/` 断言 5 `co_live` 专测这条）。
     捕获源是**引用类型**（list/dict）时，「快照」= 共享同一对象（与解释轨一致，不是深拷贝）。
189. **发射冻结门的信号要护住（第 46 轮 · M160 的做法）**：给 `PxVMFunc` 加捕获字段时，把
     **无捕获（`nup=0`）时的 emit-c 文本保持原样**（`.upvals=NULL`）⇒ 267 件样例的
     `--emit-c` 里**只有真有闭包的那 2 件**变化（其余逐字节不变）。否则一次无关紧要的字段改名
     会让全量样例同时"变红"，把门的主职（**源码未变而产物变** = 发射回归）淹没在噪声里。
190. **`sorted` 的语义：按值比较 + 稳定排序（第 48 轮 · M162 · 缺陷 166/167 收口）**：
     `sorted(x)` 返回**新 list**（不改原值），排序依据是 `compare_values` 的**值序**，
     **不是** `str()` 渲染串序 —— 这正是本里程碑前解释轨与编译轨**分叉**处：
     · 修前解释轨 `sorted([10, 9, 2])` = `[10, 2, 9]`（渲染串 `"10" < "2"`）、编译轨
        `[2, 9, 10]`（值序，对）；复合元素同上（`[[1,"a"],[1,"a2"]]`：解释轨 `[[1,a2],[1,a]]` /
        编译轨 `[[1,a],[1,a2]]` = 第三方 `registry-px` 登记的 **PX-DEF-011**）。
     · 值序规则（= `compare_values`）：int/float 按数值（**int-int 不绕 double**，护住
       `9007199254740993` 一族）；string/bytes 按**字节序**（UTF-8 下即码点序）；bool `false < true`；
       null 相等；enum 比 `variant`；list/tuple **逐元素、再比长度**；dict 比键数、再按键序比值；
       result 比 `ok` 标志再比载荷；**其余类型（含 struct）按类型名字符串**比较
       （`"bool" < "dict" < "float" < "int" < "list" < "string" < "tuple"`）⇒
       `sorted([true, "a", 1])` = `[true, 1, a]`、`sorted([[2], 1])` = `[1, [2]]`。
     · **稳定性**：比较器判相等的元素**保持原序**（`1.0` 与 `1` 数值相等、渲染不同 ⇒ 可观测）：
       `sorted([1.0, 1, 0.5])` = `[0.5, 1.0, 1]`、`sorted([1, 1.0, 0.5])` = `[0.5, 1, 1.0]`。
     · 同族：`min` / `max` 走 `compare`（**只支持数值/字符串**，其余报 `R1002`），语义未变。
     · 门：`examples/m162_sorted_order/`（三轨逐字节一致 + 26/12/4 断言 + 3 道负控）。
191. **字典**构造**位置的非字符串键 = R1002（第 49 轮 · M163 收口缺陷 168/169/171）**：`{k: v}` 字面量与
     `{k: v for …}` 推导式里，键**必须是字符串** —— 非字符串 ⇒ `R1002 字典键必须是字符串，实际是 <t>`
     （`<t>` = `int`/`float`/`bool`/`list`/`dict`/`null`/…，三轨同码同文）。
     · 修前只有**解释轨**报错：**VM 轨与 C 轨静默丢弃该项** —— `{1: 11, 2: 22}` 得 `len=0`、
       `{"a":1,"b":2,3:4}` 得 `len=2`（只丢非字符串那一项）⇒ 与 R1008「静默 null」同族的**静默数据丢失**；
       推导式上 VM 轨还只是借 `set` 方法报 `方法 set 参数 1 需要 string`（同码不同文）。
     · 迁移代价：源码里若有 `{1: "a"}` / `{x: x for x in [1]}` 这类写法，修前**静默得空（或残缺）dict**、
       修后**当场报错** = 设计意图（把沉默的错误提前暴露）。键请显式转字符串：`{str(x): x for x in xs}`。
     · 同族口径（**未变**，M120 文档 `docs/DICT_STRICT_MIGRATION.md` §1）：索引读写 `d[k]`（k 非字符串）
       ⇒ `R1002 字典索引键必须是字符串`；方法族 `d.set(k,v)`/`d.get(k,·)`/`d.has(k)` ⇒
       `R1002 方法 <m> 参数 1 需要 string`。
     · ⚠️ **别用 `d[0]` 取「第 0 个键」** —— 该写法**已由 M164 正式改为报错**（见事实 192）：
       三轨一律 `R1002 字典索引键必须是字符串`；要键序请用 `d.keys()`（或 `for k in d`）。
     · 门：`examples/m163_dict_key_strict/`（三轨逐字节一致 16+6 断言 + **严格性层 8 用例 × 三轨** + 3 道负控）。
192. **迭代**位置语义**与用户索引分离（第 50 轮 · M164 收口缺陷 170/174/175）**：
     · **`d[k]`（用户索引）**：`k` 必须是字符串 —— 非字符串（`int` / `float` / `bool` / `null` / …）⇒
       **三轨一律** `R1002 字典索引键必须是字符串`。修前**解释轨**报 R1002，而 VM/C 轨返回
       **第 i 个键**（M37 为 `for k in d` 迭代内部把「位置语义」塞进了共用的 `px_index`）⇒ 三轨分叉。
       ⇒ 取键序请用 `d.keys()`；`for k in d` 照旧给出**插入序的键**。
     · **迭代协议**（`for x in it` / 推导式展开 `[e for x in it]` / `{k: v for k in it}` / 惰性生成器
       `(e for x in it)`）由**迭代专用入口** `px_iter_at`（C 轨）/ `PXOP_ITERAT`（VM 轨）提供：
       `dict` → 第 i 个键；`list` / `tuple` / `str` / `range` → 与整数索引等价。**用户面看不到它**。
     · **GenExp 的 `seq` 接受全部可迭代类型**（缺陷 174 修）：修前 `px_lazy_seq_get` 只认
       list/gen ⇒ `(c for c in "abc")` / `(e for e in (1,2,3))` / `(k for k in d)` 在 **VM/C 轨
       静默产出空生成器**（`for` 一圈都不跑），解释轨正常。`range` 看着正常只因 C 端早已物化成 list。
     · **GenExp 的形参遮蔽同名外层局部**（缺陷 175 修）：`(x for x in seq)` 的 `x` 在体内**遮蔽**
       同名的外层局部（与 C 轨 `cg_gen_lambda` 同一条真相）。修前 **VM 轨**把外层同名局部当成自由
       变量装箱捕获 ⇒ 体内读到外层值（`var c = "Z"` 时 `(c for c in ["1","2"])` 得 `ZZ`，解释/C 轨 `12`）。
     · **迭代期间修改被迭代容器** ⇒ **已由 M166 收口**（三轨一律 `R1003`，见事实 194）。
     · 门：`examples/m164_iter_index_split/`（三轨逐字节一致 22+10+4 断言 + **严格性层 5 用例 × 三轨**
       + 4 道负控）。
193. **求值顺序 = 词法左→右（第 51 轮 · M165 收口缺陷 178/179）**：
     · **一条规则**（对齐 **Go 规范**；C 标准**未定义**实参顺序 ⇒ 修前三轨分叉）：
       **表达式 / 赋值 / 函数实参一律按「词法左→右」求值**。
     · 赋值的求值点：`o[k] = v` → **目标对象 → 键 → 右值**；`o.f = v` → **目标对象 → 右值**。
     · **短路运算保持短路**：`a and b` / `a or b` / `a ?? b` / `c ?: a : b` 的右操作数
       **不会**被提前求值（把 `f()` 写在右边时，左边为假就**不执行** `f()`）。
     · 修前实测（**用户可见**的分叉，不是理论问题）：
       | 写法 | 解释轨 / VM 轨 | 修前 C 轨 |
       |---|---|---|
       | `f() + g()` | `F,G` | **`G,F`**（gcc 实参右→左） |
       | `"${f()}${g()}"` | `F,G` | **`G,F`** |
       | `print("A=" + str(l.pop()) + " len=" + str(len(l)))` | `A=3 len=2` | **`A=3 len=3`**（结果值都不同） |
       | `o[k] = v`（两侧都带副作用） | 解释轨 `V,O,K` / VM 轨 `O,K,V` | 同 VM |
       | `o.f = v` | 解释轨 `V,O` / VM 轨 `O,V` | 同 VM |
     · 修法：C 轨在一个表达式里若 **≥2 个操作数含副作用**，按序提升为临时变量
       （语句表达式 `({ LXValue _tN = …; <式>; })`）；纯操作数内联（无副作用 ⇒ 顺序无关）。
       解释轨 `i_assign` 改收右值 AST 节点、按上述点位求值。VM 轨本来就是字节码序（左→右）。
     · ⇒ **写法上不需要任何规避**：`f() + g()` 现在三轨都是 `f` 先、`g` 后；
       只有一条**建议**：想让读者看清顺序时，仍可先 `let a = f()` 再 `let b = g()`。
     · 门：`examples/m165_eval_order/`（三轨逐字节一致 24 断言 + 4 道负控；
       断言用**副作用日志**直接观测求值顺序，含「短路不被破坏」的正面保证）。
194. **迭代期间修改被迭代容器 ⇒ R1003（第 52 轮 · M166 收口缺陷 176）**：
     · **一条规则**：`for x in it` / 推导式在**进入循环时快照长度**；迭代过程中被迭代容器的长度
       **必须恒定** —— 变化（**增或减**）一律
         `R1003 迭代期间被迭代容器长度变化: <n0> → <n1>`
     · 修前实测（同一份源码 **四种**行为，除 VM 的越界外全部**静默**）：
       | 写法 | 解释轨 | VM 轨 | C 轨 |
       |---|---|---|---|
       | `for x in l: l.append(9)` | **活长度**多迭代 | 快照（3 次） | **活长度**多迭代 |
       | `for x in l: l.pop()` | 正常退出（跳过元素） | **越界 rc=1** | 正常退出 |
       | `for k in d: d.set(k,1)` | 键快照 | 键快照 | **活长度**（迭代到新键） |
       | `for k in d: d.remove(k)` | 键快照（迭代到已删键） | **越界 rc=1** | 中途停 |
     · 为什么选「响亮报错」：与 Python 对 dict 的 `RuntimeError: dictionary changed size during
       iteration` 同向（用户熟悉），只是把 list 也纳入 —— Python 的 list 会**静默跳过**元素；
       且三轨必须同一条真相（「活长度」下「边遍历边删」的结果依赖容器实现，跨轨必然漂移）。
     · **合法侧**（本门 18 断言覆盖）：只读迭代；**改元素值**（长度不变 ⇒ 合法）；`l[:]` /
       `d.keys()` / `d.values()` 先做**快照**；遍历 A 写 B；`while` 循环（**不受本约束**）；
       `range` / `str` / `tuple`；推导式（不改源）；`break` / `continue`。
     · **推荐写法**（「遍历时过滤/删」）：`let ks = d.keys()` / `let snap = l[:]` 先快照再遍历；
       或 `for v in d.values()`（返回副本）；或写到**另一个**容器。
     · 门：`examples/m166_iter_mutate/`（三轨逐字节一致 18 断言 + 严格性 6 用例 × 三轨 + 3 道负控）。
195. **解包（destructuring）统一（第 53 轮 · M167 收口缺陷 180/182）**：
     · **新语法：语句形式也能解包** —— `for a, b[, c…] in xs:`（此前只有**推导式**
       `[k for k, v in xs]` 能解包，语句形式 parser 直接 `E2001 期望 'in'`）。语义与推导式
       **同一条真相**：逐元素解包（元素是 list/tuple ⇒ 第 i 个变量取 `元素[i]`）。
     · **一条严格规则**（变量个数 N ≥ 2 时）：被解包值必须是 **list/tuple 且长度恰为 N**，否则
         `R1002 解包需要 list/tuple，实际是 <t>`         （元素不是 list/tuple）
         `R1002 解包需要 N 个元素，实际是 M`               （长度不等，无论少了还是多了）
       修前实测（同一份源码 **三轨四种行为**）：
       | 写法 | 解释轨 | VM 轨 | C 轨 |
       |---|---|---|---|
       | `[k for k, v in d]`（元素是键·字符串） | `R1002 推导式解包需要…` | **`R1003 字符串索引越界: 1`** | **同 VM** |
       | `[a for a, b in [[1]]]`（长度不足） | **静默给 `null`**（错值） | `列表索引越界: 1 (len=1)` | `R1003: 列表索引越界: 1 (len=1)` |
       | `[a for a, b in [[1,2,3]]]`（长度超出） | 静默忽略多出的 | 静默忽略 | 静默忽略 |
       ⇒ 为什么选「严格」而不是「缺位给 null / 多的忽略」：后者是**静默的错值**（与 M116/M120
       静默 null 族、M163 键严格化、M166 长度变化报错同一哲学：**响亮优于静默**），且只有「严格」
       能把三轨收敛成一条真相；与 Python 的 `ValueError: not enough/too many values to unpack` 同向。
     · **`dict.items()`（本轮新增）** ⇒ `for k, v in d.items()` 即 **Go `for k, v := range m`** 的
       对应写法（返回 `[[k, v], …]` **插入序快照**，与 `d.keys()`/`d.values()` 同口径）。
       ⚠️ **`for k, v in d` 会响亮报错**（dict 直接迭代只产**键**，键是字符串 ⇒ 非 list/tuple）——
       这不是坑，是**有指引的响亮**；要键+值就写 `.items()`。
     · 顺带收口**缺陷 182（VM 轨 · 循环变量被闭包捕获）**：装箱（cell）循环变量必须走 `CELLSET`，
       不能直写槽 —— 直写会把 cell 冲掉，随后闭包构造读到的就是**裸值**（`px_cell_get(裸值)` 走索引 ⇒
       `R1002 此类型不支持索引: int`）；**值为字符串时 `px_index("z",0)` 恰好返回 "z" ⇒ 静默碰对**，更难发现。
     · **已知边界（缺陷 181）已由第 54 轮 M169 收口** ⇒ 见下方事实 196（模块体绑定 = 模块级全局）。
     · 门：`examples/m167_unpack/`（三轨逐字节一致 16 断言 + 严格性 8 用例 × 三轨 + 3 道负控）。
196. **模块体 / 帧的「绑定归属」（第 54 轮 · M169 收口缺陷 181/183/184）**：
     · **模块体（顶层，含嵌套块）里的所有绑定 = 模块级全局** —— `var/let/const`、`for` 循环变量、
       嵌套 `def`、`chan` 一律如此：**模块体没有块作用域**。
       ```python
       for p in [1, 2, 3]:
           0
       print(p)              # 3   ← 循环后仍可引用（模块级绑定）
       if true:
           let x = 42
       print(x)              # 42  ← 嵌套块内的声明也是模块级
       for i in [7, 8]:
           0
       def f():
           return i          # 8   ← 模块级绑定对**函数**可见
       ```
     · **顶层闭包捕获这些绑定 ⇒ 按引用**（`fs[0]()` 与 `fs[1]()` 都看最后值）。要「每迭代一份」
       请显式做值快照（`let snap = q` 再捕获 snap）。
     · **闭包体（lambda 体）也是帧**：体内绑定提升到帧顶；体内被**内层闭包**捕获的局部先装箱成
       cell（与函数体同口径）—— `fn (): var s = 0; for k in …: s += k; return s + k` ⇒ 9；
       `fn (): var c = 0; let g = fn (): c = c + 1; …` ⇒ `[1, 2, 2]`（共享 cell）。
     · **帧内绑定归属**：**声明式**（`var/let/const`、嵌套 `def`、`for` 变量）⇒ **帧局部**（遮蔽同名
       模块全局，模块全局不被改）；**赋值式**（`x = …` 无声明）⇒ 名字是模块绑定 ⇒ 写**模块全局**，
       否则也是帧局部（`def f(): zz = 5` 之后模块体 `print(zz)` ⇒ 「未定义变量: zz」）。
     · 修前实测（同一份源码 **三轨四种行为**）：
       | 写法 | 解释轨（参考） | VM 轨（默认） | C 轨 |
       |---|---|---|---|
       | `for p in [1,2,3]: 0` 后 `print(p)` | 3 | 3 | **编译失败**（`'_v3' undeclared`） |
       | `if true: let x = 42` 后 `print(x)` | 42 | 42 | **编译失败**（`'_v1' undeclared`） |
       | 模块体 `for` 后由**函数**读循环变量 | 8 | **未定义变量: i** | **未定义变量: i** |
       | 顶层闭包捕获顶层循环变量 | 20/20（引用） | **`R1002 此类型不支持索引: int`** | **10/20（按值）** |
       | `if true: def h(): 41` 后同模块函数调 `h()` | 42 | **未定义变量: h** | **未定义变量: h** |
       | lambda 体内 `for` 后引用循环变量 | 9 | 9 | **编译失败**（`'_v4' undeclared`） |
       | 闭包内闭包捕获外层闭包局部 | `[1,2,2]` | `[1,2,2]` | **`[1,2,0]`**（按值 ⇒ 写丢失） |
       | `var g=1` + `def f(): if true: var g=5; return g` | 5 | 5 | **编译失败**（`'_v2' undeclared`） |
       | `fn (): xx = 5` + `def g(): return xx` | 未定义变量 | **全局写（5）** | **全局写（5）** |
       最后一行是**缺陷 184**：VM/C 轨的「帧局部判定」用了**惰性登记**的 `bc_is_global` —— 任何一次
       「读未知名」都会把该名变成「全局」，结论**依赖发射顺序**（谁先发射谁说了算）。
     · 修法：新增 `cg_topbody` / `cg_topnames`（C/VM 各一份，**确定性**）+ 闭包帧补 hoist/装箱预扫描
       + 模块体循环变量与嵌套 `def` 改 `px_set_global`/`SETG`。⇒ **三轨逐字节一致**。
     · 门：`examples/m169_toplevel_scope/`（15 断言 × 三轨 + 严格性 3 用例 + 4 道负控）。
     · **未收口（缺陷 186）**：运行期「未定义变量」的**通道与措辞**三轨不同 —— 解释轨写 **stdout**
       且 `错误 [R1001] 行:列: 未定义变量: 'x'`；编译轨写 **stderr** 且 `运行时错误 [fn 行N]: 未定义变量: x`。
       语义一致（都响亮报错），**文本不一致**。自动化判据请用 `rc≠0` + 关键字，别按整行文本对拍。

197. **native 桥的 precise GC 根面（第 55 轮 · M170 收口缺陷 187/188/189/190 · 用户报障）**：
     VM 轨产物默认 **precise GC** —— 根面 = 全局槽 + VM 帧槽 + TLS 登记根栈（`px_root_push`/`PX_KEEP`），
     **不扫整条 C 栈**。⇒ native 桥（`bi_*`）里**只活在 C 局部**的 `LXValue` 若不登记，就会在
     「另一次分配触发 GC」时被误回收 ⇒ 返回的容器里是**已释放对象**（写坏 slab 空闲链 ⇒ SIGSEGV）。
     实测（M169 树，清歌报障）：`sqlite_query` 返回的行 dict 默认阈值跑到 **n=16388** 崩（3/3 一致）、
     `PX_GC_THRESHOLD=1000` ⇒ n≈23；**GC 关 ⇒ 15 万轮零破坏** ⇒ 病灶在运行期 GC，不在 .px 源码。
     · **两条硬约束**（缺一即错）：① 容器创建后**必须登记**；② 登记必须**紧跟创建、先于下一次分配**
       —— 写成 `d = px_dict(); hdr = px_dict(); PX_KEEP(d);` 时 `hdr` 那次分配就可能回收 `d`；
       写成 `LXValue name = px_null(); PX_KEEP(name); name = px_str_len(...);` 时**登记的是 null、等于没登记**。
     · **同族四处**（都已收口）：① sqlite/xml/onnx/rsa/h3 桥的容器未登记；
       ② **longjmp 落点野根**（缺陷 188）：`px_error` 的 longjmp **不展开 C 帧** ⇒ 被跳过的登记
       留在 TLS 根栈里指向**已释放对象**，之后每轮 GC 都去标记它 ⇒ 新增
       `px_root_depth(&marks)` / `px_root_restore(roots, marks)`，**5 个 setjmp 落点全接**；
       ③ native 建表期回收（缺陷 189）：`px_register_builtins` 期间建的 native 对象被误回收；
       ④ QPACK 解码 `val` 未登记（缺陷 190）⇒ 解出的**值退化成名字**（`:authority=:authority`）。
     · **新检测器 `PX_GC_STRESS=1`**：**每次分配即 GC** —— 把「靠阈值凑巧发作」变成「必然发作」
       （代价 O(n²)，只用于小语料/门）。配合 `PX_GC_DEBUG=1` 打印 `root 还原 …` 与退出时
       `根登记栈峰值 marks=… roots=…`。
     · 纪律：**多出口函数**用 `px_root_depth`+`px_root_restore`（不建帧，只截断），**不要**在同一函数里
       混用 `px_root_pop`（会弹掉**调用者**的帧 ⇒ 提前回收）；`PX_KEEP` 位置错了比不写更危险
       （看起来有登记、其实保护的是 null）。
     · 门：`examples/m170_gc_bridge_root/`（三轨一致 / 低阈值长跑 400000 断言 / stress 四桥 /
       C 轨反例对照 / H3 codec 值完整 / 隔离点归还记录 / `m23c_http_adv` 响应头完整性
       + **5 道负控**各自独立判红）。

198. **`px lint` 的作用域模型 = 语言的作用域模型（第 56 轮 · M171 收口台账缺陷 116）**：
     lint 曾按「一个函数体一个干净上下文 + 逐语句顺序」判名字可见性 —— M169 之后**结构性过时**，
     对**合法程序**报假 `E L002`。全仓实测 **151 个文件 3651 条 → 21 个文件 801 条**
     （`stdlib/collections.px` **46 → 0**）。六类全误报，逐条对照语言语义：

     | 写法 | 修前 lint | 真实语义（三轨一致） |
     |---|---|---|
     | 闭包读写外层局部（`var n` + `get`/`bump`） | 4×`E L002` + `W L001` | 帧捕获**按引用**（§17 ②） |
     | 同帧嵌套 `def g()` 调后面才定义的 `def h()` | 2×`E L002` | 编译器**帧顶 hoist** |
     | 赋值式绑定 `acc = []` / `k = 0`（无 var/let） | 每处 `E L002` | 赋值式命中可见绑定 ⇒ 写它；否则**就地成为本帧绑定**（§17 ④） |
     | 推导式 `[x*2 for x in nums if x>1]` 的 `x*2` | `E L002 'x'` | 推导式变量在**整个推导式**内可见 |
     | 模块体嵌套块里的 `let` + 函数引用**后面**的绑定 | 多处 `E L002` | 模块体（含嵌套块）**没有块作用域**（§17 ①） |
     | `import semver` → `<dir>/.px_modules/semver/semver.px` | 3×`E L002` | 编译器按 `module_search_paths` 解析（§8.6） |

     · 四条修法：① ctx 增 **`outer`（名字 → 拥有者 ctx）**，内层读/写外层名时 `used` **回写拥有者**
       （否则外层 `L001` 反向误报）；② **帧顶声明 hoist**（`lc_collect_frame_decls`，沿块递归、
       不进入嵌套帧；模块体同收）；③ **赋值式绑定就地声明**（`lc_bind_assign`，左值**不报 L002**）；
       ④ **推导式变量先声明**（提到结果表达式/iterable/cond 之前）。
     · 两处口径修正：**导入候选补 `.px_modules`**（⚠️ 实现坑：`list_dir` 返回**目录项名**不是全路径，
       必须补 `root + "/"` 前缀，否则候选相对 cwd 解析恒不存在）；**名册增第 ④ 源**——
       `px_serve`/`px_exec` 用 `px_dict_set(env, …)` 注入的 Web 全局 `REQUEST/GET/POST/SERVER`
       **既不经 `px_set_global` 也不经 `px_ffi_register`** ⇒ 派生名册漏收（`examples/webapp/*.px` 假 L002）。
     · 门：`examples/m171_lint_scope/`（`M171-VERIFY-OK` · 26 断言）——
       合法侧 5 例要求「lint **0/0** *且* 三轨 stdout **逐字节一致**」（只改绿 = 漏判；只一致 = 仍假红），
       真阳性侧 2 例（读未绑定名仍 `L002` / 声明未读仍 `L001`），仓内 8 个真实文件 0 错误，
       负控 3 道（帧顶 hoist / 推导式声明 / 外层帧可见链）各自独立判红。
     · **遗留**：`selfhost/` 子模块的 774 条属**已知单文件检查局限**（宿主提供名，M64 起留档，
       项目级守护 = `pxlint selfhost/compiler.px`）；`px_exec` 注入参数（`examples/webapp/include.px`）
       静态不可知。**新登记缺陷 193**：同一帧「先读后声明」—— 解释轨 `R1001`、VM/C 轨给 **`null`**
       （三轨不同答案）⇒ 修法 = hoist 槽带「未初始化」哨兵，详见 spec §17.9。

199. **运行期诊断的通道与措辞（第 56 轮 · M172 收口缺陷 186）**：
     修前**三轨四种行为** —— `def f(): return zzz + 1` 解释轨把诊断写 **stdout**
     （`运行时错误: 错误 [R1001] 2:12: 未定义变量: 'zzz'`），编译轨写 **stderr**
     （`运行时错误 [f 行2]: 未定义变量: zzz`）；`def main(): return Err("boom")` 解释轨同样写 stdout。
     ⇒ ① **诊断混进产物通道**（与 Issue 45/51、`engine_parity` 判据 B「失败时 stdout 必须为空」
     同轴相悖）；② 三轨措辞不同 ⇒ 自动化没法按错误码判，只能猜中文子串。
     · 修法三点（各一行级）：① `selfhost/interp.px` 三处诊断出口 `print` → **`print_err`**
       （覆盖**全部**解释轨运行期错误 R1001–R1011）；② `runtime.c` 的 `px_get_global` 与
       `vm.c` 的 VM `GETG`：`未定义变量: %s` → **`R1001: 未定义变量: '%s'`**（全仓 `px_error`
       消息本就 413 处带 `R1xxx:` 码，此处补齐多数派口径）；③ `bi_print_err` 先
       **`fflush(stdout)`** —— 否则 `2>&1` 合并捕获里诊断会跑到程序输出**前面**（因果反了）。
     · 门：`examples/m172_diag_channel/`（`M172-VERIFY-OK` · 41 断言）—— R1001 三轨
       （rc≠0 · stdout **恰为程序输出** · stderr 含 `R1001` + `未定义变量: 'zzz'`）·
       `main()→Err` 三轨（stdout 空）· 正常程序 **stderr 0 字节** ·
       **真·合并流**（`> f 2>&1` 单次运行）首行必须 `out-1`（拼接式 out+err 测不出交错）·
       负控 2 道（通道 / 措辞）。
     · **保留边界（有意）**：**位置前缀**各轨保留最优信息 —— 解释轨 `错误 [R1001] 行:列:`、
       编译轨 `[函数 行N]:`（runtime 无列号）。要逐字节一致得给 runtime 补列号（全语料重定基）
       或让解释轨丢列号（**减信息**）⇒ 判据只断言「同通道 + 同码 + 同消息体 + rc」，**别按整行对拍**。

200. **HTTP 服务端/客户端的两个「绕行源」已收回 runtime（第 57 轮 · M173 · 晨曦 QA 清单）**：
     · **`vhost(host, handler)` 分支缺 gzip 判定**（P1-2）：压缩原先只在 ① `px_serve` 原生静态
       分支、② `.px` 脚本响应分支存在 ⇒ 走 `px_vhost_respond` 的站点（**Mahesvara 全部站点**）
       文本响应一律明文下发（实测 3408B 页面无 `Content-Encoding`/`Vary`，白耗 3~5× 带宽，
       CDN 回源同步放大）。⇒ 现在复用**同一套** `px_resp_gzipable` + `px_gzip_compress`；
       两个「不压」条件：**handler 已自带 `Content-Encoding`**（防双重压缩 ⇒ 客户端只解一层 =
       乱码）· `204/304` 或空体。
     · **池连接复用不重设收发超时**（P1-1）：`SO_RCVTIMEO/SO_SNDTIMEO` 原先只在**新建连接**时设
       ⇒ 先大超时建池、之后小超时**不生效**（反代无法「按路径收紧超时」）。⇒ `HPoolSlot` 记
       `to_ms`，复用前比对、不一致才重设（TLS 走 `mbedtls_ssl_conf_read_timeout`）。
     · **判据纪律（值得复用）**：验 gzip **必须看线上字节** —— `http_request` 客户端会自动
       gunzip（它自己发的 `Accept-Encoding`）⇒ 只看响应头**验不出**真压没压。门用**裸 TCP**
       （`tcp_connect_ex`/`tcp_send_ex`/`tcp_recv_ex`）+ hex 断言
       「`\r\n\r\n` 之后紧跟 gzip 魔数 `1f8b`」。
     · 门：`examples/m173_http_proxy/`（`M173-VERIFY-OK` · 16 断言 · VM+C 双轨 + 负控 2 道）。
     · ⚠️ **门的 stdout 必须确定性**：门要对双轨 stdout **逐字节对拍** ⇒ 成功路径不许打印
       时间/计数（第一版把 `2002ms` 打进 PASS 行 ⇒ 双轨必然不同而判红）。诊断细节只放 `FAIL` 行。
201. **语言级 unix socket I/O 是**阻塞原语**（晨曦 P2-6 · 登记未修）**：
     `px_native_offload_kind` 白名单含 `tcp_connect/tcp_send/tcp_recv`（走 offload 线程池、
     协程让出），**不含** `unix_connect` / `read` / `write`。而 handler 跑在协程 worker 上
     （`PX_CORO_WORKERS = min(CPU, 8)`）⇒ **最坏 8 个并发阻塞型 unix I/O 就能把整站（含静态）堵住**。
     现状口径：**别在 handler 里直接调用这类原语**；要跑就 `os_spawn_capture` / 独立线程 / 改设计。
     （本项未修：白名单加 `read/write` 会影响面过宽 —— 它们同时是文件 I/O 原语。）

202. **`d.get(k[, default])` 的三轨真相（第 57 轮 · M174 收口缺陷 194 · 晨曦 QA 清单 P2-7）**：
     规则（文档与解释轨一贯）：**默认值只覆盖「键不存在」**；**键存在但值为 `null` ⇒ 返回 `null`**
     （= Go 两值语义 / Python `dict.get`）。**缺陷 194**：runtime 侧此前用「取出的值是不是 null」
     判存在性（`px_is_null(v) && nargs >= 2`）⇒ 编译轨（VM/C）在「键存在 + 值 null + 给了默认值」时
     返回**默认值**、解释轨返回 `null` ⇒ 三轨分叉且与文档相悖。修法：改判 `px_dict_has`。
     · **读字典三条正路**（选哪条取决于「缺键算不算正常」）：
       | 写法 | 缺键 | 键存在但值 null |
       |---|---|---|
       | `d["k"]` / `d.k` | **R1008**（响亮，带源位置） | `null` |
       | `d.has("k")` 再取 | 你决定 | `true` ⇒ 取到 `null`（守卫写法） |
       | `d.get("k", 默认)` | 默认值 | **`null`**（不是默认值） |
     · 为什么主口径不是「缺键给 null」：M116 D2 的历史实锤 —— 移植 ws-center 时 `str(r["role"])`
       在编译轨下得到字符串 **`"null"`** 并**写进数据库**，解释轨当场报错 ⇒ **静默错值 > 报错**。
     · 门：`examples/m174_dict_get/`（`M174-VERIFY-OK` · 39 断言）—— 12 条语义矩阵 × 三轨
       **逐字节一致** + 缺键 `R1008` + `get` 坏键 `R1002`（各三轨同码同文）+ 负控 1 道。
     · 附注：`int_to_hex(n, width)` 的 **width 必填**（缺参数当场 `R1002`，不会生成错字节）。

203. **`len` 的自然单位 + `os_popen` 的 stderr 去向（第 57 轮 · M175 收口台账缺陷 153 / 14）**：
     · **`len(bytes)` = 字节数**（修前 `len 不支持类型 bytes`，只能用 `bytes_len(b)`）。
       口径：**每个类型按自己的自然单位** —— `len(str)` = **rune 数**（M155 起含内嵌 NUL）、
       `len(bytes)` = 字节数、`len(list/dict/tuple)` = 元素数。
       有意思的是解释轨的 `i_builtin_len` **本来就写了 bytes 分支**（`len(args[0])`），
       而 `len` 在解释器里最终调到的**正是同一个 runtime 函数** ⇒ 两轨一起撞同一堵墙
       （「同一份意图写了两处」的又一例）。
     · **`os_popen(cmd, args[, opts])`**：子进程此前只 dup2 了 0/1，**fd 2 继承宿主** ⇒
       子进程 stderr 漏进宿主（同族的 `os_capture`/`os_spawn_capture` 一直分离捕获，同族漏一环）。
       `opts = {"stderr": "inherit"（默认，旧行为逐字节不变）| "pipe" | "null"}`：
       `pipe` ⇒ 返回值多一个 **`stderr_fd`**；`null` ⇒ `/dev/null`；非法取值 ⇒ **R1002 + 枚举文案**（不静默回落）。
       解释轨的 .px 桥透传第 3 参，但**取值校验只在 runtime 一处**（桥不复制一份）。
     · 门：`examples/m175_bytes_stderr/`（`M175-VERIFY-OK` · 46 断言 · 三轨 + 2 道负控）。
       **反向判据**是关键：不传 opts 时**宿主 stderr 里必须出现 `CHILD-ERR`**
       —— 证明开关是纯增量、没把旧行为一起改掉。
204. **解释器的 Mini 子集边界（缺陷 79 重新分类 · 有意不做）**：`px run` 对 `mutex` / `rwlock`
     报 `interp 不支持 mutex（Mini 子集排除）`。**解释器根本没有并发**（`spawn`/`chan`/`select`
     全排除）⇒ 无竞争锁在语义上确实是 no-op，**技术上可以做**；但做了之后 `px run` 会对一个
     含锁的程序一路绿灯，而它连 `spawn` 都跑不了 ⇒ **制造「解释轨验证过了」的错觉**。
     故当前口径（响亮报错）优于 no-op。**归类：解释器子集边界（有意）**，与 spawn/chan 同列；
     若将来解释器长出真并发，这条自动变必修。用编译轨（VM/C）跑带锁程序才是正路。

205. **零停机换二进制（第 57 轮 · M176 收口晨曦 P1-5 · SO_REUSEPORT）**：
     修前监听套接字只设 `SO_REUSEADDR`（TIME_WAIT 期可复用）⇒ **两个进程无法同时监听同一端口**
     ⇒ 每次换二进制必有空窗（晨曦三节点实测 **352ms / 75ms / 249ms**）。
     · 开关：`px_serve(port, doc, timeout, {"reuse_port": true})` · `http_serve(..., opts)` 同键；
       `sse_serve` / `tcp_listen`（**没有 opts 参数**）走环境变量 **`PX_REUSE_PORT=1|true|yes`**。
       四处 bind 共用 `px_want_reuse_port()` 一处实现。
     · **失败响亮**：内核不支持时 `px_error` 直接终止（不能假装设上了）；
       `bind` 失败文案补 `strerror` —— 换二进制最常见的失败是 `EADDRINUSE` =
       「**对端没开 SO_REUSEPORT**」，只说「绑定失败」会让人查错方向。
     · 升级链：**新进程启动（同端口）→ 健康门 → SIGTERM 旧进程**（M27 起「停 accept + 等在途」）
       ⇒ 监听套接字**没有一刻为空**。⚠️ 内核要求**双方都 opt-in** ⇒ 旧版也必须带开关启动；
       这条**是判据不是注释**：门的反向层就是「B 在监听时起 C（reuse=0）⇒ bind 必须失败」。
     · 门：`examples/m176_reuseport/`（`M176-VERIFY-OK` · 9 断言 · 真机时序）——
       700 次高频探测 **refused=0 bad=0** 才是「零停机」的定义；负控 1 道。
     · **门的自身纪律（两条，都是本轮实测踩的）**：
       ① **`trap` 挡不住 SIGKILL** —— 门被外部 kill 后 `runtime.c` 留在负控补丁态，
          下一次运行「主场景」全红，**看起来像功能坏了，其实是门没扫干净**。⇒ 门加**前置不变量
          自查**（进门先验锚点文本，缺一即 `rc=2`），宁可红在"自己没扫干净"，也不给假的绿/红。
       ② **门里每个「会等待」的动作都要有上界** —— `fetch` 没套 `timeout` 时 `cat <&3`
          永久阻塞、门挂了 6 分钟才被发现。

206. **两个引擎的「内置面」必须一致（第 57 轮 · M177 · 缺陷 165 的审计发现）**：
     把「GenExp 物化路径」按**矩阵**（内置 × 实参形态 × 三轨）展开后，跳出来的不是 GenExp 的
     捕获问题，而是**两个引擎的内置集/实参接受面根本不一致**：
     · **解释轨有、编译轨没有**：`dict()` / `unique()` / `flatten()`
       ⇒ 照解释轨写、一上编译轨 `R1001 未定义变量: 'dict'`（**空字典构造器**都没有！）。
       **为什么长期没人发现**：lint 名册取的是两来源**并集**（runtime ∪ interp Mini），
       名册门 ③④ 只判「⊆ 名册」这一个方向 ⇒ **一个盲区同时满足了所有门**，直到真去编译才炸。
       ⇒ M177 补 runtime 三个内置 + 名册门新增判据 **⑦「解释轨注册名 ⊆ runtime 可达名」**。
     · **`min(x)` / `max(x)` 单参数**：编译轨**静默返回实参本身**（`min(gen)` 得到**生成器对象**！），
       解释轨则报「需要两个参数」⇒ 一个静默错值 + 一个报错。现在两轨都支持「单参数可迭代 ⇒
       元素最值」，空可迭代 ⇒ `R1002 … 需要至少一个元素`（响亮）。
     · **`sum`**：编译轨只收 list、解释轨收 list/tuple ⇒ 现在统一收 **list/tuple/生成器**。
     · 统一实现：`px_as_list(v)` = `px_len` + `px_iter_at`（**与 `for x in xs` 同一条迭代语义**），
       三处共用；不再各写一套「收什么」。
     · ⚠️ **解释轨实现内置时的坑**：解释轨的生成器是 **dict `{"__gen__": [...]}`**（不是运行期
       `PX_GEN`）⇒ 直接交给 runtime 的 `list()` 会被当 dict 迭代出**键名**
       （实测 `sum(gen)` 报 `+ 不支持: int + string`）。解释轨内部一律走 `i_seq_of(v)` 规范化。
     · 门：`examples/m177_builtin_parity/`（`M177-VERIFY-OK` · 29 断言 · 20 条矩阵三轨逐字节一致
       + 真错类型/空可迭代同码同文 + 名册门 ⑦ + 负控 1 道）。

207. **「可迭代实参」只有一条定义（第 57 轮 · M178）**：`list` / `tuple` / 生成器 / **字符串**（按 rune）。
     · 面（四个入口 + M177 已定的五个内置同一入口 `px_as_list` = `px_len` + `px_iter_at`，与
       `for x in xs` 同源）：`join(sep, xs)` · `sorted(xs)` · `reversed(xs)` · `contains(c, v)`
       · `min/max/sum/unique/flatten`。
     · 返回：`join` ⇒ str；`sorted` ⇒ list；`reversed(str)` ⇒ **str**（rune 级反转，
       `reversed("中文") == "文中"`）、其余 ⇒ list；`contains` 容器是 str ⇒ **子串**语义。
     · 拒绝文案统一：`R1002: <名> 参数需要 list/tuple/生成器/字符串，实际是 <t>`。
     · **修前的两个坑**（都在同一张表里）：
       ① `join("-", gen)` 解释轨报 **`字典索引键必须是字符串`** —— 与 join 毫无关系。成因：解释轨
          内生成器是 `dict{"__gen__"}`，而实现直接 `len(args[1])` / `args[1][i]` ⇒ 走成 dict 整数下标。
       ② **`reversed("中文")` 编译轨产出非法 UTF-8**（旧实现 `strlen` + 逐字节倒序）—— 语言里 str 的
          长度/索引全是 **rune** 口径（`len("中文")==2`）⇒ 按字节反转是**坏值**，不只是分叉。
     · ⚠️ **写运行时字符串操作前先问「单位是 rune 还是字节」**：同一份值上两套口径并存 =
       缺陷 111/142/195 的同族。
     · 门：`examples/m178_iterable_args/`（`M178-VERIFY-OK` · 73 断言 · 31 行矩阵 + 12 行 str 面
       含 emoji/内嵌 NUL + 4 个真拒绝类型同码同文 + 负控 3 道）。
     · **登记未修（缺陷 195）**：算术/比较运算的「码 + 措辞」三轨不同 —— 解释轨
       `错误 [R1002] …: + 不支持: int + string`（带码）vs 编译轨 `运行时错误 […]: 无法相加: int + string`
       （无码）。取证 `examples/m178_iterable_args/err_sum_str.px`，**已由 M179 收口**（见事实 208）。

208. **运算族：一条真相（第 57 轮 · M179 收口缺陷 195/196）**：**先看值，再看文案** ——
     M178 登记的只是"措辞不同"，铺开矩阵后第一行是 **UB**：
     · ⚠️ **`num_val(v)` 对非数值读 `union.as.f`** = 读**对象指针的位模式**（UB）
       ⇒ `1.0 * "x"` 实测 **VM 轨 `6.905411902715e-310` / C 轨 `6.95199933934835e-310`**
       （同一台机、同一份源码，**两个不同的垃圾值**）；`1 / "x"` ⇒ `inf`、`1.0 + "x"` ⇒ `1.0`、
       `2 ** "x"` ⇒ `1.0`。解释轨一直是响亮的「需要数值」。
     · `1 < "x"` 编译轨 **静默 true**（`compare_values` 的类型名兜底 = 按 `strcmp(px_type_name)` 定序）；
       `1.5 & 1` ⇒ `1`、`[10,20][1.5]` ⇒ `20`（`int_val` 静默截断）。
     · 整数除零两侧**无码**（spec §11.2 早写明应 `R1006`）；索引越界三轨三种文（VM 轨连码都没有）。
     · 规则（§17.13）：算术要求**数值**（`str * int` 例外 = 重复，`n<=0` ⇒ `""`）·
       `< <= > >=` 要求**双数值或同类型** · 位运算与索引位置要求 **int** ·
       越界 `R1003: 索引越界: <i> (len=<n>)` · 整数除零 `R1006: 除零错误`；
       文案统一 `R1002: 无法相加: <ta> + <tb>` / `无法比较: <ta> vs <tb>`。
     · **`sorted`/`min`/`max` 是例外**：它们是**内部比较器 = 全序**（跨型按类型名，
       `sorted([1,"a",2])` ⇒ `[1, 2, a]`）—— 排序必须有全序才可能确定；`min`/`max` 单参数与变参
       **都已改成同一口径**（否则 `min([1,"a"])` 会变成「解释轨 1 / 编译轨报错」）。
     · **`==` / `!=` 不受影响**（跨型相等有意义：`1 == "x"` ⇒ `false`）。
     · 门：`examples/m179_arith_diag/`（`M179-VERIFY-OK` · 28 行合法侧矩阵 + 20 个错误用例
       三轨同码同消息体 + 负控 3 道：UB 恢复 / 解释轨文案退回 / 跨型比较放行）。

209. **帧内绑定的初始化：读到「声明尚未执行」⇒ `R1001`（第 59 轮 · M181 收口缺陷 193）**：
     帧局部槽的初值原来是 `px_null()`（VM 轨是 calloc 零值）—— 与「已声明、值就是 null」**不可区分**
     ⇒ `def f(): print(x); let x = 42` 在 **VM/C 轨静默打印 `null`**，而解释轨（参考）响亮报
     `R1001 未定义变量: 'x'`。**同族一整片**（都实测过）：

     | 写法（`f` 体内） | 修前 VM/C | 修后三轨 |
     |---|---|---|
     | `print(x)` 后 `let x = 42` | `null` | `R1001` ✅ |
     | 闭包引用 `x`，**声明前**调用 | `null` | `R1001` ✅ |
     | `for i in []` 后读 `i` / `while` 体 0 次迭代后的声明 | `null` | `R1001` ✅ |
     | `if c: let z = 1`（c=false）后读 `z` | `null` | `R1001` ✅ |
     | `let x = x + 1` | `R1002 无法相加: null + int`（与根因无关） | `R1001` ✅ |
     | `var x = 99` + 体内 `print(x)` 后 `let x = 1` | `null`（解释轨 **99**＝穿链） | `R1001` ✅ |
     | 外层帧 `var y` + 内层 `print(y)` 后 `let y = 9` | `null`（解释轨 **1**） | `R1001` ✅ |

     · **一条规则**：帧内读一个**本帧绑定**、而其**声明尚未执行** ⇒ 通道 **stderr** · 码 **`R1001`** ·
       消息体 **`未定义变量: '<名>'`** · `rc ≠ 0`（三轨一致）。
     · **初始化是单调的**（判据的一半）：声明执行过之后的任何读都合法 ——
       `let g = fn(): x` **先创建**、`let x = 1` **后声明**、`g()` **再调用** ⇒ 三轨都给 `1`（**合法程序**）。
       所以**不能**做编译期静态拒绝（那会误拒它）；只能运行期判 —— 与 Python 的 `UnboundLocalError` 同向。
       （Go 是词法作用域，同一份源码在 Go 里读**外层**的 `x`；PuXian 选 Python 那支 ⇒ 上表最后两行
       **必须**报错而不是穿链 —— 修前**解释轨自己**也在这儿穿链，M181 同批收口。）
     · **机制**：帧入口把**每个 hoist 局部槽**置为**未初始化哨兵**（C 轨 `px_uninit()`；VM 轨
       `PXOP_UNINIT`，**先于**装箱 `CELLNEW`）；只在**编译器无法证明声明已执行**的读点包检查
       （C 轨 `px_chk_uninit(v,"名")`；VM 轨 `PXOP_CHKINIT`）⇒ 其余发射文本**一字不变**（常规代码零代价）。
       判定用「发射顺序维护的 `inited` 集」：`if/else` 取**分支交集**、`while/for` 之后**回退入口集**、
       闭包体/嵌套 def 是新帧（起点 = 形参 ∪ 创建点已初始化的捕获名）。
     · **写代码时的自查**：`var x`（无初值）**语义是 null**，不是「未初始化」—— 真要「先用后赋」请
       显式 `var x = null`；反过来，**别指望**「读未声明的帧名拿到 null」，那是 `R1001`。
     · 门：`examples/m181_uninit_read/`（`M181-VERIFY-OK` · 合法侧 7 例三轨逐字节一致 + 严格性 8 例
       × 三轨同码同文 + 负控 3 道各自独立判红：VM 去哨兵 / C 轨退 `px_null` / 解释轨不登记）。

210. **native 桥的「登记窗口」：登记作用域必须建立在**该值的第一个跨分配窗口之前**
     （第 60 轮 · M182 收口缺陷 192 + 同族）**：
     M170 立了「容器创建后必须登记」，**没管住「登记之前的那段窗口」** —— 尤以
     **返回值 / `out-param`** 形态为最：值的生命从**被调用方**的登记帧里出来，
     调用方接手的**那一瞬间是裸的**（`h_exchange` 返回前已经 `px_root_pop()` 自己的帧）。

     ```c
     // ❌ 修前（缺陷 192）：`d = px_dict()` 那一次分配就可能回收 headers
     if (h_exchange(&slot, …, &headers, …) == 0) {
         if (keep_alive) hpool_put(key, slot);
         LXValue d = px_dict();
         px_root_push(); PX_KEEP(headers); PX_KEEP(d);   // ← 登记**迟到**
     }
     // ✅ 修后：登记作用域先于第一个分配；`PX_KEEP` 紧跟创建
     if (h_exchange(&slot, …, &headers, …) == 0) {
         px_root_push(); PX_KEEP(headers);
         if (keep_alive) hpool_put(key, slot);
         LXValue d = px_dict(); PX_KEEP(d);
     }
     ```

     · **症状**：`R1008 字典没有键 'X-Test'`（响应头**整份**丢，m23c 3/3 必现）——
       与「字段值变 unknown/int」这类**静默错值**同族（漏登记的对象被回收后再被写 ⇒
       轻则错值、重则写坏 slab 空闲链 ⇒ 之后的 `xmalloc` SIGSEGV）。
     · **为什么长期只在调试开关组合下发作**（这条最值得记）：`px_alloc` 里
       `deferrable = (g_active_threads > 0) && !g_gc_force_inline` —— 多线程服务模式
       （`spawn`/连接池活跃）**默认把 GC 延迟到安全点**（ISSUE28-B1）；延迟期间窗口自然被
       「稍后的登记」补上 ⇒ **靠运气遮住**。`PX_GC_INLINE=1` 强制内联回收 ⇒ 窗口必现。
       实测对照：基线绿 · 单开 `PX_GC_STRESS=1` 绿 · 单开 `PX_GC_INLINE=1` 绿 · **双开 3/3 红**。
       ⇒ **判据要用「双开」，不要用「单开 STRESS」**（后者在多线程程序里走安全点，会漏检）。
     · **同族两处（本轮一并收口，各有独立负控）**：
       `json_path_set_at` 的 dict 分支（`r = px_dict()` 发生在 `d` 被登记之前）；
       `bi_http_unix`（与 `bi_http_request` 完全同形）。
     · **改桥代码时的自查清单**：① 只要函数**返回**容器或**经 `out-param` 填充**容器，
         调用方必须在**第一次分配之前**接住它；② 同一函数里连续建两个容器时，
         **先建的先登记**；③ 与 `h_exchange` 同形的**多出口**函数用深度式登记
         （`px_root_iso_mark`/`px_root_restore_iso`，见事实 191/§17.10）。
     · **门**：`examples/m182_hdr_root/`（`M182-VERIFY-OK` · m23c 压力档整门通过 +
       探针 json_path_set 三路 + **本仓第一个 `http_unix` 成功路径**用例（对端 python3 UDS 应答器）
       基线/压力档逐字节一致 + 负控 A/B/C **各自独立判红**）。
     · **新登记（本轮由三档差分筛筛出，未修 · 下一轮）**：**197** —— 进程内
       `http_serve` + `http_request` 在 `PX_GC_STRESS=1` 下响应头**间歇**丢失
       （实测 37/40 ~ 40/40 波动；同程序服务端用 curl 打 40/40 正常 ⇒ 疑在服务端 `resp`
       序列化或客户端解析的**安全点窗口**）；**198** —— `m37_s3` / `s3_neterr_result` 在
       **STRESS+INLINE** 下 3/3 SIGSEGV（gdb：`xmalloc` ← `px_dict` ← `http_conn_worker`）。

211. **`bytes` 的「索引 / 切片 / 迭代」三面统一为字节语义（第 63 轮 · M185 收口缺陷 203）**：
     修前**三轨四种行为** —— `b[a:b]` 解释轨 `R1002 此类型不支持切片`（VM/C 可用）；
     `b[i]` **三轨都缺**；`for x in b` 解释轨 `此类型不可迭代`、VM/C `此类型不支持索引: bytes`
     （而本节事实 22/35 早就写着 `b[i]` 可用 ⇒ **文档与实现不符**，照文档写第一行就崩）。
     现在（对齐 Python `bytes` / Go `[]byte`）：

     | 写法 | 结果 |
     |---|---|
     | `len(b)` | 字节数 |
     | `b[i]` | **int 字节值**（0..255）；`b[-1]` 从尾；越界 `R1003 索引越界: i (len=n)` |
     | `b[a:b]` | **bytes**（按字节；支持负边界 / 步长 / `b[::-1]`） |
     | `for x in b` | 逐**字节值** int（中文 `bytes("你好")` 迭代出 6 个字节，**不是** 2 个字符） |

     ⇒ **二进制处理（base58 / 校验和 / tar / 二进制协议）现在可以直接 `b[i]` / `b[a:b]` / 遍历**，
     不必再 `bytes_get(b, i)` 逐字节手搓。`bytes_get`/`bytes_slice` 仍在（等价）。

212. **`is_int_str(s)` / `is_float_str(s)`：严格解析的**判定器**，与 `int()`/`float()` **同一条谓词**
     （第 63 轮 · M185 · 第三方 PX-DEF-002 的配套）**：
     M184 把 `int()/float()` 收紧成"整体合法"之后，**任何容错解析都必须先判断** —— 这两个就是那个判断。

     ```px
     if is_int_str(s):  var n = int(s)      # ✅ 判定为真 ⇒ 转换必定成功，且值一致
     if is_float_str(s): var f = float(s)
     ```

     · 判据**与转换同源**（同一份 `px_str_to_i64`/`px_str_to_f64`）⇒ 两处不会漂移；
       `int` 只认十进制 `[+-]?[0-9]+`（前导零合法、须在 int64 内）；`float` 另认指数与
       `inf/infinity/nan`（可选符号、大小写不敏感），`0x10` 十六进制浮点**拒绝**。
     · **非 string 一律 `false`（不报错）** —— 这是谓词（回答"这串文本能严格解析吗"），
       且它的使用场景恰恰是**类型未知的外部数据**（`env()` 可能返回 null、json 里可能是 number）；
       `false` 是**拒绝**方向（安全侧）。想要响亮版先自己判 `type(v) == "string"`。
     · 三条边界（实测）：`is_int_str("00000000000000000000000123")` = **true**（前导零合法）；
       `is_int_str("9223372036854775808")` = false（超 int64）；`is_int_str(" 12 ")` = true（两端空白被 trim，
       空白集与 `trim()` 逐字符相同：space/`\t`/`\n`/`\r`）。

213. **`Result` 的方法族与分工（第 63 轮 · M185 补 `unwrap_err` · 第三方 PX-DEF-003）**：

     | 方法 | Err(e) | Ok(v) |
     |---|---|---|
     | `is_err()` / `is_ok()` | true / false | false / true |
     | `unwrap()` | **响亮报错**（`R1004`） | v |
     | **`unwrap_err()`** | **e** | **响亮报错**（`R1004 unwrap_err 失败: Ok(…)`） |
     | `err()` | e | `null` |
     | `ok()` | `null` | v |

     ⇒ **"断言 + 取值"用 `unwrap`/`unwrap_err`；"查询（可能没有）"用 `ok()/err()`**。
     此前只有查询族（另一侧给 `null`）⇒ 写库的人拿到 `null` 分不清"Err 的值就是 null"还是"这是 Ok"，
     于是各自写剥壳 helper（`str(Err(...))` 再截字符串）—— 现在不必了。

214. **`px_to_string` 的契约：返回值是**运行时自有**的缓冲，调用方**不得 `xfree`**，且**下次调用即失效**
     （第 63 轮 · M185 收口缺陷 205）**：
     · 只对**非字符串**实参生效（str 返回其 data、int/float 用数字缓冲）；
     · **容器（list/tuple/dict/result/枚举/bytes…）与 `str()` / `print` 同一渲染器**
       ⇒ `join(",", [[1,2],[3,4]])` = `"[1, 2],[3, 4]"`、`join("-", [{"a":1}])` = `"{a: 1}"`、
       `join(",", [bytes("ab")])` = `"<bytes 2>"`；
     · 修前它是**四重病灶**：容器一律给 `"<object>"`（静默错值 + 与解释轨分叉）、
       每次调用把值**打印到 stdout**、每次调用 `tmpfile()` **漏一个 fd**、
       调用方 `xfree` 到**字符串字面量**（UB）。
     ⇒ 自建 C 侧代码写 `px_to_string(v)` 时：**取到即用**（拷贝/拼接/printf），
       要跨调用持有就自己拷进线程局部缓冲（`px_vhost_normalize` / `route_normalize` 就是这么做的）。
     ⇒ 排查提示：**"fd 只涨不跌"** 或 **"程序输出里多出几段本该没打印的容器"** ⇒ 先看 `px_to_string` 调用点。

215. **`int_to_bytes` / `bytes_to_int` 的完整签名在**三轨一致**（第 64 轮 · M186 收口缺陷 206/207/208 · 第三方 PX-DEF-018/019/020）**：
     · 签名：`int_to_bytes(n, size[, endian[, signed]])`（2-4 参）· `bytes_to_int(b[, endian[, signed]])`（1-3 参）；
       `endian` ∈ `"big"`/`"be"`/`"little"`/`"le"`（默认 `"big"`）；`size` ∈ 1..8；
     · `signed=true` ⇒ 按**补码**解释/编码（`bytes_to_int(hex("ffff"),"big",true)` = `-1`；
       `int_to_bytes(-5,2,"big",true)` = `fffb`）；**长度越界 `R1003`**（第 80 轮 · M201 起，
       见事实 221）；
     · **修前**解释轨转发时**只透传前 1~3 个实参** ⇒ 三轨分叉：
       `bytes_to_int(hex("0102"),"little")` 解释轨 **258**（静默按大端）· `int_to_bytes(-5,2,"big",true)` 解释轨 **`302e30`（"0.0"）** ·
       `int_to_bytes(1)` 解释轨 **`R1003 索引越界`**（编译轨是 `R1002` 参数错）—— 现已**同码同文**；
     · **写库纪律**：二进制协议解析/打包时**端序与符号位一律显式写全**（别依赖默认值），
       这样跨实现（Python `int.from_bytes` / Go `binary.BigEndian`）对拍才可靠；
       `bytes_get` 越界返回 `null`（PX-DEF-029）⇒ 解析前先 `off >= bytes_len(b)` 守卫。

216. **`os_spawn` **不等待**子进程 ⇒ 不要用它做「删除后再创建」（第 65 轮 · M187 收口缺陷 209）**：
     · 实测：`os_spawn("rm", ["-rf", p])` 紧跟 `mkdir(p)` + 写文件 ⇒ 后台 `rm` 后到，
       **把刚写好的目录整棵删掉**（`.px_modules/<pkg>/` 消失；重装多文件包时必现）。
     · 正确姿势：**删除用同步的 `os_remove_all(p)`**（递归删文件/目录树、自带防删根）；
       要真正等待外部命令就 `os_spawn` + `os_wait(pid)`，或用 `os_capture`/`os_exec`（同步）。
     · 同族：`pxpkg` 的 `--locked` 现已覆盖**多文件包的全部文件**（digest = 各「文件名:内容」串接 sha256）。
217. **registry 多文件包（M187 起）**：`registry/<name>/<ver>/` 下的**全部 `.px`** 随包分发，
     入口恒 `<name>.px`（`import <name>` 不变），包内相对 `import "子文件.px"` 原样保留 ——
     所以「每文件 <500 行、超了拆」的写库规范与 registry 分发不再冲突（qrcode 4 / mysql 3 / xlsx 2）。
     · 用 `tools/import_registry_px.sh` 引第三方包：**逐字节照搬** + 来源/许可登记在 `registry/THIRD_PARTY.md`
       （不在包内改注释 ⇒ 上游 sha256 可直接对拍）。
     · ⚠️ **编译轨「找不到模块」是警告不是错误**：`import 缺的包` 只打
       `[警告] 找不到模块 'x'（已跳过 → 运行期将报未定义）`，**rc 仍为 0、程序照跑** ⇒
       判据只看 rc/输出会**假绿**（本仓 M187 门就踩过）；要断言 `! grep 找不到模块 <编译日志>`。

218. **SHA1 族 + 三件「安全替代」（第 66 轮 · M188 收口第三方 PX-DEF-026/016/012/017）**：
     · `sha1(data)` → 40 字符**小写 hex** · `sha1_bytes(data)` → **20 字节**
       （族口径与 `sha256`/`md5` 逐条对齐：收 str|bytes|数值、二进制安全可含 NUL；数值自动字符串化）。
       用途 = MySQL `mysql_native_password` 应答 `SHA1(pw) XOR SHA1(salt ‖ SHA1(SHA1(pw)))`；
       对拍锚点：`sha1("abc")` = `a9993e364706816aba3e25717850c26c9cd0d89d`（NIST 向量）、
       `sha1("")` = `da39a3ee5e6b4b0d3255bfef95601890afd80709`。
     · `sha256_bytes(data)` → **32 字节**：`sha256` 只给 hex，想再哈希一次就得 hex↔bytes 往返，
       而 `sha256(sha256(x))` 实际是对 **hex 文本**求哈希（**双哈希陷阱**：给 `d7914fe5…` 而正确是 `9595c9df…`）
       ⇒ **"哈希的哈希"一律用 `sha256_bytes(sha256_bytes(x))`**。
     · `bytes_zeros(n)` → n 个 `0x00` 字节：⚠️ `bytes(10)` 是**字符串 "10" 的 2 字节**（hex `3130`），
       **不是** 10 个零字节 —— 要"n 个零字节"必须 `bytes_zeros(n)`（上限 64MiB，负值收敛为 0）。
     · **三个内存入口的上限（M473 统一，超限⇒`R1006`）**：`bytes_zeros` 64MiB ·
       `str * int` 总长 64MiB（`"a" * 67108865` ⇒ R1006；乘数按 int64 解释，**不会**被截成 32 位）·
       `range(...)` 元素数 **4,194,304**（`range` 是**物化**成 list 的，见 MINI_SUBSET 欠账表第 4 条；
       超限在分配前就报 R1006，不再靠 OS 内存打满才发现）。
     · `byte(n)` → **单字节** bytes，n ∈ 0..255：⚠️ `chr(185)` 给的是 UTF-8 编码后的 **2 字节** `c2b9`
       （`len(chr(185))` = 1 是 rune 数）；要"原始字节 0xB9"用 `byte(185)`，越界 ⇒
       `R1002: byte 取值范围 0..255，实际是 300`。
       ⇒ 两个模型泾渭分明：`str` 走 **rune** 轴、`bytes` 走**字节**轴（M185 立，M188 补上显式构造器）。
     · 三轨一致：native 注册在 runtime 一处，解释轨经 `ibuiltin.px` **全量透传 + 参数个数预检**
       （M186 立的规矩：少传一个实参就是静默错值）。

219. **字符串方法面四别名（第 66 轮 · M188 收口第三方 PX-DEF-025/027）**：
     · `s.find(sub)` · `s.strip()` · `s.has_prefix(p)` · `s.has_suffix(p)`
       —— 此前这四个**全部** `R1007 类型 string 没有方法 'find'`（函数面 `trim`/`starts_with`/`ends_with`
       与库面 `std.strings.index_of` 都在，缺的只是**最常用的调用形态**，Go 习惯 `strings.Index`/`s.HasPrefix`）。
     · **只加路由、不复制实现**：`.find` → `str_index_of(s, sub)`（本轮新增 native）· `.strip` → `trim` ·
       `.has_prefix` → `starts_with` · `.has_suffix` → `ends_with`
       ⇒ 方法面与函数面**不可能漂移**（同一份代码）；`str_index_of` 亦可直接当函数用。
     · `find` 返回 **rune 下标**：`"中文abc".find("abc")` = **2**（字节轴会给 6）、不存在 ⇒ `-1`、
       空子串 ⇒ `0`、首次出现优先；与 `len(s)` / `s[i]` / `s[a:b]` **同轴**，
       也与 stdlib `strings.index_of` **同值**（门里有 X1..X4 等价性定点）。
     · 参数错**同码同文**（三轨逐字相同）：`.find(123)` / `.find()` ⇒ `R1002 方法 find 参数 1 需要 string`；
       `.strip(1)` ⇒ `R1002 方法 strip 不接受参数`。
220. **bytes 的「越界 / 索引类型」在三轨**同一入口同一答案**（第 67 轮 · M189 收口缺陷 211/212 · 第三方 PX-DEF-029）**：
     · **越界一律 `R1003: 索引越界: i (len=n)`**（负索引先归一，报的是归一后的下标）——
       `bytes_get(b,i)` / `bytes_set(b,i,v)` / `b[i]` / `list[i]` / `str[i]` **五处同码同文**。
       修前 `bytes_get` 是**唯一**越界给 `null` 的入口：`bytes_get(b,5) < 251` 只会报
       「无法比较 null 与 int」，**指不到越界点**（二进制协议解析器首当其冲）。
     · **索引必须是 int**：`bytes_get(b,"x")` / `bytes_get(b,1.5)` ⇒ `R1002 索引必须是整数，实际是 <t>`。
       修前 `bytes_get` 走 `int_val` ⇒ 文案是「期望整数…」（与索引面不同）+ **float 被静默截断**
       （`bytes_get(b,1.5)` 返回 `b[1]`）。
     · ⇒ **"想越界不报错"要自己守卫**：`if i >= 0 and i < bytes_len(b): ...`（库代码的惯用写法，三轨均可用）；
       `bytes_set` 越界文案也一并统一（修前是第三套文案「bytes_set 下标越界」）。
     · **`bytes_slice` / `b[a:b]` 是唯一保留"宽松"的一面**（负边界/越界一律 **clamp**，`start>end` ⇒ 空）——
       这是有意语义，别和索引面搞混。
221. **`bytes_to_int` 的有/无符号由第 3 个形参决定（第 67 轮 · M189 复核第三方 PX-DEF-030）**：
     · `bytes_to_int(b)` → **无符号**：`"ffffffff"` ⇒ `4294967295`；
     · `bytes_to_int(b, "big", true)` → **有符号**（补码）：`"ffffffff"` ⇒ `-1`、`"fffb"` ⇒ `-5`；
     · 长度 0 或 >8 ⇒ **`R1003`**（第 80 轮 · M201 收口：修前是**静默 `null`**，与 M199 修掉的
       `bytes_get` 越界同族 —— null 流到下游只报"无法比较 null 与 int"，指不到越界点）；
       消息会指明"更宽的整数用 `bytes_to_dec`"；endian 只认 `big|little|be|le`。
     ⇒ **二进制协议里判 NULL / 负长度，必须显式传 `signed=true`**，不要用 `> 2147483647` 绕
       （对方 pg 驱动当初就是这么绕的 —— 那是文档缺口，不是语言缺口）。
222. **`is_int_str(s)` / `is_float_str(s)` ⇔ `int(s)` / `float(s)` 是否抛错**（第 63 轮 M185 立 · M189 用于库迁移）：
     · 三者共用**同一份解析器**（`is_int_str(s)` 为真 ⇔ `int(s)` 不回错）⇒ 由**构造**保证不漂移。
     · 迁移范式（M184 严格化之后第三方/我方库的通用改法）：把 `var n = int(parts[1])`
       前面加 `if not is_int_str(parts[1]): return false`（`registry/passhash` 就是这么补的，
       见 `tools/patches/registry-px/passhash.patch`）。
223. **`Err`/`Ok` 的 `str()` 形态是"再套一层"**（第 67 轮 · M189 复核第三方 PX-DEF-023）：
     `str(Err("a: " + str(Err("b"))))` = `Err(a: Err(b))` —— 这是**展示形态**（每次 `Err(x)`
     的 `str` 都加壳），三轨一致、非缺陷；要扁平化就在**最外层**捕获后只 `str(err)` 一次。
224. **「我要复制一份」怎么写 —— 三种拷贝，一条判据（M395 起有 `deep_copy` · PX-009）**：
     · `var b = a` ⇒ **纯引用**（别名）：改 `b` 就是改 `a`，**不是拷贝**。与 Python/Go/Java/JS 同。
     · `a[:]` / `a[0:len(a)]` / `a[0:2]` ⇒ **浅拷贝**：新 list，但**内层元素仍共享**
       （`b[0][0] = 9` 会改到 `a[0][0]` —— 这一点本身也是判据，别以为是 bug）。
     · `deep_copy(x)` ⇒ **深拷贝**（M395 新增）：list/dict 逐层递归复制，嵌套几层都断开；
       标量与句柄（int/float/bool/null/str/bytes/function/struct 实例）原样返回。
       循环引用 ⇒ `R1002: deep_copy 检测到循环引用`（明确报错，不死循环）；嵌套 >256 层同样报错。
     · 字典同理：`for k in d` 取键快照，`d.items()` 取 `[[k,v],…]`（后者才可解包）。
     ⚠️ **为什么保留引用语义而不是改成「赋值即拷贝」**（用户 2026-11-12 决策）：
       值语义会让**每次赋值/传参都 O(n) 拷贝**，而自举编译器本身是最大的 list 使用者
       （parser 递归下行传 AST）⇒ 代价转嫁给每一轮跑门；且与 335 个 Go/Python 移植包语义分叉。
       缺口不是语义错，是「想拷贝时没有明确写法」⇒ 补工具 + 补文档（本条）。
225. **不支持 C 风格 `for (;;)`（第 67 轮 · M189 复核第三方 PX-DEF-028）**：
     `for (;;) { ... }` ⇒ `E1001 非法字符: ';'`（三轨同文）。无限循环写 `while true:` + `break`。
226. **registry 第三方包的「本地补丁」通道（第 67 轮 · M189 立）**：
     · 包**默认逐字节照搬**上游；例外只能来自 `tools/patches/registry-px/<name>.patch`
       （unified diff，路径相对包目录 ⇒ `patch -p0`），由 `tools/import_registry_px.sh` 在
       **暂存区**应用后才写盘 ⇒ `registry/THIRD_PARTY.md` 的「补丁」列 + sha（记**打过补丁后**的内容）
       仍能做「表 ⇔ 磁盘」防漂移对拍。
     · 现有唯一一处：`passhash.patch`（`+2` 行守卫，因 M184 严格 `int()`）；上游发版后**删文件即归零**。
227. **`bytes_to_dec` —— 任意宽度（≤16 字节）的**精确十进制**；`bytes_to_int` 的 8 字节 unsigned 回绕是**设计**（第 80 轮 · M201 收口第三方 PX-DEF-031）**：
     · `bytes_to_dec(b[, endian[, signed]]) → str`：整段字节走**十进制长除法**（不经 double，
       无精度损失），宽度 1..16（u64/u128），`signed=true` 时按补码取负（输出带 `-`）。
       实测：`bytes_to_dec(hex("ffffffffffffffff"), "big", false)` = `"18446744073709551615"`；
       `…("0000000000000080","little",false)` = `"9223372036854775808"`（= 2^63）；
       16 字节全 `ff` = `"340282366920938463463374607431768211455"`（= 2^128-1）。
     · **为什么不是改 `bytes_to_int`**：语言 `int` 是 64 位**有符号**，8 字节 unsigned > 2^63-1
       装不下 ⇒ `bytes_to_int` 按**二进制补码回绕**（`f…f` 8 字节 ⇒ `-1`）。这是
       **Go `int64(uint64)` / Java `getLong()` / C 强制转换的同款语义**，而且是"读原始位模式"
       （float64 位型 / 消息字段）的**唯一可用形态** —— 实测官方 `msgpack`（float64 位型、
       uint64）、`mysql`（DOUBLE 列）都依赖它，**改成报错会打破这两个库**。
       ⇒ 精确值一律用 `bytes_to_dec`（第三方原先手写"32 位高低字长除法 `my_u64_dec`"可以退休）。
     · 越界（`bytes_to_int` 超过 8 字节 / `bytes_to_dec` 超过 16 字节）⇒ **`R1003`**（响亮，非 null）。
228. **`native_symbols()` —— 本构建「能力面」可查询**（第 80 轮 · M201 收口缺陷 241 = 第三方 PX-DEF-035）**：
     · `native_symbols() → [str]`：返回**本构建里可作为全局调用的 native 名**（排序去重）。
       用途：判定"这个构建/这个包有没有某能力"，而不是靠 `strings` 猜或靠一次调用去撞错误。
     · 为什么必须有：**解释器件的构建口径**曾用「按引用集自动裁剪」现编 ⇒ 解释器是**泛化分派**
       （native 名运行期按字符串查表），裁剪器"看不见"这些名字 ⇒ 把 zlib / sqlite / xml / aes /
       rsa / ed25519 / zip / ws **整族**从 `bootstrap/pxi` 裁掉（实测已发布 aarch64 包：
       `pxc` 有 19 个 `zlib_*` 名字，`pxi` **0 个**）⇒ 官方 `registry/zlib` 在解释轨不可用。
     · 现口径（唯一一处 = `selfhost/build_native_tools.sh`）：**泛化分派件必须 `--full`**，
       其余件按引用集自动裁剪（那是特性）；门 `examples/m201_interp_ffi/verify.sh` 守这条：
       期望集**从源码派生**（`px_set_global(…, px_native(` + `px_ffi_register(`），
       被测件必须**逐个包含**，且 QUIC/H3 族按 `--print-plan` 的 `no_quic` 动态剔除。
     · 注意：`native_symbols()` 是**只读诊断**面；缺名字 ⇒ 那个 native 在本构建**不可达**
       （`--no-xxx` 裁剪后同理，⇒ `R1001`）。

229. **`base32_encode` / `base32_decode` / `bytes_base32` / `base32_to_bytes`（第 81 轮 · M202 收口第三方 PX-DEF-032）**：
     · RFC 4648 §6 **标准表**（`A-Z2-7`）+ `=` 填充 —— OTP 秘钥的**标准文本格式**
       （Google Authenticator / RFC 4226 §3.1 的 `secret`）；此前只有 base64 族 ⇒ 官方
       `registry/totp` 只能**纯 .px 自实现**解码（`o_b32_decode`：to_upper + 5bit 累积）。
     · 口径与 base64 族**逐项对齐**：`base32_encode(data) → str`（非字符串自动字符串化）；
       `base32_decode(s) → str|null`（**非法 → null，不抛错**，同 `base64_decode`）；
       `bytes_base32(b) → str`（字节安全）；`base32_to_bytes(s) → bytes|null`（严格）。
     · ⚠️ **同一个陷阱**：`base32_decode` 回的是 **str**，而载荷可能是任意字节（含 NUL /
       非法 UTF-8）⇒ **要二进制一律用 `base32_to_bytes`**。（同事实 218 的 base64 一族。）
     · 解码**宽松面**（RFC 4648 §3.3/§3.4 允许的实现自由度，逐条写明、不再静默）：
       **大小写不敏感**（`jbswy3dp` = `JBSWY3DP`）· **填充可省略**（OTP 秘钥普遍无填充）
       · **忽略 ASCII 空白**（`JBSW Y3DP`）；其余一律 → `null`：非表内字符 · 填充后还有数据字符
       · 数据长度 %8 ∉ {0,2,4,5,7} · 填充个数 ≠ 8-(n%8)。
     · 实测（三轨逐字节一致）：`base32_encode("abc")` = `MFRGG===`（RFC 向量的 `abc`）·
       `"ab"` = `MFRA====` · `"a"` = `ME======` · `"abcd"` = `MFRGGZA=` · `"abcde"` = `MFRGGZDF`；
       0..12 字节**全长度往返**逐字节还原。
     · 门：`examples/m202_crypto_ext/`。
230. **`hmac_sha1` / `hmac_sha1_bytes`（第 81 轮 · M202 收口第三方 PX-DEF-033）**：
     · RFC 4226（HOTP）/ RFC 6238（TOTP）的**默认算法**就是 HMAC-SHA1；此前语言只有
       `hmac_sha256` ⇒ 官方 `registry/totp` 只能用 `sha1_bytes` **纯 .px 手工拼**
       （64 字节块 + ipad/opad + 两次 sha1）。
     · 口径与 `hmac_sha256` / `sha1` 族**逐项对齐**：`hmac_sha1(key, msg) → 40 字符小写 hex`；
       `hmac_sha1_bytes(key, msg) → 20 字节`（要文本用 `bytes_to_hex`）。
       key/msg 收 `str|bytes`（**二进制安全**可含 NUL；数值自动字符串化，同 `bytes()`）。
     · 实测（三轨逐字节一致）：`hmac_sha1("key", "The quick brown fox jumps over the lazy dog")`
       = `de7c9b85b8b78aa6bc8a7a36f70a90701c9db4d9`；RFC 2202 向量
       （key = 20×`0b`，data = `"Hi There"`）= `b617318655057264e28bc0b6fb378c8ef146be00`；
       空 key/空 msg 亦与 mbedtls 一致。
     · 门：`examples/m202_crypto_ext/`。
231. **`sorted(xs[, key_fn])` —— 可选 key 函数（第 81 轮 · M202 收口第三方 PX-DEF-034）**：
     · 语义 = Python `sorted(xs, key=f)` 的心智：**取键、按键比较、按原值输出**
       （此前只能靠 `[键, 下标, 原值]` 包装绕行 —— 官方 `registry/natsort` 即此法）。
     · **取键恰一次/元素、按原始顺序**（副作用可观测：`log.append(x)` 得到 `[3,1,2]` 原序）；
       比较仍用 `compare_values`（**值比较**）⇒ M162 的「值比较 + 稳定排序」**不变**；
       键相等时**保持原序** ⇒ 同一 key 下输出唯一（三轨逐字节一致）。
     · **未提供 key 时逐字节等价于旧行为**（键 = 元素自身 ⇒ 零回归）。
     · **不提供 comparator（自定义比较器）—— 这是设计决定**：语言的全序由 `compare_values`
       唯一确定，引入任意 int 比较器会让「稳定排序」失去可判定性（同一输入可有不同输出），
       与 M162 立的「同一比较器下输出唯一」直接冲突。要逆序写 `fn(x): 0 - x`（数值）
       或把键包成 `[-k, x]`（通用）。
     · 错误面（三轨同码同文）：`sorted()` ⇒ `R1002: sorted 需要 (list[, key_fn]) 参数`；
       `sorted(xs, 5)` ⇒ `R1002: sorted 的第 2 个参数需要函数，实际是 int`；
       `sorted(5, f)` ⇒ `R1002: sorted 参数需要 list/tuple/生成器/字符串，实际是 int`。
     · 门：`examples/m202_crypto_ext/`。
232. **「此类型不支持X / 不可迭代」族：三轨**同码同文**（第 82 轮 · M203 收口缺陷 243-a/b/c）**：
     · 这一族此前**四个站点只收口了一个**（M191 修的是「切片」）：

       | 站点 | 解释轨（修前） | 编译两轨（修前） |
       |---|---|---|
       | 切片 | `此类型不支持切片: <t>` ✅ M191 | `此类型不支持切片: <t>` |
       | **索引** | `此类型不支持索引`（**缺类型**） | `此类型不支持索引: <t>` |
       | **迭代** | `此类型不可迭代`（缺类型） | **`len 不支持类型 <t>`** ← 借了用户**从未写过**的 `len` |
       | **索引赋值** | `索引赋值目标不支持`（**整个词条都不同**） | `此类型不支持索引赋值: <t>` |

     · 统一口径（**三轨一条真相**）：
       · 不可索引 ⇒ `R1002 此类型不支持索引: <t>`
       · 不可迭代 ⇒ `R1002 此类型不可迭代: <t>`
       · 不可索引赋值 ⇒ `R1002 此类型不支持索引赋值: <t>`
     · **为什么把「迭代」单独起一个词条**（而不是并进「不支持索引」）：迭代与索引在 M164
       已经明确分开（`px_iter_at` ⇄ `px_index`）——拿索引的词条去描述迭代，正是 M164 要根治的
       那类混淆。
     · **编译两轨不再借 `px_len`**：新增 `int px_iter_prepare(LXValue)`（runtime）——
       可迭代（str/bytes/list/dict/tuple/生成器）⇒ 返回长度；否则响亮报上面那条。
       C 轨直接发射 `px_iter_prepare(...)`（for 循环 + 推导式两条发射点）；
       VM 轨经**内部全局** `__iter_len`（`__` 前缀 ⇒ **不进公开 native 名册/索引**，
       见 `tools/gen_native_table.sh` 的过滤）调用**同一个**函数 ⇒ 三轨共用一份实现。
     · 零回归：可迭代面上的迭代/索引/索引赋值语义**一字未动**（门 `examples/m203_iter_index_msg/`
       的正例逐字节一致：7 种可迭代类型 · 两条发射点 · 函数内/闭包内/嵌套/空迭代 · 索引 5 型）。
     · ⚠️ **同轮顺带发现（→ 缺陷 245 · M204）**：C 轨的**复合赋值**在 `Index` / `Field` 目标上
       **静默丢弃运算符** —— `let m=[1,2,3]; m[0] += 10` 实测 C 轨 `[10, 2, 3]`（解释/VM 轨 `[11, 2, 3]`）、
       `p.x += 10` C 轨 `10`（另两轨 `11`）；`l[0] = l[0] + 100` 三轨都对 ⇒ 只坏在「复合」这一条路。
       本门刻意**不放**这类用例（归 M204 专项）。
233. **复合赋值（`+=` `-=` …）在 `Index` / `Field` 目标上的三轨同一真相（第 83 轮 · M204 收口缺陷 245/246）**：
     · **缺陷 245（高严重度 · C 轨静默错值）**：`selfhost/cg_stmt.px` 在 `Index` / `Field` 目标上
       **无条件**发射 `px_index_set(o, i, rhs)` / `px_field_set(o, "f", rhs)` —— `op` 被**静默丢弃**
       （等价于"直接赋值"）。`Var` 目标那一支走 `cg_assign_op_local`，一直是**对的**。
       实测（同一份源码）：

       | 写法 | 解释轨 / VM 轨 | **C 轨（修前）** |
       |---|---|---|
       | `let m=[1,2,3]; m[0] += 10` | `[11, 2, 3]` | **`[10, 2, 3]`** |
       | `let q=[5,6]; q[1] -= 2` | `[5, 4]` | **`[5, 2]`** |
       | `let d={"k":5}; d["k"] += 1` | `{k: 6}` | **`{k: 1}`** |
       | `struct P: x,y` ; `p.x += 10` | `11` | **`10`** |
       | `l[0] = l[0] + 100`（显式展开） | `[101, 2]` | `[101, 2]` ✅ |

       ⇒ **只坏在"复合"这一条路**；计数器 / 累加器 / 词频统计这类代码在 C 轨**全错且难察**。
     · 修法：`op != "Assign"` 时把目标对象/键**先落 `_sN` 临时**（**各求值恰一次**），
       旧值 = `px_index(sN, sM)` / `px_field(sN, "f")`，新值 = `<op>(旧值, rhs)`，再 set。
       `_sN` 走**专用计数器** `cg_seq_new()`（**不占** `cg_tmp()` 的 `_tN` 序号 ⇒ 其余发射文本
       一字不变 —— M165 同款纪律，冻结门差异面才可控）。
     · **求值次数与顺序**（守 M165 的**词法左→右**：目标对象 → 键 → 右值）：
       `getL()[idx()] += rhs()` 的副作用日志实测 `[o, k, v]`（目标对象/键**各恰一次**）；
       对比显式展开 `getL3()[0] = getL3()[0] + 1` ⇒ `[o, o]`（两次）。
     · **缺陷 246（同轮实测照出）**：复合赋值到**不存在的成员**时，解释轨把"缺失"当 `null` 硬算 ⇒
       `d["k"] += 1`（k 不存在）解释轨 `R1002 无法相加: null + int`，而 VM/C 轨 `R1008 字典没有键 'k'`；
       `p.z += 1` 同理（`R1008 结构体没有字段 'z'`）。⇒ 统一为**与成员的「读」一致**（R1008；
       Python 的 `d["k"] += 1` 亦为 KeyError）。
     · 门：`examples/m204_assign_op/`（正例 2 组 × 三轨逐字节一致 · 拒绝侧 3 例 ·
       负控 5 道：Index/Field 退回旧形态 · 顺序违规 · 重复求值 · 解释轨 246 退回）。
234. **CLI 工具的**通道口径**（第 84 轮 · M205 收口缺陷 186 的 tools 面 + 缺陷 247）**：
     · **判据（通道 = 消费方）**：**诊断**（错误 / 警告 / 参数错提示 / **参数错时的用法**）⇒ **stderr**；
       **产品**（成功路径结果、结构化 JSON、`--help`/`--version` 文本、`--check` 报告、
       `pxlint` 的 `N 错误, M 警告` 汇总、`pxpkg` 的 `安装 x <- …`）⇒ **stdout**；失败路径 **rc≠0**。
       为什么「`--help` 的用法」与「参数错的用法」分道：前者是**显式请求的产品**（要能 `pxfmt --help | less`、
       被补全/文档生成消费 ⇒ stdout + rc=0）；后者是**失败诊断**（必须能 `cmd 2>err` 单独取走 ——
       CI 才能在红的当场读到真因，M193 / M195 两次红的注解都栽在这上面）。
     · 收口面：`tools/*.px` 10 个 CLI 的 **41 个诊断站点** + **8 处 usage 分流**
       （每件 8 行 helper：`cli_out(s, to_err)` + `usage(to_err)`；`--help` ⇒ `usage(false)`、
       参数错 ⇒ `usage(true)`）；壳层 `tools/pxpkg` 的 `*)` 未知命令拆成独立分支（`>&2` + `exit 2`）。
       ⇒ 口径**一直在**（`tools/px` 早就是 `>&2`），只是 `.px` 侧没跟上 —— M172 当时只统一了**语言运行期**。
       `pxfmt` 顺带**新增「未知选项」分支**（修前 `--bogus` 被**静默忽略**）。
     · **缺陷 247（同轮由门的探针照出）**：编译件 `args()` = `[argv[0], …]`（**含**自身路径）。
       `pxcheck`/`pxlsp`/`pxmcp`/`pxtest`/`pxbench` **早已** `var i = 1`，而
       **`pxfmt`/`pxlint`/`pxdoc`** 是 `var i = 0` ⇒ **不传参**时读**自己的可执行文件**：
       修前 `./bootstrap/pxfmt` ⇒ `错误: 1:2: 词法错误 E1001: 非法字符: '\u{7f}'`（rc=1）；
       修后 ⇒ 用法（stderr）+ `rc=2`。带参数时**侥幸正确**（`argv[0]` 先被当 `file`，随后被真参数覆盖）
       ⇒ 长期没被发现。⇒ **凡"只在某一种参数形态下错"的缺陷，要用「不传参」这种退化形态去探。**
     · **`bootstrap/pxc` ≠ `tools/pxc`**：前者是**编译器本体**（`build` **不落** `tools/build/`），
       后者是**用户入口 wrapper**（`px build` → `<dir>/build/<name>`）。门里现场编译必须用后者。
     · **解释轨不能给 `.px` 传 CLI 参数**：`pxi run x.px a b` 会把 `a b` 当**额外脚本文件**
       （实测 `运行时错误 [it_dirname 行158]: io: 读取文件失败 B`）⇒ 门要用编译件，或走**环境变量**传参
       （`pxpkg` / `routegen` 的既有做法）。
     · 门：`examples/m205_cli_channels/`（**54 通过 / 0 失败**）—— 静态 [S12] 五条（含**反向判据** E：
       产品行仍在 stdout）+ 动态 **28 例**（8 CLI × err/help/ok）+ 解释轨面 + **负控 3 道**（含现场重编那道）。

#### M206（第 85 轮）：**GC 根面**漏登记 —— 静态审计器 + 压力差分 + 20 处收口（缺陷 248–258）

     · 判据（`docs/GC_ROOTS.md` 为准）：**① 创建后必须登记；② 登记必须紧跟创建、先于下一次分配**。
       形式化：**「未登记的活值集合」非空时又发生一次分配 ⇒ 该值可能被回收**。
       为什么这是**语言面**缺陷：VM 轨产物默认 precise GC（`px_gc_set_precise(1)`；根面 = 全局槽 +
       VM 帧槽 + TLS 登记根栈，**不扫 C 栈**），而 `px build` 在 x86_64 上**默认 engine=vm**
       ⇒ native 桥里只活在 C 局的 `LXValue` 不登记就会被回收 —— **默认档就会发作**。
       实测：HTTP multipart 40 次 POST 内 `R1008 字典没有键 'a'`；`udp_recv` 返回 dict 被回收
       ⇒ `PX_GC_LIVECHK` 响亮 + SIGABRT/core；session 压力档 `json: 对象解析失败`。
     · **两条例外（不是缺陷）**：① 受害值**作为会持有实参的构造器的实参**（`px_ok(v)` / `px_list_n(items,n)` /
       `px_tuple` / `px_struct` / `px_cell` …—— `gc_register` 先把新对象放进 `g_tmp_root` 才触发 GC
       ⇒ 从新对象出发可达）。⚠️ **`px_call`/`px_method` 不算**（被调方不保证持有 —— 缺陷 254 就这么漏的）。
       ② 受害值**可由另一已登记对象到达**或**在触发点已死**（分支 `return`/`continue`、互斥 `if`/`switch`、
       跨轮同名变量）—— 这一类进 `examples/m206_gcroot/BASELINE.tsv`（**只登记假阳**）。
     · 写法：`px_root_push(); X = <构造>(); PX_KEEP(X); …; px_root_pop();`
       ⚠️ **`PX_KEEP(x)` 写在 `x` 创建之前 = 保护 null = 等于没登记**（M170 踩过）。
     · 工具：`python3 selfhost/gcroot_audit.py [--self-test] [--json] [--show-victims]`
       （去注释/字符串 → 切函数 → 切语句 → 维护未登记活值集合 → 每次分配检查）。
     · 检测器配方：`PX_GC_STRESS=1 PX_GC_INLINE=1 PX_GC_LIVECHK=1 <bin>`（响亮+core）；
       `… PX_GC_UAFDET=1`（写坏空闲链表）。**`PX_GC_INLINE=1` 不可省** —— 服务模式默认把 GC
       延迟到安全点，只开 `PX_GC_STRESS` 时大量分配并不会立即回收（实测 collect 次数差一个量级）。
     · 门：`examples/m206_gcroot/`（**9 通过 / 0 失败**）—— ① 自证 4 锚点 · ② 候选 ⇄ 基线 +
       规模下限 · ③ HTTP 面 40 请求 × 两档 · ④ UDP 面 20 往返 × 两档 · ⑤ 负控 3 道（各判红 + 源还原）。
     · **扫描器自身的两个坑（都是漏报）**：`px_bytes_len` 没进分配名单 ⇒ 漏掉 `bi_udp_recv`；
       `px_dict_set`/`px_list_push` 被当成「持有实参的构造器」⇒ 例外把**容器本身**当被持有者 ⇒ 又漏。
       ⇒ 静态判据必须配**动态取证**（本轮 3 处是压力档先红、再回头补静态规则）。


#### M207（第 86 轮）：**GC 压力筛常态化** + 判据五缺口 + 7 个编号 / 11 处收口（缺陷 259–264 · 266）

     · 主题 = **「保证强度」欠账的第二项**：M170/M182/M183/M206 修的 29 处**全部**是「被某一次
       人工压力筛筛出来的」，「还剩多少」此前无法回答 ⇒ 把**跑法**做成常设工具
       `selfhost/gcstress_sweep.sh`（可重复 · 可分批 · 可复现 · 可判据化）。
     · 用法：`--list`（排序 ⇒ 可复现）· `--batch K/N`（各批并集 == 全量，门里逐字节验证）·
       `--only GLOB` · `--out FILE`（TSV）· `--known FILE`（已判定豁免表）·
       `--keep-side` · `--no-inline`（仅判据自证）。出现 `FAIL_*` ⇒ rc=1。
     · 判据（两档差分 · **2+2 跑**）：正常档跑**两遍**须逐字节一致（否则 `NONDET`）；
       压力档 `PX_GC_STRESS=1 PX_GC_INLINE=1 [+ PX_GC_LIVECHK=1]` 与正常档比 stdout/rc，
       且不得出现检测器标记、不得被信号杀死。`FAIL_OUT` 时**确认步**：压力档再跑一遍，
       两遍自身不一致 ⇒ 降级 `NONDET`（挡「正常档两遍侥幸一致、压力档把计时放大」的假红）；
       剩余**确定性计时类**进 `KNOWN.tsv`（**人工实跑定性**后登记 · 规模 ≤8 · 每条带理由 ⇒ `SKIP_KNOWN`）。
     · 分类：`PASS` / `FAIL_OUT·FAIL_RC·FAIL_SIG·FAIL_DIAG`（真信号）/ `STIMEOUT`（人工定性）/
       `NONDET` / `SKIP_NORM`（正常档就不通）/ `SKIP_KNOWN` / `BUILDFAIL`。
     · **工程护栏（都是「全量筛跑起来才暴露的」）**：① **`timeout` 必须带 `-k <宽限>`** ——
       目标忽略 SIGTERM（如 `px_serve` 的优雅关闭）时裸 `timeout` **一直等** ⇒ 整轮**永久卡住**
       （实测 `s2c_pxserve` 卡 3 分钟、进程都杀不掉）；② **运行副作用清理** —— 语料在自己目录里跑，
       程序写出的文件会落在仓库里（`m155` 写 `.bin`、`m170` 写 SQLite 库 `__DB__`，都不在
       .gitignore）⇒ 跑前记清单、跑完清掉**新增项**（`build` 除外）。
     · **判据自身的五个缺口（全由「实跑」照出来 —— 纪律：判据的「找不到」先怀疑判据）**：
       ① `split_functions` 原来用**单行**正则匹配 `name(...) {` ⇒ **跨行签名**的函数**整体不在审计面上**
          （实测漏掉 `h_exchange`，缺陷 260 所在）⇒ 累积签名行到「括号闭合后的 `{`」，
          遇顶层 `;` 判原型丢弃（**函数数 1456 → 1587**）。
       ② `px_dict_set`/`px_list_push` 曾被当「消费」⇒ 它们持有值但**不登记接收者** ⇒
          「先建容器、再往里放东西」整族漏报（漏掉 `bi_os_capture`）。
       ③ `px_func_env` 曾被当**安全持有者** ⇒ 它**先 `gc_register` 再填 env 字段** ⇒ MKCLO 的 env 漏报。
       ④ `px_iter_at`（**字符串取值会新建串对象**）必须算分配（缺陷 263）。
       ⑤ `px_list_n` 曾被当**安全持有者** ⇒ 它内部**先 `px_list(n)`（注册 + 可能触发 GC）再逐项入列**
          ⇒ 注册点看不到 items（缺陷 266）。⇒ **`HOLD_RX` 只保留核对过源码顺序的构造器**。
     · **另一类**：`px_gen_lazy`/`px_gen_from_list` 用裸 `xmalloc` 建 `LXObject` 却**不 `gc_register`**
       ⇒ 标记工作表（= `g_objs` 里 `gc_mark` 的项）**永远不处理它** ⇒ 物化 list / seq / transform /
       filter 闭包**全不被标记** ⇒ 被回收。**与「漏登记 C 局部」不同**：不是「根没指到」，
       而是「对象不在表里」。
     · 本轮收口（7 编号 / 11 处）：`bi_os_capture`（容器）· `h_exchange` 同名头首次升级为 list ·
       `px_http_dispatch` ×4（.px 脚本分派）· `vm_run_loop` MKCLO 的 `env` · `px_as_list`（tuple/str 支）·
       `px_gen_{lazy,from_list}` · `bi_os_spawn_capture`（`px_list_n` 之前未登记）。
       静默形态：`r["stdout"]` 读到**键名串**（`int("stdout")` 报 R1002）· 同名头聚合出 `[r1, rr]`
       （rr = body）· 闭包丢捕获 `R9001 … 闭包对象缺少所属函数` · `spawn_capture` 丢输出串。
     · **未定性（→ 下一轮）**：`px_serve` + **px 裸 TCP 客户端**（`tcp_connect_ex`/`tcp_send_ex`/
       `tcp_recv_ex`）在压力档下**立即 EOF**、服务端不响应；同进程内**外部 curl** 正常（服务端健康）·
       `http_request` 正常；`git worktree` 取 **HEAD 运行时**同探针**同样失败** ⇒ **非本轮引入**。
     · 门：`examples/m207_gcstress/`（**14 通过 / 0 失败**）—— ① 工具自证（`--help` 通道 · 未知选项 rc=2 ·
       候选规模下限 · **分批完备性** · `--only` · **`--known` 生效** · **`KNOWN.tsv` 形态**）·
       ② 精选语料两档全绿 · ③ **正判据**（`--env PX_M207_PERTURB=1` 造差异 ⇒ 必须判 `FAIL_OUT`）·
       ④⑤ 负控 A/B（撤 `px_gen_lazy` 的 `gc_register` / 撤 `px_as_list` 的 `PX_KEEP` ⇒ 必红）·
       ⑥ 负控 C（判据自伤：比对改恒真 ⇒ ③ 不再红）· ⑦ 覆盖边界登记。
       `examples/m206_gcroot/` 同步：自证 **4 → 8 锚点** · 规模下限 **函数 ≥1500 / 登记站点 ≥200**。

235. **保留字不能作「形参名」（第 89 轮 · M210 收口缺陷 283）**：
     · `def f(fn)` / `def f(x, fn)` / `def f(x, y, fn)` ⇒ `E2001: 期望参数名，实际得到 fn`
       （**三轨同码同文**）。修前**静默通过** —— 而 `var fn = 1` / `for fn in xs` 早已 `E2001`
       （事实 14/32/50/62）⇒ 同一个名字**四个声明位置里三个拦、一个放行**（与 M199 的 [S10] 同族）；
       更糟的是 `fn` 一被**使用**就报「期望 '('」，错误信息指不到**声明处**的真因。
     · **成员名面保持宽松**（这是有意语义，别搞混）：`ch.send(x)` / `ch.recv()` / `s.type` 的**成员名**
       就是关键字 —— chan 的内建方法名与关键字同名。两条路径的宽松度本就不同
       （`expect_name(what, allow_kw)`：形参面 `false`、成员名面 `true`）。
     · **`self` 例外**：方法接收者形参就叫 `self`（`impl P:` 里 `def area(self) -> int:`）。
     · 软名字 `type` 仍可作形参名（`extern def h3_frame(type: int, payload)`）。
     · 守卫：`examples/m210_param_kw/`（26 通过 / 0 失败）—— 含**全仓 264 件普查 HIT=0**。

236. **GC 的 STW 信号会打断阻塞中的 `recv` —— 「EINTR」不是「对端关闭」（第 90 轮 · M211 收口缺陷 265）**：
     · 症状：`px_serve` 起的服务端，在 `PX_GC_STRESS=1 PX_GC_INLINE=1` **双开**档下，
       **px 自带裸 TCP 客户端**（`tcp_connect_ex`/`tcp_send_ex`/`tcp_recv_ex`）**立即 EOF**、
       服务端不响应（无 `[px-access]`）；而同进程内**外部 `curl`** 正常、`http_request` 正常
       ⇒ 病灶在「**同进程**」= `px_conn_read`（**`px_serve` 的读路径**，不是 `px_recv_wait`）。
     · 机制：并发 GC 的 STW 给各线程发 `SIG_GC_STOP` **打断阻塞中的 `recv`** ⇒ 返回 `-1/EINTR`；
       老代码 `return recv(...)` **不重试** ⇒ 调用方 `if (n <= 0) break;` 判「客户端关闭 / 空闲超时」
       ⇒ **未进 handler 即关连接**（客户端只见空响应 / FIN）。
     · 触发条件：**两个开关同开**（`STRESS` + `INLINE`）—— **单开任一均不发作**（与缺陷 192 同族）。
     · 修（`runtime/runtime.c`）：明文 `EINTR` 重试 · TLS `WANT_READ/WANT_WRITE` 重试 ·
       `px_conn_write` 的 `EINTR` 不再当写失败 · `gc_stop_handler` 保存/恢复 `errno`
       （最后一条 **A/B 实测非本缺陷根因**，是独立小缺陷）。
     · 守卫：`examples/m211_conn_read_eintr/`（**38 通过 / 0 失败** · 负控 3 道）。
     · **写服务端 / 客户端代码时的纪律**：**任何阻塞系统调用返回 `EINTR` 都必须重试**
       —— 本仓是「协作式 GC + 信号 STW」的运行时，「**信号随时会来**」是常态，不是异常。
     · 同族判别：`px_recv_wait` 早已 `for(;;)` + `EINTR continue`（那条路径一直是对的）
       ⇒ **同一个运行时里两套读路径、只有一套写了重试**，这正是它长期没被发现的原因。

237. **`//` 与整数 `%` 是「**欧几里得对**」—— 负除数下**不等于** Python（第 93 轮 · M214 · 缺陷 301）**：
     · 实测（三轨逐字节一致）：`17//-3` = **`-5`**（Python `-6`）· `17%-3` = **`2`**（Python `-1`）·
       `-17//-3` = **`6`**（Python `5`）· `-17%-3` = **`1`**（Python `-2`）；12 组探针里 **7 组**与 Python 不同（全是负除数）。
     · 我方语义 = **Rust `div_euclid` / `rem_euclid`**：**余数恒 `∈ [0, |b|)`**，
       且 `a == (a//b)*b + (a%b)` **恒成立**（三轨 12/12 都满足）。Python 是 floor-division
       （余数取**除数**符号）⇒ 两者**各自自洽、但互相不同**。
     · `docs/spec.md` 早先说「`//` 整除…**同 Python**」—— **那句话不准确**，已更正。
     · 移植纪律：**从 Python 移植带负数的 `//` / `%`**（取模索引、环形缓冲、日期偏移、
       `hash % n` 的负数分支）⇒ **必须显式验算**，别假定「跟 Python 一样」。
     · 与浮点 `%` 不是一回事：浮点 `%` = `fmod`（余数取**被除数**符号，`-5.0 % 3.0` = `-2.0`）。
     · ⚠️ 本仓历史上**没有**这条的门 ⇒ 语义只靠「实现一致 + 文档」维持（M214 已把
       `spec.md` 改准；逐值对拍的门列下一轮候选）。

238. **上游 `registry-px` 已到 124 库（M214 引入 16 件）**：新增
     `actor` `bcrypt` `holidays` `lz4` `mock` `netprobe` `pinyin` `protobuf` `seg`
     `semaphore` `sqlparse` `tdtest` `tzmini` `x509` + `fsnotify 0.2.0` / `xlsx 0.2.0`
     （后两者是**同包新版本目录**，不是新包名 —— 数「引入件数」时要按 `<name>/<version>` 算）。
     · 双轨回归 **233 通过 / 0 失败 / 23 跳过**；`bcrypt_test` 解释轨
       **`>>180s`**（bcrypt 刻意慢 · 2^cost 轮；上游文件头自注「解释轨极慢 → 验收以编译轨为准」）
       ⇒ 按**性能性 SKIP** 登记（与 `qrcode_test` 同款处置）。
     · `mock` / `actor` / `semaphore` 的解释轨是**设计性 SKIP**（需 `spawn`/`chan`/`mutex`，Mini 子集排除）。
239. **整数 `//` / `%` 的 **int64 边界口径** —— 商不许"先算余数再减"（第 94 轮 · M215 · 缺陷 305 / 306）**：
     · 语义不变（仍是**欧几里得对** = Rust `div_euclid`/`rem_euclid`，见事实 237）；本轮收的是**实现口径**：
       商**不能**由 `(n - r) / d` 求 —— `n` 逼近 `INT64_MIN` 且 `r > 0` 时 `n - r` **溢出**，
       而构建**没有** `-fwrapv`（签名溢出 = UB，`-O2 -flto` 下编译器可合法地做任何事）。
       实测回绕后果是**商符号翻转**：`-9223372036854775807 // 3` 曾静默给
       **`+3074457345618258602`**，真值 **`-3074457345618258603`**（30 值域 × 930 对里 **65 对**错）。
     · 现口径 = **截断商 + ±1 调整**（Rust `div_euclid` 的写法），全程不做可溢出的减法；
       余数调整由 `r += (d<0 ? -d : d)` 改为 `r -= d`（`-d` 在 `d == INT64_MIN` 上同样溢出）。
     · **唯一不可表示**的情形：`INT64_MIN // -1`（真商 `+2^63`）⇒ 回绕 **`INT64_MIN`**、
       `INT64_MIN % -1` ⇒ **`0`**。理由：与「一元负号在 `INT64_MIN` 回绕（`-INT64_MIN == INT64_MIN`）」
       同族、与「`+`/`*`/`<<` 静默回绕」同族，且**回绕算术下不变量 `a == q*b + r` 仍成立**
       （`INT64_MIN * -1` 回绕回 `INT64_MIN`，故 `r = 0`）。
     · ⚠️ **边界上 `q*b` 本身会溢出** ⇒ `a == q*b + r` **不能在 int64 内验算**，
       真值必须用更宽域（本仓门用 **Python bignum + Go uint64 量级域** 两套独立实现互校）。
     · ⚠️ 修前 `INT64_MIN // -1` 与 `% -1` 会让进程 **SIGFPE + core dump**（硬件 `idiv` 陷阱，三轨同崩）。
     · ⚠️ **为什么旧门看不见**：病灶在运行时原语内部，且 `px_idiv`（runtime.c）与 `pxc_vm` 的
       `PXOP_IDIV`/`PXOP_MOD` 快路径**各写了一遍同样的公式** ⇒ **三轨跑的是同一份语义、输出逐字节一致**
       ⇒ **任何「三轨对拍门」按定义看不见它**。收口办法 = 把公式收敛到**唯一实现**
       （`runtime.h` 的 `px_idiv64` / `px_imod64`，两处共用）+ **引入独立真值**。
     · 逐值对拍门：`examples/m215_int_truth/`（930 对 + 不变量 + 陷阱回归 + 负控 3 道）。

240. **大整数的比较必须**按整数**精确比较（第 94 轮 · M215 · 缺陷 307）+ 两条文档补正**：
     · **缺陷 307**：解释轨的 `i_bin_compare` 对 **int/int 也先转 `float`**，而 double 只有 **53 位尾数**
       ⇒ 超过 `2^53` 的整数被舍入到**同一个** double：
       `9223372036854775806 < 9223372036854775807` 给 **false**（真值 true）· `2^53 < 2^53+1` 给 false ·
       `2^62-1 < 2^62` 给 false · `INT64_MIN < INT64_MIN+1` 给 false。
       而编译轨（runtime `px_lt/le/gt/ge`）**第一分支**就是 `a.as.i < b.as.i` ⇒ **三轨分叉**。
       现口径：**int 对 int ⇒ 整数比较；任一侧是 float ⇒ double 比较**（与 runtime 逐条对齐）。
       ⚠️ 同族的 `i_cmp_values_raw`（`sorted`/`min`/`max` 走的那条）**早就有** int-int 分支 ——
       故这是「**同一语义面只收口了一处**」的旧疾，不是新引入。
     · **文档补正 A**：`INT64_MIN` **不能写成字面量** —— 词法器按正数解析 `9223372036854775808`
       ⇒ `E1004 无效整数`（与 Go 同款限制）；须写 `-9223372036854775807 - 1`。
     · **文档补正 B**：**移位计数**走的是宿主 C 的**掩码**行为（`1 << 64` = **1**、`1 << 65` = 2、
       `1 << (0-1)` = `INT64_MIN`）—— 文档此前未明示，已登记（下一轮候选）。
     · **未纳入本门的邻居（如实登记）**：**浮点→int 转换族** —— `int(1e30)` / `int(-1e30)` /
       `int(2^63)` / 浮点 `//` 越界在 x86 实测**一律给 `INT64_MIN`**（`cvttsd2si` 的"不定值"），
       而 ARM 的 `fcvtzs` 是**饱和**语义 ⇒ **疑似平台相关**，需交叉实测确认后另开一轮。
       ➜ **已在第 95 轮（M216 · 缺陷 308）收口 —— 见事实 241 / 242。**

241. **浮点→int 只有**一个入口 `px_f2i`：越界 / 非有限一律**响亮**（第 95 轮 · M216 · 缺陷 308）**：
     · 修前全仓**各自**写 `(int64_t)f`（`int()` 内建 · `//` 的浮点支 · 内部的 `int_val`）——
       而 C11 **6.3.1.4p1** 规定「整数部分无法由目标类型表示 ⇒ **未定义行为**」：
       x86_64 的 `cvttsd2si` 给 **`INT64_MIN`**（不定值哨兵 `0x8000…`）、
       aarch64 的 `fcvtzs` **饱和**给 `INT64_MAX` ⇒ **同一份源码在两个架构上打印不同的数**（且都静默）。
       实测修前 `int(1e30)` · `int(-1e30)` · `int(1e19)` · `int(float(9223372036854775807))` ·
       `1e30 // 1.0` —— **三轨一律** `-9223372036854775808`。
     · **现行口径**（与同族 `px_str_to_i64`「str→int 溢出即非法 ⇒ 响亮」**同向**）：
       **非有限（NaN / ±Inf）或落在 `[INT64_MIN, 2^63)` 之外 ⇒ `R1003`**；区间内 ⇒ 向零截断。
       ⚠️ **上界是 `2^63` 而不是 `2^63-1`** —— 因为 `9223372036854775807.0` 在 double 里
       **本身就是** `2^63`（该整数不可表示）⇒ `int(float(INT64_MAX))` **响亮报错**。
       这是诚实的：那个 double **不等于** `INT64_MAX`，静默给一个数才是错的。
     · **良定义的两个端点**（可放心用）：`int(-9223372036854775808.0)` → `INT64_MIN` ·
       `int(9223372036854774784.0)` → 最大的、< `2^63` 的 double（`2^63 − 1024`）。
     · 消息形态：`R1003: int() 超出 int64 范围: 1e+30` · `R1003: int() 得到 NaN，无法转为 int` ·
       `R1003: 整除 超出 int64 范围: 1e+30`（三轨同码同文）。

242. **切片界与**索引位**同口径：必须是整数（第 95 轮 · M216 · 缺陷 308 的第二个面）**：
     · 修前**三轨分叉**：解释轨把 float 界**直接参与整数比较**，编译两轨走 `int_val` 的
       `(int64_t)1e30` = `INT64_MIN` ⇒ `l[0:1e30]` **解释给 `[1,2,3]` 而 VM/C 给 `[]`**；
       `l[1e30:2]` **解释给 `[]` 而 VM/C 给 `[1,2]`**；`bytes_slice(b, 1e30, 2)` 三轨都**静默给错值**。
     · **现行口径**：切片界（含 `step`）必须是 `int`，否则
       `R1002: 切片索引必须是整数，实际是 <t>`（与**索引位** M179 的 `索引必须是整数` 同族）。
       ⇒ 若代码里写了 `xs[0:len(xs)/2]`（`/` 给 **float**），现在会**响亮报错**；
       应改写 `xs[0:len(xs)//2]`（`//` 给 **int**）。Python 3 同样拒绝 float 切片界。
     · `int_val`（**内部**入口）也**不再静默截断 float** —— 修前 M179 / M194 收紧的只是
       native **参数位**（改走 `px_arg_int` / `px_req_int_idx`），内部位一直留着同一条口子。


243. **移位计数的越界语义（第 96 轮 · M217 · 缺陷 309）**：`<<` / `>>` / `>>>` 的**计数** `n`
     · `0 <= n <= 63` ⇒ 正常移位。
     · `n >= 64` ⇒ **掩码 `n & 63`**（即 `1 << 64` == `1 << 0` == `1`；`1 << 65` == `2`）。
       这与 `>>>` 早已有之的口径、以及 Rust `wrapping_shl/shr` **一致** ⇒ **零行为变更**。
     · `n < 0` ⇒ **`R1003: <运算符> 计数不能为负数，实际是 -1`**（三轨同码同文）。
       ⚠️ **这是行为收紧**：修前 `1 << -1` 静默给 `INT64_MIN`（`-1 & 63 == 63` 的掩码副作用）。
       Python 是 `ValueError: negative shift count`、Go 是 run-time panic ⇒ 本仓取「响亮」，
       与 M216（`int(1e30)` 越界响亮）**同向**。
     ⚠️ **为什么这件事值得单独立一条**：`a << n` 在 `n < 0` / `n >= 64` / **左移结果不可表示**
       时是 **C11 6.5.7p3/p4 的未定义行为**。同一份 C 实测：
       `f(1,64)`（运行期）**-O0 给 1、-O2 给 0**；常量 `1LL << 64` gcc 直接**告警**并给 0。
       ⇒ 「三轨一致」只是**恰好**都走 `shl` 指令（硬件会掩码），与语义无关；
       换个优化档/编译器版本/内联决策就会**静默变答案**。现行实现把语义**显式定义**下来：
       计数先 `& 63`、左移**一律经 `uint64_t`**（无符号回绕**良定义**）⇒ 优化再也改不动它。

244. **移位有唯一的实现入口（不要各自写裸 `<<`）**：`runtime.h` 的
     `px_shift_count` / `px_shl64` / `px_shr64` / `px_shru64` 是**唯一实现**，
     `px_shl`/`px_shr`/`px_ushr`、VM 轨 `PXOP_SHL/SHR/SHRU` 三个快路径、
     解释轨 `i_bin_numeric` 的三个分支**全部收敛到它**。
     · **修前**同族 4 个移位**只收口了 1 个**：`px_ushr` / `PXOP_SHRU` 早已显式 `& 63u`
       （注释明写「与解释器 `wrapping_shr` 一致」），`<<` / `>>` 一直是**裸移位**
       ⇒ 这是 M191 / M203 / M206 / M215 那条「**同一语义面只收口一处**」老病的第 N 次复发。
     · ⇒ 加/改移位语义时**只改上面四个函数**，不要在别处再写 `<<`/`>>`。
     · ⚠️ 顺带：`INT64_MIN` **不能**写成字面量 `0 - 9223372036854775808`（词法 `E1004`），
       必须写 `0 - 9223372036854775807 - 1`（M215 事实 240 已记，本轮语料又踩一次）。

245. **`and` / `or` 的返回值 = **操作数本身**（第 97 轮 · M218 · 缺陷 310）**：
     ```px
     var a = 0
     var b = 0
     var c = "z"
     print(a or b or c)      # "z"（不是 true）
     def g(x):
         return x or "default"
     print(g(""))            # "default"
     print(g("v"))           # "v"
     ```
     · 规则（与 runtime 的 `px_and`/`px_or` 逐字一致）：
       `a and b` ⇒ `a` **假**则返回 **`a`**，否则返回 **`b`**；
       `a or b`  ⇒ `a` **真**则返回 **`a`**，否则返回 **`b`**。
     · **短路保持不变**：右操作数只在「需要它」时才求值
       （`0 and f()` 不调用 `f()`；`1 or f()` 不调用 `f()`）—— 可用副作用直接观测。
     · ⚠️ **修前这是三轨分叉**：解释轨返回**布尔**（`1 and 2` ⇒ `true`），
       而编译两轨返回**操作数**（`2`）⇒ `x = a or default` 这类**极常见**写法
       在解释轨下**静默拿到 `true`**（错值，不报错）。文档此前只规定了「短路」，
       **没规定返回什么** ⇒ 现在口径写死在这里。
     · `not x` **始终**返回布尔（`not 0` ⇒ `true`）—— 与 `and`/`or` 的返回值语义**不冲突**。

246. **`??` 与 `and` / `or` 的区别（返回值的第三个家族）**：
     · `a ?? b`（空合并）：`a` **非 `null`** 则返回 `a`，否则返回 `b` —— 判据是 **null**，不是真值。
     · `a or b`：判据是**真值**（`0` / `""` / `[]` / `null` / `false` 都算假）。
     ⇒ 想要「只要不是 null 就用它」用 `??`；想要「空字符串/0 也走默认」用 `or`。
     · ⚠️ **M220 更正（缺陷 318）**：本事实此前写作 **`??` / `?:`** 并声称 `c ?: a : b` 是三元运算符
       —— **`?:` 不是普贤的运算符**（lexer 符号表里有 `??`，没有 `?:`；spec §4 也明写「❌ 三元表达式」）。
       这个**幽灵运算符**从文档扩散进了产品错误消息（C 轨 `错误传播 ?:`）⇒ M220 已一并清除。
     · ⚠️ **`??` 的优先级是全表最低**（M220 实测）：`5 ?? 0 == 5` 解析为 `5 ?? (0 == 5)` ⇒ `5`(int)，
       **不是** `(5 ?? 0) == 5`。混用算术/比较时请加括号。

247. **`?` / `!` / `?.` 的失败语义与统一词条（第 99 轮 · M220 · 缺陷 315 / 316 / 317 / 319）**：
     · **`?`（错误传播）仅函数内可用** —— 顶层使用（无论值是 `Err` 还是 `null`）一律
       `R1004 顶层不能使用错误传播 ?（仅函数内可用）` + **退出码非 0**（三轨同码同文）。
       修前 VM 轨：`Err` 只印 `错误: <payload>`（丢措辞、无行号）；
       **`null` 更糟 —— rc=0 且零输出**（`print` 都没跑，程序"成功"退出 = 静默）。
     · **`!`（强制解包）失败文案**（三轨同码同文）：
       `R1004 强制解包 !: 值为 null` / `R1004 强制解包 !: 值为 Err(<载荷>)`。
       修前 C 轨是无码的 `force unwrap Err`（连 `Err` 的载荷都丢了）。
     · **`?.`（可选成员）的接收者只求值一次**（缺陷 319）：修前 C 轨把接收者表达式
       在发射串里写了**两遍** ⇒ `f()?.a` 的副作用执行**两次**（解释/VM 轨 1 次 · C 轨 2 次）。
       ⇒ 与 M165（求值**顺序**）同族的新面：这一条量的是求值**次数**。

248. **`!` 是「三态解包」，不是「Result 专用」**：`5!` ⇒ `5` · `"x"!` ⇒ `"x"` · `[1,2]!` ⇒ `[1,2]`
     （非 Result 非 null 的值**原样通过**）；`Ok(v)!` ⇒ `v`。只有 `Err` / `null` 才报 R1004。

249. **`px_serve` 的请求体契约：`body` / `body_tmp` / `body_size` / `body_spill`**（第 100 轮 · M222 · 缺陷 321/322）：
     ——**这是本语言里「同一语义、两种存放」的唯一一处**，务必按契约写 handler：

     | 情形 | `req["body"]` | `req["body_tmp"]` | `req["body_size"]` |
     |---|---|---|---|
     | 体在内存 | 完整字符串 | 无 | 无（用 `len(req["body"])`） |
     | 体已落盘 | **`null`** | 临时文件绝对路径 | **真实字节数** |
     | 无体（GET 等） | `""`（空串，长度 0） | 无 | 无 |

     · **落盘阈值**：`Content-Length`/chunked 体超过 **`PX_BODY_SPILL_THRESHOLD`**（默认 1 MiB）
       即落盘（写 `/tmp/px_body_<pid>_<seq>.tmp`，目录可用 **`PX_BODY_TMP_DIR`** 改）。
     · **关掉落盘**：顶层 opts 写 `{"body_spill": false}` ⇒ 体**一律留内存**（只受
       `opts.max_body_size` 约束，默认 10 MiB ⇒ 超了回 **413**）。想要「body 永远可直读」就写这一行。
     · ⚠️ **`body` 落盘时给的是 `null` 而**不是**空串**（修前是空串）—— 这是**有意**的：
       `null` 是**响亮**的（`len(null)` / `null + str` / `null[0]` / `null * 2` / `contains(null,…)`
       **一律 R1002**），而空串「一切照常」⇒ 忘判 `body_tmp` 的代码会**当场报错**，
       而不是静默把体丢掉。⇒ 推荐写法：
       ```
       def h(req):
           b = req["body"]
           if b == null:
               b = read_file(req["body_tmp"])     # 体在磁盘上
       ```
     · **显式落盘**（不靠阈值）：`px_serve` 的**解释器内建服务端**与 H3 通路**不落盘**（体恒在 `body`）；
       同一台机器上 `http_serve` 也**不落盘**（体恒在 `body`，上限 256 MiB）——只有 `px_serve` 的
       默认档会落盘。（⚠️ 已知重复：chunked 框架逻辑在 `px_read_chunked_body` 与新实现里各有一份，
       见 CHANGELOG M222「覆盖边界」。）
     · **修前**（m220 及更早）：>1 MiB 时 `body` 给**空串** ⇒ 调用方按常规读 `body` 得到空体、
       上游按业务错回 400，看着像"参数不对"，实为**体被吞**（晨曦 QA 在生产上被这条咬过）；
       同函数的 chunked 通路另有一条**同族**静默丢体（单块 2 MiB 直接得 0 字节，且 64 KB
       栈缓冲的边界判据漏扣偏移 ⇒ 越界写）。两条都在 M222 收口。

250. **HTTP gzip 内容协商口径（第 102 轮 · M224 · 缺陷 326 · 晨曦 QA P1-2 续）**：
     `px_serve` 的**自动压缩**（vhost / `.px` 脚本 / 原生静态**三处共用** `px_resp_gzipable`）
     按 **RFC 9110 §12.5.3** 解析 `Accept-Encoding` —— 修前是裸 `strstr(ae, "gzip")`，四个面都不合规：

     | `Accept-Encoding` | 是否自动压缩 | 修前 |
     |---|---|---|
     | 无该头 | 否 | 否 ✓ |
     | `gzip` / `gzip;q=0.5` / `gzip;q=1` | **是** | 是 ✓ |
     | **`gzip;q=0`**（含 `q=0.` / `q=0.0` / `q=0.000`） | **否**（显式拒绝） | **是 ✗ 错值方向** |
     | `br, gzip;q=0` | **否** | **是 ✗** |
     | `xgzip` / `not-gzip` | **否**（token 精确匹配） | **是 ✗** |
     | **`*`** | **是**（匹配未显式列出者） | **否 ✗** |
     | `*;q=0` | 否 | 否 ✓ |
     | `gzip;q=0, *` | **否**（**显式项优先于通配**，RFC 明文） | **是 ✗** |
     | `GZIP` / `Gzip` / `GZIP;Q=0` | 照常识别（**大小写不敏感**） | **否 ✗** |

     另三个非 AE 条件：体长 ≥ `opts.gzip_min_bytes`（默认 1024）· Content-Type 是 `text/*` 或含
     `json`/`javascript`/`xml`/`svg`/`csv`（**大小写不敏感**，`application/JSON` 也压）· 响应头无
     `Content-Encoding`。命中时加 `Content-Encoding: gzip` + **`Vary: Accept-Encoding`**。

     · **新增 `opts{"gzip": false}`** —— **服务级总闸**，关掉后 runtime 层**完全不压**。
       修前这层**无法关闭**（站点级开关如 Mahesvara 的 `"gzip": false` 管不到它）
       ⇒ 只能用 `{"gzip_min_bytes": 1073741824}`（1 GiB）抬阈值绕过（**语义借用**，可读性差）。
     · ⚠️ 压缩配置是**进程级**全局：同进程起两个 `px_serve`（不同 opts）会**互相覆盖** ⇒ 要两套配置请**分进程**。
     · ⚠️ **不影响** native `gzip_compress()`（用户显式压缩永远可用），也不影响 handler 返回的
       `{"gzip": true}`（M21，那层语义是「**handler 自己压过了**」，与之不同层）。
     · **有意不做**（覆盖边界）：`identity;q=0` / `*;q=0` 不回 **406 Not Acceptable**（nginx 同款取舍）；
       `Vary` 只在实际压缩时发。详见 `docs/HTTP_GZIP_NEGOTIATION.md`。

251. **方法面「逐位置 × 错类型 + 错 arity」口径（第 104 轮 · M226 · 缺陷 328–335）**：
     判据 = **三轨同码 · 同文 · 同 rc**（方法面此前从未做过清单级 / 全量度量 —— M190 只量过
     「实参个数」、M199 只量过「native **函数**面」）；全量 222 例 × 34 个方法。

     · **方法清单三轨必须一致**（从源码派生，不许手抄）：`str` 15 · `list` 9 · `dict` 10 · `result` 6。
       两处曾不对称、本轮已补齐：`str.to_upper`/`to_lower`（原先**只有编译轨**）、
       `dict.put`（原先**只有解释轨**）。
     · **别名**（互为同义词，报错文案一律用**规范名**）：
       `put` = `set` · `to_upper` = `upper` · `to_lower` = `lower` · `append` = `push`
       · `has` = `contains`（dict 面）。⇒ 调用 `.put(...)` 出错时说的是「方法 **set** …」。
     · **精确 arity**（M190 立、M226 补齐漏网）：多余实参一律 `R1005 方法 X 需要 N 个参数`，
       **不静默忽略**。修前 `[1,2].join("-", 1, 2)` / `[1,2].contains(2,1,2)` /
       `d.has("a", 1)` / `d.remove("a", 1)` / `d.get("a", 1, 2)` 都静默通过。
     · ⭐ **`[1,2].join()`（0 参）修前是 VM 轨 SIGSEGV**（rc=139 core）—— `px_method` 的
       join 分支**完全不查实参**，直接读 `args[0]` = 越界读。现在三轨同报
       `R1005 方法 join 需要 1 个参数`。
     · **缺参报缺参**：`R1005 方法 X 需要 N 个参数`（修前解释轨把「没给」说成
       `R1002 参数 1 需要 string` —— 指不到真因）。
     · ⚠️ **`d.remove(k)` 缺键 ⇒ `R1008 字典没有键 'k'`**（与 `d[k]` 同口径 · **响亮优于静默**）：
       修前**只有解释轨**报错，编译两轨静默返回 `null`（= 「以为删掉了、其实没有」）。
       要「有则删、无则不管」请显式写 `if d.has(k): d.remove(k)`。
     · 门 `examples/m226_method_surface/`（聚合驱动器 ⇒ **两次编译**覆盖全量 222 例；
       清单期望集**从源码派生** ⇄ `spec.tsv` 双向一致 ⇄ `UNPAIRED.tsv` 精确相等）。

252. **「同名两门」口径：同一个操作有两个门（第 105 轮 · M227 · 缺陷 336–341）**：

     `len(x)` 与 `x.len()` 是**同一个操作**。两门必须**同响亮、同结果**；R 码可以不同（各有其检查层）。
     全量清单 = 函数面 312 个全局名 ∩ 方法面 51 个方法名 = **12 个同名** ⇒ **10 个同义两门** + 2 个假朋友。

     | 名字 | 函数面 | 方法面 | 备注 |
     |---|---|---|---|
     | `len` | `len(x)` | `x.len()` | list / dict / str / tuple |
     | `contains` | `contains(x, v)` | `x.contains(v)` | str / list / **dict**（按**键**）/ **tuple** |
     | `starts_with` `ends_with` | `f(s, p)` | `s.f(p)` | str |
     | `split` | `split(s[, sep])` | `s.split(sep)` | str |
     | `join` | `join(分隔符, 序列)` | `序列.join(分隔符)` | ⚠️ **参数顺序相反**（list / tuple） |
     | `trim` `to_upper` `to_lower` `replace` | `f(s, …)` | `s.f(…)` | str |
     | `close` | `close(fd)` 关**文件描述符** | `ch.close()` 关 **chan/mutex/rwlock** | **假朋友** |
     | `remove` | `remove(path)` 删**文件** | `d.remove(k)` 删 **dict 键** | **假朋友** |

     **三条硬线**：① **响亮性一致**（`contains("abc", 7)` 修前函数面**静默 `false`**、方法面响亮 ⇒ 现两面同 `R1002`）；
     ② **合法输出一致**；③ **词条归属**（函数面调用不得拿到 `方法 X …` / `类型 X 没有方法 'Y'`）。

     **R 码允许不同（已登记）**：接收者位置 函数面 `R1002 …不支持类型 int` ⇄ 方法面 `R1007 类型 int 没有方法 'len'`；
     错 arity 函数面 `R1002 X 需要 N 个参数` ⇄ 方法面 `R1005 方法 X 需要 N 个参数`。**别把它们「统一」掉**。

     ⚠️ **`str.join` 刻意不存在**：`"-".join("abc")` 若按方法面语义会得 `-`（接收者是序列），
     而 Python 得 `a-b-c` ⇒ **静默不同**。函数面 `join("-","abc")` 与 Python 一致（分隔符在前）。
     `list` / `tuple` 的 `join` 两门都有（无方向歧义）。

     ⚠️ **`({"a":1}).len(1, 2)`**（多余实参）修前**静默返回 1** —— 三轨**都**静默 ⇒ 三轨对拍门看不见。
     判据见 `examples/m227_two_faces/`（197 例 × 两面 × 三轨 = 1182 次）。

253. **成员运算 `in` / `not in` —— 同一个操作的**第三个门**（第 106 轮 · M228）**：

     ```puxian
     print(2 in [1, 2, 3])          # true
     print(9 not in [1, 2, 3])      # true
     print("bc" in "abcd")          # true（子串）
     print("a" in {"a": 1})         # true（字典按**键**）
     print(3 in (1, 2, 3))          # true
     ```

     · **修前这两种写法在表达式位置根本不存在**（`E2001 意外的 token: in`）——
       `in` 此前只出现在 `for x in y` 的**语句位置**；「x 是 y 的成员吗」只能写
       `contains(y, x)` 或 `y.contains(x)`。⇒ 这是**能力缺口**（同 M202 的 base32/hmac_sha1）。
     · **三个门，同一个操作**：`x in y` ⇄ `contains(y, x)` ⇄ `y.contains(x)`。
       支持集合完全一致：`str`（子串 · **字节**语义）· `list` · `tuple` · `dict`（按键）。
       `str`/`dict` 作集合时**左操作数必须是 `string`**（`1 in "abc"` 响亮）。
     · 字节语义的后果：`"。" in "中文测试"` = **`false`**（三字节标点不是子串）；
       `"" in "abcd"` = `true`。
     · **措辞归运算符门**（M227 纪律 H3）：`in 运算符左操作数需要 string，实际是 int` /
       `in 运算符右操作数不支持类型 int`；写 `not in` 就说 **`not in 运算符…`**
       （不是笼统说「in」）。
     · **单份判定核心**：三个门此前**各写一遍扫描**（`bi_contains` + `px_method` 四处 +
       解释轨两套）⇒ 收口为 `runtime.c` 的 `px_membership_probe`。
     · `1 == 1.0` 为真、`2.0 in [1, 2, 3]` = `true`；但 `true == 1` 为 **假**
       ⇒ `true in [1, 2]` = `false`。
     · 判据：`examples/m228_membership/`（**81 例 × 4 门 × 3 轨 = 972 次执行**，
       与 Python 独立真值一致 · 负控 3 道各自独立判红）。

254. **方法面的「精确 arity」按**接收者**全覆盖（第 107 轮 · M229 · 缺陷 343/344）**：

     · `Ok(7).ok(1)` / `Ok(7).err(1)` 修前**静默**（返回 `7` / `null`）——
       `ok`/`err` 是完全不查 arity 的两个（同接收者的 `is_ok`/`is_err`/`unwrap`/`unwrap_err`
       四个都拦）。**修后一律响亮** `R1005: 方法 ok 不接受参数`。
     · 方法面 `R1005` 文案统一为 **`方法 <名> …`**（`pop` / `is_ok` / `is_err` /
       `unwrap` / `unwrap_err` 已补前缀）。

256. **运算符 × 逐类型组合的口径（第 109 轮 · M231 · 缺陷 346）**：

     `(运算符 × 左类型 × 右类型)` 全量矩阵（21 运算符 × 14 类型对 + 3 一元 × 7 类型 = **315 例 × 3 轨**）。

     ⭐ **`str` 与 `int` 的类型对：只有 `*` 是合法的**（字符串重复：`"ab" * 3` ⇒ `ababab`）。
     · `"s" + 1` ⇒ `R1002: 无法相加: string + int`
     · `"s" - 1` ⇒ `R1002: 无法相减: string - int`（其余 `- / // % **` 同形）
     · `"s" & 1` ⇒ `R1002: 按位与 需要整数，实际是 string`（`& | ^ << >> >>>` 同形）
     ⚠️ **修前解释轨把这 11 个运算符全部静默当成 `*`**（`"abc" - 3` ⇒ `ababab`，
       `"a" - 1000000` ⇒ 1 MB 串）—— 只有编译轨会响亮报错。

     **各族的响亮性口径**（一句话版）：
     · `==` / `!=`：**任意**类型对都给值（跨类型 = 不相等）
     · `<` `<=` `>` `>=`：同类型或数值混合才给值；跨类型响亮
       （⚠️ `list`/`dict`/`bool`/`null` 的**同类型**序比较静默给 `false`）
     · `in` / `not in`：仅 `(str, str)`、`(list, list)` 给值
     · `& | ^ << >> >>>`：**仅 `int × int`**
     · `+ - * / // % **`：数值混合给值 + `str+str` / `list+list` / **`str*int`**
     · 一元：`-` 仅数值 · `~` 仅 `int` · `not` 对**任意类型**给真值性

     **优先级**（`docs/spec.md` §4 已重排为「一个序号 = 一个优先级」）：
     位运算**比比较更紧**（`3 == 3 & 1` ⇒ `false`，同 Python 不同 C）；
     `-2 ** 2` ⇒ `4`（一元比幂紧，Python 是 `-4`）；`not a == b` ⇒ `(not a) == b`。
255. **索引 / 切片族的口径（第 108 轮 · M230 · 缺陷 345）**：

     · **负索引越界的消息报「归一化后的位置」而不是你写的值** —— 修前 `[10,20,30][-4]` 说
       `R1003: 索引越界: -1 (len=3)` · `l[-5] = 9` 说 `-2` · `"abc"[-4]` 说 `-1`。
       修后一律报**用户输入的原值**（`索引越界: -4 (len=3)`），与正索引越界同形。
     · ⚠️ 这条**三轨一致地错** ⇒ 任何「三轨对拍」门按定义看不见，只有**期望值判据**能看见
       （与 M215 缺陷 305、M226 缺陷 329、M227 缺陷 336、M229 缺陷 343 同族）。
     · ⚠️ **修复面是三个文件**：`runtime/runtime.c`（8 处）· `runtime/vm.c`（**2 处 `LIST[INT]`
       快路径**）· `selfhost/ival.px`（1 处）。只修 `runtime.c` ⇒ **VM 轨单独报错值**。
       ⇒ 改「一条语义」时要 grep **整个 `runtime/`**，不能只 grep `runtime.c`。
     · 面的口径（`examples/m230_index_slice/MODEL.tsv` · 39 条 · 双向核对）：
       `list` / `tuple` / `string` 索引 ⇒ **int**（负索引从尾 · 越界 `R1003`）·
       `dict` 索引 ⇒ **string 键**（缺键 `R1008` · 非字符串键 `R1002 字典索引键必须是字符串`）·
       `list` / `dict` **可写**（`x[i] = v`）· `tuple` / `string` **不可写**
       （`R1002 此类型不支持索引赋值: <t>`）· `dict` **不可切片**（`R1002 此类型不支持切片: dict`）·
       切片支持 `[a:b]` / `[::step]` / 负索引 / 越界（**不报错**，按空或截断，与 Python 一致）。
     · `len("中文")` = **2**（rune 语义，与索引一致）· `len(bytes("中文"))` = `6`（字节）。
     · 判据：`examples/m230_index_slice/`（**56 例 × 3 轨 = 168 次执行** · 跨轨 0 · 期望 0 ·
       `MODEL.tsv` 双向 · 负控 3 道各自独立判红）。
     · **有意保留的例外**：`list.index` / `mutex.with` / `rwlock.with_read` /
       `rwlock.with_write` 用 `类型.方法 …`（刻意点名类型；后三个属 MINI_SUBSET 设计件）。
     · `unwrap` / `unwrap_err` 的**值错误**（`R1004: unwrap 失败: Err(...)`）**不带**「方法」前缀
       —— 值错误族（如 `R1008 字典没有键`）本就如此。
     · 判据：`examples/m229_result_tuple/`（35 例 × 3 轨 = 105 次 · 负控 A 8 项 / B 4 项）。
     · ⚠️ **门锚点哨兵**（本仓新守卫 `selfhost/check_gate_anchors.py`）：改了
       `runtime/selfhost` 的源码后，**旧门里嵌的补丁锚点**可能整体失效
       （`assert s.count(anchor)==1` 失败 ⇒ 门报红但**指不到真因**）。这条纪律已**复发 6 次**
       （M161/M164/M178+M227/M228 连带 M227/M229 连带 M190）。哨兵判据：门文件里
       `assert s.count(x)==1` 的锚点 blob 必须在 `runtime|selfhost|tools|stdlib` 里**仍能找到**。
257. **真值性表 —— 语言的**最公共判据**（第 110 轮 · M232 · 缺陷 347）**：

     · `if` / `while` / `not` / `and` / `or` / `bool()` / `??` **全都建在同一个原语上**：
       「这个值算真还是算假」。一处错 ⇒ 所有这些门**同时错**。
     · **定稿口径一条规则：「空」即假** ——
       容器族（`string` / `bytes` / `list` / `dict` / `tuple`）按**长度**；
       标量（`int` / `float` / `bool`）按**零值**；`null` 恒假；**其余恒真**。
       即：`0` · `0.0` · `false` · `null` · `""` · `bytes("")` · `[]` · `{}` · `()` 为**假**，
       `function` / `native` / `struct` / `enum` / `result` 等**不透明值恒真**。
     · ⚠️ **修前这是三轨分叉（缺陷 347）**：`bytes("")` 解释轨判**真**（`i_truthy` 缺 `bytes`
       分支 ⇒ 落到末尾兜底 `return true`）、编译两轨判**假**；`()` 反之（`px_is_truthy`
       缺 `PX_TUPLE` ⇒ 落到 `default: return true`）。
       派生后果实测 4 条：`bytes("") and X` 解释轨**求值**右侧 / 编译轨**不求值**，`() and X` 反之，
       `or` 对称。⚠️ 真值性错 ⇒ **短路性也跟着错**（不只是「值不对」）。
     · **形状归类**：「**一条公共路径漏一个分支**」—— M231 缺陷 346（`i_bin_numeric` 的
       `string × int` 重复分支漏了 `op == "Mul"` 限定）是**同族第一次**，本条是第二次。
     · 修法：`selfhost/ival.px` 的 `i_truthy` 补 `bytes` 分支 ·
       `runtime/runtime.c` 的 `px_is_truthy` 补 `PX_TUPLE` 分支
       （`runtime/vm.c` 的 `vm_truthy` 快路径**回落**到 `px_is_truthy`，**无需改**）。
     · `and` / `or` **返回操作数**（不是布尔）：`0 or 2` ⇒ `2`、`1 and 2` ⇒ `2`；
       `not x` **恒返回布尔**；`a ?? b` 的判据是 **null**（不是真值）：
       `0 ?? 1` ⇒ `0`、`"" ?? 1` ⇒ `""`、`false ?? 1` ⇒ `false`、`null ?? 1` ⇒ `1`。
     · **短路性可直接观测**（副作用日志）：`0 and f()` **不调用** `f()`；`1 or f()` **不调用**。
     · 判据：`examples/m232_truthiness/`（**46 例** = 真值性 23 × 5 个观察点 + 短路族 20 + 管道 3 ·
       三轨逐字节一致 · `MODEL.tsv` **逐轨**双向 · **源码派生**「两份实现的专门分支集必须逐个相等」
       —— 不跑就判 · 负控 A/B/C 各自独立判红）。
     · ⚠️ **负控 B 第一次「构造出」本仓那条立论**：让两处实现都恒真 ⇒ **三轨一致地错**
       ⇒ 「三轨对拍」层**按定义看不见**，只有**逐轨 MODEL** 与**期望值层**能独立判红。
       本仓历史（M215/226/227/229/230）**都是自然撞上**这一条，本轮是**主动构造**的判据化。
     · ⚠️ **边界**：`chan` / `mutex` / `rwlock` / `generator` 的真值性**解释轨不可达**
       （Mini 子集排除）⇒ 不覆盖；日后解释轨补支持需回来扩面。
258. **「任意值 ⇒ 其 `str()` 形态」的兜底渲染器 —— 文本语义接口的**唯一真相**（第 111 轮 · M233 · 缺陷 348/349/350/351）**：

     · `docs/ERROR_CODES.md` §6.5 的**文本语义豁免**（`sha256` / `base64_encode` / `regex_match` /
       `ord` / `dns_lookup` … 对任意实参**宽容**，语义是取「其 `str()` 形态」）**这一侧**，
       修前从来没有被清单级度量过 —— 而它恰恰是 `val_cstr` / `bdata` / `blen` **三处兜底**的职责。
     · ⚠️ **修前这三处都写 `snprintf("%s", fmt_num(v))`**，而 **`fmt_num` 只对 `int`/`float` 正确**
       （读 `v.as.i` / `v.as.f`）⇒ 其余类型读的是 **union 的位模式**：
       · `true` ⇒ 读成 double `5e-324` ⇒ `sha256(true)` 算的是字符串 `"5e-324"`（**静默错值**）；
       · `[1]` / `{}` / `()` / `Ok(1)` / 结构体 / 枚举 / 函数 ⇒ 读的是 **`as.obj` 堆指针位**
         ⇒ ① **非确定**（同一二进制同一输入连跑得不同结果）② **把堆地址位当文本吐出去**
         （`base64_encode([1])` 的 base64 里就是 ASLR 位）；
       · 叠加 `g_tmp_ring` 每槽仅 64 字节 ⇒ 长渲染**静默截断**。
     · **定稿口径**：**「任意值 ⇒ 其 `str()` 形态」= 通用渲染 `px_fmt_value_n`，且必须确定。**
       实现 = 唯一入口 **`px_cstr_any(v, out_len)`**：
       `str`/`bytes` ⇒ **对象自身缓冲**（原始字节语义，不占槽）·
       `null`/`bool`/`int`/`float` ⇒ **零分配快路径** ·
       其余全部 ⇒ **堆 + TLS 指针环（8 槽）**。
       `val_cstr` / `bdata` / `blen` **一律**走它。
     · 同族不对称一并收口：修前 **`bdata` 处理了 `bytes` 而 `val_cstr` 没有**
       ⇒ `ord(bytes("ab"))` 解释轨 `97` ⇄ 编译轨 `54`；`blen` 修前是 `strlen(bdata(v))`
       —— **二次渲染**（两次取的是不同槽）⇒ 改为按**显式长度**返回。
     · ⚠️ **缺陷 351（同批探针照出）**：**解释轨的「标记字典」表示泄漏** —— 解释轨把
       `struct`/`enum`/`function`/`native`/`type`/`generator` 表示为带标记的 dict
       （`__struct__` / `__enum__` / `__ufn__` / …），宿主 native 的通用渲染把它当**普通字典**
       ⇒ 渲染成 `{__enum__: E1.A, payload: null, variant: A}`；对函数更糟 —— **把整个闭包
       （含全部内置名与函数体 AST）渲出十几 KB**。而编译两轨是 `E1.A` / `<fn userfn>` ⇒ 三轨分叉。
       修法：`ibuiltin.px` 新增 `i_cstr_arg(v)`，把六类标记值规范化为 `i_to_str(v)`，
       **只**用在 §6.5 文本语义接口的调用点（5 处）。
       ⚠️ **只对文本语义**做：`json_stringify(dict)` / `len(struct)` 等**数据语义**接口必须拿原值。
     · **判据**：`examples/m233_text_cstr/`（**125 例** = 5 接口 × 25 实参 ·
       三轨一致 · **对齐**「`f(x)` ⇄ `f(str(x))`」（独立真值）· **确定性**（同二进制 + **不同进程布局**
       两遍逐字节一致 —— **UB 的指纹判据**）· 负控 A/B/C 各自独立判红）。
     · ⚠️ **`bytes` 实参不参与对齐**：走对象自身缓冲 ⇒ `f(bytes) ≠ f(str(bytes))` 是**设计**。
     · **边界**：二元接口（`hmac_sha256` / `regex_match` / `regex_replace` / `pbkdf2_sha256`）
       与 `xxhash`（不在显式分派表里）**未纳面** → 下一轮。
259. **类型名必须「与表示无关」—— `px_type_name` 认识解释轨的标记字典（第 112 轮 · M234 · 缺陷 352）**：

     · 解释轨把 `struct` / `enum` / `function` / `native` / `type` / `generator` 表示为**带标记的 dict**
       （`__struct__` / `__enum__` / `__ufn__` / `__builtin__` / `__typeref__` / `__gen__`）。
       解释轨自己的 `i_type_name` **认识**它们；而 C 侧的 `px_type_name` **只看 `v.type`**
       ⇒ 一律报 **`dict`**。
     · ⚠️ 实测（`bytes` 族 × 逐类型面，**18 例分叉**）：
       `bytes_len(E1.A)` → 解释轨「实际是 **dict**」⇄ 编译两轨「实际是 **enum**」
       ⇒ ① **三轨分叉** ② 违反「**错误必须指到真因**」—— 用户手里**根本没有 dict**。
     · **口径**：「类型名」是**同一个语义的两份实现** ⇒ **必须给出同一个名字**（M232 的判据）。
       修法：`px_type_name` 在 `v.type == PX_DICT` 时**逐条**检查那六个标记键，
       **与 `i_type_name` 的顺序逐条对齐**。
       ⚠️ **只影响命名**：C 轨的 dict 永不带这些标记 ⇒ 对本轨零影响。
     · ⚠️ **为什么不在解释轨里重写守卫**：那会让**同一条规则出现在两个地方**
       —— **正是 M185 明确删除过的**「两处写同一规则 = 结构性分叉隐患」；
       接到 `px_type_name` 上则**一次覆盖所有 native 的错误文案**（代价小、收益全局）。
       ⚠️ 但它**确实**是有意的耦合（理想是「命名与表示无关」）—— 已登记。
     · **同族**：`ibuiltin.px` 的 `bytes_base64` / `bytes_concat` 转发**未做标记值规范化**
       ⇒ 解释轨把标记字典**渲染后**再 base64/拼接 ⇄ 编译两轨用 `E1.A` ⇒ 6 例分叉。
       修法：这两个调用点用 `i_cstr_arg`（M233 建立的「文本语义接口先规范化」）。
     · **面**：`examples/m234_bytes_family/`（**209 例** = `bytes` 族 × 逐类型实参）。
       为什么挑 `bytes`：M230 的**覆盖边界**明登记过「**`bytes` 的 `b[i]` 未覆盖**」；
       且 M233 统一「文本语义」侧之后，`bytes` 是**唯一**既「有专门数据语义」又「曾登记为未覆盖」的面。
       判据三层：三轨一致 · `MODEL.tsv` 双向 · **确定性**（不同进程布局两遍逐字节一致）。
     · **边界**：二元接口取**逐位置**形态（非全叉积 —— 1352 例在解释轨需 68 分钟/轨）；
       `bytes_get`/`bytes_set` 的**下标**面已在 M189 覆盖；fd 语义接口不在面内。
### M235（第 113 轮）· **WebSocket 连接的生命周期与握手元信息**

- ⚠️ **同一 conn 的「关闭」与「并发读/写」原来会 UAF**（缺陷 353 · 已修）：
  `px_conn_close()` 会 `mbedtls_ssl_free() + free(c->ssl)`，而 `px_conn_read/write`
  只在**入口**查 `c->closed` ⇒ 另一线程 close 后本线程仍用**已释放的 ssl 上下文**
  ⇒ SIGSEGV（崩在 `mbedtls_debug_print_msg` 读 `ssl->conf`）。
  修法 = **引用计数 + 延迟释放**：`acquire/release` 包裹读写，`close` 只标记 +
  `shutdown(fd, SHUT_RD)` 唤醒阻塞者；**确有使用者在读**时才把释放推后到它退出
  （无人并发的路径释放时机与修前一致，不引入延迟/泄漏）。
- 📌 **并发边界（必读）**：本仓 mbedTLS 3.6.2 预编译库**未编线程支持**
  （`MBEDTLS_THREADING_C` 关 ⇒ **库内无锁**，M101 已记）。
  - ✅ 一条线程读 + 另一条线程**关闭**同一连接 —— **安全**（M235 起）
  - ⚠️ 一条线程读 + 另一条线程**写**同一连接（都不关闭）—— **仍是 data race**
    （「双向中转用两条 `spawn` 泵」正是这个形态；实测通常能跑，但**不是保证**）
  - ✅ 两条线程操作**不同**连接 —— 安全
  - **推荐写法**：单执行流 + 超时轮询 `ws_recv(conn, timeout_ms)`（无数据返回 `null`，
    连接仍可用）⇒ 完全避开并发。详见 `docs/WS_CONN_LIFECYCLE.md`。
- ✨ **握手元信息三个新 API**（修前握手头读完即丢 ⇒ 多节点路由/限流做不了）：

  | API | 返回 | 语义 |
  |---|---|---|
  | `ws_conn_path(conn)` | `str` | 握手请求行的 path（如 `/agent/cx-node-7`）；无则 `""` |
  | `ws_conn_peer(conn)` | `str` | 对端 `"ip:port"`（AF_INET/AF_INET6）；无则 `""` |
  | `ws_conn_header(conn, name)` | `str \| null` | **握手那一刻**的请求头，大小写不敏感；未命中 `null` |

  连接不存在/信息缺失 ⇒ 空串或 `null`，**不抛错**（与 `ws_send`/`ws_recv` 口径一致）。
  绑定的是**握手时**的信息（连接建立后客户端再发的帧不在此列）。

260. **字段访问 / 构造 / 变体族 —— 最基础的访问语法从来没有被度量过（第 115 轮 · M237 · 缺陷 364/365/366/367/368/369/370/371）**：

    **修前**（三轨实测）组 A 42 例 **30 OK / 12 FORK**、组 B 8 例**无一例三轨同命**：

    ```python
    Color("Red")        # C 轨 SIGSEGV（把 string 对象当 enum 实例读）· 解释轨 R1004 · VM 轨 Color.Red
    Point(1)            # C 轨**生成非法 C**（诊断文本被当表达式）· 解释轨静默构造 · VM 轨 R2001
    Color("Nope")       # VM/C 轨**静默造出假枚举值** · 解释轨 R1008
    Color.Nope          # C 轨静默造假值 · VM 轨 R1001 未定义变量 'Color' · 解释轨 R1008
    d.a = 99            # 解释轨 OK · 编译两轨 R1002（读支持、写不支持）
    ```

    **定稿（三轨同码同文）**：

    | 写法 | 结果 |
    |---|---|
    | `Point(1, 2)` | `<struct Point>`（arity **必须恰等**） |
    | `Point(1)` / `Point(1,2,3)` | `R2001: 结构体 Point 需要 2 个字段，给出 N` |
    | `Color.Red` | `Color.Red` ✅ |
    | `Color("Red")` / `Color(Red)` | `Color.Red`（**按变体名构造**） |
    | `Color("Nope")` / `Color(Nope)` / `Color.Nope` | `R1008: 枚举 Color 没有变体 'Nope'` |
    | `Color()` / `Color("a","b")` | `R1005: 枚举 Color 构造需要 1 个变体名，给出 N` |
    | `p.x` / `p.nope` | 值 / `R1008: 结构体没有字段 'nope'` |
    | `d.a` / `d.a = 9` / `d.b = 7` | **读写都支持**（字段名即键名，新增键同 `d["b"]=7`） |
    | `Color.Red.x` | `R1007: 枚举值 Color.Red 没有字段 'x'`（**值级**） |
    | `(7).x = 1` | `R1002: 类型 int 不支持字段赋值: 'x'` |

    ✅ **data enum：已可用**（M367-S1 语法 → M372/S3 载荷值 → M373 复合载荷 → M374 具名解构）：
    `enum Shape:` + `Circle(radius: float)`，构造 `Shape.Circle(1.5)`、解构 `case Shape.Circle(r)`、
    具名解构 `case Shape.Rect(h: hh, w: ww)`（乱序可用，与构造侧同一份 argmap_fields），
    载荷可为标量 / 数组 / 嵌套 enum，参与相等、顺序与 `sorted()`，打印 `Shape.Circle({0: 2.0})`。
    门 = `examples/m372_data_enum` + `examples/m373_data_enum_nested` + `examples/m374_data_enum_named`，
    口径见 `spec.md` §3.8。
    ⚠️ 三条限制：① 类型标注**不参与**构造校验（`Shape.Circle("abc")` 三轨静默接受）·
    ② **list/dict 字面量不能作模式**（`case [1,2]:` 报 `E2001`；tuple 可以）·
    ③ 具名解构**必须写类型名**（`case Circle(radius: r)` 报 `R2001 需要写出枚举类型名`）。

    📌 三条实现纪律（改发射器时通用）：
    1. **诊断文本绝不能 `return` 给「返回 C 表达式文本」的函数** —— 那会生成非法 C；
       一律走 `cg_err_expr(msg)` = `(px_error("…"), px_null())`（表达式位置的运行期报错）。
    2. **编译期已判定的错误也要「运行期化」**（VM 轨新 `PXOP_RAISE`）—— 否则三轨在**阶段**上分叉
       （VM 编译期失败 ⇄ 解释/C 运行期报错）。
    3. 解释轨拦「按名构造」**必须在 args 求值之前**（`Color(Red)` 的 `Red` 不是变量）。
261. **`match` / `case` 模式族 —— 唯一有三个独立实现的构造（第 116 轮 · M239 · 缺陷 382–392）**：
    `match` 同时有解释轨（真模式匹配）· C 轨（条件生成器）· VM 轨（字节码展开）三个实现，
    且三者**各自缺不同的一半** ⇒ 任意两轨之间都分叉，**必须三轨同时量**。
    **口径**（三轨一条真相）：
    - `case P if C:` —— guard 只在 **P 命中后**求值，按真值性判定，**最多一次**，**副作用发生**；
    - `case x:` / `case (a, b):` —— 绑定**作用域 = 该 arm**（guard + body），**遮蔽**外层同名；
    - `(p1, …, pn)` —— subject 是 tuple 或 list 且长度**恰等**，逐元素递归；**长度不等 = 不匹配**；
    - `case V(...)` 对**无载荷**变体 ⇒ **永不匹配**（data enum 未支持，见事实 260 / 缺陷 364）；
    - **全不匹配（含 guard 全假）⇒ R1003 响亮**：`match 未匹配任何分支（非穷尽）：<str(subject)>`
      —— **绝不静默返回 subject 值**（修前 C/VM 就是那样，`let r = match 9: case 1: "one"` ⇒ `r = 9`）；
    - arm 体内的 `return` / `break` / `continue` **正常传播**（解释轨修前 `return` 被吞成值、`break` 报 `R1005`）。
    **parse 层限制**：`case -1:` ⇒ `E2001 无效的模式: -`；`case 1 + 2:` ⇒ 「期望 ':'」；
    多行 `match` **不能**直接作函数实参或括号内表达式 ⇒ 写成「先 `let` 绑定、再使用」。
    **不是缺陷但要知道**：`match` 无常量折叠、无编译器穷尽性分析 —— 穷尽性是**运行期**判据。


262. **门的「单一注册源」—— 全量门的清单在哪、怎么只跑一部分（第 120 轮 · M243 · 缺陷 409–411）**：
    **三个路径**（改名不断链）：
    - **清单** = `selfhost/gates.registry.sh` —— **唯一权威名单**（156 门 · `step` / `run` 行）；
    - **运行器** = `selfhost/run_gates.sh` —— 只管**机制**（PID 锁 / 进出脏树检查 / 逐门
      `timeout -k 20` / 逐门计时 TSV / 汇总 / devbuild 台账）；
    - **旧名** = `selfhost/m116_gates.sh` —— **兼容转发**（25 行，`exec` 到运行器）。
      ⚠️ 名字停在**建它那一轮**（M116 首次集中时 54 行 / 10 门；如今 991 行 → 156 门）——
      留着是因为 README/spec/速查表/打包脚本等约 91 处引用它。
    **常用参数**：
    ```
    ./selfhost/run_gates.sh                    # 全量（发布档 · ~90–155 分钟）
    ./selfhost/run_gates.sh --only m242,m235    # 只跑指定门（**迭代档** —— 改完立刻验回归）
    ./selfhost/run_gates.sh --skip m227         # 排除
    ./selfhost/run_gates.sh --list              # 只列门名（供一致性校验）
    ./selfhost/run_gates.sh --fail-fast         # 首败即停（写错了不必等满全程）
    ./selfhost/run_gates.sh --allow-dirty       # 接受脏树（危险，仅排障）
    ```
    ⚠️ 过滤发生在 `run()` 里 ⇒ **清单仍是纯 bash 片段**（刻意不引入自定义数据格式：
    零解析、零格式转换 ⇒ 迁移可用 `--list` 与旧脚本**逐字节对拍**）。
    ⚠️ 环境变量 `GATE_ONLY` / `GATE_SKIP` / `GATE_FAIL_FAST` / `GATE_REGISTRY` 与同名参数等价。
    **一致性守卫**：`selfhost/check_gate_registry.sh` —— 清单 ⇄ `ci.yml` **双向**
    （漏注册 / 反向缺口 / 例外过期 / 例外缺理由 ⇒ 判红），两侧都从源码派生 + 规模锚点。
    ⚠️ **纪律**：「改了哪个调用点/门 ⇒ 必须确认它在**两侧**都注册」——
    M235 缺陷 355（native 名册同步了、门忘了注册 ⇒ 用户可见面回归）就是这条的代价。

263. **证书「热加载（重注册）」与并发 TLS 握手的竞态 —— 「跨锁外泄」的第二种形态（第 122 轮 · M245 · 缺陷 414–415）**：
    **一句话**：`tls_server(cert, key[, hostname])` 可以在服务期间**再次调用**（= 热加载）。
    它现在与「任何一步 TLS 握手」互斥；**修前不是** ⇒ `free` + 重新 `parse` 证书/私钥的窗口
    会被并发握手读到 ⇒ UAF（TLS1.3 服务端 `ssl_tls13_write_certificate_verify_body` 签名崩）。
    **两种「跨锁外泄」形态**（别只看地址）：
    - **地址失效**：`g_conns`/`g_pend`/`g_pxpend` 是 `xrealloc` 增长的 fd 索引表 ⇒ 搬家时旧块被
      munmap ⇒ 跨锁持有元素指针 = 读 SEGV / 写静默堆破坏（**M242** 缺陷 403–408 · **M240** 399）；
    - **内容失效**：`g_sni_certs[slot].cert/key`、`g_srv_cert/g_srv_key` 是**静态数组元素**
      ⇒ **地址永远有效**，但 `mbedtls_x509_crt_free` + 重新 `parse` 之间**内部指针悬垂**
      ⇒ 落在窗口里的握手步就是在读已释放内存（**M245** 缺陷 414）。
    **锁契约**：`g_srv_hs_mu`（全局握手串行锁：任一时刻只有一个线程进 mbedtls）·
    `g_srv_tls_mu`（证书表读/写）。全仓取 `tls_mu` 的**三个点**（`px_sni_cb` / 配置阶段 /
    `bi_tls_server`）必须**都在 hs_mu 之下** ⇒ 无反向序。注册期间握手**排队**是**有意**的
    （对象地址稳定 ⇒ 只需排除「free↔parse」被读；正确调用方只在证书**内容真变**时注册）。
    **测试钩子** `PX_TLS_RELOAD_GAP_MS`（默认不设 = 完全无感）：在 free→parse 之间插 `nanosleep`
    —— 竞态「修好了」与「这次没复现」一次运行分不出来，必须把窗口放大成**必然**才判得出。
    **判据取「客户端成功率」而不是「崩不崩」**：竞态的直接后果是握手读到被 free/清零的
    cert/key ⇒ **握手失败**，「崩」只是其中一种可能 ⇒ 门判**成功率 100% + 服务端存活**。
    ⚠️ **必须用 EC(P-256) 复现**：M101 只对 RSA 做 per-连接 clone ⇒ RSA 连接的私钥是独立副本，
    注册释放全局对象**打不到它**；EC 走「共享只读」，而那条路的**前提**（M245 才写清）是
    「注册也持同一把锁」。⇒ 将来若去掉 hs_mu（换开 `MBEDTLS_THREADING_C` 的 mbedtls），
    **EC 也必须 per-连接 clone**。
    细节见 `docs/TLS_CERT_RELOAD.md`。

264. **索引型 native 的越界判据 —— 「三轨一致地错」的又一种（第 127 轮 · M250 · 缺陷 433）**：
     **一句话**：`f32_at` / `i64_at` 的界判据写成 `i = (int)args[1].as.i; … (size_t)(i * 4 + 4) > len`
     ⇒ **两处 UB**（构建无 `-fwrapv`）：① `(int)` **截断**（`2^32` ⇒ 静默当 0 号元素，**三轨一致**）；
     ② `i * 4 + 4` 在 **int32** 里**溢出**（`2^30-1` ⇒ `-4 + 4 == 0` ⇒ **判据放行** ⇒
     memcpy 读缓冲**之前**的 4 字节，解释轨回读**堆垃圾且每次运行都不同**）。
     **定稿口径**：合法域 `i ∈ [0, len / elem_bytes)`（与 `f32_count` / `i64_count` **同一把尺**）；
     判据**全程 int64** 且**不把用户下标拿去乘**；越界走本族 **Result 通道**
     （`Err("f32_at: 下标越界")`），**不改 `R1003` abort**。
     ⭐ **反向判据**：合法域上界 `count-1` 必须**仍能取到值** —— 只证「越界被拒」不够，
     **一律拒绝**同样能让边界面变绿。
     **判别力提醒**：`onnx_*` / `f32_*` / `i64_*` 族**三轨共用同一份 C 实现**（解释轨 `ibuiltin.px`
     只是转发）⇒「三轨对拍」对这一族**按定义弱**；真正的牙是**边界面 + 独立真值 + 确定性**
     （M233 的「两遍逐字节一致」正是越界读的指纹）。判据见 §6.14 · 门 `examples/m250_onnx_tensor/`。
     **同轮**：`selfhost/check_native_coverage.py` —— native **覆盖面台账**（392 个里哪些从未被
     任何普贤语料触碰）。⚠️ 它**只扫 `.px`**：门脚本是**装置**不是语料，计进来会**自我污染**
     （首跑实测：门里用文字列了未覆盖名字 ⇒ 立刻被判「已覆盖」）。
     ⇒ 约定：**语料运行期生成时，必须另提交一份 `.px` 冒烟**。
265. **「能力存在、但从没被证明可用」的 10 个 native —— 覆盖面台账逼出来的两个静默错值（第 130 轮 · M253 · 缺陷 444/445/446）**：
     **一句话**：M250 建的覆盖面台账把 392 个 native 逐条过了一遍，留下 19 条「从未被任何普贤语料触碰过」，
     其中 **10 条是真·用户面 API**（`[B 类·欠账]`）；本轮给它们补上门 —— **当场照出两个产品缺陷**。
     · **缺陷 444（AES-GCM 空明文）**：**GCM 的密文长度域是 `[0, ∞)`** —— 空明文 ⇒ 恰好 **16 字节**（纯 tag）。
       修前判据 `ctlen < 17`（把「至少 1 字节密文」当成不变量）⇒ `aes_gcm_decrypt[_bytes]` **拒解**
       自己刚加密的 16 字节（**往返不闭合**），且与 Go `aead.Seal(nonce, nonce, []byte{}, nil)` **不互通**。
       定稿：**下界 16**（`< 16 ⇒ null`；`== 16 ⇒ 空串 / 空 bytes`）。
       ⚠️ **CBC 族不要照抄**：`aes_encrypt_bytes`/`aes_decrypt_bytes` 恒有 PKCS7 padding ⇒ 密文**至少 16 字节**，
       `ctlen == 0 || ctlen % 16 != 0` 判据**不变**。
     · **缺陷 445（errno 截断）**：`go_errno_string` 的 `(int)px_arg_int(...)` ⇒ `2^32+1` 截成 1
       ⇒ 回「operation not permitted」（**用户从未问过**的 errno）；`2^31` ⇒ 回 `errno -2147483648`；
       `2^32` / `2^62` ⇒ 回 `errno 0`。定稿：**全链路 `int64_t` + `%lld`**；
       同规则的**第二处实现** `px_go_errno_into`（TCP `*_ex` 的 errno 文案）**一并统一**（M230 的教训）。
     · **缺陷 446（文档）**：速查表把 `aes_encrypt` 的参数序写作 `(key, iv, data)` ——
       **实现与错误消息都是 `(data, key, iv)`**（bytes 版亦同）。实测钉死：
       `aes_encrypt("A","0123456789abcdef","abcdefghijklmnop")` = `3d2563c01803626cc2da598bb7a558f9`
       （与 Go `crypto/aes` + `cipher.NewCBCEncrypter`（PKCS7）**逐字节一致**）。
     **判别力提醒**：这 10 个 API **三轨共用同一份 C 实现** ⇒「三轨对拍」**按定义看不见**这两个缺陷
     （本仓第 **5** 次撞到同一形状：M215 缺陷 305 · M226 缺陷 329 · M230 缺陷 345 · M250 缺陷 433）。
     真正的牙是**期望值层** —— 真值由 **Go 标准库**独立算出（AES 向量 + errno 全表 `0..140` + 越界 + 大值），
     与实现（C + mbedtls）**跨语言、零代码共享**。
     ⭐ 负控设计：**撤回修复后「三轨层必须仍然绿」** —— 这是「**期望值层不可省**」的**当场实证**
     （不是引用历史，是这一轮自己构造出来的）。
     ⚠️ 覆盖面台账**只扫 `.px`**（门脚本是**装置**不是语料）；语料若运行期生成，**必须另提交一份 `.px` 冒烟**。
     判据见 §6.21 · 门 `examples/m253_bcorpus/`（87 例 × 3 轨 · 期望值 55 · 边界面 32 · 负控 A/B/C · 覆盖边界 6 条）。
266. **WS 握手之后「第一帧收不到」不是对端没发 —— 是**握手残余字节曾被丢弃**（第 166 轮 · M288 · 缺陷 501）**：
     **一句话**：读头的函数找到 `\r\n\r\n` 后把**同一次读入**的其余字节整块丢掉。
     而 RFC 6455 允许两种「同段到达」：① 服务端把 101 与首帧合并发出；
     ② 客户端在升级请求之后**不等 101** 就发首帧。两种情形下首帧都与头部落在同一次读里
     ⇒ 静默丢弃 ⇒ 帧流自第一个字节错位。
     · **症状是负载敏感的**（实测 7.5%）：负载让客户端被延迟调度，一次 `recv`
       把「101 + 紧接的首帧」一起拿回来 —— 于是撞上同一条丢弃路径。
     · **定稿**：残余**交还**给连接（`PxConn.pb` + `px_conn_pushback`），
       `px_conn_read` 在触碰 fd/TLS **之前**优先消费（明文与 TLS 同路径）；
       `ws_conn_has_buffered` 把 `pb` 也算「已就绪」（否则 poll 会把残余挡住）。
     · **三个丢弃点**：`ws_read_http_header`（客户端 + `ws_serve`）·
       `ws_read_http_header_fd`（**重复实现**，已删除）· `px_pxserve` 读头循环
       （`px_serve` 的 WS 接管点）。⇒ 改这类「握手后紧跟数据」的协议时，
       **头之后的字节必须显式交还**，不能指望「反正下次 recv 会再读到」。
     · **判据要点**：对端必须用**裸 socket** —— `.px` 层的 `ws_send` 保证不了
       「两次 send 合成一段」（那是内核行为）⇒ 用裸 socket 才做得出**确定性**夹具。
       判据见 §7 · 门 `examples/m288_ws_handshake_residual/`（4 模式 × 三轨 +
       服务端两侧 + 负载档 20 次 + 负控 3 道 · 覆盖边界 5 条）。

267. **bytes 的两个运算符：`a + b` 拼接、`x in b` 子串（第 200 轮 · M397 收口第三方 PX-021 · 缺陷 760）**：
     **一句话**：以前只能写 `bytes_concat(a, b)` / `bytes_find(b, x) != null`，现在运算符面补齐了 ——
     但**类型绝不漂移**：`bytes + bytes` 得到的是 **bytes**（不是 string）。
     ```px
     let c = bytes("ab") + bytes("cd")      # bytes，len=4，内嵌 NUL 原样保留
     print(type(c))                        # bytes（不是 string！）
     print(bytes("bc") in c)               # true（二进制安全子串）
     print("bc" in c)                      # true —— bytes 的 in 也收 string 作为 needle
     print(bytes("a") + "b")               # R1002 无法相加: bytes + string（**不隐式转换**）
     ```
     · **为什么 `bytes + string` 故意报错**：`str→bytes` 无损、`bytes→str` 有损（非 UTF-8 时替换）
       ⇒ 谁转谁说不清 ⇒ 让写代码的人自己决定（写 `bytes_concat(a, bytes(s))` 或 `bytes_to_str`）。
       静默转换最坏的一面是**类型漂移**：`type()` 变了、`==` 语义跟着变，而代码看起来没变。
     · **空串边界**：`bytes("") + bytes("")`、`bytes("") in c`、`bytes("") in bytes("")` 全部成立
       （空 needle 恒命中，与 `str` 的 `"" in s` 同口径）。
     · **`bytes_get`/下标仍是 int**：`c[0]` = 97（不改）；切片 `c[0:2]` 得到 bytes。
     · 判据见 `examples/m397_bytes_ops/`（三轨逐字节 + 两条负控 + 前提自证）。

268. **`json_parse` 的 `\uXXXX` 必须按 UTF-16 合并代理对（第 218 轮 · M439 · 缺陷 920）**：
     **一句话**：修前 `json_parse("\"\\ud83d\\ude80\"")` 得到 **CESU-8 的 6 字节**
     `ED A0 BD ED BA 80`（**非法 UTF-8**，静默落盘），而 Go `encoding/json` 得 `F0 9F 9A 80`。
     ⇒ 所有用 `json_parse`/`json_parse_opt` 的 px 程序，**含 emoji / U+10000 以上字符**就写坏数据且不报错
       （wst-edit 已实测中招：清歌线上支付页 `node --check` 失败）。
     · 修后口径（与 Go 一致）：
       - `"\ud83d\ude80"` → `F0 9F 9A 80`（高代理 + 紧跟低代理 ⇒ 合并 4 字节）
       - `"\ud83d\ude00\ud83c\udf00"` → `F0 9F 98 80 F0 9F 8C 80`
       - 孤立高/低代理（`"\ud83d"` / `"\ude80"`）→ `EF BF BD`（U+FFFD），**绝不产出 CESU-8**
       - `"\ud83d\u0041"`（高代理后不是低代理）→ `EF BF BD` + `41`（**第二个 `\uXXXX` 不吞掉**）
       - BMP 字符（`\u003e` / `\uff08` / 直接 UTF-8 的中文）**原样不变**（防「一刀切全转 FFFD」的假修）
     · 判据：门 `m439_runtime`（17 例逐字节对 expected · 三轨一致 · 3 条负控含旧 CESU-8 值）。

---

### M301（第 175 轮）：函数调用的**实参个数**

一句话：**多给响亮、少给照默认值补、两类都在函数体入口拦**（不靠调用点特判）。

```px
def f2(a, b):        return a + b
def g2(a, b = 10):   return a + b

f2(1)          # R1005 缺少参数 'b'（三轨一致）
f2(1, 2, 3)    # R1005 参数过多（三轨一致 —— 修前 VM/C 轨**静默**给 3）
g2(1)          # 11（缺的按默认值补）
z0(1)          # R1005 参数过多（零参函数给 1 个 —— 修前静默返回 7）

let cl = fn (x, y = 5): x + y
cl(1)          # 6（闭包默认值 —— 修前 VM 轨误报、C 轨丢默认值）
```

| 位置 | 落点 |
|---|---|
| C 轨 | 函数体 / 闭包体**开头**发射检查（`cg_gen_func_named` · `cg_gen_closure`） |
| VM 轨 | `vm_check_arity()` + 四个调用点（`CALL`×2 · **`px_vm_entry`** · **`px_vm_closure_entry`**） |
| 闭包默认值 | `bc_emit_push_lambda` 识别 arity/ndefault + 入口 `bc_emit_default_fill` |

⚠️ **`x.m()` 走的是 `CALLM → px_method → px_call → px_vm_entry`**，**不经过 `CALL` 指令**
⇒ 只修 `CALL` 的话方法面仍分叉（这是缺陷 518 里 d1/d2 的成因）。

⚠️ **不覆盖**：生成器 lambda 的合成形参（实参由运行时给出）· 非尾部默认参数（M90-S1 契约为尾部）·
原生函数 arity（属 M199 面）· `chan.send` 等方法（属 M226 面）。
错误的**通道与措辞**三轨仍不同（**缺陷 186 族**），门只判 R 码 + 响亮性。

### M543：`px_slice` 单 rune 结果池化 + 一次分配（缺陷 1034）

一句话：`s[i:i+1]` 逐字符扫描不再是分配炸弹 —— 结果恰为 1 个 rune 时走既有池
（`px_char1` 1 字节 / `px_rune_pool` 2..4 字节，与 `px_index` 同一批钉住对象）⇒ **零分配**；
其余切片结果直接写进 `LXObject` 内联 data（**一次分配**，修前 `xmalloc` 临时缓冲 + `px_str_len` 再拷）。

实测（`PX_GC_ALLOC_STATS=1` · 262144 串 `s[i:i+1]` 10 万次 · VM 轨）：**100371 → 373** 总对象
（PX_STR 100024 → 26）；C 轨 100365 → 367；分配锚点门 `m543_str_slice_alloc`（alloc1 ≤2000）。

- 逃生口 `PX_NO_STR_SLICE_POOL=1`（只关池化 ⇒ 回到旧行为，负控同一二进制 ≥100000）
- 可见性边界同 M153/M154：同内容的**单字符**对象可同 `object_id`（契约只对容器/结构断言不同 id）
- 只动 str 分支（list/tuple/bytes 分支未碰）；`PX_STR data 恒不可变、恒内联` 不变量未动
