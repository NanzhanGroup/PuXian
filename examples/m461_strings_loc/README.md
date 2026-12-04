# m461_strings_loc —— 子串定位/计数原语对拍（缺陷 1039 · M461）

## 这个门守什么

`stdlib/strings.px` 的四个导出在 M461 之前都是「逐位置 `s[i:i+m] == sub`」：

| 导出 | 旧实现代价（66KB 串一次调用） | 现在 |
|---|---|---|
| `index_of` | 66,733 个对象 / ≈60ms | runtime `str_index_of`：≈2 个对象 / 1.3ms |
| `index_of_from` | 同上（切片后再走 index_of） | runtime `str_index_of_from` |
| `last_index_of` | 66,733 个对象（从右往左逐位置） | runtime `str_last_index_of` |
| `count_of` | 56,836 个对象 | runtime `str_count` |

`path.px` / `url.px` / `yaml*.px` 全部依赖它们 ⇒ 一个 stdlib 函数的写法拖慢所有服务。

## 判据（`verify.sh`）

1. **解释轨**：`px run equiv.px` ⇒ `fail=0`（3048 例）
2. **VM 轨**：`px build` 默认轨 ⇒ `fail=0`
3. **C 轨**：`PX_BUILD_ENGINE=c px build` ⇒ `fail=0`
4. **负控**：`equiv.px --neg` 把 `last_index_of` 的期望换成「首次命中」⇒ 必须红，且红在
   `FAIL last_index_of` 上（证明判据点的就是它，不是别处碰巧失败）
5. **性能锚点**：200 轮（`index_of` + `last_index_of` + `count_of`）分配对象总数 ≤ 20000
   （旧实现约 1.2 亿）—— 防止将来有人把实现改回逐位置切片

## 对拍语料

15 haystack × 16 needle，覆盖：空串 / 单字符 / 重复串 `aaaa`（重叠命中）/ 中文 / emoji /
点与斜杠 / 无命中；`index_of_from` 的 start 遍历 `[-2, len+2]`；`split_n` 用 `join` 重建原串。

## 兼作 native 覆盖面语料

`equiv.px` 是 `selfhost/check_native_coverage.py` 的消费面：三个新 native
（`str_index_of_from` / `str_last_index_of` / `str_count`）必须被 `.px` 语料触碰，否则该门判红。
