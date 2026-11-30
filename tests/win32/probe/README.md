# tests/win32/probe —— 需要「多进程/多连接/时延」的探针（不进逐字节对拍门）

这些用例**不**放进 `run_all.sh` 的严格 diff 门（输出含时延/计数，天然不可逐字节对拍），
但每个都配了「正控 + 负控」口径，按需手工跑或由专门脚本调用。

| 文件 | 用途 | 判据 |
|---|---|---|
| `w14_stop_latency.px` | 协作式安全点停顿时延 | 由 `../w14_coop_check.sh` 调：正控 gc_ms<1500，负控（PX_GC_NO_SP=1）≥4000 |
| `w15_keepalive_server.px` + `w15_load.py` / `w15_load_stagger.py` | HTTP 突发接入（W15） | 见 `docs/W15_HTTP_CONCURRENCY.md` |
| `w17_timing.py` | HTTP 突发**分段计时**（W17）：connect / r1 / r2 的 p50·p90·p99·max + 失败明细 | 500 → ok==500 且给出时延分布；配 `PX_SERVE_DIAG=1` 看服务端分段计数，见 `docs/W17_ACCEPT_STALL.md` |
| `w15_thread_cap.px` | spawn 线程容量 | ok == N |
| `w15_tcp_cap.px` + `w15_tcp_hold.py` | 裸 TCP accept 并发 | ok == N |

跑法（服务端在 wine，客户端在宿主）：

```bash
./tools/px build --target x86_64-windows tests/win32/probe/w15_keepalive_server.px
podman run --rm --network host --entrypoint wine -e WINEDEBUG=-all -e LANG=C.UTF-8 \
  -v $PWD/tests/win32/probe/build:/work --workdir /work localhost/wine-px:8.0 \
  w15_keepalive_server.exe
python3 tests/win32/probe/w15_load.py 500
```
