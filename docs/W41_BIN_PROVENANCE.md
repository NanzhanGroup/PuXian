# W41 —— `--skip-build` 不再信任 exe 的年龄：产物 ↔ 源码来源校验

> 上位：`docs/W36_PKG_STALE_BIN.md` §145（「`--skip-build` 这条打包路径本身仍然危险」）
> 纪律依据：`docs/PORTING_WINDOWS.md` §5「判据必须对着要发出去的那一份取」——
> W32 取错目录 / W36 取错 exe / W37 取错 fixture 与 `/tmp/pxi.exe`，本轮是**同族第 4 次**。
> 环境：Linux 服务器（zig 0.16.0 + x86_64-w64-mingw32-gcc）· 2026-12-01 20:4x

---

## 0 结论（五句话）

1. **补上了 W36 留下的口子**：`make_wintool_pkg.sh --skip-build` 此前**无条件信任**
   `bootstrap/win32/*.exe` 的年龄（只查导入表）。现在对包内 **7 个自举工具**逐个校验
   「垫片指纹 + 产物 mtime 不早于输入源」，任一不通过就**拒绝打包**。
2. **门第一次跑就抓到一个「假通过」——是我自己写的**：校验前用 `cp -f` 拷进临时包，
   拷贝把 mtime 刷成「现在」，于是「产物比源码新」恒真；真仓库那一条带着 18:29 的老 exe
   照样 PASS。改成 `cp -p` 后立刻红。这条写进文档，防止下一个人再踩。
3. **校验立刻抓出真问题**：`bootstrap/win32` 的 7 个 exe 是 **18:29** 编的，而
   `runtime/runtime.c`（W40 的 accept 预算改动）是 **20:27**、`win32_compat.c`（W38）是 19:07
   ⇒ 这些产物**全都不含当前运行时**，而 0.3.13 包里的 `bin/` 就是它们。
4. **已按判据重建**：Windows 全量对象（新 `.rtcache/0c3525…`，27 个 `.o`）→
   `build_bootstrap_win.sh` 七个 exe（20:42，冒烟 7/7 + 垫片自检全 ✓）⇒ 门 4/4 PASS。
5. **打包链路验证**：`--skip-build --ver 0.3.14-test` 走完 1c 校验 + `audit_pkg` AUDIT PASS
   （zip 14,761,011 B，验证后已移出 `dist/`）。

---

## 1 改动

| 文件 | 改动 |
|---|---|
| `tools/win32/check_bin_src.sh` | **新增**。单产物校验：① `strings` 出现 CRT `_mkdir` ⇒ FAIL（未链垫片）；② 产物 mtime < 任一输入源 mtime ⇒ FAIL（源改了没重编）。`--src-set` 内置 7 个工具的源集合；`--root` 供门做夹具 |
| `tools/win32/check_pkg_bins.sh` | **新增**。对包内 `bin/{pxc,pxi,pxfmt,pxlint,pxlsp,pxcheck,pxtest}.exe` 逐个跑上面的校验，**且七个一个都不能少**（M525 · 2026-12-19 增第八件 `pxpar.exe`，TOOLS 清单同步 8 个；M532 · 2026-12-23 增第九件 `pxvm.exe`，TOOLS 同步 9 个） |
| `tools/win32/make_wintool_pkg.sh` | 新增步骤 **1c**：装包中途调用 `check_pkg_bins.sh`（普通构建与 `--skip-build` 都走）；`--skip-build` 的 `cp -f` → **`cp -p`**（保 mtime，否则判据恒真） |
| `tests/win32/run_w41_binprov.sh` | **新增门**：① 正向 ② 负控 A（只改新垫片源）③ 负控 B（产物带 `_mkdir`）④ 真仓库 7 个 exe 对当前源码 |

源集合口径（`check_bin_src.sh`）：

```
公共：runtime/*.c  runtime/*.h  runtime/win32/shim/**  selfhost/*.px
专属：pxc → selfhost/golden/compiler.c   pxi → selfhost/interp.px
      pxfmt/pxlint/pxlsp/pxcheck/pxtest → tools/<同名>.px
```

为什么公共集要带 `runtime/*`：pxc 是**把 runtime `.o` 链进 exe** 的（`build_pxc_win.sh`
直接 `"$BEST"/*.o`），五个自举工具同样链运行时 ⇒ 运行时源一改，7 个 exe 全都过期。
`.o` 侧的陈旧由 `pick_rtdir.sh` 管（已有 runtime.o/win32_compat.o 与源的 mtime 比较），
本轮不重复。

---

## 2 判据自证（`tests/win32/run_w41_binprov.sh`）

```
① 正向（产物 06-01 > 源 01-01）             PASS rc=0
② 负控 A：垫片源改新、产物没重编             PASS rc=1
③ 负控 B：产物导入 CRT _mkdir                PASS rc=1
④ 真仓库：bootstrap/win32 的 7 个 exe 对当前源码 PASS rc=0
W41 BINPROV: pass=4 fail=0
```

**重建前**（20:39 首跑）的真实输出——这正是门该干的事：

```
check_bin_src FAIL: …/pxc.exe 早于输入源（产物 2026-12-01 18:29:34 < runtime/runtime.c 2026-12-01 20:27:30）
…（pxi / pxfmt / pxlint / pxlsp / pxcheck 同）
W41 BINPROV: pass=3 fail=1
```

> ⚠ 第一次跑 ④ 是 **PASS**：因为门里用 `cp -f` 摆包，mtime 被刷新。改 `cp -p` 才红。
> 已在脚本注释里写明 —— 「拷贝动作会毁掉时间戳判据」是本轮第二个假通过。

---

## 3 重建与打包实测（2026-12-01 20:40–20:44）

| 步骤 | 命令 | 结果 |
|---|---|---|
| 1 | `tools/px build --full --target x86_64-windows examples/hello.px` | `hello.exe` 3,429,888 B；新对象目录 `0c352526973cfbdd`（27 `.o`，20:40:53） |
| 2 | `tools/win32/pick_rtdir.sh` | `0c3525…` 合格（runtime.o 20:40:53 ≥ 源 20:27:30） |
| 3 | `tools/win32/build_bootstrap_win.sh` | 7 个 exe 20:42；`pxwin --version` 7/7 有输出；垫片自检 7/7 ✓ |
| 4 | `run_w41_binprov.sh` | pass=4 fail=0 |
| 5 | `make_wintool_pkg.sh --ver 0.3.14-test --skip-build` | `check_pkg_bins OK` → `AUDIT PASS`（32 项 objs / lib 与 0c3525 逐字节 / bin 8 个 exe 无 `_mkdir`）→ zip 14,761,011 B |

> 说明：`--skip-build` 包里 `bin/` 的 7 个 exe 现在是 **20:42** 的新产物，
> 与仓库 `bootstrap/win32` 同一份（本轮提交会一起更新）。

---

## 4 没解决、也没声称解决的

- **mtime 是代理，不是内容指纹**：`git clone` 后所有文件 mtime 相同（checkout 时间），
  门在干净克隆上会「放行」；只有工作树里源改过才会红。要更强需要 `--build-id` /
  内容哈希清单（例如构建时写入 `bootstrap/win32/PROVENANCE.tsv`），属下一步。
- **`golden/compiler.c` 与 selfhost 源的漂移**：本门只看 mtime，不看「golden 是否由当前
  `.px` 重烤」——那条已由 `--rebake-all` / `--check` 系列门负责，不在这里重复。
- **win_loadgen.exe** 是每次打包现编的 C 压测器，不在自举工具链，1c 跳过（`audit_pkg`
  已验它是 PE）。
- 真机侧（W40 §6 的两轮风暴取证、时延基线回归）**本轮仍未做**：本轮会话没有设备执行通道
  （`device_exec` 工具不在会话里，网关卡被动控制=关），只做了服务器侧可判的部分。

---

## 5 复现（≈40 秒，除重建）

```bash
tests/win32/run_w41_binprov.sh        # rc=0 通过
tools/win32/check_pkg_bins.sh dist/PuXianWin-<ver>-x86_64   # 手工查一个包
```
