# W32/W33 · 发行包「旧对象出厂」与真机路径/套接字修复

> 起因：2026-12-01 15:30 真机验收（Windows 11 / ACP=936 / zig 0.16.0）。
> 本文记录**只有真机才暴露**的三个缺陷，以及一条长期存在的「测试绿的 ≠ 发出去的」结构性问题。

---

## 1. 根因（P0）：打包脚本选到了最旧的一份 runtime

`make_wintool_pkg.sh` / `build_pxc_win.sh` 选 `.rtcache` 目录的判据是：

```bash
BEST=""; BESTN=0
for d in "$ROOT"/.rtcache/*/; do
    [ -f "$d/win32_compat.o" ] || continue
    n=$(ls "$d"/*.o | wc -l)
    if [ "$n" -gt "$BESTN" ]; then BESTN="$n"; BEST="$d"; fi
done
```

问题有两层：

1. **.rtcache 里有多个目录同为 27 个 .o**（不同时期的 `--full` 构建），
2. `$ROOT/.rtcache/*/` 按**字典序**展开，而判断是**严格大于** ⇒ 第一个达到最大值的
   目录被留下，也就是**字典序最小 = 最旧**的那个。

实测结果（本机 .rtcache，2026-12-01）：

| 目录 | mtime | runtime.o 引用 `px_win_mkdir` |
|---|---|---|
| `0022862fd8a6ec61` | 01:10 | ✗（W11 之前） |
| `19d970364587d112` | 00:39 | ✗ |
| `056f0b36ab7f7fa9` | 06:11 | ✓ |
| `b04b245b733835db` | 12:14 | ✓ |

`0.2.0` ~ `0.3.5` **每一个发行包的 `lib/` 都来自 `0022862fd8a6ec61`**（逐字节相同）：

```
dist/PuXianWin-0.3.5-x86_64/lib/runtime.o      == .rtcache/0022862fd8a6ec61/runtime.o
dist/PuXianWin-0.3.5-x86_64/lib/win32_compat.o == .rtcache/0022862fd8a6ec61/win32_compat.o
dist/PuXianWin-0.3.5-x86_64/lib/vm.o           == .rtcache/0022862fd8a6ec61/vm.o
```

⇒ 包里是 **W11 路径层之前**的运行时：`mkdir/stat/unlink/opendir` 全部走 CRT 的 ANSI 版本
（`__imp__mkdir`、`stat64i32`），`px_win_path_w()` 根本没被链接进去。

### 为什么 wine 一直绿

wine 在 `LANG=C.UTF-8` 下把 **ACP 当作 65001**，于是「ANSI 路径」恰好等价于「UTF-8 路径」。
`make_wintool_pkg.sh` 的 wine 冒烟、`selfcheck`、`run_all` 里所有路径用例因此全绿 —— 它们
测的是 **最新缓存里的对象**，而发货的是 **最旧缓存里的对象**。两边都绿，只有真机露。

真机（ACP=936）的表现：

```
PASS mkdir_cn vp_root/测试 目录
FAIL mkdir_sub vp_root/测试 目录/子 目录
运行时错误 [<top> 行44]: io: 写入文件失败 vp_root/测试 目录/文件 名.txt
```

磁盘上实际创建出来的是 `vp_root\娴嬭瘯 鐩綍` —— UTF-8 字节被按 GBK 解释。

### 修法

1. 新增 `tools/win32/pick_rtdir.sh`：判据从「.o 最多的目录」改成
   **「最新的**合格**目录」**，合格 = ①含 `win32_compat.o` ②`.o ≥ 24` ③`runtime.o` 引用
   `px_win_mkdir` ④`win32_compat.o` 导出 `px_win_path_w` ⑤两个 `.o` 都不比对应源文件旧。
2. `make_wintool_pkg.sh` / `build_pxc_win.sh` 改为调用它。
3. 新增 `tests/win32/audit_pkg.sh`：打包后审计（objs.rsp 完整性、两条路径层指纹、
   与选中目录**逐字节**比对、PE 魔数、verify/ 齐全）。
4. `make_wintool_pkg.sh` 在 zip 之前跑审计，**不通过就拒绝打包**。
5. 新增门 ⑮ `tests/win32/run_w32_pkg_audit.sh` 进 `run_all.sh`：
   审计 + **负控**（把老 `runtime.o` 塞进包里，审计必须变红）。

---

## 2. AF_UNIX 端点 `stat` 失败（W33）

真机上 AF_UNIX **原生可用**（`CreateIoCompletionPort`/`AcceptEx` 全 PASS，说明是 Win10 1803+）。
但 `w08_afunix` 第 0 条判据红：

```
FAIL 0 套接字就绪 path=w08_afunix.sock
```

而 socket 文件确实已经创建出来了：

```
Mode     Length Name
-a---l        0 w08_afunix.sock      ← Attributes = Archive, ReparsePoint
```

原因：Windows 的 unix 套接字端点在文件系统里是一个 **reparse point，打不开**：

```
[IO.File]::Open(path) → "The file cannot be accessed by the system."
```

而 `px_win_stat()` 用 `CreateFileW(FILE_READ_ATTRIBUTES)` 取信息 ⇒ 必然失败 ⇒
`file_stat("x.sock")` 返回 null ⇒ 测试里 `wait_sock()` 等 5 秒后放弃。
POSIX 下 `stat("x.sock")` 是**成功**的（`S_IFSOCK`），所以这是移植缺陷，不是测试太苛刻。

修法：`CreateFileW` 失败时退回 `GetFileAttributesExW`（只读属性、不打开句柄）。
属性里带 `ReparsePoint` 且打不开 ⇒ 报 `S_IFSOCK`（与 Linux 一致：`is_file`/`is_dir` 都为假）。

## 3. AF_UNIX `connect` 对「路径不存在」的 errno（W33）

真机上原生档 `connect()` 到不存在的路径返回 `WSAECONNREFUSED` ⇒ `errno=107`
（Windows CRT 的 `ECONNREFUSED` 就是 107），而 POSIX 是 `ENOENT(2)`；
降级档（读端口文件）本来就是 `ENOENT`。两个档对外语义分叉 ⇒ 判据「Linux 与 Windows
逐字节一致」不成立。

修法：原生档 `connect` 之前先 `GetFileAttributesW` 查存在性，不存在直接 `ENOENT`
（存在但没人在听仍然 `ECONNREFUSED`，与 Linux 语义一致）。

---

## 4. 复验结果（真机，Windows 11 / ACP=936）

| 版本 | 结果 |
|---|---|
| 0.3.4（wine 预演） | `ALL PASS -- 5 cases` —— **假绿**（2 个用例整段没输出，却被算成通过） |
| 0.3.5（真机，fail-closed） | `5 PASS / 2 FAIL` —— afunix / paths 真红 |
| 0.3.6（换掉旧对象） | `6 PASS / 1 FAIL` —— **paths 转绿**，afunix 仍红（stat 打不开端点） |
| 0.3.7（stat/connect 修好） | 见本节末尾「复验记录」 |

0.3.6 的 `paths` 转绿是本轮最关键的证据：**同一台机器、同一份源码，只把 `lib/` 换成本次
构建的对象，中文路径用例就从红变绿** ⇒ 根因认定成立。

---

## 5. 教训（写进纪律）

1. **判据要能分辨「哪一份对象」**。只看「能跑」不够；改 Windows 平台代码时，
   wine 的 ACP 会掩盖整类 ANSI/UTF-8 缺陷 —— 必须有一条**静态可比对**的指纹
   （这里是 `nm` 里的 `px_win_mkdir` / `px_win_path_w`）。
2. **缓存选择必须带「新鲜度 + 合格性」，不能只看数量**。并列时按字典序取第一个是
  最坏的默认值（取到最旧的）。
3. **打包后审计，再打包**。审计脚本自己也要有负控（塞老对象必须红）。
4. 测试要在**干净目录**里跑：`vp_root/`、`*.sock` 残留会让下一轮测试误红
   （本轮 afunix 的第一次红就是这么来的）。
