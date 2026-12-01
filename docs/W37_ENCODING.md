# W37 · Windows 默认存档（UTF-8 BOM / CRLF）必须直接能编译

> 起点：W35 §4 顺手查到「UTF-8 带 BOM 的 `.px` 直接跑不了（`R1001: 未定义变量: 'print'`）」，
> 当时只记为「下一步」，没动。本轮把它连同**同源的 CRLF** 一起治掉。

## 1. 两个缺陷，一句话各说清

| 输入 | 修之前 | 为什么用户看不出来 |
|---|---|---|
| `EF BB BF` + `print("x")` | 编译轨 `E L002: 未定义变量: 'print'`；解释轨 `R1001: 未定义变量: '\ufeffprint'` | 报错指向 `print`（一个显然存在的内建），编码问题零提示 |
| `print("x")\r\n` | `E1001: 非法字符: '\r'` | 报错指向「非法字符」，且**每个** Windows 编辑器默认就是 CRLF |

两条都不是「Windows 专有」——它们**在 Linux 上同样复现**，只是 Linux 用户的编辑器默认不这么存盘，
所以从来没人踩到。实测（本轮，Linux，`bootstrap/pxi` 旧件）：

```
$ printf '\xef\xbb\xbfprint("BOM OK")\n' > bom.px
$ bootstrap/pxi bom.px
运行时错误 [<top> 行1]: R1001: 未定义变量: '﻿print'
$ printf 'print("CRLF OK")\r\n' > crlf.px
$ bootstrap/pxi crlf.px
错误: 1:18: 词法错误 E1001: 非法字符: '\r'
```

**对 Windows 用户的实际影响**：装好包，用记事本写第一个 `hello.px`（记事本默认 UTF-8 with BOM，
行尾 CRLF），`px build` 直接红，而错误信息与编码毫无关系。

## 2. 修法：归一化放在「词法入口」，且只做两件事

`selfhost/pxlexer.px` 与 `tools/fmtlexer.px`（pxfmt/pxdoc 共用）各加一个入口函数：

```
def normalize_source(src):
    var s = src
    if len(s) > 0 and s[0] == "\u{feff}":
        s = s[1:]                      # 只剥**开头一个** BOM
    if contains(s, "\r\n"):
        s = replace(s, "\r\n", "\n")   # 只把 CRLF → LF
    return s
```

`lex_tokens` 第一行改成 `var src = normalize_source(src_in)`，其余逻辑一字未动。

为什么放这里而不是「读文件时」：
* `lex_tokens` 是编译器 / 解释器 / pxlint / pxlsp / pxfmt / pxdoc **唯一的**源码入口
  （`read_file` 的结果直接喂它），一处改，全轨生效，含 `import` 进来的每一个文件；
* 放 `read_file` 会污染「读二进制/读数据文件」的语义。

为什么口径要这么窄：
* 只剥开头一个 BOM —— 连写两个必须仍然报错（否则「开头有垃圾」会被静默吞掉）；
* 只把 `\r\n` 归一，孤立 `\r` 仍报 `E1001` —— 否则「行尾多余字符」这类缺陷永远不被发现。

## 3. 判据（本轮新门 `tests/win32/run_w37_encoding.sh`，进 `run_all.sh` ⑯）

| # | 判据 | 为什么非得是它 |
|---|---|---|
| ① | LF / BOM / CRLF 三种存档编出的 **C 产物逐字节相同** | 归一化若改变了任何 token 位置或字符串内容，这条必红 |
| ② | `pxi`（解释轨）跑 BOM、CRLF 各一次 ⇒ rc=0 | pxc 与 pxi 是**两个不同产物、不同构建历史**（W36 就栽在这） |
| ③ | `pxlint` 对两种存档都不得报 `E L002` | `px build` 的构建前定义检查走的就是它，它不修用户照样被拒 |
| ④ | 负控 A：两个 BOM ⇒ 必须失败 | 证明「只剥开头一个」 |
| ⑤ | 负控 B：孤立 `\r` ⇒ 必须失败 | 证明没有把 `\r` 当空白一概吞掉 |
| ⑥ | 带 BOM 的 `import` 模块能编能跑 | `lex_tokens` 是逐文件入口，import 链不能例外 |

## 4. 真机判据（`selfcheck.cmd` 从 8 项扩到 11 项）

新增三项，全部走包内真实二进制：

```
[case 7/11]  bom    (verify\bom.px)    ← bin\pxc.exe 编译 + 运行
[case 8/11]  crlf   (verify\crlf.px)   ← bin\pxc.exe 编译 + 运行
[case 10/11] bomi   (bin\pxi.exe verify\bom.px)
```

`verify\bom.px` 与 `verify\crlf.px` 是**按字节**入库的两个存档样本（`od -c` 可复核），
不从运行期生成 —— 生成逻辑本身就是被测对象的一部分。

## 5. 编译器链的连带成本（必须同批完成）

改 `selfhost/pxlexer.px` 会改源码链指纹 `PXSRC-*`，因此：

```
bootstrap/pxc build selfhost/compiler.px > selfhost/golden/compiler.c   # 重定基
./selfhost/rebake_bin.sh --rebake-all                                   # 14 件全部重烘
./selfhost/rebake_bin.sh --check-all                                    # 指纹门必须全绿
```

而且 `--rebake-all` 不是形式主义：**本轮实测它抓到了 7/14 件陈旧**（旧指纹），
其中就包括 `pxlint` —— 不重烘它，`px build` 的构建前检查会继续把 BOM 文件判死（实测复现过一次）。

## 6. 真机验收（Windows 11 Home China · ACP=936 · D:\tmp 下）抓到的两件事

### 6.1 随包样本自己写错了（**判据对着「要发出去的那一份」的又一次实证**）

第一次真机跑 `selfcheck.cmd -only bom`：

```
[case 7/11] bom  (verify\bom.px)
  FAIL  build rc=3  -- no exe produced
  ---- build log ----
  错误: 3:23: 词法错误 E1005: Unicode 转义须为 \u{XXXX} 形式
```

原因很蠢：`tests/win32/bom.px` 的注释我写成了 `rem ...`，而 PuXian 的注释是 `#`。
于是整个文件当代码解析，注释里的 `"\ufeffprint"` 触发 E1005。

Linux 侧门全绿，因为它用的是**脚本里现造**的 fixture；随包那两个样本从没被编译过。
修法不只是改注释 —— 门里加了第 ⑦ 项：**直接编译 `tests/win32/bom.px` 与 `crlf.px` 本身**，
让「要发出去的那一份」永远进判据。

### 6.2 `build_bootstrap_win.sh` 一直在拷一个不存在的 `/tmp/pxi.exe`

真机第二轮暴露出更严重的一条：用 `--skip-build` 打包后，包里的 `bin/pxi.exe`
是 **00:40 的老货**（`sha256 1a7bf95e…`，正是 W36 查出的「W11 之前的 pxi.exe」，
导入 CRT `_mkdir`）—— 也就是 W36 刚修好的问题会**从另一个入口回来**。

根因：`build_bootstrap_win.sh` 的 pxi 步骤是 `cp -f /tmp/pxi.exe`，
而 `build_pxi_win.sh` **从来不写** `/tmp/pxi.exe`（它写 `selfhost/build/interp.exe`）。
所以那一行拷的是 `/tmp` 里某个陈年遗留物，拷不到也**不报错**（`[ -f … ] && cp` 不是判据）。

修法（两层）：
1. 改成取 `selfhost/build/interp.exe`，缺失即 `exit 5`；
2. 安装前新增**垫片自检**：`bin/*.exe` 任何一个导入 CRT `_mkdir` ⇒ 拒绝安装（`exit 8`）。

这条同时解释了 W36 的谜团：0.3.9/0.3.10 里那个老 pxi 不是「忘了重编」，
而是**这条拷贝路径从来就没拷对过**。

## 7. 真机结果（Windows 11 Home China · ACP=936 · 包内二进制 · `D:\tmp` 下）

`selfcheck.cmd` **11/11 全绿**（0.3.12，包内 `bin/`，zig 0.16.0 在 PATH）：

```
[case 1/11] hello     PASS   [case 2/11] trycatch  PASS
[case 3/11] afunix    PASS   [case 4/11] paths     PASS
[case 5/11] spawn     PASS   [case 6/11] net       PASS
[case 7/11] bom       PASS   ← 新增：pxc 编译 BOM 源
[case 8/11] crlf      PASS   ← 新增：pxc 编译 CRLF 源
[case 9/11] interp    PASS   ← pxi 解释轨跑 paths.px
[case 10/11] bomi     PASS   ← 新增：pxi 解释轨跑 BOM 源
[case 11/11] tools    PASS   ← 7 个 exe 全部可启动
IOCP RESULT: nfail=0        IOCP VERDICT: PASS
 RESULT: ALL PASS   -- 11/11 cases
```

端到端「像用户那样写第一个程序」（真机实测，逐步核过字节与输出）：

| 步骤 | 实测 |
|---|---|
| 用 `UTF8Encoding($true)` + `\r\n` 写 `D:\tmp\w37\np\记事本默认.px`（= 记事本默认存档，文件名含中文） | 头 3 字节 `239,187,191`，长度 24 |
| `px.cmd build ... -o out.exe` | `build OK (3423744 B)`，`[3/3] link` 正常 |
| 运行 `out.exe` | `NOTEPAD OK` |
| `bin\pxi.exe 记事本默认.px`（解释轨） | `NOTEPAD OK` |
| `bin\pxfmt.exe -w "fmt 样本.px"`（BOM+CRLF+空格中文名） | 格式化成功；格式化后头 3 字节 `112,114,105`（= `pri`，BOM 已去除），长度 20（CRLF→LF） |
| 格式化后的文件再跑 `pxi` / `pxc` | `NOTEPAD OK` / 正常 emit-C |

> 一句话：**「记事本里写第一个 PuXian 程序，双击就能跑」这条路，今天在真机上第一次走通。**


