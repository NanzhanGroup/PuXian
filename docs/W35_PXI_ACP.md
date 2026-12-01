# W35 · 真机 ACP=936 下 `pxi.exe` 把中文路径写成乱码（**未修，开着的 P0**）

> 状态：**发现并定性完成，修复未落地**。本文只记已证实的部分与下一步要验的假设，
> 不给「大概是这样」当结论。
> 触发场景：真机 Windows 11（ACP=936）上跑 `tests/win32/w11_paths.px` 与包内
> `verify/paths.px`。wine 台架**永远看不见**（wine 的 ACP 跟着 `LANG`，容器里是 65001）。

---

## 1. 现象（真机实测，D:\tmp\pxw = 0.3.9 包解压）

```
D:\tmp\pxw> bin\pxi.exe verify\paths.px
PASS mkdir_cn vp_root/测试 目录
FAIL mkdir_sub vp_root/测试 目录/子 目录
运行时错误 [<top> 行44]: io: 写入文件失败 vp_root/测试 目录/文件 名.txt
```

磁盘上**真的存在**这个目录，但名字是乱码：

```
NAME=[娴嬭瘯 鐩綍]  CODES=23092,23341,30255,32,37929,57788,32141
```

`娴嬭瘯 鐩綍` 正是「`测试 目录` 的 UTF-8 字节被按 GBK 解」的结果
（E6 B5 8B → 娴, E8 AF 95 → 嬭···）。所以：

* `mkdir` 落盘的是「UTF-8 字节当成 ACP 解释」的名字；
* `is_dir` / `list_dir` 用同一套反向转换 ⇒ 自己看自己**自洽**，断言 `mkdir_cn` 反而 PASS；
* `write_file` 走的是另一条（正确的）路径转换 ⇒ 找不到父目录 ⇒ 失败。

**同一台机、同一份 `.px`、只换执行轨**：

| 执行方式 | 磁盘名 | 码点 |
|---|---|---|
| `px build t_cn.px` → 运行 `build\t_cn.exe` | `测试 目录` | 27979,35797,32,30446,24405 ✅ |
| `bin\pxi.exe t_cn.px`（`px run` 的解释轨） | `娴嬭瘯 鐩綍` | 23092,23341,30255,··· ❌ |

同一次运行里 `list_dir` 的返回在两边都是 `[测试 目录]`（各自自洽）——
**这就是它为什么能在所有既有门里一直是绿的**：判据和被测对象用的是同一套转换。

## 2. 为什么以前没被发现

1. **wine 的 ACP = 65001**（`pxwin` 固定 `LANG=LC_ALL=C.UTF-8`，W11 已记）。
   「UTF-8 当 ACP」与「UTF-8 当 UTF-8」在 65001 下**完全等价** ⇒ 台架必绿。
2. **`selfcheck.cmd` 的 `paths` 用例走的是编译轨**（`px build` 再运行 exe，用的是包里
   `lib/*.o`）。所以真机上它一直是 PASS，掩盖了解释轨的分叉。
3. 真机验收（W32/W33）只跑了 `selfcheck`（编译轨）与 HTTP 基线（ASCII 路径），
   没有一条判据在真机上跑过「解释轨 + 非 ASCII 路径」。

## 3. 已经排除的解释（都做了实验）

| 假设 | 实验 | 结论 |
|---|---|---|
| 发行包裹着旧运行时（W32 那类） | `audit_pkg.sh` + `pick_rtdir.sh --probe`；包内 `lib/` 与 `.rtcache/27337ac50b99eb53` 逐字节一致 | 排除 |
| `pxi.exe` 是陈旧产物、没跟着重编 | 重新跑 `build_pxi_win.sh --no-install`，与包内 `pxi.exe` **sha256 完全相同**（`924b07ba…`） | 排除（是现编的） |
| 链了别的 `.rtcache` 目录 | `bash -x tools/px build --target x86_64-windows --full selfhost/interp.px` 抓链接命令：**636 处引用全是 `27337ac50b99eb53`**，与 `lib/` 同源 | 排除 |
| 构建缓存没失效（第二层缓存） | `mv .buildcache` 后重编，哈希仍相同；`mv` 掉 `27337…` 后仍能编出同一哈希 | 排除（缓存不是原因） |
| 走 CRT 的 ANSI `_mkdir` | 包里 `pxi.exe` / `pxc.exe` 的导入表：`CreateDirectoryW=1`、`_mkdir=0` | 排除（确实调宽 API） |

⇒ **两侧链的是同一批对象**，差异只能在「字符串怎么变成原生路径」这一层：
解释轨里 `.px` 字符串进入 C 原生函数时，有一次**无条件的 UTF-8→宽 当作 ACP** 的转换，
而编译轨没有这条转换。下一步就是到那一层加日志（见 §5）。

## 4. 顺带查到：UTF-8 **带 BOM** 的 .px 直接跑不了

真机（同样 ACP=936）：

```
cn1.px  （UTF-8 无 BOM） → 测试 OK                     exit=0
cn2.px  （UTF-8 带 BOM） → R1001: 未定义变量: 'print'   exit=1
```

BOM（`EF BB BF`）没有被剥掉，被当成标识符的一部分。
这对 Windows 用户是**高概率撞上**的事：记事本、VS Code 的「UTF-8 with BOM」、
不少中文编辑器默认就带 BOM。这条与 §1 独立，修法也独立（读源时跳 BOM）。

## 5. 下一步（要做的实验，按顺序）

1. **定位转换点**：在 `bin\pxi.exe` 与 `build\t_cn.exe` 两侧同时用
   `PX_WIN_PATH_DEBUG=1` 跑同一段 `.px`。实测差异：`t_cn.exe` 退出时打
   `[PuXian/win32] path: utf8->utf16=9 longpath_prefix=0 ansi_fallback=0`，
   `pxi.exe` **一行都不打** ⇒ 解释轨的运行时初始化/退出钩子与编译轨不同（这是线索 A）。
2. 在 `win32_compat.c` 的 `px_win_u8_to_w()` 里加一条「入参不是合法 UTF-8 时把前 8 字节
   打 hex」的调试输出 —— 如果 `pxi` 侧进来的已经是 GBK 字节，就能立刻看到。
3. 在 `bi_mkdir` / `bi_write_file` 入口打印 `path` 的原始字节 hex（同样只看一次）。
   （2)(3) 一起就能判定：**是「字符串被动过」还是「宽度转换选错 codepage」**。
4. 修好之后必须补的判据（**真机专属，wine 无法代替**）：
   * `verify/paths.px` 以 **解释轨** 跑一次，且**用 PowerShell 从磁盘侧核对真实名字**的码点
     （不能只信 `.px` 自己的 `list_dir` —— 自洽会骗人，这次就是被它骗的）；
   * 同一条用例再用**编译轨**跑一次，两条轨的磁盘名必须**逐码点相同**；
   * 负控：故意让两条轨不一致（例如沿用当前 `pxi`），门必须变红。

## 6. 影响面（说清楚，别夸大也别缩小）

* **坏**：`px run xxx.px`（解释轨）在任何非 ASCII 路径上会乱码落盘；中文目录里
  `write_file` 直接失败。中文 Windows 用户第一次拿来写「把结果存到 D:\我的项目\输出」
  就会撞上。
* **好**：`px build` 编译出的 exe 与 `lib/` 运行时是**对的**（本条已真机 A/B 证实）；
  `selfcheck` 7 项、`baseline.cmd`、HTTP 服务面都不受影响（路径全 ASCII 或走编译轨）。
* **wine 台架对此完全无感** —— 本条只能真机验，与 W30「绝对时延只能真机取」同一性质。
