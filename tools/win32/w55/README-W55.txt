W55 — pxfd（用 PuXian 写的 aria2 类下载器）在 Windows 上的真机验证
=====================================================================

目的不是部署 pxfd，是拿一个「外人写的、5000 行、真实协议栈」的 PuXian 项目当**
Windows 移植的压力样本。仓库：https://github.com/banshanhanfu/pxfd（15 个 .px，4877 行）

一、基线（必须先做，否则所有红都记错账）
------------------------------------
服务器（Linux，px 0.2.456）：`px build src/main.px` 48.6 s → 3,651,672 B；`version/help` 正常。
同一份源码先在 Linux 上讲得通，Windows 上多出来的红才是移植问题。

二、Windows 端（hongfuyuan，0.3.16，zig 0.16.0，Win10 19045，ACP=936）
--------------------------------------------------------------
编译：`px build src/main.px` 95 s → main.exe 3,720,704 B（比 Linux 大 69 KB）。
⚠ 必须是**正斜杠**：`px build src\main.px` / 绝对反斜杠路径都在 emit C 之后报
   `E3005: 找不到模块 'globals.px'`（陷阱 #32）。

功能矩阵（源：服务器 192.168.1.5 上一个带 Range 的静态服务器 + 最小 tracker + 最小 BEP3 做种端）

  | 项 | 命令 | 结果 |
  |----|------|------|
  | version/help | main.exe version | PASS（rc=0）|
  | 单连接 get | get http://…/small.txt | PASS（28 B）|
  | 多连接分段 | get …/big.bin -x 4 | PASS（8,388,608 B，0.59 s，sha256 一致）|
  | 校验和不符 | --checksum sha256:00… | PASS（rc=1，报 got/want）|
  | 配置读文件 | -c examples/pxfd.conf | PASS |
  | 中文文件名 + 带空格目录 | -o 中文文件.txt -d "…\dir with space" | PASS（磁盘名正确；控制台显示为乱码=已知编码问题）|
  | 超长路径 | -d 268 字符深层目录 | PASS（W53 的 \\?\ 前缀生效）|
  | HLS | hls master.m3u8 | PASS（4 分片 524,288 B，变体选择正确）|
  | DASH | dash stream.mpd | **源缺陷**（pfd_xml_child R1002；Linux 同样红）|
  | Metalink | metalink app.meta4 | **源缺陷**（同上；Linux 同样红）|
  | BT 下载 | bt bt_test.torrent（2 MiB/8 片）| PASS（sha1 ok，sha256 一致，0.38 s）|
  | BT 做种 | bt … --seed --seed-port 6891 | PASS（打补丁后；见下）—— 本机 6891 回环拉到 8/8 片 sha1 ok |
  | RPC serve + WebUI | serve --rpc-listen 127.0.0.1:6800 | PASS（getVersion/getGlobalStat/`GET /` 3020 B HTML）|
  | RPC addUri（目录已存在）| aria2.addUri + tellStatus | PASS（下载完整，落地 sha256 一致）|
  | RPC addUri（目录不存在）| 同上，dir 指向不存在目录 | **进程死亡** ← 见陷阱 #33 |
  | DHT 节点 | dht-node --port 6881 | PASS（UDP 6881 绑定；合法 KRPC ping 回 y=r）|
  | HTTPS | get https://example.com/ | **失败**：R1010 无 CA（陷阱 #34）；PX_TLS_INSECURE=1 时正常取回 577 B |

三、两处必须在 Windows 上才看得见的坑
-----------------------------------
1) **协程错误隔离失效**：`repro-coro-spawn.px`（本目录）在 Linux 上隔离、在 Windows 上以
   0xC0000028 打死进程。pxfd 只是受害者：RPC serve 因一个任务的落盘目录不存在就整体退出。
2) **入站端口默认被防火墙拦**：做种端口 6891 / dht-node 的 UDP 在 LAN 上不可达（本机回环正常）。
   pxfd 不注册防火墙规则，图形界面下第一次会弹「Windows 安全警报」，无人值守时就是静默不可达。
   ⇒ 报告「Windows 上监听端口不通」之前，先分清是代码还是防火墙。

四、pxfd 自身的两个缺陷（与平台无关，Linux 同样复现）
-------------------------------------------------
1) `--seed` 必崩：`R1008: 字典没有键 'max-overall-upload-limit'`（`seed.px` 行 141 未判 has）。
   根因更深：`globals.px` 顶层用 `PFD_GLOBAL_OPTS.set(...)` 初始化，而 **import 模块的顶层语句
   不执行**（只有声明初始化生效，陷阱 #35）⇒ 运行时该字典是空的。
   本目录的取证用一行 `if PFD_GLOBAL_OPTS.has(...)` 绕过（本地改动，未提交上游）。
2) DASH/Metalink 全红：`xml_parse` 把**空白文本节点放进 children（类型是 string）**，
   而 pxfd 的 `pfd_xml_child` 假定 `children[i]` 一定是 dict ⇒ `R1002: 索引必须是整数，实际是 string`。
   Linux 一比一复现 ⇒ 是「源码↔运行时契约」漂移，不是 Windows 的账。

五、判读纪律
-----------
· 任何一条红，先在 Linux 上跑同一命令；Linux 也红 → 记账给源码/运行时契约，不要记给 Windows。
· 「能在 Windows 跑起来」= 端到端产出字节正确（sha256/片 sha1），不是「进程没崩」。
