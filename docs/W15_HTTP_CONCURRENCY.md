# W15 · Windows 侧 HTTP 突发接入：实测与定性

> **⚠️ 后续（W17，2026-12-01）：本文结论已被细分并推翻一半 —— 见 `docs/W17_ACCEPT_STALL.md`。**
> 一句话：`≈468 陡降点` **不是** backlog，也**不是** accept 吞吐；accept 侧确有一个独立缺陷
> （wine 下 poll 对 listen socket 假阴性 + 一连接一次 poll，已修），但 34 条丢连接的真正根因是
> **fserve worker 池 256 在 wine 下越过临界点**（单条 job 从 1.8ms 劣化到 751ms，CPU 却全程空闲）。
> 修法：Windows 默认池 64 + accept 排空；500 突发现已 500/500 全绿，700 仍红（待 WSAPoll 分片）。

> 状态：**已定位并隔离，未改代码**（2026-12-01）
> 结论一句话：**不是「并发上限」，是「一次性突发接入 + backlog 128」在 wine 下丢连接。**
> 需要真机复核：真 Windows 的 `listen()` 完成队列行为与 wine 不同，数字可能不一样。

---

## 1 现象（先有复现再谈原因）

服务端：`tests/win32/probe/w15_keepalive_server.px`（`http_serve(18091, handler)`，keep-alive）
客户端：`tests/win32/probe/w15_load.py` / `w15_load_stagger.py`（每条连接两次请求，全部建立后再发第二次）

| 环境 | 并发 500 | 并发 700 |
|---|---|---|
| Linux x86_64 | **500 ok / 0 失败** | **700 ok / 0 失败** |
| Windows（wine 8.0，容器 host 网络） | 468 ok / **32 timeout** | 468 ok / 232 timeout |

再多测几档：400 → 400 ok；500 → 468 ok；600 → 467 ok；700 → 468 ok。
⇒ 稳定停在 **≈468**，与并发数无关。

## 2 三个排除实验（每个都指向下一层）

| 实验 | 结果 | 排除了什么 |
|---|---|---|
| `w15_thread_cap.px`：spawn 600 个空转线程 | 600 of 600 ok | **不是线程创建上限** |
| 容器 `--ulimit nofile=8192` 重跑 700 并发 | 468 ok（不变） | **不是 fd / nofile 上限** |
| `w15_tcp_cap.px` + `w15_tcp_hold.py`：裸 TCP accept，500 同时连 | **500 ok** | **不是 socket/accept 原语**，是 HTTP 层 |
| 客户端改成 20 ms 间隔建立连接（500 条，总时长同样 10s 级） | **500 ok** | **不是并发上限**，是**突发**（accept 吞吐 / backlog） |

## 3 定性

- 服务端 `listen(sfd, 128)`（runtime.c 四处：24506 / 24552 / 25275 / 31603）—— backlog 128。
- HTTP 接入路径每连接要做的事比裸 TCP 多（线程/池投递、TLS 判定、请求头解析）。
- 500 条连接在 <1s 内同时到达 ⇒ 完成队列打满 ⇒ 多出来的连接在客户端表现为
  `connect` 成功但读超时（不是 refused）。
- 加大 stagger 就全绿 ⇒ 与「同时在线连接数」无关。

## 4 W16 尝试：加大 backlog —— **假设被否证**（2026-12-01）

把四处 `listen(sfd, 128)` 改成平台策略（Windows 1024 / Linux 128，带 `PX_LISTEN_BACKLOG` 覆盖），
重新编 Windows 产物后重测：

```
ss -ltn → LISTEN 0  1024  0.0.0.0:18091     ← backlog 确实生效了
python3 w15_load.py 500 → N=500 elapsed=25.3s {'ok': 466, 'err:timeout': 34}   ← 与 128 时无差别
```

⇒ **不是「完成队列深度」不够**。改动已回滚（不留无证据支撑的行为变更）。
剩余嫌疑按优先级：

1. **HTTP 接入路径的单连接成本**（wine 下线程创建/poll 唤醒慢）⇒ 突发时 accept 跟不上，
   连接在客户端侧超时；20ms 间隔就追得上，与「成本高」一致。
   下一步实验：在 accept 循环与 worker 起跑点各打一个计数器（已受理 / 已开始处理），
   跑 500 突发后对比 ⇒ 若「已受理 < 500」则是 accept 侧；若「已开始处理 << 已受理」则是投递侧。
2. wine 的 `WSAPoll` 唤醒抖动（`px_io_accept` 用 100ms poll 上限）⇒ 空闲 worker 唤醒慢。
3. 真机复核（真 Windows 的 accept 吞吐与 wine 不是一个量级，很可能根本不复现）。

## 5 待办（下一轮，有判据才动）

1. **真机复核**：把这个服务端与两个脚本拷到真 Windows 跑同样的 500/700 突发，记录 ok/timeout。
   - 若真机也掉 ⇒ Windows 侧 backlog 需要按平台调（`listen(fd, 128)` → 平台值，如 1024/`SOMAXCONN`）
   - 若真机不掉 ⇒ 记为「wine 限制」，写进 `docs/WIN_CROSS_ENV.md` 的边界表
2. 若确认是 accept 侧：再看是不是 `px_io_accept` 的 100ms poll 上限导致的唤醒延迟，
   以及与 `PX_POOL_MAX=256`（连接池 worker 上限）的关系（468 已超过 256，说明不止一股路径）。
3. `PX_EP_MAX_ITEM=256`（epoll 模拟单实例 fd 上限）至今未被本次实验触发，仍是硬上限 ——
   与上面两条一起评估是否做 WSAPoll 分片。

## 5 复现命令

```bash
# 服务端（wine，host 网络）
podman run --rm --network host --entrypoint wine -e WINEDEBUG=-all -e LANG=C.UTF-8 \
  -v $PWD/tests/win32/probe/build:/work --workdir /work localhost/wine-px:8.0 \
  w15_keepalive_server.exe

# 客户端（宿主）
python3 tests/win32/probe/w15_load.py 500          # 突发
python3 tests/win32/probe/w15_load_stagger.py 500 20   # 20ms 间隔

# 对照：裸 TCP
podman run ... w15_tcp_cap.exe
python3 tests/win32/probe/w15_tcp_hold.py 500 18092
```
