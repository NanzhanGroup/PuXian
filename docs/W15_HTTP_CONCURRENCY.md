# W15 · Windows 侧 HTTP 突发接入：实测与定性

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

## 4 待办（下一轮，有判据才动）

1. **真机复核**：把这个服务端与两个脚本拷到真 Windows 跑同样的 500/700 突发，记录 ok/timeout。
   - 若真机也掉 ⇒ Windows 侧 backlog 需要按平台调（`listen(fd, 128)` → 平台值，如 1024/`SOMAXCONN`）
   - 若真机不掉 ⇒ 记为「wine 限制」，写进 `docs/WIN_CROSS_ENV.md` 的边界表
2. 若确认是 backlog：改 `listen()` 的 backlog 为「平台策略函数」，判据用本文件的两个脚本
   （正控：突发 500 全绿；负控：把 backlog 写回 128 必须变红），并回归 Linux（不得劣化）。
3. 顺手项：`PX_EP_MAX_ITEM=256`（epoll 模拟单实例 fd 上限）目前未被本次实验触发，
   但 256 仍是硬上限 —— 与 backlog 一起评估是否做 WSAPoll 分片。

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
