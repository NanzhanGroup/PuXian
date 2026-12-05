# W32 · 真机验收第一批结果 + 两个探针自查（2026-12-01）

> 真机环境：客户 Windows（Mustang），PowerShell 里手工跑
> `D:\tmp\PuXianWin-0.3.4-x86_64\px.cmd doctor` / `selfcheck.cmd`
> 台架环境：容器 wine 8.0（`tools/win32/pxwin`）

## 1. 真机 doctor：全绿

```
px doctor 0.3.4
  root      : D:\tmp\PuXianWin-0.3.4-x86_64
  compiler  : bin\pxc.exe  OK
  interp    : bin\pxi.exe  OK
  runtime   : lib\objs.rsp OK
  c compiler: zig cc -target x86_64-windows-gnu
  verdict   : OK
```

结论：**7 个原生 PE 在真机上都能起（无一被 Defender/SmartScreen 拦），
预编运行时对象与链接清单可用，`zig cc` 探测命中。** 目标 B 的「包能跑」
这一格成立。

## 2. ⚠️ selfcheck 的「假绿」——这是本轮最重要的一条

真机输出：

```
[case] afunix  (w08_afunix.px)
[case] paths  (paths.px)
...
 RESULT: ALL PASS   -- 5 cases
```

- 期望 7 个用例，实际只统计到 **5** 个；
- `afunix` / `paths` **既没打 PASS 也没打 FAIL**，整段输出消失；
- 汇总仍然写 `ALL PASS` —— 因为旧逻辑的判据是「`FAIL` 计数为 0」，
  而不是「通过数等于期望数」。**漏跑的用例被当成通过。**

这正是本轮一直在治的病（W25 判据审计的同一类错误）在自检脚本里的重演。
**0.3.4 之前所有「ALL PASS」的结论都必须重新读**：它们只保证「没有 FAIL」，
不保证「都跑了」。

### 修法（0.3.5，fail-closed）

| 改动 | 作用 |
|---|---|
| `EXPECT=7` + 末行 `%PASS%/%EXPECT%` | 数量对不上就 `RESULT: INCOMPLETE -- 5 PASS / 0 FAIL / 5 reported of 7`，退出码 1 |
| 每个用例打 `[case i/7]` | 少一条一眼可见 |
| 构建前后打印 `build rc` / `exe=..B` / `log=..B` | 「有没有真跑」不再靠猜 |
| 删掉 `if..if..(..) else (..)` 复合块，改 `goto` 标签 | 规避 cmd 复合块的解析/展开问题（旧版整段输出消失的形态） |
| 去掉所有管道（`type | more`）| wine 与真机对管道的展开不一致（已两次踩坑） |
| `-only <case>` | 单项复跑，便于定位 |
| 末行 summary 表 | `hello:PASS trycatch:PASS ...` 一行看全 |

## 3. IOCP 探针 v1 是错的（本轮第二个自查）

真机 v1 结果：

```
AcceptEx x2 submitted                  PASS
   [accept completion] ok=0 key=0 bytes=0 ov=0000000000000000 err=258
GetQueuedCompletionStatus(AcceptEx) x2 FAIL
CancelIoEx cancels pending recv        FAIL wrong completion status
IOCP RESULT: nfail=2
```

我此前把 `err=258` 读成「wine 8.0 的 AcceptEx 不投完成包，真机应当 nfail=0」。
**这个判断是错的，错在探针，不在平台。** 三个缺陷：

1. **监听套接字从未关联到完成端口。**
   `AcceptEx` 的完成包投递给「监听套接字所关联的完成端口」。v1 只把
   accept 套接字关联了（键 1000+i），`ls` 没关联 ⇒ 完成包无处可投 ⇒
   `GetQueuedCompletionStatus` 超时 258。**真机同样会这样。**
2. **取消测试打在了未连接的套接字上**，且客户端此前刚发过数据 ⇒
   即便有完成包，状态也是 `SUCCESS` 而不是 `ABORTED`，判据本身不成立。
3. **不排空队列**：`WSASend` 同步完成时完成包仍会入队（Windows 默认语义），
   这个残留包会被下一个 `GQCS` 读走（实测 `bytes=9`、`ov` 与待取消的不匹配）。

### v2 修正后在 wine 8.0 上的结果：**nfail=0**

```
CreateIoCompletionPort(listen socket)          PASS  key=1 (AcceptEx completions)
GetQueuedCompletionStatus(AcceptEx) x2         PASS  expect 2 packets
   [drain] stale packet ov=...560 bytes=9 key=1000
   [cancel] CancelIoEx=1 gqcs ok=0 ov=...580(want ...580) err=995 ov->Internal=0xc0000120
CancelIoEx cancels pending recv                PASS  ERROR_OPERATION_ABORTED(995)
IOCP RESULT: nfail=0
```

**影响**：`docs/IOCP_DESIGN.md` 里「wine 的 IOCP 残缺、本机无法验收」这条
**结论作废**。IOCP 侧（建立面/取消面/完成包语义）在台架上是可以闭环验证的，
P2 的「先不改」依据只剩「现有 epoll 适配层够用 + 工时」，不再有「无法验收」。

## 4. 还没查清的

真机上 `afunix` / `paths` 整段输出消失（见 §2）。0.3.5 的 fail-closed 版本
会把这种现象变成 `INCOMPLETE` + 明确的 `build rc` / `exe` / `log` 数值；
若仍复现，用 `selfcheck.cmd -only afunix` 单独取。

**在拿到解释之前，不要把 0.3.4 的「5 cases ALL PASS」当成验收通过。**

## 5. 证据清单

| 项 | 状态 |
|---|---|
| 真机 doctor 四行 | ✅ 全 OK |
| 真机 7 个工具 exe | ✅ 全起 |
| 真机 hello/trycatch/spawn/net | ✅ PASS |
| 真机 afunix/paths | ⚠️ 无输出（待 0.3.5 复现） |
| 真机 IOCP | ⚠️ v1 探针 bug，需用 0.3.5 重跑 |
| 台架 IOCP（v2） | ✅ nfail=0 |
| 台架 selfcheck 0.3.5 | ✅ 7/7 ALL PASS |
