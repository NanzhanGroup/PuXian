# W18 · wineserver 侧容量边界：epoll 注册表 & 套接字登记表

> 注（2026-12-08）：`PuXianForWin` 仓库已归档（Archived），代码与 Windows 发行包一并并入 `NanzhanGroup/PuXian` main；本文为当时记录，仓库路径一律以 `docs/WIN_CROSS_ENV.md` 为准。

日期：2026-12-01 ｜ 前置：W17（`docs/W17_ACCEPT_STALL.md`）
仓库：`PuXianForWin` ｜ 环境：podman + wine 8.0（`localhost/wine-px:8.0`）

## 1 起手的假设（W17 交接单写的）

> 700 突发 → 576 ok / 124 timeout。怀疑 `runtime/win32/shim/win32_compat.c`
> 的 `PX_EP_MAX_ITEM = 256`（WSAPoll 模拟的单实例 fd 上限）：空闲 keep-alive
> 连接登记超过 256 后拿不到事件 ⇒ 第二条请求等不到唤醒。
> 判据：700 全绿；负控（改回 256）= 红。

## 2 前提自证（先把假设拆开验）

**自证 ①：WSAPoll 本身有没有 fd 数上限？**
`tests/win32/probe/w18_pollcap.c`：建 N 对回环连接，全部 `POLLIN`，
向最后一对写 1 字节，`WSAPoll(N, 500ms)`，看能否命中下标 N-1。

| N | rc | 命中 | 耗时 |
|---|---|---|---|
| 256 | 1 | 下标 255（期望 255） | 1ms |
| 512 | 1 | 511 | 3ms |
| 700 | 1 | 699 | 9ms |
| 1024 | 1 | 1023 | 11ms |

⇒ **WSAPoll 没有 64/256 的硬限**，1024 个 fd 也正常；耗时随 fd 数线性增长
（约 10µs/fd，wineserver 往返），这是成本不是上限。

**自证 ②：http_serve 走 epoll 吗？**
`bi_http_serve` → `g_fserve_*` 连接线程池 + 每连接阻塞 read，**不经过 epoll**。
⇒ `PX_EP_MAX_ITEM` 对 HTTP 突发在原理上就不该有影响。

**自证 ③：基线是否真会红？**
把 shim 改动 stash 回 W17 状态，同一镜像同一脚本跑 700 两次：

```
N=700 elapsed=3.5s ok=700 bad=0
N=700 elapsed=3.6s ok=700 bad=0
```

⇒ **W18 的原始假设被否证**：700 在 W17 的 HEAD 上已经全绿，
「576/124」是当时条件（不同池规模/机器负载）下的数字，不是 `PX_EP_MAX_ITEM`
造成的。与 W16（backlog 1024）同类：先否证，再找真因。

## 3 真因（自证过程中撞到的）

垫片级用例 `tests/win32/w18_ep_cap_probe.c`（直接编 `win32_compat.c`）
把 N 个回环连接登记进 epoll，扫 N：

| N | 成功登记 | `epoll_wait` 结果 |
|---|---|---|
| 200 / 300 / 400 / 500 | N | 命中最后一条，`events=0x1`（EPOLLIN） |
| 600 | 600 | 196 条返回 `0x18`（EPOLLERR\|EPOLLHUP），最后一条唤不醒 |
| 700 | 700 | 同上，504 号以后全哑 |

打印 SOCKET 值定位：

```
srv[0]=64  srv[503]=4088  srv[504]=4096  srv[699]=5656
```

⇒ wine 8.0 的 **SOCKET 是步长 8 的真句柄**，而登记表是

```c
#define PX_MAX_SOCK 4096
static volatile LONG g_sock_used[PX_MAX_SOCK];   // 按 SOCKET 值直接索引
```

于是第 505 个套接字起 `v >= 4096` → `px_sock_register()` 直接「不登记」
→ `px_is_sock()` 恒 0 → 该套接字被当成**文件**：

- `epoll_ctl` 把它当管道（`PeekNamedPipe` 失败 → `EPOLLERR|EPOLLHUP`）；
- `close()` 走 `_close()` 而非 `closesocket()`（句柄泄漏、端口不释放）；
- `send/recv` 直接 `ENOTSOCK`。

真正的边界不是「256 个 fd」，而是 **~504 个同时存活的套接字**（Linux 上因为
SOCKET==fd 且小，4096 够用，所以这条缺陷只在 Windows 侧暴露）。

## 4 修法

1. **套接字登记表**：`g_sock_used[4096]` → 开放寻址哈希集合
   （int 键 = SOCKET 值，容量 2 的幂，负载 >50% 翻倍，删除按簇回填搬移，
   `SRWLOCK` 读写锁保护）。不再有值域上限。
   负控开关 `PX_SOCK_LEGACY=1` 还原旧行为（值 ≥ 4096 不登记）。
2. **epoll 注册表**：`px_ep_item it[256]`（每实例栈/静态定长）→ 堆分配按需
   翻倍扩容（首个分片 256，硬上限 65536，`PX_EP_ITEMS` 可收紧）；
   `epoll_wait` 的 WSAPoll 快照数组改为**每线程缓冲**（首次 malloc，之后复用），
   并把管道分支的 `data.u64` 也在锁内快照（原来解锁后还读 `ep->it[]`，是竞态）。

## 5 判据（`tests/win32/run_w18_epcap.sh`，已挂进 `run_all.sh` ④）

```
① 正控     默认档 N=700  → added=700，epoll_wait 命中最后一条      rc=0
② 负控 A   PX_EP_ITEMS=256 → added=256，首个失败下标 256，errno=28  rc!=0
③ 负控 B   PX_SOCK_LEGACY=1 → 504 号起 events=0x18，末条唤不醒     rc!=0
```

跑出：`W18 PASSED（正控 rc=0 / 负控A rc=1 / 负控B rc=1）`。

## 6 端到端（700 突发，池 64）

```
N=700 elapsed=3.5s ok=700 bad=0
t_conn p50=1   p99=27  max=30
t_r1   p50=2959 p99=3127 max=3139
t_r2   p50=165  p99=191  max=205
```

`PX_SOCK_LEGACY=1` 端到端同样 700 绿 —— 说明 HTTP 路径确实不经这套登记表，
与「自证 ②」一致；这条负控只在垫片层成立，属**能力边界**而非回归。

## 7 遗留

- `t_r1 p50 ≈ 2.9s`：700 条请求在 64 worker 前排 640 位，首响应约 3s，
  客户端 4s 超时余量只剩 ~1s ⇒ 700 这档**贴边**，机器再慢就会抖成红。
  下一步（W19）：查 accept 排空批次与 worker 起跑的错位，或让 job 更早拿到
  连接（先读后排队）。属排队形态，不是正确性问题。
- 所有数字来自 wine 8.0；真 Windows 无 wineserver，SOCKET 值域与排队形态不同。
- fork/QUIC/onnx 仍是缺件，不声称「Windows 全支持」。

## 8 复现

```bash
# 前提自证：WSAPoll 有没有 fd 上限
x86_64-w64-mingw32-gcc -O2 -o /tmp/w18_pollcap.exe tests/win32/probe/w18_pollcap.c -lws2_32
pxwin /tmp/w18_pollcap.exe 1024

# 判据（正控 + 负控 A/B）
tests/win32/run_w18_epcap.sh

# 端到端 700 突发
./tools/px build --target x86_64-windows tests/win32/probe/w15_keepalive_server.px
podman run -d --name w18srv --network host --entrypoint wine -e WINEDEBUG=-all -e LANG=C.UTF-8 \
  -e PX_SERVE_DIAG=1 -v $PWD/tests/win32/probe/build:/work --workdir /work \
  localhost/wine-px:8.0 w15_keepalive_server.exe
python3 tests/win32/probe/w17_timing.py 700
podman rm -f w18srv      # ⚠️ 不要用 pkill -f（会命中自己的 shell）
```
