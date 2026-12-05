# m463_coro_fd · 协程错误终止时的 fd 回收（缺陷 1037 · M463）

## 病

`.px` 里最自然的服务写法：

```px
def main():
    var lfd = tcp_listen(8080)
    while true:
        var fd = tcp_accept(lfd)
        spawn handler(fd)

def handler(fd):
    var d = {}
    var x = d["missing"]   # 任何运行时错误
    tcp_close(fd)          # ← 永远不会执行
```

协程被运行时错误隔离终止后，语言层已经无法执行后面的 `tcp_close(fd)`，
那个 socket 就永久泄漏（peer 已关、fd 仍挂着 RST 未回收）。

实测（修前）：30 次未处理请求 ⇒ `/proc/<pid>/fd` 从 9 涨到 39（+30，全是 socket）。
长驻服务一个未防的异常点 = 一个稳定的 fd 泄漏源。

C 侧的同形孪生：`bi_http_serve` / `bi_sse_serve` / `bi_ws_serve` 在内核 accept 后
`px_spawn(worker, &fd)`，handler 出错时 worker 收尾代码同样被跳过。

## 修

per-coro fd 归属表（`runtime/coro.c`）：

| 环节 | 位置 | 做什么 |
|---|---|---|
| own | 8 个「把裸 fd 作为 int 返回给 .px」的 builtin 成功返回点 | 登记 `{fd, st_ino}` |
| own | 3 个 C worker 入口（http / sse / ws） | 同上（父从未持有，只能 worker 自己 own） |
| 转移 | `px_coro_spawn_ex` 的 int 实参 | 父表项转给子（复制 + 从父表摘除） |
| disown | `close` / `tcp_close` / `udp_close` 之后 | 摘表项（防回收时重复关） |
| 回收 | `coro_worker` 完成块，**仅 errored==1** | 按 `{fd, st_ino}` 双比对 close；inode 不符（fd 号被复用）⇒ 跳过 |

口径（M463-R3）：**正常完成路径不替语言层关 fd** —— 协程可能故意把 fd 号经 channel
交给别的协程；只兜「错误隔离终止 = 语言层已无法收尾」这一档。

开关：`PX_FD_TRACK=0` 关闭归属表（门的负控用），默认开。

## 判据（`verify.sh`，15 项）

- **C1 泄漏归零**：30 次错误请求 fd 数不变，reclaim 恰好 30 次
- **C1 负控**：`PX_FD_TRACK=0` ⇒ 必须仍 +30（证明 Δ=0 是修复的功劳，不是环境巧合）
- **C2 不误关**：正常 handler 200 次全成功、服务仍可 accept、fd 不增长、零回收
- **C3 只关一次**：每个 fd 的 reclaim 计数 == 1（无双关）
- **C4 主线程不变**：主线程 open/close 1000 次，fd 不膨胀、不产生回收；采样带前提自证

## 边界

- 只覆盖「协程因运行时错误终止」；正常完成不代关（见上）。
- 主线程 own 的表项不回收（进程退出 OS 收），靠 disown 摘除，量级可控。
- `dup2` 产生的 fd 不 own（副本与原件同 inode，无法区分）。
