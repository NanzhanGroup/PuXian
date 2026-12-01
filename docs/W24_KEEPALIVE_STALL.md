# W24 · keep-alive 偶发 1×tick 停顿（5.1）与 HTTP/1.1 流水线丢请求（5.2）

> 目标（T000900）：Windows 上卡点清零。W23 摸出两个跨平台真缺陷但未修，本轮取证 + 修复。
> 纪律：**先证明停顿在哪一段再改码**（W16 教训）；正控 + 负控 + 前提自证；Windows↔Linux 对拍。

## 1 症状（W23 §5 遗留）

同一 keep-alive 连接顺序发请求：绝大多数 1~5ms，偶发成片 900~1010ms（≈ `PX_EV_TICK_MS`）。
W23 记录 Windows(wine) 与 Linux 原生都复现；本轮实测：**只有 wine/Windows 复现**（见 §2）。

## 2 量具与复现

- 分段计时钩子 `PX_KEEPALIVE_DIAG=1`（runtime.c `px_ka_diag`，未开时零输出）在链路各处打点：
  `resp_done → inflight → epoll_add_begin/end → idle_put_ret → [event loop] evwait/wake_drain/detect
  → pool_push → pool_pop → worker_enter → hdr_ok`。
- wine 8.0 / `localhost/wine-px:8.0` 起 `w23_pxserve_vhost.exe`（18097）：
  `python3 tests/win32/probe/w23_seq_probe.py 18097 20` → 稳定复现，大量 900~1060ms 尖峰。
- **Linux 原生**同源构建（`./tools/px build`）：6000+ 请求 p99<60ms，**不复现**。⇒ 平台相关。

## 3 先否证假设 ①（epoll ADD 丢边沿）

小 C 程序 `/tmp/epoll_et_test`（socketpair + EPOLLET）：
- 数据先到、再 `epoll_ctl ADD` → `epoll_wait` 立即报 1；
- `DEL → 数据到 → ADD` → 立即报 1；
- `ADD → 数据到` → 立即报 1。

⇒ 内核在 ADD 已就绪 fd 时会报（ET 初始边沿不丢）。**5.1 不是 `px_fd_readable_now` 与 ADD
之间的窗口**。真正线索在下方时间线。

## 4 根因（时间线取证）

stall 现场（`podman logs` 抓 `[ka]` 行，时间单调 ms）：

```
119106783 evwait dt=1002 n=0        ← 事件循环进入 epoll_wait(1000)，超时后才返回
119106799 idle_put_ret=0            ← 其间 worker 交 IDLE：epoll_add_end(119106799) 成功 + px_ev_wake()
119107785 evwait dt=2 n=1           ← 下一个 epoll_wait 快照才纳入新 fd，立刻报可读
119107787 detect=1
```

关键：整个运行 **`wake_drain` 出现 0 次**。即 `px_ev_wake()` 的唤醒字节**从未到达**事件循环。
于是：`epoll_wait` 的 fd 快照是**进入等待前**拍的（不含刚 ADD 的 fd）；新 fd 要等本轮 tick
超时（1000ms）后重算快照才被纳入 ⇒ 后续请求延迟整 1 个 tick。

**根因**：`px_ev_wake()` 用**裸 `write()`**、事件循环排空用**裸 `read()`**。POSIX 上套接字与
文件同一组调用（Linux 一直正常）；Windows 的 CRT `_write/_read` 不认套接字句柄（EBADF）⇒
唤醒字节从未写进回环 socketpair。高并发时因总有别的 fd 事件不断打断等待、频繁重算快照，
症状被掩盖（W19~W23 未暴露）；单连接顺序请求就必然踩中。

## 5 修复

1. **5.1**：`px_ev_wake()` 改 `PX_IO_WRITE`；事件循环排空改 `PX_IO_READ`
   （runtime.h 宏，Windows 分派 send/recv，Linux 即 read/write）。唤醒恢复后：
   ADD → wake → epoll_wait 立即返回重算 → 新 fd 可读即报，不再等 tick。
2. **5.2**（HTTP/1.1 流水线丢第二个请求）：`px_conn_worker` 读头循环把「本请求 + 紧随其后的
   下一请求」一起读进 `buf`；此前 body 读取只消费到 `buf[header_end+4+body_consumed)`，其余
   字节随 worker 栈丢弃 ⇒ 交 IDLE 后第二个请求悬挂。修法：
   - 解析后把 `buf[hdr_end+body_consumed .. len)` 用 `px_conn_pushback(conn, …)` 交还连接
     （与 WS 轨 M288 同法）；
   - `px_pxserve_inflight_data` 增加 `conn->pb` 有余留 → 视为「在途」⇒ 不误判空闲交 IDLE，
     下一轮 `px_conn_read` 优先消费。

## 6 验证

- 5.2 已在本机 Linux 原生验证：`w23_pipeline_probe.py` `pipe r2` 由「6s 超时」变「0ms 200
  VHOST-HANDLER」；POST(CL 体)+两次 GET 一次 send 三段均正确应答（`/tmp/w24_pipe_post.py`）。
- 5.1 wine 复测（修复后，`w23_pxserve_vhost.exe` + `PX_KEEPALIVE_DIAG=1`，18097）：
  - `w23_seq_probe.py 18097 20`（3 轮 60 请求）：max 513 / 110 / 110 ms，**无 900~1010ms 尖峰**；
  - `w23_seq_probe.py 18097 100`（2 轮 300 请求）：max 237 / 135 ms，p50≈10~20ms；
  - 判据旁证：`podman logs` 里 `wake_drain` 出现 **35 次**（修复前同一场景 **0 次**）——
    唤醒字节确实到达事件循环，`epoll_wait` 快照立即重算。
- 5.2 wine 复测（同一 exe）：`w23_pipeline_probe.py` `pipe r2` **0ms / VHOST-HANDLER**；
  连跑 20 次 **ok=20 bad=0**（修复前 r2 恒 6s 超时）。
- 回归：W23 vhost/mw 判据 + `run_all.sh`；Linux 回归（hello / concurrent / p4_http_server）。

## 7 附：诊断开关

- `PX_KEEPALIVE_DIAG=1`：keep-alive 链路分段计时（含事件循环 `evwait dt/ n`、`wake_drain`）。
- `PX_EVSTAT=1`：事件循环聚合打点（每 200 轮：epoll_wait 均耗时/派发均耗时/事件数）+ 垫片侧
  每 100 次 epoll_wait 的 `[epstat]`（重建数组耗时/WSAPoll 耗时/返回事件数）。
- `PX_EV_WAKE=0|1|2`：唤醒三档（0=不唤醒，等价修前 / 1=合并且在途去重（默认）/ 2=每事件一唤醒）。
- 生产默认关，零输出、近零开销。

## 8 「高并发回归」是被宿主争抢冒充的（W24 第二轮 · 判据纠偏）

W24 首轮曾记录「唤醒修好后 W19/W20 700~2000 档整体变慢 3~25 倍」，并据此怀疑「每次 idle_put
唤醒 ⇒ 每轮全量 WSAPoll 重扫」。**该假设已否证**，方法：同一份 exe（当前构建）只换环境变量跑
W19 ⑥ 700 并发 ×3（`/tmp/w24_wake_ab.log`）：

| PX_EV_WAKE | t_r1 p50 | t_r1 p90 | 结论 |
|---|---|---|---|
| 0（不唤醒，等价修前） | 546~728 | 1364~2409 | **同样慢** |
| 1（合并，默认） | 672~861 | 3424~4613 | 同样慢 |
| 2（每事件一唤醒） | 699~1002 | 2865~3085 | 同样慢 |

三档同一量级 ⇒ 慢与唤醒无关。同期 `tests/win32/env_steal.sh`（读 `/proc/stat` 的 steal）
采样：**中位 31%、峰值 36%**（本机 16 核虚拟机，宿主被其他租户抢 CPU）。W23 基线（08:04，3.5s /
p90≈10~120ms）与 W24（09:4x，8~11s / p90≈1.4~4.6s）的差距正是宿主争抢，**不是代码回归**。

判据纪律的落地（本轮新增）：
1. `tests/win32/env_steal.sh [秒]` —— 输出最近 N 秒 steal 百分比。
2. `run_all.sh` 开头：steal ≥ 10% ⇒ **直接退出 rc=2（环境错）**，不把环境噪声记成代码红。
3. `run_w19_evloop.sh` / `run_w20_pool.sh` / `run_w21_kinds.sh`：判红前再采样一次，steal ≥ 10%
   ⇒ rc=2（环境错）并打印 steal，日志里能区分「环境红」与「真红」。
4. 唤醒仍保留**在途去重（PX_EV_WAKE=1，默认）**：把「一轮扫描期间 N 个 idle_put」压成最多 1 次
   唤醒/1 次重扫，纯属省 syscall 的加固；但它**不是**当初那条假回归的解药，别把两者混淆。

## 9 W14 负控假红（`gc_ms=1`）的修复

症状：W14 负控偶发 `gc_ms=1`（期望 ≥4000）⇒ 判绿失败（W23 全量里出现过一次，单跑能过）。
根因：`gc()` 时 worker 线程**还没被调度进纯计算循环** ⇒ 没有线程可停 ⇒ GC 瞬间返回。这不是
安全点坏了，是**判据对象不存在**。

修法（两层自证）：
1. 探针侧 `probe/w14_stop_latency.px`：worker 先 `ready.send(id)` 再进纯计算循环，main 先
   `ready.recv()` 再 gc()，并打印 `worker_ready true/false`。
2. 脚本侧 `w14_coop_check.sh`：
   - 两侧都跑 `PX_GC_M409STAT=1`，解析退出行 `[M409-STAT] ... gc_skips=<n> · gc_runs=<n>`；
   - **正控证据 = gc_runs ≥ 1**（本轮 GC 真收了），**负控证据 = gc_skips ≥ 1**（真因缺安全点而放弃）；
   - 负控 `gc_ms < 1000` 视为「没有线程可停」（判据对象不在）→ 重试最多 3 次；若出现明显停顿
     但 < 4000（真回归）则不再重试，直接判红。
   - 判绿要求：正控 < 1500 / 负控 ≥ 4000 / 两侧 sum_ok / 两侧 worker_ready / 两侧各自的 GC 计数器。

实测（`/tmp/W24_w14b.log`）：Linux 一次过（gc_ms 20 / 5000，runs=1 / skips=1）；Windows 第一次
负控即复现 `gc_ms=8 且 gc_runs=1 gc_skips=0`（正是当初的假红现场），重试后 `gc_ms=5005 gc_skips=1`
⇒ PASS。**「假红被正确识别为『判据对象不存在』而不是被忽略」** —— 这是这层的价值。

