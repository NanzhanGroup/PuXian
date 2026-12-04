# m462_strings_mem · 反转 / 字符集裁剪 / 补齐 的分配炸弹收口（缺陷 1034 · M462）

## 1 缺陷复述

M460/M461 把 url 编解码与子串定位下沉到 C 层后，stdlib/strings.px 里还剩一组
「逐字符建临时串」的实现，全都落在每个服务都会走到的热路径上：

| 函数 | 旧实现 | 每个字符的代价 |
|---|---|---|
| `str_reverse` | `out = out + s[i]` 逐字符追加 | 1 个临时串 + 整串重拷（O(n²) 字节拷贝） |
| `trim_chars` / `trim_left_chars` / `trim_right_chars` | `contains(cutset, s[a:a+1])` | 1 个 1 字节串 + `contains` 再走一遍子串定位 |
| `pad_left` / `pad_right` | `out = c + out` / `out = out + c` 逐字符 | 每次补 1 字符都重拷整串（O(k·n)） |

8KB 串一次反转 ≈ 8192 个对象；`trim_chars` 全裁 ≈ 8192 个对象。YAML / 清单 /
HTTP 头处理全依赖它们。

## 2 改动

### runtime/runtime.c（+2 native）

- `str_reverse_utf8(s)` —— rune 轴反转，单次 malloc + 单次成串。
  边界按 UTF-8 续字节判定（`(b & 0xC0) == 0x80`），截断的多字节序列按单字节处理
  （与旧实现 `len`/切片口径一致）。
- `str_trim_set(s, cutset, mode)` —— mode 0 首尾都裁 / 1 只裁左 / 2 只裁右；
  cutset 按 **rune 字符集**比较（Go `strings.Trim/TrimLeft/TrimRight` 语义）。
  空 cutset ⇒ 原样返回 `s`（不校验类型，对齐旧实现 `len(cutset)==0 → return s`）。

### stdlib/strings.px（6 个出口）

六个出口统一成「实参是字符串 ⇒ 走 native / 否则 ⇒ 走 `_*_legacy` 原样实现」。
毒值面契约零变更（`m300_stdlib_surface2` 的 MODEL.tsv 按「位置 × 毒值」锁死；
实测该轨仍全绿）。

`pad_left` / `pad_right` 不再需要 native：`c * need` 走已有的 `px_str_repeat`
（单次分配，M270）。

### 派生点（CRIT_6）

| 派生点 | 动作 |
|---|---|
| `runtime/runtime.c` `px_set_global` | 新 2 个 native |
| `selfhost/interp.px` names 名册 | 加 `str_reverse_utf8` / `str_trim_set` |
| `selfhost/ibuiltin.px` 直调分支 | 各加一条 arity 校验 + 转发 |
| `tools/lint_core.px` BUILTIN_NAMES | `bash tools/gen_builtin_list.sh` |
| `docs/native_index.json` | `bash tools/gen_native_table.sh` |
| `docs/ecosystem_index.json` / `runtime/native_mod_map.txt` | `bash tools/gen_ecosystem.px` 链 |

### 新门 `m462_strings_mem`

- `equiv.px`：新旧逐条对拍（12 串 × 10 字符集 × 3 个 trim + 反转 + 补齐 4×5×4），
  含多字节 / emoji / 全裁空 / 空集。
- 三轨：解释轨（`bootstrap/pxi`）/ VM 轨 / C 轨各跑 `fail=0`。
- 负控：`trim_chars` 期望换成「只裁左」⇒ 必须红，且红的正是 `trim_chars`。
- `surface.px`：直接触碰两个新 native（`check_native_coverage.py` 的消费面语料，
  M461 的教训：只走 stdlib 出口不算覆盖）。
- 性能锚点：8KB 串反转 + 全裁，200 轮总对象 ≤ 20000（旧实现约 320 万）。

## 3 边界

- 只在 x86_64 / px 0.2.462 实测；aarch64 未跑。
- `s[i:i+n]` 逐字符切片本身（缺陷 1034 的**语言层**缺口）仍未修：本次只把 stdlib
  自己六个热点函数改为 native；应用方手写的 `s[i:i+1]` 仍会分配。
- 1037（协程异常终止不回收 fd）未动，单独一轮。
