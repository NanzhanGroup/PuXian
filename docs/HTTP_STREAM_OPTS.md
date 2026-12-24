# http_get_stream 的 opts 与响应元信息（M539 · 缺陷 1024）

> 判据载体：`examples/m539_stream_meta/`（16 通过 / 0 失败）。相关：`docs/HTTP_CLIENT_HEADERS.md`（自管请求头口径）。

## 一 调用形状

```px
let ok = http_get_stream(url, chunk_handler[, opts])
```

| opts 键 | 类型 | 缺省 | 语义 |
|---|---|---|---|
| `retries` | int | 0 | 连接级失败重试次数（重试 = `retries + 1` 次） |
| `timeout_ms` | int | 30000 | 明文连接读/写超时（M521 起真接到 `SO_RCVTIMEO/SO_SNDTIMEO`） |
| `proxy` | str | — | `host:port`（https 走 CONNECT 隧道） |
| `decode_gzip` | bool | true | 流式 gzip 解压开关（false ⇒ 回调拿到压缩原始字节） |
| **`headers`** | dict | — | **M539 新增**：附加请求头（值 `str` 或 `list[str]`，与 `http_request` 同口径；名字/值过 tchar / CTL 校验，超 4096 字节报 `R1002`） |
| **`range`** | str | — | **M539 新增**：等价于 `headers["Range"]`（如 `"bytes=0-99"`）；`headers` 里已有 `Range` 时不重复发 |
| **`on_headers`** | fn(status:int, headers:dict) | — | **M539 新增**：响应头解析完、body 回调**之前**调一次；返回 `false` ⇒ 中止下载（`http_get_stream` 回 `false`，`chunk_handler` 一次都不调） |

旧调用（2 参 / 3 参只用旧键）行为**零变化**。

## 二 响应元信息

- `status`：状态行状态码（int，如 `200` / `206` / `404`）。
- `headers`：响应头 dict —— 头名保留线上拼写（大小写不敏感取用）；同名多值按
  RFC 7230 §3.2.2 以 `", "` 合并成一个字符串（`X-Multi: a` + `X-Multi: b` ⇒ `"a, b"`）。
- 拿不到响应头/状态码时（纯 2 参或没给 `on_headers`）行为与旧版一致（只回 bool）。

## 三 断点续传样板

```px
var total = 0
def on_chunk(c):
    total = total + len(c)
    return true

var meta = null
def on_hdr(status, hdrs):
    meta = hdrs
    return true           # 返 false = 主动中止（比如状态码不合预期）

let ok = http_get_stream(url, on_chunk, {"range": "bytes=100-199", "on_headers": on_hdr})
# ok == true 且 meta["Content-Range"] == "bytes 100-199/12345"
```

## 四 边界与不做的事

- **只加请求头、不改方法**：仍只发 `GET`（以及原有 `Host`/`User-Agent`/`Connection: close`）。
  `Connection`、`Host` 的覆盖口径与 `http_request` 的自管头规则一致（见 `docs/HTTP_CLIENT_HEADERS.md`）。
- **重定向不跟随**（与修前一致）。
- `on_headers` 回调抛错 / 返回非 bool ⇒ 视为「不中止」。
- 状态码非 2xx 仍按旧行为把 body 交给 `chunk_handler` 回调（要改写状态码处理可在 `on_headers` 里 `return false`）。
- `pxi` Mini 子集仍不含 `http_get_stream`（回调跨解释器边界，见 `docs/MINI_SUBSET.md`）。

## 五 回滚

- 单文件回滚：`git revert` 本缺陷对应的提交（`runtime/runtime.c` 的 `bi_http_get_stream` 段）即可；
  新键全为可选 ⇒ 回滚不回滚调用方代码都不破。
