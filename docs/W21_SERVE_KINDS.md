# W21 · 服务面其它 kind 首次走事件循环：px_serve / SSE 的 A/B，以及一个真缺陷

> 注（2026-12-08）：`PuXianForWin` 仓库已归档（Archived），代码与 Windows 发行包一并并入 `NanzhanGroup/PuXian` main；本文为当时记录，仓库路径一律以 `docs/WIN_CROSS_ENV.md` 为准。

日期：2026-12-01 ｜ 前置：W19（事件循环上 Windows）、W20（2000 档池曲线）
仓库：`PuXianForWin` ｜ 环境：podman + wine 8.0（`localhost/wine-px:8.0`）
判据脚本：`tests/win32/run_w21_kinds.sh`（px_serve 700 + SSE 300 长连接，各带 `PX_EV_OFF=1` 负控）

---

## 1 为什么要做

W19 把 Windows 的事件循环内核接上了，但端到端只验证了 **`http_serve` 这一种 kind**。
服务面还有 `px_serve`（静态文件 / 路由 / vhost / 中间件）与 `sse_serve`（长连接），
它们在 Windows 上此前的整段路径都在 `#if defined(__linux__)` 之外 ⇒ 走阻塞兜底。
W19 之后这三条 kind 共用同一张 IDLE 交接表，**必须各自给一组正控 + 负控**，否则
「Windows 支持 keep-alive 并发」这句话只在 1/3 的服务面上成立。

---

## 2 结果（N 与口径都在脚本里；毫秒）

| 用例 | 条件 | 结果 | 判读 |
|---|---|---|---|
| px_serve 700 keep-alive | 正控 | ok=**700/700**，t_r1 p50=**234** p90=431 p99=**487**，t_r2 p50=474 | 池 32、队列 256 下全绿 |
| px_serve 700 keep-alive | `PX_EV_OFF=1` | ok=700，t_r1 p50=**2978** p90=3700 p99=3846 | **红**：空闲连接占住 worker，退回 think time |
| sse 300 长连接（首帧后保持 6s） | 正控 | ok=**300/300**，t_first p50=**150** p90=1114 p99=**1137** | 空闲 SSE 不占 worker |
| sse 300 长连接 | `PX_EV_OFF=1` | ok=300，t_first p50 实测**两簇**：6117ms（红）/ 150~298ms（绿） | **负控不稳定**，不作为判据（§5） |

两条 kind 的主结论成立：px_serve 的绿灯由事件循环带来，关掉即退回 3.0s（因果可判）；
SSE 正控稳定（300/300 在 1.2s 内首帧），但**负控不稳定**，见 §5。

---

## 3 顺带揪出并修掉的真缺陷：**Windows 的 accepted socket 继承非阻塞**

### 3.1 现象

`w21_pxserve_server`（`px_serve(18093, "/work/site", 10000)`）跑 700 keep-alive 齐发：

```
修前 Windows： N=700 ok=14  bad=686   tags: {'closed': 685, 'err:ConnectionResetError': 1}
                t_r1 n=699 p50=42ms（拿到状态行的那 699 条很快）
                srv: enter_null=0 push_tmo=0（不是槽满、不是队列满）
Linux 同用例：  N=700 ok=700 bad=0
```

诊断特征：连接 **accept 成功、请求发出去了、访问日志里也有 200**，但客户端读到 EOF；
`enter_null=0`（PxPend 槽没满）、`push_tmo=0`（池队列没满）、`inflight` 归零 ⇒ fd 是被
「读失败 → 收尾关闭」这条正常路径关掉的。

### 3.2 根因

W17 在 Windows 侧把 accept 改成「监听 fd 置 O_NONBLOCK + 一次 poll 唤醒后连续排空」。
**Windows 的 `accept()` 出的套接字继承监听套接字的非阻塞标志**（Linux/BSD 不继承：POSIX 保证
`accept` 返回的是不与监听套接字共享状态标志的新描述符）。于是每条新连接都是非阻塞的，
`px_serve` 的连接读取把 `EWOULDBLOCK` 当读失败 ⇒ 静默关闭。
「非确定性地一部分成功」也能解释了：数据包先到的连接读成功，后到的读失败。

### 3.3 修法

`runtime/runtime.c`：accept 成功后显式复位为阻塞 ——

```c
static void px_io_accepted_blocking(int fd) {
#ifdef _WIN32
    fcntl(fd, F_SETFL, 0);      // shim：清 O_NONBLOCK / FIONBIO=0
#else
    (void)fd;                   // POSIX：accepted socket 不继承 O_NONBLOCK，无需动作
#endif
}
```

三个 accept 出口（Windows 排空分支、poll 假阴性兜底探测、通用分支）统一调用。
修后同用例 **700/700**、p99=487ms（见 §2）。

> 教训与 W18/W19 同一形状：**平台语义差异不在 `#ifdef` 里显式写出来，就一定会以
> 「非确定性丢连接」的形式在压力下暴露**。

---

## 4 三个探针坑（都是「假绿/假红」，写下来防再踩）

1. **响应 body 不读尽 ⇒ 下一请求读到上一响应的 body**。`read_resp` 原来只读到空行就返回；
   W15 的 body 是 `b"ok"`（无换行）恰好与下一行状态行粘连 ⇒ 侥幸通过；px_serve 的 body 自带换行
   ⇒ 全判 `r_bad_status`。已改为按 `Content-Length` / chunked 读尽。
2. **SSE 负控必须让客户端保持连接**。拿到首帧就 `close()` 时，服务端的「阻塞保持」读会因对端 FIN
   立刻返回、worker 立刻释放 ⇒ 正负控都变绿（实测假绿一次）。现固定「首帧后保持 6s」。
3. **Linux 残留服务占端口 ⇒ Windows 容器 bind 失败、客户端连到了 Linux 服务**（实测假绿一次：
   `px_serve: 绑定端口 18093 失败：Permission denied` 出现在容器日志里，而客户端 700/700）。
   脚本现在**端口预检 + 服务端就绪标志必须命中才继续**；手工跑完 `px run` 记得收掉进程。

---

## 5 未解决的问题

### 5.1 SSE 负控不稳定（下一轮 W22 首项）

同一构建、同一用例（300 长连接、首帧后保持 6s），`PX_EV_OFF=1` 的 t_first p50 实测两簇：

```
6117 / 6169 / 6180 ms   ← 一次（期望形态：worker 被 idle 长连接占住，后续连接等 hold 结束）
290 / 298 / 150 ms      ← 连续三次（异常形态：300 条全部即时拿到首帧）
```

同时在异常形态下服务端 `jobs=300`、`job_ms_max=5890`、`inflight_max=64`——即**有 64 条确实被
held 6s，但其余 236 条的 job 早早结束**；`w17` 统计里 `wait_ms_max` 却在日记行里出现过 5988ms。
两条读数互相矛盾，说明「哪一侧先松手」存在竞争。

候选方向（未验证，按优先级）：
1. SSE 连接是**非阻塞**的（接受后某路径又置回 O_NONBLOCK），`px_conn_read` 立刻返回 0/ EAGAIN
   ⇒ 走「对端关闭」收尾、worker 立即释放（与 W21 §3 的 accepted-socket 继承问题同族）；
2. handler 协程化后 `sse_conn_hold` 的执行线程与 fserve worker 的关系（哪一侧被 held）；
3. `PX_EV_OFF` 在 `px_ev_ensure` 里**只影响首次创建**：若同名进程里先有别的路径建了事件循环，
   后面的 OFF 就无效（需确认 SSE 进程内是否有早于 `sse_conn_hold` 的 `px_ev_ensure`）。

**判据纪律**：负控不稳定时**不写进 gate**（现已降级为「只记录不断言」），否则每轮 CI 都会红一下、
再被人当噪声忽略——这比没有负控更糟。

### 5.2 仍未覆盖

- **TLS 长连接**（`tls_server` + `px_serve`/`sse_serve`）：TLS SSE 仍走原阻塞保持路径（文档既有口径），
  需要一组 `tls_server` 下的 keep-alive A/B；本轮未做（下一轮 W22 候选）。
- **`px_serve` 的 vhost / route / 中间件分段（stage=1/2 拆段）**：本轮只覆盖静态文件分支。
- WebSocket 升级（`ws_serve`）走的是 M236 交接路径，与 IDLE 表不同，未纳入本轮。

---

## 6 复现

```bash
tests/win32/run_w21_kinds.sh          # 全量（约 3 分钟；含 4 组 A/B）

# 单点手跑
ulimit -n 65535
podman run -d --name w21srv --network host --entrypoint wine \
  -e WINEDEBUG=-all -e LANG=C.UTF-8 -e PX_SERVE_DIAG=1 \
  -v $PWD/tests/win32/probe/build:/work --workdir /work \
  localhost/wine-px:8.0 w21_pxserve_server.exe
python3 tests/win32/probe/w20_async_timing.py 700 18093 /
python3 tests/win32/probe/w21_sse_timing.py 300 8 6     # 另起 w21_sse_server.exe（18094）
podman rm -f w21srv
```
