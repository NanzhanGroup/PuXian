# W33 · 真机时延基线（Real-box latency baseline）

> 立项日期：2026-12-01 · 状态：**工具与自证已完成（包 0.3.9）**，真机数值待取
> 相关：`docs/W25_GATE_AUDIT.md`（为什么 wine 判不了时延）、`docs/W30_*`（台架饱和点）、
> `docs/W32_REALBOX_RESULTS.md`（真机首次验收）

## 1 为什么要有这个东西

到此为止，Windows 侧的门**全部只判「对不对」**，一条绝对时延判据都没有：

- wine 的 `wineserver` 是**单线程分派器**，700 条连接的 I/O 全排在它一个线程上；
- 同一份 exe、同一道门、同一服务进程，10 分钟内 p99 跨 **298 / 557 / 1129 / 11741 ms**；
- 连 c=200 这种「小档」两轮都能差 9.2 倍（W25 §2.7 台架标定）。

结论是结构性的：**台架上时延不可判**，不是「再换个并发数试试」能解决的。
真机的时延基线只能在真机上取 —— 本立项把这件「必须有人在真机上敲一次」的事做成一个脚本。

## 2 交付物（都在 `PuXianWin-*.zip` 里）

| 文件 | 作用 |
|---|---|
| `baseline.cmd` | 一键：起服务 → 逐档压测 → 记录/比较基线 → 判定 |
| `bin\win_loadgen.exe` | **原生 PE** keep-alive HTTP 压测器（C 写，零依赖，不要求装 python） |
| `baseline\server.px` | `px_serve` 静态服务（端口 18099，docroot=`baseline/site`） |
| `baseline\site\index.html` | 夹具页（响应体必须含 `PX-BASE`，否则算失败） |
| `baseline\base\*.txt` | 基线文件（首次运行自动生成） |

用法：

```
baseline.cmd              :: 跑一次：没有基线时记录，有基线时比较
baseline.cmd -record      :: 重新记录基线（覆盖）
baseline.cmd --quick      :: 只跑 c=1 / c=10 两档（30 秒内，冒烟用）
baseline.cmd -tol 3.0     :: 比较容差改成 3 倍（默认 2.0）
```

档位：`c=1 / 10 / 100 / 300 / 700`，每连接 `r=10` 次请求（keep-alive）。

## 3 判据（相对，不看绝对毫秒）

对每一档：

```
PASS ⇔ p99 ≤ 基线_p99 × tol + 20ms  且  ok = c×r  且  bad = 0
```

三条设计取舍，每条都对着一个踩过的坑：

1. **必须校验响应体**：`ok` 只在「状态码 200 **且** 响应体含 `PX-BASE`」时 +1。
   只数「连上了」会把 500/空响应算成成功（W25 的教训：判据不成立 ≠ 代码没问题）。
2. **失败不重试**：连接失败按 `r` 次全算 `bad`，数字难看但诚实（W29 探针自证过「重试会把拒绝洗成成功」）。
3. **基线不被滑动覆盖**：比较模式下不写基线（需 `-record` 或 `-force`）。
   否则每次跑都把基线刷成新值，慢速劣化会被一路吸收，永远 PASS。

## 4 判据自证（`tests/win32/run_w33_baseline.sh`）

判据逻辑本身必须能变红，否则等于没测。三档都在 wine 里跑（功能可判，毫秒不判）：

```
① -record --quick            → RESULT: BASELINE OK + 真的落下 2 个基线文件
② 再跑一次（比较档）          → BASE kept（基线没被覆盖）+ RESULT: BASELINE OK
③ 负控：把 c10 基线 p99 改成 0.01ms（限 20.01ms） → **必须** RESULT: BASELINE FAIL
```

实测（wine 8.0，`W33_TOL=8.0`）：

```
② CHECK c=10 p99=22.78 base=22.48 limit=199.84 ok=100/100 PASS
   BASE kept baseline\base\c10.txt (use -force to overwrite)
③ CHECK c=10 p99=25.18 base=0.01  limit=20.08  ok=100/100 FAIL
   RESULT: BASELINE FAIL
W33 BASELINE SELFTEST: PASS
```

## 5 真机上跑一次要看什么

```
RESULT c=1   ... p50= p90= p99= max= rps=
RESULT c=10  ...
RESULT c=100 ...
RESULT c=300 ...
RESULT c=700 ...
CHECK c=... NOBASE (recorded)        ← 第一次：这 5 行就是基线
RESULT: BASELINE OK
```

- 第一次跑出来的 5 行 p99 就是**这台机器的绝对基线**，以后任何改动都拿它比；
- 如果 c=700 在这一档就 `bad>0` / `failconn>0`，那条 `FIRSTERR` 会打出首个错误码 —— 这正是
  W15/W17 里「468/500」这类现象在真机上是否复现的判据。

## 6 已知边界（别把这份读成「时延已经没问题」）

- **wine 里的数字全部无意义**：本立项在服务器侧只证明「脚本、判据、负控成立」，
  一个毫秒结论都不下。
- **不是压测框架**：单机自压，测的是「本机回环 + 本进程服务端」，不做分布式、不测带宽。
- **rps 仅供参照**：单连接串行 r 次，rps 受客户端线程调度影响，别拿它当服务端上限。
- 首次运行的 20 秒就绪等待（`-wait 20`）是给冷启动的；服务起不来会打印
  `ERROR: server did not come up`，日志在 `baseline\server.log`。
