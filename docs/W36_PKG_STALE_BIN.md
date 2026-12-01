# W36 · 真机中文路径乱码的**真因**：发行包里的 `pxi.exe` 是 W11 之前的产物（已修）

> 一句话：W35 判「解释轨里多了一次 UTF-8→宽 的 ACP 转换」——**判断错了**。
> 代码一行问题都没有；是 **0.3.9 的 `bin/pxi.exe` 是 2026-12-01 01:16 编的老二进制**
> （W11 路径层之前），它导入 CRT 的 `_mkdir`（ANSI，按 ACP 解释字节），
> 所以真机（ACP=936）上中文名落盘成乱码。wine（ACP=65001）对此**结构性无感**。
>
> 同时查出：0.3.10 里 `pxfmt/pxlint/pxlsp/pxcheck/pxtest` 五个工具**也还是那批老产物**
> （打包脚本对它们只做「从 `bootstrap/win32/` 复制」，从不重建）。

---

## 1. 证据链（可逐条复核）

### 1a. 包里的 pxi.exe 与 bootstrap 里那份**逐字节相同**

```
sha256  dist/PuXianWin-0.3.9-x86_64/bin/pxi.exe      1a7bf95e271729c79aada23d99143aa4035d75813012cf66d04e79817288fb2b
sha256  bootstrap/win32/pxi.exe                      1a7bf95e271729c79aada23d99143aa4035d75813012cf66d04e79817288fb2b
mtime   bootstrap/win32/pxi.exe                      2026-12-01 01:16      ← W11（01:41）之前
size                                                  4,240,896 B
```

对照 0.3.10（同一天 16:49 打的包）：

```
sha256  dist/PuXianWin-0.3.10-x86_64/bin/pxi.exe     924b07bac8b19958f9d55f5f5c5c62cad96fe4e132ce5399b3eb15c0398960f6
size                                                  4,280,320 B
```

### 1b. 导入表是决定性判据（`strings -a <exe> | grep -x`）

| 二进制 | `_mkdir`（CRT ANSI） | `CreateDirectoryW`（垫片宽版） |
|---|---|---|
| `bootstrap/win32/pxi.exe`（01:16） | **1** | 0 |
| `0.3.9/bin/pxi.exe`（=上一行） | **1** | 0 |
| `0.3.10/bin/pxi.exe`（16:49 重编） | 0 | **1** |
| `0.3.10/bin/pxc.exe` | 0 | **1** |
| `0.3.10/bin/pxfmt.exe` | **1** | 0 |
| `0.3.10/bin/pxlint.exe` | **1** | 0 |
| `0.3.10/bin/pxlsp.exe` | **1** | 0 |
| `0.3.10/bin/pxcheck.exe` | **1** | 0 |
| `0.3.10/bin/pxtest.exe` | **1** | 0 |

`_mkdir` = `char*` + `CP_ACP` 解释 ⇒ 把 `.px` 里的 UTF-8 字节按 936 解码 ⇒ 乱码。
垫片版走 `px_win_mkdir → px_win_path_w → CreateDirectoryW`，绝不会导入 `_mkdir`。

---

## 2. W35 为什么判错（错误路径复盘，值得记住）

W35 §3 排除「pxi.exe 是陈旧产物」用的是：

```
重跑 build_pxi_win.sh --no-install  →  sha256 924b07ba…  「与包内一致」⇒ 排除
```

**`924b07ba` 是那次刚重编出来的文件（= `selfhost/build/interp.exe`），
包里那个是 `1a7bf95e`。** 把「刚编出来的」和「刚编出来的」比，当然相同 ——
被比较的两者里**没有一个是发行包里的那一份**。这与 W32（比的是「最新对象」而不是
「包里的对象」）是同一类错误：**判据取错了对象，比得越认真越糟。**

正确的比法只有一句：**拿 `dist/<包>/bin/pxi.exe` 的 sha256 去比。**

---

## 3. 真机 A/B（同一台机、同一份 `.px`、只换 `pxi.exe`）

Windows 11，`chcp` = `Active code page: 936`，脚本：`mkdir("…/中文 目录")` + 读一个
PowerShell 建的 `中文.txt`。

**A. 0.3.9 的 pxi.exe（老）**

```
lit_hex 443a2f746d702f7733352f742fe4b8ade6968720e79baee5bd95     ← 字面量本身是正确的 UTF-8
mk_rc true
磁盘名字码点  28051,57695,26499,32,37929,57788,32141              ← 乱码（PUA 都出来了）
read_file("…/中文.txt")   → ERROR R2001: … No such file or directory
list_dir 返回的字节  d6d0cec42e747874                            ← GBK 字节，不是 UTF-8
```

**B. 0.3.10 的 pxi.exe（16:49 重编的那份）**

```
磁盘名字码点  20013,25991,32,30446,24405                          ← 中文 目录 ✅
read_file("…/中文.txt")   → PS-MADE                              ← 读到了 ✅
list_dir 返回的字节  e4b8ade6968720e79baee5bd95                   ← UTF-8 ✅
```

⇒ **同一份源码、同一台机，差异只在 `pxi.exe` 这一个文件是几点的产物。**
代码无罪，是发的货不对。

---

## 4. 为什么会发出老产物

`tools/win32/make_wintool_pkg.sh` 两条路径：

1. **正常路径**：`build_pxi_win.sh --no-install` 现编 → 拷 `selfhost/build/interp.exe`。
   `tools/px build` 有「工具链 memo / stamp」判据（`find -newer` 形状），
   在源与 stamp 的相对新旧上判「已是最新」时会跳过重编 ⇒ 拷到的还是旧 `interp.exe`。
2. **`--skip-build` 路径**：直接从 `bootstrap/win32/` 拷 —— 那里面就是 01:16 的老货。

第 2 条对 `pxfmt/pxlint/pxlsp/pxcheck/pxtest` 是**唯一**路径（打包脚本从不重建它们），
所以 0.3.10 的这 5 个工具至今仍是 W11 之前的老产物。

---

## 5. 修法（四层，都是「让这一类不可能再发出去」）

| # | 位置 | 内容 |
|---|---|---|
| 1 | `bootstrap/win32/` | 5 个工具 + pxi **重新交叉编译**（当前源码，垫片生效） |
| 2 | `tests/win32/audit_pkg.sh` 新增第 7 项 | `bin/*.exe` 里**任何**一个导入 CRT `_mkdir` ⇒ `AUDIT FAIL`，拒绝出包 |
| 3 | `tools/win32/make_wintool_pkg.sh` | `--skip-build` 分支复制后立刻查导入表，命中 `_mkdir` 直接 `exit 1` |
| 4 | `tools/win32/selfcheck.cmd` | 新增第 8 项 `interp`：用 `bin\pxi.exe` 跑一遍 `paths.px`，必须 `PATHS OK`（解释轨此前**没有任何判据**） |

四层里第 2 层是真正的闸门：它不关心「为什么变旧」，只关心**包里装的是什么**。

---

## 6. 判据纪律（这次必须落下的那条）

`.px` 自己 `list_dir` 再断言，是**自洽判据**：它和被测对象用同一套转换，
乱码时两边一起错、一起绿。W35 的真机现象就是这么骗过所有既有门的。

⇒ 真机验收必须**从磁盘侧**核对名字（PowerShell 读 `Name` 再取码点），
  并且**两条轨各跑一次**、逐码点比对：

```powershell
Get-ChildItem D:\tmp\w36\t | ForEach-Object {
  ($_.Name.ToCharArray() | ForEach-Object { [int]$_ }) -join ','
}
```

期望 `20013,25991,32,30446,24405`（`中文 目录`）。出现 `28xxx,57xxx,…` 就是乱码。

---

## 7. 仍未处理（如实登记）

* **UTF-8 带 BOM 的 `.px` 跑不了**（W35 §4）：`pxi` 与 `pxc` 都把 `EF BB BF` 当标识符的一部分
  ⇒ `R1001: 未定义变量: 'print'`。记事本 / VS Code「UTF-8 with BOM」默认就带 BOM，
  中文用户高概率撞上。修法独立（读源时跳 BOM），**本轮未做**。
* `--skip-build` 这条打包路径本身仍然危险（它信任 `bootstrap/win32/` 的年龄）。
  本轮只加了「导入表硬拦」这一层；更彻底的做法是让 `--skip-build` 也校验产物时间戳
  不早于 `runtime/win32/shim/win32_compat.c`，留作下一步。

---

## 8. 真机验收（Windows 11 / ACP=936 / `D:\tmp\w36`，包 0.3.11）

### 8.1 `selfcheck.cmd` 8/8（新增的 `interp` 项就是这次的主角）

```
[case 1/8] hello     PASS  rc=0  exe=3423744B  found "HELLO"
[case 2/8] trycatch  PASS  found "W01 TRY/CATCH ALL PASSED"
[case 3/8] afunix    PASS  found "W08"
[case 4/8] paths     PASS  found "PATHS OK"
[case 5/8] spawn     PASS  found "W13 DONE"
[case 6/8] net       PASS  found "NET OK"
[case 7/8] interp    PASS  rc=0  log=533B  found "PATHS OK"     ← 解释轨，此前零判据
[case 8/8] tools     PASS  all 7 binaries ran
EXPECT=8
RESULT: ALL PASS   -- 8/8 cases
```

（同时 `IOCP RESULT: nfail=0`、`IOCP VERDICT: PASS`；AcceptEx 完成包 `ok=1 key=1 err=997`。）

### 8.2 磁盘侧核对（不信 `.px` 自己的 `list_dir`）

两条轨各建一次，名字逐码点相同：

```
中文测试\子目录一        CP=23376,30446,24405,19968
中文测试\子目录一\文件.txt CP=25991,20214,46,116,116,120,116
D:\tmp\w36 全树扫描「含 PUA(U+E000..U+F8FF) 的名字」 ⇒ 0 个
```

### 8.3 >260 字符长路径（wine 测不了的那一格）

```
路径长度 364 字符，40 层中文目录
编译轨：write+read OK（"deep2"）
解释轨：write+read OK（"deep2"）
PowerShell 侧用 \\?\ 前缀复核：[IO.File]::Exists = True，内容 = deep2
```

### 8.4 工具也在中文+空格路径下验过

`bin\pxfmt.exe -w "D:\tmp\w36\中文测试\fmt 样本.px"` → 原地格式化成功，
文件名**没变**（CP=102,109,116,32,26679,26412,46,112,120），内容正确。

### 8.5 顺带发现（记账，未修）

工具的**控制台提示**是 UTF-8 字节直写，936 代码页下显示成 `已格式化: D:\tmp\w36\???`
—— 只是**显示**问题（文件操作本身正确）。要彻底解决需 `WriteConsoleW`，
属体验项，不影响判据。

---

## 9. 新闸门当天就抓到一次真回归（这就是它的价值）

改完 `audit_pkg.sh` 后第一次用 `--skip-build` 打包：

```
OK    bin/pxi.exe 是 PE 可执行（4240896 字节）
FAIL  bin/ 里有未链垫片的老产物（导入 CRT _mkdir ⇒ 真机中文路径会乱码）: pxc.exe pxi.exe
AUDIT FAIL (1 项)
错误: 包内容审计未通过，拒绝打包
```

原因：`bootstrap/win32/` 里的 `pxc.exe` / `pxi.exe` **本身也还是 01:15/01:16 的老货**
（此前只重建了 5 个 .px 工具）。⇒ 用当前源码重编这两者，`bootstrap/win32/` 与
`dist/*/bin/` 同步更新，重打：

```
bin/ 全部 8 个 exe 已链垫片（无 CRT _mkdir 导入）      AUDIT PASS
dist/PuXianWin-0.3.11-x86_64.zip   14,719,004 B
```

**没有这道闸门，这次的 0.3.11 就会把 0.3.9 那个错再发一遍。**
