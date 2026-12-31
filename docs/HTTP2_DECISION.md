# HTTP/2 与 HTTP/3 的口径（M180 立 · M516 修订为 v2）

- 初版：东月（dongyue）· 2026-09-22（回应晨曦 QA 清单 P0-3 / P1-4）
- **v2 修订**：东月 · 2026-12-15（M516 第一步）—— h2 从「不做」改为「已实现（h2c 明文）」
- **v3 修订**：东月 · 2026-12-16（M517 第二步）—— ALPN 声明 `{ "h2", "http/1.1" }`（h2 over TLS）
- 结论一句话：**h2 已支持（h2c 明文 + TLS 上 ALPN h2 两条路都走真帧层接公共管道，与 h1.1 / H3
  同一张 handler 表）。H3 仍是现代协议主路线。**
- 状态：**本文件即口径**，门 `examples/m180_h2_h3_stance/` · `examples/m516_h2c/` ·
  `examples/m517_h2_alpn/` 守着。

---

## 一、HTTP/2：**已支持**（M516 起；口径 v2）

### 1.1 为什么改口径（不只是「成熟了」）

- M180 时判「不做」的核心理由是「要做就得重写帧层 + 流控 + 与 vhost/handler 管道集成」。
- `runtime/runtime_h3.c` 已把「分帧 → 同一张 handler 表（`px_http_dispatch_h3`）」这题解了；
  `runtime/runtime_h2.c` 的 HPACK 编解码与帧读写也已在（M35）。
  ⇒ 缺的不是架构范式，是「照 H3 的范式把帧循环接 dispatch」。
- 2026-12-12 16:09 用户立项 M516（计划档 `/data/autodrive/M516-PLAN.md`；排 M510 之后）。

### 1.2 M516 第一步落地（h2c 明文）—— 已实现（2026-12-15）

| 客户端行为 | 服务端行为 |
|---|---|
| 明文 `Upgrade: h2c` | `101 Switching Protocols` → 原请求作 stream 1 → h2 响应帧（HEADERS + DATA）；后续流继续帧循环 |
| 明文 h2 **prior-knowledge** 前导（`PRI * HTTP/2.0`） | 进真 h2 帧循环 → 请求经 `px_http_dispatch_h2` 进公共管道 → h2 响应帧 |
| TLS 上声明 `ALPN h2,http/1.1` | M516 第一步时仍协商 `http/1.1`；**M517 第二步起协商 h2**（见 §1.3） |
| `--no-h2` 构建 | 旧行为：prior-knowledge ⇒ `505` + 说明；h2c 升级 ⇒ 忽略升级按 HTTP/1.1 服务 |

| 项 | 行为 |
|---|---|
| 流控（发送侧） | 遵守 peer `SETTINGS_INITIAL_WINDOW_SIZE` / `WINDOW_UPDATE` / `MAX_FRAME_SIZE`；窗口为 0 时 DATA 排队不超窗 |
| 多流 | 同连接并发多 stream，各自 req 累积 / 各自响应，不串流 |
| HPACK | 静态表 1..61 + 字面量 + **连接级动态表**（M521/缺陷 1234：0x40 入表 · 0x20 改上限 · ≥62 查表 + FIFO 驱逐 · 越界/超上限判解码错）。修前只认静态表 ⇒ 真客户端同连接第二请求必断连 |
| 版本自报 | `req["version"] == "HTTP/2"`（handler 可自证） |
| 自动裁剪 | `runtime/native_mod_map.txt` 增 `px_serve=h2`（服务端程序默认带 h2；要裁用 `--no-h2`） |

### 1.3 M517 第二步（已实现 · 2026-12-16）—— h2 over TLS（ALPN）

| 客户端行为 | 服务端行为 |
|---|---|
| TLS 上 ALPN 声明 `h2,http/1.1` | 协商 **h2** → 连接起点读 24 字节前导 → 真 h2 帧循环 → `px_http_dispatch_h2` |
| TLS 上 ALPN 只声明 `http/1.1` | 协商 http/1.1 → 旧行为（h1.1 文本） |
| ALPN 协商到 h2 却发 HTTP/1.1 文本 | 回 `GOAWAY(PROTOCOL_ERROR)` 后关连接（不按 h1.1 服务 · RFC 9113 §3.2） |
| `--no-h2` 构建 | ALPN 仍只声明 http/1.1（旧行为） |

- 范围：**只有 px_serve 轨**声明 h2（`tl_alpn_h2_offer` 只在 `px_conn_worker` 置位）；
  ws_serve / sse_serve / stream 接管轨仍只声明 http/1.1（它们不解 h2 帧）。
- 铁律已满足：第一步 h2c 全量门绿（v0.2.516 · 377/377 @ 83fe9f4c）之后才动 ALPN。
- 不做：server push（已废弃）、h2 优先级树（RFC 9113 已移除）。
  HPACK 动态表在 M521（12-17 · 缺陷 1234）补齐：服务端 SETTINGS 显式声明 `SETTINGS_HEADER_TABLE_SIZE=4096`，
  客户端同连接第二请求的 ≥62 索引可正确解码（curl --http2 两请求 200 的门守着）。

### 1.4 收益边界（不美化）

| 场景 | h2 有没有收益 |
|---|---|
| 浏览器访客 | 几乎没有（`Alt-Svc` h3 已让浏览器直升 H3） |
| gRPC | 唯一不可替代（当前总线是 JSON 行协议，无 gRPC 需求） |
| UDP 被封的链路 | 有（企业防火墙/部分云） |
| CDN / 上游反代要求源站 h2 | 部分场景 |
| 能力面完整性 | 做了 H3 不做 H2 是显眼空白 |

### 1.5 历史（M180 口径 · 已废）

M180–M515 期间口径是「h2 不做」：h2c 忽略升级按 h1.1 服务、prior-knowledge ⇒ 505、
演示帧层收进 `opts{"h2_demo": true}`（默认关）。`--no-h2` 构建仍保留该行为 ⇒ M180 门「双证」用。

### 1.6 M529：响应体流式（D1253）—— 16MiB 整包上限已拆

- **病史**：M516 真帧层的响应体整包缓冲上限 `H2_OUT_BODY_MAX = 16MiB`（`h2_out_write` 超限 return -1），
  而 `runtime.c` 静态文件 64KB 分块 `write` **未检查返回值** ⇒ 丢块继续 → HEADERS 声明原 content-length、
  DATA 只发 16MiB 就 END_STREAM ⇒ 客户端 `curl(92) PROTOCOL_ERROR`（>16MiB 发行件全中）。
  h3 同款（`H3_OUT_BODY_MAX`，注释还写着「超限截断」）。
- **修法（h2）**：流式发送。未发字节 ≥ `H2_OUT_FLUSH_AT`（256KiB）就 flush（头先发，再按流控窗口/MAX_FRAME_SIZE 分帧发 DATA）；
  发送窗口为 0 ⇒ `h2_pump_window` 在连接上 pump 等 WINDOW_UPDATE（控制帧当场处理，其余帧排队、主循环按序回放）；
  pump 超时 / 写失败 / 声明长度 ≠ 实发 ⇒ **RST_STREAM**（响亮失败，绝不「发一半就 END_STREAM」）。
  内存上界 ≈ 256KiB + 一帧，与响应体大小无关。
- **修法（h3）**：body 超单消息上限（700KiB）⇒ `h3_out_flush_stream` 先发 HEADERS 再按 600KiB chunk 发 DATA
  （整帧发完：`quic_write_stream_bytes` 会因拥塞/流控只写一部分）；发送失败 / 长度不符 ⇒ RESET_STREAM（0x100）。
  附修 QUIC 层三条（长响应实测暴露）：`quic_read_stream_bytes` 消费后不 extend（MAX_DATA 1MiB 卡死）·
  `NGTCP2_ERR_STREAM_DATA_BLOCKED` 被当终局错误（不 pump ⇒ 死锁）· `len==0` 的 FIN 调用恒被
  `quic_write_stream_bytes` 判 -1（FIN 从未发出）。
- 门：`examples/m529_hx_bigbody/`（h1.1/h2c/h3 各取 20MiB 对 md5 · 窗口饿死 ⇒ RST_STREAM · 注入 16MiB 截断负控）。
---

## 二、HTTP/3：**已可用（x86_64）**，作为唯一现代协议路线

### 2.1 事实

- H3 的**管道是完整的**：`runtime/runtime_h3.c`（1451 行）+ `px_http_dispatch_h3` 走
  与 h1.1 **同一张 handler 表**（vhost / 限流 / 访问日志 / 静态 / `.px`）。
- 开启方式：`px_serve(port, docroot, timeout_ms, opts)` 里 `opts{"http3": true}`（自签证书）
  或 `opts{"http3": {"port":…, "cert":…, "key":…}}`；开启后会自动下发
  **`Alt-Svc: h3=":port"`** ⇒ 浏览器/客户端据此自动升级到 H3（**同理适用于 `http_serve`**）。
- 依赖：QUIC 需要 **ngtcp2 + openssl(quictls)** 静态库。仓库内预置：
  x86_64 在 `runtime/third_party/ngtcp2/lib/*.a`、`runtime/third_party/openssl/lib/*.a`；
  aarch64 自 M549 起同款在 `lib-aarch64/*.a`。
- ⇒ **非 x86_64/aarch64 宿主（armv7/riscv64）默认 `--no-quic`**（`tools/px` 自动加并打印提示；
  自备库可设 `PX_HOST_QUIC=1` 保留）。

### 2.2 为什么晨曦那边看到"ngtcp2 0 命中"（**根因已定位并修掉**）

M180 复盘三个原因，**前两条是真问题**：

| # | 原因 | 说明 | 处置 |
|---|---|---|---|
| ① | **按引用集自动裁剪把 `quic` 裁掉了**（真因） | `tools/px` 会按程序**引用的 native 名**裁剪模块（`runtime/native_mod_map.txt`）。而该表**没有把 `px_serve` 映到 `quic`** ⇒ 「只用 `opts{"http3": true}` 开 H3」的程序**不会被识别为需要 QUIC** ⇒ 自动加 `-DPX_NO_QUIC` ⇒ 连 `px_serve` 里的 H3 代码块都被编译掉 ⇒ 运行期 `opts.http3` **静默无效** | **修**：`native_mod_map.txt` 增 `px_serve=quic`（服务端程序默认带 H3；要裁用 `--no-quic`），并新增**响亮报错**（要求 H3 而产物无 QUIC ⇒ 直接 `R1002`） |
| ② | 链接器裁剪 | 不引用 H3 的程序不会把 `runtime_h3.o`/ngtcp2 拉进产物（`strings` 自然 0 命中）——这是**正常**的 | 判据改成"**要求 H3 的产物**必须含 ngtcp2"（门 D 层） |
| ③ | 架构 | 非 x86_64 宿主默认 `--no-quic`（预置静态库只有 x86_64）——这是**有意**的 | 文档写清 + `px build` 打**能力行**（`quic=on|off`） |

**M180 实测（本机 x86_64）**：默认构建要求 H3 的程序 ⇒ 产物 `strings` 含 `ngtcp2`、运行起来
`[px-serve] HTTP/3 listening udp/<port> … alt_svc=h3=":<port>"`；
`--no-quic` 构建同一程序 ⇒ `strings` 不含 `ngtcp2`，且**要求 H3 时报 `R1002`**（不再静默）。
⇒ 也就是说：**H3 现在是"默认可用 + 能力可自证 + 裁掉时响亮"**。

### 2.3 本口径下的改动（让"能力"可自证，不再靠 strings 猜）

| 改动 | 目的 |
|---|---|
| `PX_BUILD_FEATURES=1 px build …` 打 **能力行**（`quic=on/off h2=on/off 宿主=…`，走 stderr） | 一眼可判，不用 strings；**默认静默**（成功路径不污染 stderr —— engine_parity 的判据要求） |
| 以 `--no-quic` 构建的产物**若**在 `opts.http3` 上被要求 H3 ⇒ **响亮报错**（`R1002`，说明本二进制无 QUIC） | 修掉"静默不服务"（最坏一类） |
| 门 `examples/m180_h2_h3_stance/`：默认 x86_64 构建的产物必须 `strings` 命中 `ngtcp2`/`Alt-Svc` + m53_s4 端到端真跑 | 能力成为**判据**而非说法 |
| `packaging/README` + `RELEASE_PROCESS` + README 能力表写明"QUIC 仅 x86_64" | 发布侧不再含糊 |

### 2.4 【重要】带 H3 的构建代价（实测，便于权衡）

本机（x86_64）实测同一个"要 H3 的服务端程序"：

| 构建 | 产物大小 | 说明 |
|---|---|---|
| 默认（含 H3） | **8,120,136 B（≈8.1 MB）** | `px_serve` 被引用 ⇒ 自动保留 `quic` 模块 ⇒ 链 ngtcp2 + openssl(quictls) |
| `--no-quic` | **3,031,000 B（≈3.0 MB）** | 无 H3；此时若代码里要 `opts.http3` ⇒ **运行期响亮报错**（不会静默） |

⇒ 带 H3 的代价 ≈ **+5.1 MB/二进制**。若某个服务确实不需要 H3（内网、或 UDP 被封），
用 `px build --no-quic` 换体积，代价是那份源码里**不要**开 `opts.http3`（否则它会明确报错）。

### 2.5 Ma 侧上 H3 的步骤（三步）

```
1. 站点入口传 opts{"http3": true}（或 {"http3": {"cert":…, "key":…}} 用正式证书）
2. 放行 UDP 同端口（QUIC 走 UDP；TCP 仍照常监听，双栈并存）
3. 客户端首次经 h1.1 访问 → 拿到 `Alt-Svc: h3=":port"` → 自动升级（浏览器无需配置）
```
⚠️ 若 Ma 的链路（CDN/防火墙）封 UDP，则 H3 不可达而 h1.1 仍然工作 —— 这是有意的降级路径。

---

## 三、与 h2/h3 无关但同批处理的两条（QA 清单其余项）

| 项 | 处置 |
|---|---|
| P1-5 `SO_REUSEPORT`（零停机换二进制） | **已在 M176 收口**（`opts{"reuse_port": true}` / `PX_REUSE_PORT=1`；门实测 700 次探测 `refused=0`） |
| P2-6 `unix_connect/read/write` 不在 offload 白名单 | **有意保留**（阻塞原语，见速查表事实 201：改它需把 unix I/O 全量协程化，收益低、风险高） |
| P2-7 字典缺键 `R1008` | **已在 M174 收口**（给了三条正路表：`d.get` / `d.has` / `d[k]`） |

---

## 四、一句话给 Ma 文档

> **PuXian 支持 HTTP/2（h2c 明文，M516 起）与 HTTP/3（`opts{"http3": true}`，自动 `Alt-Svc` 通告）。**
> h2 与 h1.1 / H3 走同一条 handler 管道；h2 over TLS（ALPN h2）为第二步、单独提交。
> 不需要 h2 的产物可用 `--no-h2` 裁掉（裁掉后 prior-knowledge 505、h2c 升级按 h1.1 服务）。
> 现代协议主路线仍是 **HTTP/3**；其余场合用 **HTTP/1.1**（keep-alive + gzip 已就绪）。
> 零停机换二进制用 `SO_REUSEPORT`。
