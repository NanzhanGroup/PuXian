# bootstrap/win32 —— Windows 原生自举工具链

> 目标（`docs/PORTING_WINDOWS.md` 的 **B 目标：在 Windows 上用 PuXian 写代码**）：
> 让 Windows 开发者 `git clone` 之后**不需要 Linux、不需要 MSYS2 也能开始**——
> 编译器、解释器、格式化器、静态检查、LSP 全部是原生 PE32+。

## 内容

| 文件 | 作用 | 怎么用 |
|---|---|---|
| `pxc.exe` | 自举编译器 | `pxc --version` / `pxc --emit-c app.px` |
| `pxi.exe` | 解释器（改一行立刻跑） | `pxi app.px` |
| `pxfmt.exe` | 格式化器 | `pxfmt app.px`（stdout）/ `pxfmt -w app.px`（原地） |
| `pxlint.exe` | 静态检查 | `pxlint app.px` |
| `pxlsp.exe` | LSP 服务器（补全/悬停/跳转/诊断） | 编辑器里配 stdio LSP，命令填 `pxlsp.exe` |
| `pxcheck.exe` | 诊断子进程（`pxlsp` 的深度诊断后端） | 设 `PX_PXCHECK=<路径>\pxcheck.exe` |
| `pxtest.exe` | 测试运行器 | `pxtest tests/` |

（这些与同目录上层的 Linux 版 `bootstrap/pxc`、`bootstrap/pxi` … 一一对应，只是目标平台不同。）

## 三个已验证的等价性（2026-12-01，wine 8.0）

```
pxfmt.exe  对 examples/hello.px 的格式化输出  == Linux 版逐字节一致（216 B）
pxlint.exe 对同一文件的结论                 == "0 错误, 0 警告"
pxlsp.exe  initialize 响应                  == Linux 版逐字节一致（256 B）
pxc.exe    --emit-c 产物                    == Linux 宿主产出逐字节一致
pxi.exe    --version                        == 同一版本串
```

## 重新生成

```bash
tools/win32/build_bootstrap_win.sh            # 全套构建 + 安装到 bootstrap/win32
tools/win32/build_bootstrap_win.sh --check    # 只构建到 /tmp/winboot 并逐个冒烟
tools/win32/build_bootstrap_win.sh --only pxfmt
```

前置：`x86_64-w64-mingw32-gcc`（zig 提供的交叉包装器）在 PATH；脚本会自动预热
`.rtcache` 里的 Windows 运行时对象。

## 两条 Windows 特有的坑（做这套工具时踩出来的）

1. **`pxc.exe` / `pxi.exe` 不能「在现场用 `.px` 生成」**——它们本身就是编译器/解释器，
   于是走的是仓库里已有的 C 产物基准（`selfhost/golden/compiler.c`）+ 同一套 Windows
   运行时对象**交叉链接**（`tools/win32/build_pxc_win.sh`、`build_pxi_win.sh`）。
2. **标准流必须是二进制（重定向时）**——CRT 默认文本模式会把 `\r\n` 翻成 `\n`，
   LSP 的 `Content-Length: …\r\n\r\n` 定界符会被吃掉（实测：97 字节输入读成 95 字节，
   `pxlsp.exe` 直接**零输出退出**）。修法见 `runtime/win32/shim/win32_compat.c`
   的 `px_win_ctor`：`_isatty()` 为假时对 0/1/2 调 `_setmode(_O_BINARY)`；
   真控制台仍保留文本模式（否则 Win32 控制台阶梯错行）。

## 已知边界

- `pxc.exe` 吐出的 C 仍需要一个 C 编译器才能变成 exe（Windows 侧用
  `tools/win32/px.cmd build`，它自动挑 `PX_CC` / `x86_64-w64-mingw32-gcc` / `zig`）。
- `pxlsp.exe` 的深度诊断要 `pxcheck.exe`；没有它时补全/悬停仍可用，诊断降级为空。
- 这些产物**不签名** ⇒ 首次运行可能被 SmartScreen 拦；见 `docs/PORTING_WINDOWS.md` §5 第 7 条。
