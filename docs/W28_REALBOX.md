# W28 · 真机验收单（wine 预演 → 真实 Windows）

> 注（2026-12-08）：`PuXianForWin` 仓库已归档（Archived），代码与 Windows 发行包一并并入 `NanzhanGroup/PuXian` main；本文为当时记录，仓库路径一律以 `docs/WIN_CROSS_ENV.md` 为准。

> 这一页只解决一件事：**怎么在真实 Windows 上花 3 分钟，把「Linux 侧用 wine 预演」
> 升级成「真机验收」**，以及把只有真机才能回答的两个问题（IOCP 能否立项、
> 时延能否判）取回来。仓库侧的一切改动都以这一页的产物为准。
>
> 关联：`docs/W25_GATE_AUDIT.md`（为什么 wine 上时延不可判）、
> `docs/IOCP_DESIGN.md`（方案 B 为什么要等这台机器的答案）、
> `tools/win32/selfcheck.cmd`（自检入口）。

## 1 三步

```bat
:: 1) 解压 PuXianWin-0.3.4-x86_64.zip 到任意目录（路径可含空格与中文）
:: 2) 在该目录打开 cmd，执行：
selfcheck.cmd
:: 3) 把最后 3 行发回来（见 §3）
```

`selfcheck.cmd` 会**逐个编译并运行** 7 个自检程序 + 1 段 IOCP 诊断；
每次 build 都是「生成的 C → 本机 C 编译器 → 静态链接」，所以它验证的是**真链路**，
不是一个预编好的 exe 能不能起。

## 2 7 个用例 + 1 段诊断

| 用例 | 验的是什么 | 判据串 |
|---|---|---|
| `hello` | 编译/链接/运行/中文输出 | `HELLO` |
| `trycatch` | 异常跨帧（setjmp / SEH） | `W01 TRY/CATCH ALL PASSED` |
| `afunix` | AF_UNIX（垫片的回环降级档） | `W08` |
| `paths` | 中文/空格路径：建目录、写、读、追加、stat、list_dir、删除 | `PATHS OK` |
| `spawn` | 子进程 + 输出捕获 + 并发 GC 安全点 | `W13 DONE` |
| `net` | TCP 回环双向（winsock 全链路） | `NET OK` |
| `tools` | `pxc/pxi/pxfmt/pxlint/pxlsp/pxcheck/pxtest` 7 个 exe 起得来 | 每个 `ok` |
| `[diag] iocp` | **不计分**：完成端口四件事（见 §3.2） | `IOCP RESULT: nfail=N` |

## 3 要回报的三行

### 3.1 能力验收

```
 RESULT: ALL PASS   -- 7 cases
```

**7 项全 PASS ⇒ 这台机器上「编译 · 运行 · 路径 · 子进程 · 网络 · 工具链」全部可用。**
某项 FAIL 就把该用例的 `verify\build\<name>.run.log` 那一段贴回来 —— 脚本已经把
最后 15 行直接打在屏幕上。

### 3.2 IOCP 取证（决定 `docs/IOCP_DESIGN.md` 方案 B 是否立项）

```
IOCP RESULT: nfail=2
IOCP VERDICT: FAIL -- see lines above (wine is expected to fail AcceptEx)
```

| 台架 | 实测 | 含义 |
|---|---|---|
| wine 8.0（本项目 CI） | `nfail=2`：AcceptEx 不投完成包（`err=258`）、`CancelIoEx` 回执 `997` 而非 `ERROR_OPERATION_ABORTED(995)` | 台架上**无法**闭环验收 IOCP |
| 真实 Windows | **期望 `nfail=0`** | 完成端口四件事齐备 ⇒ 方案 B 可立项（垫片内做「完成包 → 就绪位」翻译，调用点零改动） |

为什么值得单独量：现在的 Windows 服务面是「`WSAPoll` 模拟 `epoll`」，语义与 Linux 同形、
已在 wine 上跑通 9 道门，但**每次 `epoll_wait` 都是 O(n) 重扫、单实例 fd ≤256**。
要不要付「800–1500 行转换层」的代价，只取决于上面这一个事实，不取决于推测。

> 只想知道 IOCP 这一项，也可单独跑：`verify\build\iocp_probe.exe`（退出码 = 失败项数）。

## 4 编辑器接法（`pxlsp.exe`）

`pxlsp.exe` 是**标准 stdio LSP 服务器**（`Content-Length: …\r\n\r\n` 分帧），
补全 / 悬停 / 跳转定义 / 诊断都在同一个进程里；深度诊断由 `pxcheck.exe` 提供。

**通用参数（任何支持自定义 stdio LSP 的客户端）**

```
command     <解压目录>\bin\pxlsp.exe
transport   stdio
filetype    px
root        <项目根目录>
env         PX_PXCHECK=<解压目录>\bin\pxcheck.exe     （可选；不给则诊断降级为空）
```

**Neovim（内置 API，无需额外插件管理器）**

```lua
vim.filetype.add({ extension = { px = "px" } })
vim.api.nvim_create_autocmd("FileType", {
  pattern = "px",
  callback = function(ev)
    local root = vim.fs.root(ev.buf, { "px.toml", ".git" }) or vim.fn.getcwd()
    vim.lsp.start({
      name = "pxlsp",
      cmd = { [[C:\PuXianWin-0.3.4-x86_64\bin\pxlsp.exe]] },
      root_dir = root,
      init_options = {},
    }, { bufnr = ev.buf })
  end,
})
```

**VS Code**：用任意「自定义 stdio LSP 服务器」类扩展，把 command / 传输方式 /
filetype 三项按上表填，不必等专用扩展。

**两个已知坑（已修，但值得知道）**

1. 标准流必须是**二进制**：CRT 默认文本模式会把 `\r\n` 翻成 `\n`，LSP 分帧头被吃掉
   ⇒ 表现为「编辑器无反应、`pxlsp.exe` 零输出退出」（实测 97 字节输入读成 95 字节）。
   修在 `runtime/win32/shim/win32_compat.c` 的 `px_win_ctor`（`_isatty()` 为假时
   `_setmode(_O_BINARY)`）；真控制台仍保留文本模式。
2. `pxlsp.exe` 的 initialize 响应与 Linux 版**逐字节一致**（256 B，wine 实测）
   ⇒ 两边行为对拍有据，编辑器侧差异不会来自「Windows 版少了什么」。

## 5 复现（服务器侧，不需要 Windows）

```bash
bash tools/win32/make_wintool_pkg.sh --ver 0.3.4 --skip-build     # 打 zip
rm -rf /tmp/unz && mkdir -p /tmp/unz && cd /tmp/unz \
  && unzip -q <repo>/dist/PuXianWin-0.3.4-x86_64.zip \
  && cd PuXianWin-0.3.4-x86_64 \
  && <repo>/tools/win32/pxwin --cmd ./selfcheck.cmd               # wine 里跑一遍
```

2026-12-01 12:5x 实测（wine 8.0，全新解压）：

```
[case] hello/trycatch/afunix/paths/spawn/net  全 PASS
[case] tools  7 个 exe 全 ok
[diag] iocp   IOCP RESULT: nfail=2（AcceptEx 不投包 + 取消回执 997）
 RESULT: ALL PASS   -- 7 cases
```

即：**能力面在台架已全绿，剩下的一格只能由真机填。**

2026-12-01 14:4x 全量台架回归（同一轮 `tests/win32/run_all.sh`，宿主 `steal=3%`）：

```
⓪ 量具自测全 PASS   ① .px 对拍 PASS 7/FAIL 0   ② W12  ③ W14  ④ W18  ⑤ W19
⑥ W19  ⑦ W20  ⑧ W21  ⑨ W22-TLS  ⑩ W22-ROUTE  ⑪ W23-VHOST  ⑫ W23-MW
⑬ W24-STALL  ⑭ W25-QUIC                     （14 门逐门 PASSED）
run_all: ALL PASS
EXIT=0
```

判据口径与逐门数字见 `docs/W29_GATE_RELATIVE.md` §7（日志 `W31_runall.log`）。
⇒ 台架能证的（编译 / 运行 / 路径 / 子进程 / 网络 / 工具链 / 并发正确性）已经全部证到；
真机只剩两件事：`RESULT: ALL PASS`（同一套能力）与 `IOCP VERDICT`（wine 答不了）。

### 5.1 交付通道（文件服务 401 时的替代路径）

`wst-files` 上传自 2026-12-01 12:5x 起因节点签名 401 不可用
（`私钥与登记公钥不一致`，需官方重新登记或 `wst-nodecert apply` 审批；**不自行改凭据**）。
验收包改由**仓库直链**交付（已 `git add -f` 入库，`dist/` 常规仍被忽略）：

```
https://github.com/banshanhanfu/PuXianForWin/raw/main/dist/PuXianWin-0.3.4-x86_64.zip
SHA256  cd1b1f48df189730048bf87d3be43a512a533b6b5fe803fcdaa908fa88ef296d
大小    14,255,391 B
```

下载后先核对 SHA256，再按 §1 三步跑 `selfcheck.cmd`。

## 6 不在这张单子里的东西（别误判成缺陷）

- **>260 字符长路径**：`w11_paths.px` 那一档留给 `tests/win32/run_all.sh`。
  wine 的 cmd 环境写深目录会失败（同一 exe 用 `wine <exe>` 直接跑却通过），
  所以它**不在** `selfcheck` 里 —— 见 `docs/W25_GATE_AUDIT.md`。
- **QUIC / HTTP3**：Windows 侧默认裁剪（第三方库只有 Linux 版），见 `docs/HTTP3_STANCE.md`。
- **时延数字**：wineserver 是单线程派发器，200/300/400 并发两轮可差 9 倍
  ⇒ 时延判据只能在真机取，见 `docs/W25_GATE_AUDIT.md` §2.7。
