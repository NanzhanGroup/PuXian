# 普贤语言规格说明书（PX Specification）

> 版本：v0.1.0-draft（现行实现：`px 0.2.0`，最新里程碑 `v0.2.0-m167`）
> 日期：2026-08-30（最近修订 2026-09-21：新增 §17 语义一致性收口；重写 §11.2 运行时错误码；补 §15.3 严格性差异）
> 状态：M0 里程碑交付物，供 M1（词法/语法）直接实现；此后随每个里程碑增量修订
> 关联文档：README.md（项目总览）、docs/README.md（**文档索引**）、docs/ROADMAP.md（路线图）、
> docs/MINI_SUBSET.md（Mini 子集规范）、docs/PUXIAN_CHEATSHEET.md（AI 速查包）、
> docs/DICT_STRICT_MIGRATION.md（严格化迁移）、docs/ECOSYSTEM.md（生态总览）
>
> **写代码前请先读 §17（语义一致性收口）**：那里写着三轨（解释 / VM / C）如何保证行为一致，
> 以及最容易踩的 `R1002` / `R1003` / `R1008` 三条边界。

---

## 1. 总则

### 1.1 语言标识
- 名称：普贤（PuXian）
- 缩写：PX
- 文件后缀：`.px`
- 命令行入口：`px`

### 1.2 一句话定位
> **语法轻简 · 渐进类型 · 原生并发 · 零依赖静态二进制**
> 同一份源码三种轨（解释 / 字节码 / C），运行于 Linux 与 Windows，面向 AI 高效编程。

### 1.3 设计原则
1. **显式优于隐式**——所有行为可预测，无魔法
2. **确定性优于灵活性**——同输入必同输出
3. **单一范式优于多范式**——一个代码块内一种主导范式
4. **自动管理优于手动控制**——GC、构建、依赖全自动
5. **语法轻简一致**——AI 生成成功率最大化
6. **编译期捕获错误优于运行时报错**——能静态查的绝不放运行时

### 1.4 执行模式
| 模式 | 命令 | 说明 |
|------|------|------|
| 脚本模式 | `px run file.px` | 解释执行，秒起，类型宽松 |
| 编译模式 | `px build file.px -o out` | 生成静态二进制（M91 起默认 = VM 字节码轨：compiler_vm --emit-c → BCModule 镜像 C → gcc 链 vm.o；`--c`/`PX_BUILD_ENGINE=c` = C 文本轨 fn_* 逃生舱） |
| REPL | `px repl` | 交互式 |
| 工具链 | `px fmt / lint / test / doc / bench / ast / lsp` | 全内置 |

两种执行模式共享同一 AST 语义，行为一致（见 §9）。

---

## 2. 词法

### 2.1 字符集
- 源文件必须为 UTF-8 编码，无 BOM
- 仅支持 LF 换行（`\n`），CRLF 自动归一化
- 缩进必须用空格，**禁止 tab**（lexer 报错 E1003）

### 2.2 注释
| 形式 | 语法 | 用途 |
|------|------|------|
| 单行注释 | `# 注释` | 到行尾 |
| 块注释 | `#| ... |#` | 可嵌套 |
| 文档注释 | `## 注释` | 置于函数/类型上方，`px doc` 收集 |

### 2.3 标识符
- 规则：`[A-Za-z_][A-Za-z0-9_]*`，支持 Unicode（中文可用，推荐 ASCII）
- 惯例：
  - 类型：`UpperCamelCase`（Point、UserList）
  - 变量/函数：`snake_case`（user_name、get_user）
  - 常量：`UPPER_SNAKE_CASE`（MAX_SIZE）
- 保留字不可用作标识符

### 2.4 关键字（保留字）
```
let  var  const  def  fn  struct  enum  trait  impl
match  case  if  elif  else  for  while  in
and  or  not  return  break  continue
import  from  pub  as  spawn  chan  send  recv  select  extern
true  false  null  None  self  capture  try  catch
```
- 本表与实现**逐字一致（41 键）**，由 `selfhost/check_keyword_sync.sh` 守着：
  实现（12 份 KEYWORDS 副本）⇄ 本文档 ⇄ `selfhost/keywords_owners.txt` 三方对账，偏差即判红。
- `None` 与 `null` 等价（同一保留值的别名），推荐写 `null`。
- `type` **不是**保留字（0.2.391 及更早的本文档把它列进来是错的，M419 更正）。
- `try` / `catch` 见 §5.8。

### 2.5 字面量
| 类别 | 示例 |
|------|------|
| 整数 | `123`、`-42`、`0xFF`、`0b1010`、`0o17`、`1_000_000` |
| 浮点 | `3.14`、`1e10`、`0.5` |
| 字符串 | `"..."`、`'...'`（等价）；多行 `"""..."""`；原始 `r"..."` |
| 布尔 | `true` / `false` |
| 空值 | `null`（别名 `None` 亦接受，等价；文档推荐 `null`） |
| 列表 | `[1, 2, 3]` |
| 元组 | `(1, "a", true)` |
| 字典 | `{"name": "px", "v": 1}` |

字符串转义：`\n \t \\ \" \' \u{XXXX}`。新增 `\$`（转义为字面 `$`）。

#### 字符串插值 `${expr}`（M40）
普通字符串 `"..."` 与多行字符串 `"""..."""` 内支持 `${expr}` 插值：表达式求值后经 `str()` 自动转字符串拼接（数字/布尔/null 自动转换；列表/字典等复杂类型请先手动 `str`/`json`）。

```px
let name = "普贤"; let v = 2
print("hello ${name}, v${v}")   # hello 普贤, v2
print("${1 + 2 * 3}")           # 7（任意单行表达式）
print("${d["k${i}"]}")          # 嵌套插值：表达式内字符串字面量亦展开
print("cost: \${5}")            # cost: ${5}（\$ 转义为字面）
```

限定（实现为词法层展开为 `"前缀" + str(expr) + "后缀"` 拼接，解释器/编译模式语义一致）：
- 表达式须为单行；不支持 `{}` 字面量（dict/set）与注释；
- 原始字符串 `r"..."` 不支持插值（原样）；单引号字符串 `'...'` 同样支持；
- `px fmt` 会将插值源码规范化为等价拼接形式（语义保持）。

### 2.6 运算符
| 类别 | 运算符 |
|------|--------|
| 算术 | `+ - * / // % **`（`/` 浮点除 · `//` 整除 · `**` 幂）。⚠️ **`//` 与整数 `%` 是「欧几里得对」**（= Rust `div_euclid`/`rem_euclid`）：余数恒 `∈ [0, |b|)`、且 `a == (a//b)*b + (a%b)` **恒成立**；**负除数下与 Python 不同**（`17//-3` = `-5` ⇄ Python `-6`；`17%-3` = `2` ⇄ Python `-1`）。浮点 `%` 是 `fmod`（余数取**被除数**符号），与整数 `%` **不是同一个算子**。<br>**int64 边界口径（M215 · 第 94 轮）**：① `//` 的商按**精确欧几里得**给值（不是"截断再修"），`n` 逼近 `INT64_MIN` 时**不因中间量溢出而翻转符号**；② **唯一不可表示**的情形 `INT64_MIN // -1`（真商 `+2^63`）⇒ 回绕为 `INT64_MIN`、`INT64_MIN % -1 = 0`（与一元负号在 `INT64_MIN` 的回绕同族，且回绕算术下不变量仍成立）；③ `q*b` 本身可溢出 ⇒ 边界上 `a == q*b + r` **不可在 int64 内验算**（真值须用更宽域）。逐值对拍门：`examples/m215_int_truth/`。<br>**`bytes + bytes` ⇒ `bytes`（M397 · PX-021 收口）**：二进制安全拼接，内嵌 NUL 原样、长度按字节计；**刻意不接受 `bytes + string`**（`str→bytes` 无损而 `bytes→string` 有损 ⇒ 隐式转换会让 `bytes + bytes` 的结果静默变 `string`，类型与 `==` 语义跟着漂移），该组合响亮 `R1002: 无法相加: bytes + string`。门：`examples/m397_bytes_ops/` |
| 比较 | `== != < <= > >=` —— **int 对 int 按整数精确比较**（不退化为 `double`）；仅当任一侧是 `float` 时按 `double` 比较。⚠️ double 只有 53 位尾数 ⇒ 若把大整数转 `double` 再比，`9223372036854775806 < 9223372036854775807` 会错判为 `false`（M215 缺陷 307 的形态；逐值对拍门 `examples/m215_int_truth/`） |
| 逻辑 | `and or not`（不用 `&& ||`） |
| 成员 | `in` / `not in`（M228 · 第 106 轮新增）—— `x in y` = 「x 是 y 的成员」，与 `contains(y, x)` / `y.contains(x)` 是**同一个操作的三个门**。支持 `str`（子串 · **字节**语义，`"。" in "中文测试"` = `false`）· `list` · `tuple` · `dict`（按键）· **`bytes`（M397 起：二进制安全子串，needle 收 `string` 或 `bytes`，契约与 `bytes_find` 对齐）**；`str`/`dict` 作集合时**左操作数必须是 `string`**；`bytes` 作集合时左操作数必须是 `string` 或 `bytes`（文案：「需要 string 或 bytes」，与实际接受的集合一致）。三轨同码同文（措辞归**运算符门**：`in 运算符左/右操作数…`，`not in` 说 `not in`）。⚠️ 修前这两种写法**在表达式位置不存在**（`E2001`）。逐值三门对拍门：`examples/m228_membership/` · `examples/m397_bytes_ops/` |
| 位运算 | `& | ^ << >> ~` |
| 赋值 | `= += -= *= /= //= %= **= &= |= ^= <<= >>=` |
| 管道 | `|>`（`x \|> f` 等价 `f(x)`） |
| 可选链 | `?.` |
| 空合并 | `??`（`a ?? b`：a 非 null 取 a，否则取 b） |
| 错误传播 | `?`（Result/Option 解包短路） |
| 类型注解 | `:` |
| 返回类型 | `->` |
| 成员访问 | `.` |
| 强制解包 | `!`（非空断言，lint 警告） |

### 2.7 分隔符
`( ) [ ] { } , : -> . ? =`；语句不用分号结尾，换行即语句结束（显式 `;` 允许作空语句）。

### 2.8 缩进
- 每级 4 空格（约定），缩进形成代码块（同 Python）
- 块内缩进必须一致，不一致报 E2002

---

## 3. 类型系统

### 3.1 基本类型
| 类型 | 说明 |
|------|------|
| `int` | 64 位有符号整数 |
| `float` | 64 位 IEEE 754 |
| `bool` | true / false |
| `str` | 不可变 UTF-8 字符串 |
| `null` | 空值类型 |

### 3.2 集合类型
| 类型 | 说明 |
|------|------|
| `list[T]` | 可变列表 |
| `array[T, N]` | 定长数组（编译期定长） |
| `map[K, V]` | 哈希表 |
| `tuple[...]` | 不可变元组 |

#### 3.2.1 容器的引用语义与三种拷贝（M395 · PX-009 决策）

- **设计选择（不是缺陷）**：`list` / `dict` 是**引用类型**。`var b = a` 只复制引用，
  `b` 与 `a` 是同一对象（改 `b` 即改 `a`）。与 Python / Go / Java / JS 一致。
  理由：值语义会让**每次赋值与传参**都付 O(n) 拷贝；自举编译器自身是最大的 list 使用者
  （parser 递归下行传 AST），代价落在每一轮跑门与自举编译上。
- **要副本时**：
  - `a[:]`（或 `a[0:len(a)]`）= **浅拷贝**：新 list，元素仍是原对象（嵌套层共享）。
  - `deep_copy(x)` = **深拷贝**（M395 补的内建）：list/dict 逐层递归复制；
    标量与句柄（int/float/bool/null/str/bytes/function/struct 实例）原样返回。
    循环引用 ⇒ `R1002` 明确报错（不死循环）；嵌套 >256 层同样报错。
- 三轨同源：解释轨直接转发 runtime native，C 轨与 VM 轨经同一注册表调用同一实现
  （门 `m395_list_copy` 有 T1–T6 正控 + N1 负控 + X1 三轨逐字节对拍）。

### 3.3 渐进类型（核心）
- 类型标注**可选**。省略时类型为 `any`。
- **脚本模式**：any 动态执行，直接跑。
- **编译模式**：省略类型做静态推断，推断不出则报错要求显式标注。
- 规则：脚本 = 宽松（any 运行），编译 = 严格（推断或显式）。

### 3.4 可空类型（空安全）
- 语法 `T?` 表示可空：`str?`、`Point?`
- 非可空 `T` 禁止赋值 `null`（编译期检查 E3003）（M41.3 已实现：显式非空类型标注赋 null 字面量编译报错；渐进类型——省略标注/TyOptional 不查）
- 访问：`a?.b?.c`（可选链，任一环节 null 则结果为 null）
- 兜底：`a ?? default`
- 强制解包：`a!`（断言非空，运行时 null 则 R1001，lint 警告）

### 3.5 Option / Result
```python
Option[T] = Some(T) | null        # None 即 null
Result[T, E] = Ok(T) | Err(E)     # E 默认 str

def safe_div(a: int, b: int) -> Result[int]:
    if b == 0:
        return Err("division by zero")
    return Ok(a / b)

def calc() -> Result[int]:
    x = safe_div(10, 2)?          # Err 则立即返回 Err，否则解包
    return Ok(x + 1)
```
- `?` 运算符：表达式后加 `?`，若为 Err/None 立即 return，否则解包。
- 使用 `?` 的函数，返回类型必须为 Result/Option（或可空），否则编译错误。

### 3.6 泛型（✅ 已实现 M41.4：定义级泛型，类型擦除渐进）
```python
def first[T](items: list[T]) -> T:
    return items[0]

struct Box[T]:
    value: T

# 泛型约束
trait Comparable:
    def cmp(self, other: Self) -> int

def max_of[T: Comparable](a: T, b: T) -> T:
    ...
```

> ⚠️ **M510（D1163）：显式类型参数应用尚未支持，编译期拒绝。**
> `Box[int](42)` / `ident[int](8)` 这种在调用点写类型实参的写法，修前三轨都只在**运行期**失败
> —— 编译轨 `R1001 未定义变量`、解释轨 `R1002 此类型不支持索引`，且两轨错误码不一致。
> 现由 parser 在「`Ident[类型](...)`、且 `Ident` 是本文件已声明的泛型 struct / def」形态直接报 `E2001`。
> 正确写法是省略类型实参、交给推断：`Box(42)` / `ident(8)`。
> （`chan[int](n)` 是编译器内置构造器，不在此列；`fs[0]()` 这种「变量取下标后调闭包」也不在此列。）

> ⚠️ **M510（D1165）：泛型约束 `[T: Trait]` 语法接受，但不做编译期检查。**
> `def describe[T: Shape](x: T)` 这种带约束的定义可正常解析、可正常调用，
> 但「实参类型是否真的实现了该 trait」**不在编译期校验** —— 这是「类型擦除渐进」的直接结果：
> 擦除后同一变量可被重新赋为不同 struct，调用点判型会**误报**、把合法代码拒掉。
> 约束不满足时**如实响亮失败**，不会静默给出错值：运行期报 `R1007 类型无此成员`
> （例：`describe(Square(...))` 而 `Square` 未 `impl Shape` ⇒
> `R1007: 类型 Square 没有方法 'area'`）。
> 因此 §11.1 的 `E3007` 是**保留码**（编号预留，当前不产生）。

### 3.7 结构体
```python
struct Point:
    x: int
    y: int

# 字段默认值 —— ✅ 已实现（M406）
struct Config:
    timeout: int = 30
    retries: int = 3

# 方法（self 显式）
impl Point:
    def dist(self) -> float:
        return (self.x * self.x + self.y * self.y) ** 0.5

# 构造（命名参数）—— ✅ 已实现（M365）
p = Point(x: 1, y: 2)
```

> ✅ **命名参数构造：已实现（M365，2026-10-31）**。`Point(x: 1, y: 2)` / `Point(y: 2, x: 1)` /
> `Point(1, y: 2)` 三种写法都可用，三轨（解释 / VM / C）逐字节一致。定稿语义：
> ① 实参按**书写顺序**求值，命名只决定装到哪个字段（求值顺序可观测，不因重排而改变）；
> ② 位置参数只填「尚未被命名参数占用的字段」，从左到右；
> ③ 位置参数不得出现在命名参数之后（parser 层 `E2001`）；
> ④ 命名参数**仅**用于结构体构造 —— 位置写错名字报 `R2001: 结构体 P 没有字段「z」`，
> 重复给报 `R2001: 结构体 P 字段「a」重复给出`，漏字段报 `R2001: 结构体 P 缺少字段「b」`。
> ⑤ 函数调用**不接受**命名参数（`f(b: 2)` 报 `R2001: 命名参数仅支持结构体构造（「f」不是结构体）`）。
>
> ⚠️ ~~**字段默认值（`timeout: int = 30`）仍未实现（M365 核实）**~~ —— **M406 起已实现**，见下。
>
> ✅ **字段默认值：已实现（M406，2026-11-14）**。定稿语义三条（三轨共用 selfhost/argmap.px 一份装配算法）：
> ① **求值环境 = 模块顶层**：默认表达式看不到其他字段、看不到 `self`、看不到**调用点的局部变量**。
>    写 `struct B: a: int = 1` / `b: int = a + 1` ⇒ 运行期 `R1001: 未定义变量: 'a'`（三轨同码同文）；
>    默认表达式里引用调用点同名局部同样 `R1001`（模块作用域口径，不是「就近可见」）。
> ② **求值时机 = 构造时、实参全部求值之后**，缺省字段的默认表达式按**字段声明顺序**求值
>    （副作用可观测：`struct T: p: int = tick(1)` / `q: int = tick(2)` ⇒ `T()` 的 `seq` 是 `"12"`；
>    `T(tick(9))` 的 `seq` 是 `"9" + "2"` = `"92"` —— 实参先、默认后、默认内部按声明序）。
> ③ **缺字段解析顺序**：位置参 → 命名参 → 默认值 → 仍缺 ⇒ `R2001`（报文与 M365 逐字节相同）。
>    无默认值的字段缺失，行为与 M365 完全一致（`结构体 P 需要 2 个字段，给出 1`）。
> ④ 不做类型强制检查（渐进类型）；不做常量折叠（每次构造都求值）。

### 3.8 枚举
```python
enum Color:
    Red
    Green
    Blue

# 携带数据（data enum）—— 语法已收（M367-S1），载荷语义仍在做
enum Shape:
    Circle(radius: float)
    Rect(w: float, h: float)
```

> ✅ **data enum 状态：已实现（M367-S1 语法 → M372/S3 载荷值 → M373 复合载荷与门）**。
> `Circle(radius: float)` 这种「字段名: 类型」形态可解析（M367-S1 之前是 `E2001`），
> 字段名与类型都进 AST（`EnumField{name, ty, pos}`），旧写法 `Circle(float)` 继续接受。
>
> **构造**：`Shape.Circle(1.5)` / `Shape.Rect(w: 3.0, h: 4.0)`（命名与位置可混用）。
> **解构**：`case Shape.Circle(r)` 绑定载荷 · `case Shape.Circle(2.0)` 字面量精确匹配
> · `case Shape.Circle(_)` 通配 · `case Shape.Circle`（无括号）匹配任意载荷。
> **具名解构（M374）**：`case Shape.Rect(h: hh, w: ww)` —— 字段名到位置的映射由
> `argmap.px` 的 `argmap_fields` 解出（**与构造侧同一份算法**，三轨同码同文）。
> 规则与构造侧对齐：① 必须写全所有字段（缺一个即 `R2001 缺少字段「…」`）；
> ② 字段名拼错 ⇒ `R2001 … 没有字段「…」`；③ 同名写两次 ⇒ `R2001 … 字段「…」重复给出`；
> ④ 位置模式不得出现在具名模式之后（`E2001`，parser 层）；⑤ 具名解构必须写出**类型名**
> （`Shape.Rect(w: ww)` 可以，裸 `Rect(w: ww)` 报 `R2001 具名解构需要写出枚举类型名`，
> 因为字段表按 `类型.变体` 索引）。
> **载荷值**：任意值 —— 标量、数组 `[1.0, 2.0]`、dict、**嵌套 enum**
> （`Shape.Poly(Shape.Circle([4.0]), "x")` 成立，三轨一致）。载荷参与相等、顺序比较与 `sorted()`。
> **打印**：载荷按**位置序号**建键，`Shape.Circle({0: 2.0})`；嵌套形态
> `Shape.Poly({0: Shape.Circle({0: [4.0]}), 1: x})`；自引用 dict 打印为 `{self: ...}`（不无限展开）。
> **门**：`m372_data_enum`（标量载荷值语义）+ `m373_data_enum_nested`（复合载荷 + GC 根面）
> + `m374_data_enum_named`（具名解构：三轨逐字节 + 5 错误格 × 2 轨 + 3 负控）。
>
> ⚠️ **两条当前限制（写清楚，免得按文档用错）**：
> 1. **类型标注目前不参与构造校验**。`radius: float` 只是标注：`Shape.Circle("abc")` 三轨都
>    静默接受（渐进类型的构造面尚未覆盖；`struct` 字段同样如此）。别把类型标注当运行期保证。
> 2. **list / dict 字面量不能作模式**：`case [1, 2]:` 报 `E2001: 无效的模式: [`；
>    `case (1, 2):`（tuple）可用。要在 arm 内判形状请用绑定 + 现场判断。
>
> ⚠️ **M365 更正一条旧口径**：原先写「§16.3 的命名参数构造 + `match` 解构同属该特性」——
> 其中**命名参数构造已独立实现**（见 §3.7，限结构体）。

#### 3.8.1 简化枚举（type X const 一行式带值枚举，M44）
```python
type LogLevel const (Info = "info", Warn = "warn", Err = "error")
type Code const (A = 1, B = 2, OK = true)
```
- **语义**：声明一组命名常量（带值枚举），`LogLevel.Info` 求值返回绑定值 `"info"`。
- 值是常量表达式（字面量为主）；支持任意标量类型（str/int/float/bool/null）。
- **match 支持**：`case LogLevel.Info:` 按绑定值匹配（等价 `case "info":`）。
- **与无值 `enum` 并存**：`enum Kind:` 走变体名匹配（px_enum），`type X const` 走值匹配，两者不冲突。
- **实现**：编译模式值在编译期内联为 C 字面量；解释模式注册全局常量表。
- ⚠️ `type` 仍是普通标识符（`type(x)` 内置函数不受影响）；仅 `type Name const (...)` 形态被识别为枚举声明。

### 3.9 trait（接口）
- 只支持方法签名（v0.1 不做关联类型、默认方法）
- 用于泛型约束与鸭子类型收拢

**trait 实现的唯一正确形式**：`impl Trait for Type:`

```python
trait Shape:
    def area(self) -> float

struct Circle:
    r: float

impl Shape for Circle:          # ✅ trait 在前，类型在后
    def area(self) -> float:
        return 3.14159 * self.r * self.r
```

> **M510（D1164）：以下写法编译期拒绝**（parser 在全部顶层声明可见后统一校验）：
> - `impl Shape:` —— 缺 `for`。`Shape` 是 trait 不是类型；修前方法会被挂到 `"Shape"` 名下，
>   运行期才报 `R1007 类型 Circle 没有方法 area`。现报 `E2001`。
> - `impl NoSuchTrait for Circle:` —— `for` 前的名字必须是**已声明的 trait**。现报 `E3005`。
> - `impl Point for Circle:` —— `Point` 是 struct 不是 trait。现报 `E3005`。
>
> 结构体的**固有方法**仍写 `impl Type:`（无 `for`），例如 `impl Point:`，这是合法的两条路径之一：
> - `impl Type:` ⟵ 固有方法（Type 必须是 struct / enum）
> - `impl Trait for Type:` ⟵ trait 实现（Trait 必须是 trait，Type 必须是 struct / enum）

### 3.10 类型别名
```python
type ID = int
type UserList = list[User]
```

### 3.11 明确不做
- ❌ 联合类型（用 enum / Result 表达）
- ❌ 函数重载（用泛型表达）
- ❌ 继承（用 trait + 组合表达）

---

## 4. 表达式

支持的表达式种类（按优先级从高到低）：
1. 字面量、名字引用
2. 后缀：调用 `f(x)`、下标 `a[i]`、切片 `a[1:3]`、成员 `a.b`、可选链 `a?.b`、强制解包 `a!`
3. 一元：`-x`、`not x`、`~x`
4. 幂 `**`
5. 乘除 `* / // %`
6. 加减 `+ -`
7. 移位 `<< >> >>>`
8. 位与 `&`
9. 位异或 `^`
10. 位或 `|`
11. 比较与成员 `== != < <= > >=`、`in`、`not in`（同级 · 左结合）
12. 逻辑 `and`
13. 逻辑 `or`
14. 空合并 `??`
15. 管道 `|>`
16. 赋值 `=` 及复合赋值（语句语境）
17. 列表推导 `[expr for x in items if cond]`（同 Python）
18. 字典推导 `{k: v for ...}`（v0.1 可选）
19. if 表达式 `if cond: a else: b`（表达式形式）
20. 匿名函数 `fn(x: int) -> int { x * 2 }` 或单行 `fn(x): x * 2`

> **M231（第 109 轮）重排说明**：原第 7 条漏了 `>>>`；原第 8 条把 `&` `^` `|` 写在**同一序号**、
> 原第 10 条把 `and` `or` 写在**同一序号** —— 而实现里它们是**各自独立的优先级**
> （`&` 紧于 `^` 紧于 `|`；`and` 紧于 `or`，与 C/Go/Python 同）。**本表每个序号 = 一个优先级**
> （同级者已在条目内注明「同级」），故拆开重排，序号相应后移。
>
> 三处与主流语言**不同但已定稿**的语义（`examples/m231_op_matrix/` 有逐条门）：
> · **位运算比比较更紧**（`3 == 3 & 1` ⇒ `3 == (3 & 1)` ⇒ `false`）—— 同 Python，**不同 C**（C 里 `==` 更紧）。
> · **一元比幂更紧**：`-2 ** 2` ⇒ `(-2) ** 2` ⇒ `4`（Python 是 `-(2**2)` ⇒ `-4`）。
> · **`not` 比比较更紧**：`not a == b` ⇒ `(not a) == b`（Python 是 `not (a == b)`）。

**禁止**：
- ❌ 三元表达式 `a if b else c`（二义性，用 if 表达式或 match）
- ❌ 隐式类型转换（int→float 允许，其余显式转换 `int(x)`/`str(x)`）
- ❌ 嵌套复杂运算符链混用（lint 建议拆行）

### 4.1 表达式跨行（M70-S1）
- **括号内可换行**：list `[\n1,\n2,\n]`、dict `{\n"k": v,\n}`、调用 `f(\na,\nb,\n)`（含尾部逗号）、元组 `(\na,\nb,\n)`、下标/切片 `a[\n1:3\n]`、推导 `[x for x in ys\nif cond]` —— 括号（`[` `(` `{`）内换行/缩进 token 被 parser 忽略，语义与单行等价。
- **括号内可在运算符处断行（M119）**：`print("a" +` ⏎ `"b")`（运算符在行尾）与 `print("a"` ⏎ `+ "b")`（运算符在行首）
  都合法；多行字典**无需尾逗号**（`{"k": "v"` ⏎ `}`）。**M119 前**这两种写法分别是
  `E2001 意外的 token: 换行` 与 `E2001 期望 ')'，实际得到 +` —— 括号内换行容忍此前只覆盖「元素/逗号/闭合括号」位置，
  表达式内部运算符处不支持。边界：**括号外仍不续行**；括号内**行首**的一元运算符（`-` `~` `not`）不参与续行
  （与「新语句以一元运算符开头」歧义）。
- **语句边界仍以换行为准**：`=` 后不换行、一元运算符后不换行、`return` 后直接换行仍表示语句结束；
  需续行请用括号包裹（`let x = (\n  a + b\n)`）；括号外以二元运算符结尾（`var x = a +` ⏎ `b`）仍报错。
- **续行缩进须与缩进栈相容**（缩进一致或严格递增回退，不规则缩进仍报 E2002，见 §2.8）；`px fmt` 输出的多行结构恒满足此约束。
- dict 字面量与块共用 `{ }`：由首 token 判定（含键值冒号即 dict）；跨行 dict 判定已支持（M70-S1 修正 brace_looks_like_dict 前序跳过）。

---

## 5. 语句

### 5.1 变量声明
```python
let x = 1              # 不可变（默认）
let mut y = 2          # 可变
var z = 3              # var ≡ let mut（简写）
const MAX = 100        # 编译期常量
let n: int = 5         # 显式类型
let (a, b) = pair      # 解构
```
- 默认不可变；对不可变变量赋值 = 编译错误 E3002。（M41.2 已实现：`let` 默认不可变、`let mut`/`var` 可变，编译模式对 `let` 变量赋值报 E3002）
- 未初始化变量不可用（编译期检查）。
- **顶层 `let`/`var` = 进程级全局状态槽**（M70-S3 语义定案）：主程序顶层声明的 let/var 注册为全局（`px_set_global`），同文件任何函数内可读写（`var`）/只读（`let`，赋值仍报 E3002）。
- **import 导出模块顶层 let/var/const**（M70-S3）：被 import 模块的非 Const 顶层 VarDecl 随合并导出为全局状态槽；其初始化表达式在 import 方程序启动时执行一次（`var g = 0` → 注册并初始化）。import 仍不执行模块其它顶层语句。
- 同名冲突：主程序顶层声明覆盖模块导入的同名声明（模块定义插前、主文件后执行 → 用户值生效）。

### 5.2 赋值
- `x = expr`、复合赋值 `x += 1` 等
- 仅 `let mut` / `var` 可赋值

#### 5.2.1 列表追加简写 `<-`（M44）
```python
var a = []
a <- 1        # 等价 a.append(1)
a <- 2
# 支持 Var / 下标 / 成员目标
rows[0] <- 10
m["k"] <- 9
obj.items <- 5
```
- `target <- expr` ≡ `target.append(expr)`，目标是 list 时原地追加；非 list 报运行时错误。
- **语句级操作**（不是表达式运算符）：`x = a <- 4` 不支持。
- ⚠️ **与 `a < -b` 的歧义**：`<` 紧邻 `-`（无空格）构成 `<-`；比较负数请保留空格 `a < -b`（Python 风格本就推荐空格）。

### 5.3 控制流
```python
if cond:
    ...
elif cond2:
    ...
else:
    ...

for x in items:
    ...
for i in range(10):
    ...
while cond:
    ...
break / continue
```

### 5.4 match（表达式 + 语句）
```python
match value:
    case Pattern:
        ...
    case Pattern if guard:     # 守卫条件
        ...
    case _:                    # 通配
        ...

# 作为表达式返回值
let desc = match color:
    case Red: "warm"
    case _: "other"
```
模式种类：字面量、枚举变体、解构、通配符 `_`。
要求：match 必须穷尽（有 `case _` 或覆盖所有枚举变体），否则编译错误 E3006。

### 5.5 函数定义
```python
def name(params) -> RetType:
    ...
```
- 参数：必选、默认值 `b: int = 10`、`*args`
- ⚠️ **命名参数调用 `f(b: 2, a: 1)` 尚未实现（M365 核实）**：目前只支持**结构体构造**的命名参数
  （见 §3.7）；函数/方法/内置调用的命名参数会报
  `R2001: 命名参数仅支持结构体构造（「f」不是结构体）`。请用位置参数或 dict 传参。
- 无返回类型标注时：有 `return expr` 则推断，否则视为返回 null
- 函数末尾无 return 默认返回 null

### 5.6 return
- `return expr` 或 `return`（返回 null）

### 5.7 错误传播 `?`
见 §3.5。`?` 只能用于返回 Result/Option/可空类型的函数内。

### 5.8 异常
**try / catch 已实现**（M392 · 2026-11-11 · edition 2026），`throw` 仍不做。
错误处理两条通道：Result + `?`（主推），try/catch（用于跨层错误收敛与非 Result 场景）。

> ⚠️ **相对 v0.2.391 及更早版本这是 breaking change**：`try` / `catch` 此前是普通标识符，
> 形如 `var try = 1` 的代码自本版起报 `E2001`（保留字不可作变量名），升级须改名。
> 语法演进按 §14 应带 edition 标注 —— 本次变更当时未留痕（M419 缺陷 841 已补记于此）。

---

## 6. 函数与闭包

### 6.1 具名函数
```python
def add(a: int, b: int) -> int:
    return a + b
```

### 6.2 匿名函数（fn）
```python
double = fn(x: int) -> int { x * 2 }
items.map(fn(x): x * 2)
```
- 闭包可捕获外部变量（读）
- 捕获写：需外部变量为 `let mut`，并在 fn 定义处显式 `capture mut x`（防止隐式副作用，AI 可预测）

### 6.3 高阶函数
list 标准库提供 `map / filter / reduce / each / find / sort`。

### 6.4 递归
支持直接/间接递归。尾递归优化：函数加 `@tailrec` 标注，编译器保证栈安全（脚本模式同样生效）。

---

## 7. 并发

### 7.1 协程
```python
spawn task(args)       # 启动协程，返回 handle
handle.join()          # 等待完成
```

### 7.2 channel
```python
ch = chan[int]()       # 无缓冲 channel
ch = chan[int](10)     # 有缓冲（容量 10）
ch.send(42)
val = ch.recv()
```
- `send` 阻塞直到对方接收；`recv` 阻塞直到有数据
- 关闭：`ch.close()`，recv 返回 `Result[int]`（closed 时 Err）
- 支持泛型 channel：`chan[T]`

### 7.3 select（多路等待）
```python
select:
    case v = ch1.recv():
        ...
    case ch2.send(1):
        ...
    case _:
        ...              # 默认分支（非阻塞）
```

> **口径（M523 · D1073）**：① 多个 arm 同时就绪时**按声明顺序优先**（三轨一致；C 轨旧实现用
> `rand()` 洗牌，已删）；② 只有 `case _:`（无 arm）的 `select` 合法：直接执行 `else` 体（不进入重试环）；
> ③ 无 else 的 `select` 阻塞等待任一 chan 有数据后重试（C 轨 `px_select_wait` condvar；VM 轨 1ms 睡眠/协程让出）。
> ④ 解释轨（Mini 子集）不支持并发原语。

### 7.4 锁
v0.1 不提供锁原语，用 channel 实现互斥（Go 哲学）。`std.sync.Mutex` 后续加入标准库。

### 7.5 调度
- M:N 协程调度，运行时用 C 实现（runtime.c，M-B9a Rust 版已退役）
- 目标：10 万级协程
- 协程栈：动态增长（起始 8KB）

---

## 8. 模块与包

### 8.1 模块
- 一个 `.px` 文件 = 一个模块
- 目录 = 包（含 `mod.px` 或与目录同名文件）
- 程序入口：含 `main()` 的文件

### 8.2 import
```python
import std.io
import std.net.http
from std.collections import HashMap
import "path/to/file.px"      # 相对路径导入（脚本模式）
import "c/sqlite3"            # M42：显式 C 库 import（FFI）
```

**选择性导入（`from m import a, b`）的边界（M523 · D1066）**：
- 选择性过滤只作用于**本模块自身定义**；本模块内部 import 的依赖闭包仍整条合并（单层扁平 AST 模型，
  `m` 的函数体要能调到它依赖的名字）。⇒ `bb` 若定义在 `m` 的内部 import 里，`from m import aa` 后 `bb()` 仍可调用。
- 列出的名字在「本模块定义 ∪ 内部 import 导出」里都不存在 ⇒ 默认警告（含模块名与名字），
  `PX_STRICT_MODULE=1` 时编译错误 E4008（修前零提示，跑到才 R1001）。

#### 8.2.1 显式 C 库 import（M42）
- `import "c/xxx"`：声明导入 C 库（路径以 `c/` 开头、不以 `.px` 结尾）→ 不加载 .px 文件，函数由 `extern def` 声明。
- `extern def name(params) -> ret`：C 函数声明（无 body、单行、返回类型用 `->` 与普通 def 一致）。
- 调用：extern 函数像普通函数一样调用，统一经 **FFI C 桥 `ffi_call(name, args_list)`**（runtime_ffi.c 注册表）——编译模式与解释模式行为一致。
- 类型映射（MVP）：`int`↔i64、`float`↔f64、`str`↔char*（UTF-8）、`bytes`↔(ptr,len)、`ptr`/句柄↔int 自增 id、list/dict 直接透传（绑定函数为 LXValue 接口）。
- 参数签名编译期校验（个数不符 → 编译错误 E3004）。
- 示例：
  ```python
  import "c/sqlite3"
  extern def sqlite_open(path: str) -> int
  extern def sqlite_exec(db: int, sql: str) -> int
  extern def sqlite_query(db: int, sql: str) -> list

  def main():
      let db = sqlite_open(":memory:")
      sqlite_exec(db, "CREATE TABLE t (id INT)")
      print(sqlite_query(db, "SELECT COUNT(*) c FROM t")[0]["c"])
  ```
- 新增 C 库 = runtime 绑定文件 + `px_ffi_register` + 语言层 extern 声明（三处）。

#### 8.2.2 文件即路由（M43）
- 应用目录约定：**文件名即路由、目录即应用**（PHP 式框架形态），构建期由 `tools/routegen.px` 扫描应用目录 → 生成 `generated_routes.px`（import + `route()` 注册，由入口显式调用 `register_routes()`）。
- 文件名 → 路由规则（`std.webroute.wr_parse_file`，纯函数，相对应用根路径）：
  - `index.px` → `GET /`（默认首页）；`get.px` → `GET /`（方法前缀无 rest）
  - `get_healthz.px` → `GET /healthz`：首段（第一个 `_` 前）∈ 方法表 `{get,post,put,delete,patch,head,options,all}` → 方法前缀，其余按 `_` 拆段连接
  - `get_p_#id.px` → `GET /p/:id`：`#name` 段 → `:name` 路由参数；段 `*` → 通配
  - `post_login.px` → `POST /login`；`api/get_items.px` → `GET /api/items`（子目录前缀路由）
  - fnname = 相对路径去 `.px`、`/` → `_`、`#` 移除（`api/get_items.px` → `api_get_items`；全局唯一）
  - 无方法前缀 → GET，文件名按字面做路径（`user_profile.px` → `GET /user_profile`）
  - 非路由文件：`main`/`middleware`/`generated_routes`、任意 `_` 开头段（私有）、`static/` 目录、非 `.px`
- `middleware.px`（导出 `global_middleware(req)`，返回 null 继续 / 非 null 短路响应）→ 生成 `middleware(global_middleware)` 全局注册
  - **作用面（M453 明确）**：middleware 链只在 `route()` / `vhost()` 命中的**动态请求**上执行。
    docroot 静态文件（`/a.css`、`/a.svg` …）与 404 / 错误响应**不经过** middleware。
  - **要拦静态资源：用 `px_serve` 的 `pre_handler`（M456 起）**，不要指望 middleware ——
    ```px
    def guard(req):
        if req["path"] == "/admin":
            return 403                    # 短路（int / dict 同 middleware 归一化）
        return null                       # 放行
    px_serve(8080, "site", 10000, {"pre_handler": guard})
    ```
    执行位置 = CORS / 限流之后、vhost / route / **静态**之前 ⇒ route、vhost、静态文件、`.px` 全经过。
    另有 `opts{"auth": "user:pass"}`（或 `{user, pass}`）作为 Basic 认证简写：失败返回
    `401` + `WWW-Authenticate: Basic realm="px"`。**`pre_handler` 与 `auth` 二选一**（同时给 ⇒ R1002）。
    钩子是**同步调用**：不能在钩子里 `await`（错误边界同 middleware，抛错转 500，不打穿进程）。
  - **签名（以本行为准，别照旧示例抄）**：`def mw(req)` **单参**；返回 `null` 放行，
    返回 int 状态码或响应 dict 短路。多参 / 返回 dict 但签名不对的实现会在运行期报错。
  - **真实客户端 IP（M456）**：`client_ip(req[, trusted_proxies])` 返回去端口的来源地址。
    反代/网关场景必须在 `px_serve` 配 `opts{"trusted_proxies": ["10.0.0.0/8", "127.0.0.1"]}`
    （精确 IP 或 IPv4 CIDR；IPv6 CIDR 不支持）—— **只有在 remote 属于可信代理时才解析
    `X-Forwarded-For`/`X-Real-IP`**，否则一律忽略（防伪造）。内置限流与 per-route 限流
    使用同一解析 ⇒ 配了 trusted_proxies 之后限流按真实客户端分桶。
  - **Content-Type 单一源（M453 · 缺陷 981/982）**：静态服务的 MIME 表只有一张
    （`runtime.c:px_mime_type`），可用内建 `mime_of("a.svg")` 查询「服务端会发什么头」；
    `.svg` → `image/svg+xml`、`.md` → `text/markdown; charset=utf-8`、未知 → `application/octet-stream`。
- handler 顶部 20 行内 `# rate_limit: max/window_sec` 注释 → 生成 per-route 限流 opts（`route(..., {"rate_limit": {"max": N, "window_sec": M}})`）
- handler 签名约定：`def <fnname>(req, params)`（params 为路由参数 dict，runtime 已支持）
- 入口 `main.px`：`import "generated_routes"` + 显式调用 `register_routes()`（import 只合并定义不执行）→ `spawn px_serve(port, docroot)`（route 分派优先 + docroot 静态文件 + 404）
- 约束：fnname 全局唯一、method+pattern 唯一（routegen 重复检测报错）
- 与 C-FFI（8.2.1）同属构建期/运行期分离：routegen 构建期生成、运行时纯注册表分派

### 8.3 可见性
- 默认私有（模块内可见）
- `pub` 导出：`pub def`、`pub struct`、`pub enum`、`pub trait`
- 下划线前缀 `_name` 表示内部实现

### 8.4 导入语义（与 Python 的关键差异）
- **import 不执行顶层语句**，只注册定义（无 import 副作用）——但模块顶层 **let/var/const 声明**属于"定义"且随合并导出（M70-S3），其初始化表达式在 import 方程序启动时执行一次（这是模块级状态槽的必要初始化，非任意副作用）
- 模块其它顶层语句（函数调用、裸赋值、控制流）仍不执行；顶层语句仅在作为入口文件运行时执行
- 目的：确定性优先，杜绝 Python 式 import 副作用坑；模块级状态推荐纯值初始化或显式 init 函数惰性初始化

### 8.5 依赖
- v0.1 无第三方依赖，标准库单仓库 `std.*` 全内置
- 编译产物零外部依赖（静态二进制）

### 8.6 包管理器与版本化（M45）
> 工具：`tools/pxpkg`（PuXian 版包管理器，Rust 版 px pkg 随 M-B9a 退役后重写）。
> 定位：M26 远程 registry（URL + sha256）升级为**可复现构建**——semver 版本管理 + lockfile 锁定。

#### 8.6.1 清单 px.toml（与 M9 手写 TOML 风格兼容）
```toml
[package]
name = "myapp"
version = "0.1.0"

[dependencies]
mylib  = "^1.2.0"          # semver 范围 → registry 解析（M45 新增）
other  = "0.1.0"           # 精确版本
helper = "../local/helper.px"            # 本地路径
remote = "https://.../lib.px#sha256=HEX" # http(s) 远程（M26，保留）
```

#### 8.6.2 依赖 spec 三形态
| 形态 | 判定 | 安装 |
|---|---|---|
| semver 范围（`^1.2.0` / `~1.2` / `1.2.x` / `*` 等）| 非 URL 且路径不存在 | 从 `PX_REGISTRY` 目录解析，选**满足范围最高版本** |
| 本地路径 | `exists(spec)` | 复制到 `.px_modules/<name>/<name>.px` |
| http(s) URL | `http://` / `https://` 前缀 | `http_get` 下载（`#sha256=` 片段可选校验）|

#### 8.6.3 registry（版本源）
- 环境变量 `PX_REGISTRY` 指向目录，结构：`<name>/<version>/<name>.px`（每版本目录一个文件）。
- 版本枚举：目录名经 semver 解析过滤 → `sv_best` 选版本。
- **官方 registry（M69-S3）**：本仓库 `registry/` 随库分发——9 个 stdlib 镜像（0.1.0）+ 第三方/自研包按同结构发布；`PX_REGISTRY=<仓库>/registry` 即用（README 见 `registry/README.md`）。安装到 `.px_modules/<name>/<name>.px` 后 **`import <name>`（裸名）双模式可用**（命中 `.px_modules`，见 §8.2 用户点分包）；官方 stdlib 内置路径用 `import std.*`——两条消费路径并存且同源。
- **远程 registry（M69-S3 评估结论）**：registry 为本地目录形态；远程 = git clone / 下载目录后本地挂载，或单包 `http(s) URL#sha256`（8.6.2 第三形态，`pxpkg add https://.../lib.px#sha256=HEX`）。registry **目录级** URL 枚举/索引暂不支持（有真实需求另立里程碑，M69 不做）。
- 端到端验证：`bash examples/m69_registry/verify.sh`（init/add/install → import 双模式 → `--locked` 可复现，11 断言）。

#### 8.6.4 lockfile px.pkg.lock（可复现构建契约）
```json
{"format": 1,
 "package": {"name": "myapp", "version": "0.1.0"},
 "deps": {"mylib": {"version": "1.2.5", "sha256": "<hex>", "source": "<registry路径>"}}}
```
- `pxpkg install`：解析依赖 → 安装 → **写 lock**（锁定选中的精确版本 + 内容 sha256 + source）。
- `pxpkg install --locked`：严格按 lock 校验——
  1. lock 必须存在（否则报错）；
  2. 每个依赖 lock 版本满足 px.toml spec（范围依赖校验）；
  3. 已安装内容 sha256 == lock（篡改检测）。
  全部通过才成功 → **二次安装一致、registry 变更不影响已锁定项目**（可复现构建）。
- 幂等：非 `--locked` 安装若已装且 lock 匹配则跳过。

#### 8.6.5 semver 规范（stdlib/semver.px，SemVer 2.0.0 子集）
- 格式：`major.minor.patch[-prerelease][+build]`；数字无前导零；build 不参与比较。
- 优先级：major/minor/patch 数值 → 同号段有 pre < 无 pre → pre 逐标识符（数字按数值 < 字母数字按 ASCII；数量多者大）。
- 范围语法（cargo/npm 风格子集）：
  - `^1.2.3` → `>=1.2.3 <2.0.0`；`^0.2.3` → `>=0.2.3 <0.3.0`；`^0.0.3` → `>=0.0.3 <0.0.4`
  - `~1.2.3` → `>=1.2.3 <1.3.0`；`~1.2` → `>=1.2.0 <1.3.0`；`~1` → `>=1.0.0 <2.0.0`
  - 精确 `1.2.3`；通配 `1.2.x`/`1.2.*`/`1.x`；`*`/空 → 任意
  - 预发布版本只匹配显式含 pre 的范围（本实现范围不带 pre → 一律不匹配）
- 纯函数库：`sv_parse` / `sv_cmp` / `sv_satisfies` / `sv_best`，双模式一致。

#### 8.6.6 命令
```
pxpkg init [--name NAME]        # 生成 px.toml
pxpkg add <spec> [--name ALIAS] # mylib@^1.2.0 | 路径 | URL
pxpkg install [--locked]        # 安装 + 写/校验 px.pkg.lock
pxpkg list / remove <name>
```
- `--dir <path>` 指定项目目录；`PX_REGISTRY` 指定 registry。

### 8.7 QUIC 传输级 API（M46，HTTP/3 应用验证）

`import "c/ngtcp2"`（M42 FFI 实战）：ngtcp2（C QUIC 栈）+ quictls OpenSSL 静态编译进工具链，
语言层提供 QUIC 传输级 API（对齐 udp_* 心智），本地回环端到端验证。

```
import "c/ngtcp2"

extern def quic_listen(port: int) -> int          # 服务端监听（UDP bind + 自签证书）→ listener id | -1
extern def quic_accept(listener: int, timeout_ms: int) -> int   # 阻塞等连接（QUIC 握手完成）→ conn id | -1
extern def quic_connect(ip: str, port: int, alpn: str) -> int   # 客户端连接（握手完成）→ conn id | -1
extern def quic_send(conn: int, data: str) -> int               # 发送（当前双向流）→ 写入流字节数 | -1
extern def quic_recv(conn: int, maxlen: int) -> str             # 阻塞接收 → str（""=超时/对端关闭）
extern def quic_close(conn: int) -> bool
extern def quic_close_listener(listener: int) -> bool
```

- 语义：TLS 1.3（QUIC 内）自签证书（内存生成，MVP 不校验）、单条双向流（stream 0）、阻塞事件循环。
- 双模式一致：编译（px build）与解释（pxi run）均走 C 桥 `bi_ffi_call`（M42 机制）。
- 验证：`examples/m46_quic_verify.sh` 回环 PASS（握手 + `hello-quic-42` → `echo:hello-quic-42`）。
- 工程说明：QUIC 栈静态编译进 pxc/pxi 产物（零依赖分发）；选型 quictls + ngtcp2 quictls 后端
  （OpenSSL 3.5 的 QUIC TLS 服务端存在集成问题，弃用并切换 quictls 3.0.9+quic）。

### 8.8 HTTP/3 语义层（M47，QPACK + HEADERS/DATA 帧 + 请求/响应对拍）

`import "c/ngtcp2"`（M46 之上）：在 QUIC 双向流上增加 HTTP/3 **语义层** ——
QPACK 头压缩（RFC 9204 无动态表子集）+ HTTP/3 帧（HEADERS=0x01 / DATA=0x00）
+ 请求/响应对拍。完整 HTTP/3（QPACK 动态表/Huffman/静态表压缩、SETTINGS 控制流、
多路复用、0-RTT/连接迁移、接入现有 HTTP 路由管道）原列为 M48+；其中 Huffman+静态表压缩
已随 §8.9（M48）落地，动态表 + SETTINGS 帧已随 §8.10（M49）落地，多路复用已随 §8.11
（M50）落地，接入现有 HTTP 路由管道已随 §8.14（M53）落地；0-RTT / 连接迁移 /
流上限协商（BLOCKED_STREAMS）已随 §8.15（M54）落地。

```
import "c/ngtcp2"

# QPACK 纯 codec（capability/测试用）
extern def h3_qenc(headers: list) -> bytes          # 编码字段段（list of [name,value]）→ bytes
extern def h3_qdec(data: bytes) -> list             # 解码字段段 → list of [name,value] | null
extern def h3_frame(type: int, payload) -> bytes    # 构造一个 H3 帧（type + varint 长度 + payload）

# HTTP/3 over QUIC（高层，复用 M46 quic_* 连接/流）
extern def h3_serve_read_request(conn: int, timeout_ms: int) -> dict|null   # {method,scheme,authority,path,headers,body}
extern def h3_serve_send_response(conn: int, status: int, headers: list, body: str) -> bool
extern def h3_client_connect(ip: str, port: int, alpn: str) -> int          # = quic_connect
extern def h3_client_send_request(conn: int, method: str, scheme: str, authority: str, path: str, headers: list, body: str) -> bool
extern def h3_client_read_response(conn: int, timeout_ms: int) -> dict|null # {status,headers,body}
```

- **QPACK MVP**：Encoded Field Section 前缀（Required Insert Count=0 + Base=0 → `00 00`），
  字段行仅 Literal Field Line with Literal Name（`001 0 0 | NameLen(3+)`），无 Huffman/静态/动态表。
- **H3 帧**：type + length 用 QUIC varint（RFC 9000 §16）；请求 = HEADERS+DATA，响应 = HEADERS(:status)+DATA。
- **边界**：MVP 约定单 DATA 帧界定消息（不依赖 FIN）；单条双向流（复用 M46 连接模型）。
- 双模式一致：编译（px build）与解释（pxi run）走同一 C 桥（runtime_h3.c 注册进 FFI 表）。
- 验证：`examples/m47_h3_verify.sh` 回环 PASS（QPACK 编解码 method/path/x-test 头 → 200 + echo-h3 体）；
  capability section 22（6 项：roundtrip / 伪头 / 非法输入容错），187 PASS/0 FAIL 双模式逐字节一致。

### 8.9 QPACK 完整 codec（M48，Huffman + 静态表压缩）

M47 内联 QPACK MVP 迁出为独立模块（`runtime/runtime_h3_qpack.c` + `tbl.h`），按 **RFC 9204**
升级为无动态表子集的**完整编解码**：Huffman（RFC 7541 Appendix B，QPACK 复用同表）+ QPACK
静态表（RFC 9204 Appendix A，99 项 0-98）索引压缩。仍无动态表（MaxTableCapacity=0：RIC/Base
恒 0；解码遇动态表引用 → null）。纯 codec 语言接口不变，新增 Huffman 纯 codec。

```
import "c/ngtcp2"

# M48 新增：Huffman 纯 codec（capability/互操作验证，RFC 7541 Appendix B）
extern def h3_huff(s: str) -> bytes          # Huffman 编码 → bytes（末字节补 1 padding）
extern def h3_unhuff(data: bytes) -> str    # Huffman 解码 → str | null（非法/EOS 拒绝）

# M48：hex 纯函数进 FFI 表（字节精确断言用，双模式一致）
extern def bytes_to_hex(data) -> str        # bytes/str → 小写 hex
extern def hex_to_bytes(s: str) -> bytes    # hex → bytes；非法/奇数长度 ⇒ R1002（M522 缺陷 1092 起；修前静默 null）

# h3_qenc/h3_qdec 行为升级（接口不变）：
#   - Indexed Field Line（T=1 静态表全匹配 → 单字节索引，如 [:method,GET] → 00 00 D1）
#   - Literal Field Line with Name Reference（01 N=0 T=1 静态名 + 字面/Huffman 值）
#   - Literal Field Line with Literal Name（001 名/值可 Huffman）
#   - 动态表引用 / RIC≠0 / 非法 Huffman / 截断 → null（容错）
```

- **Huffman 表**：`runtime_h3_qpack_tbl.h`（自动生成，Kraft Σ2^-len≈1.0 校验 + RFC 7541
  Appendix C 官方向量逐字节一致：www.example.com→`f1e3c2e5f23a6ba0ab90f4ff`、no-cache→
  `a8eb10649cbf`、custom-key/custom-value 全命中）。
- **静态表**：QPACK 99 项（RFC 9204 Appendix A，0-based；与 HPACK 表顺序不同）。
- **工程**：QPACK 逻辑自 runtime_h3.c 迁出（净删 123 行），H3 高层请求/响应自动走新 codec；
  tools/px 链 runtime_h3_qpack.c；bootstrap/pxi 重建（解释模式同能力）。
- 验证：`examples/m48_qpack_verify.sh` 双模式字节精确 PASS（RFC 向量/静态索引/roundtrip/容错，
  输出逐字节一致）+ capability section 23（15 项）202 PASS/0 FAIL 双模式逐字节一致；
  `examples/m47_h3_verify.sh` 回归 PASS（QPACK 重构不回归，编译+解释）。

---

### 8.10 QPACK 动态表 + SETTINGS（M49，RFC 9204 连接级会话）

M48 无动态表 codec 升级为 **RFC 9204 全量 QPACK 会话**（`runtime/runtime_h3_qpack_dyn.c`，
自包含实现：Huffman/前缀整数/静态表原语内嵌，不依赖 M48 模块内部 static）——动态表
（容量上限 SETTINGS_QPACK_MAX_TABLE_CAPACITY、当前容量 SetCapacity、插入/驱逐/重复条目、
绝对/相对/Post-Base 索引）、编码器流指令（Set Dynamic Table Capacity / Insert with Name
Reference / Insert with Literal Name / Duplicate）、字段段完整前缀（Required Insert Count
wrap 编码 + Base/Sign/DeltaBase + Post-Base 索引）、解码器流指令（Section Acknowledgment /
Stream Cancellation / Insert Count Increment 字节级辅助），并补 HTTP/3 SETTINGS 帧
编解码（RFC 9114 §7.2.8，键 0x01=QPACK_MAX_TABLE_CAPACITY、0x07=QPACK_BLOCKED_STREAMS，
未知键跳过、重复键报错）。M48 无状态 h3_qenc/h3_qdec 行为不变（兼容）。

```
import "c/ngtcp2"

# M49 新增：QPACK 连接级会话（encoder 动态表 + decoder 镜像，双端状态机）
extern def h3_qs_open(max_capacity: int) -> int    # 打开 QPACK 会话 → 句柄 | -1
extern def h3_qs_close(sess: int) -> bool
extern def h3_qs_enc(sess: int, headers: list) -> bytes   # 编码字段段（自动插动态表）
extern def h3_qs_take_enc(sess: int) -> bytes      # 取编码器流待发指令（取后清空）
extern def h3_qs_dec_ingest(sess: int, enc_stream: bytes) -> bool  # 解码端处理编码流
extern def h3_qs_dec(sess: int, section: bytes) -> list  # 解码字段段 → [[名,值]...] | null

# M49 新增：HTTP/3 SETTINGS 帧编解码（RFC 9114 §7.2.8）
extern def h3_settings_enc(pairs: list) -> bytes   # [[k:int,v:int]...] → SETTINGS 帧
extern def h3_settings_dec(frame: bytes) -> list   # SETTINGS 帧 → [[k,v]...] | null
```

- **动态表**：容量字节上限、驱逐（容量不足按 FIFO 逐旧条目）、重复条目指令、编码端
  引用跟踪（记录被引动态条目最大绝对索引 → 写 RIC）；同头复用第 2 轮不再发插入指令
  （字段段显著短于 M48 静态-only codec）。
- **SETTINGS 帧**：完整帧 type=0x04 + QUIC varint 长度 + 键值对；能力断言
  `h3_settings_enc([[1,4096],[7,100]]) == 0406015000074064`。
- **工程**：runtime.c 注册 px_register_h3_qpack_dyn、runtime.h 声明、tools/px
  copy_runtime + gcc 链接列表加 runtime_h3_qpack_dyn.c/.h、bootstrap/pxi 重建
  （解释模式同能力，interp codegen 内存峰值约 2.2GB）。
- 验证：`examples/m49_qpack_dyn_verify.sh` 双模式字节精确 PASS（A/B 双会话：首轮插入
  动态表、次轮同头命中动态索引指令空、压缩短于静态-only、SETTINGS roundtrip、多轮
  请求、输出逐字节一致）+ capability section 24（≥10 项）217 PASS/0 FAIL 双模式
  逐字节一致；`examples/m48_qpack_verify.sh` + `examples/m47_h3_verify.sh` 回归
  PASS（不回归）。

### 8.11 HTTP/3 多路复用（M50，QUIC 多双向流并发请求/响应）

M46–M49 是**单条双向流 + conn 级混流缓冲**（所有流数据混入一个 rbuf）。M50 升级为
**QUIC 多流并发**（RFC 9000 §2.1 bidi 流 id：client 0,4,8… / server 1,5,9…）——一条
连接上客户端逐请求开新流（每条流独立承载一个 HTTP/3 请求/响应对拍：HEADERS+DATA
帧序列），服务端按 sid 分拣处理、交错响应。旧单流 API（quic_* 与 h3_serve_read_request
等）保留"默认流"兼容语义（M46/M47 回归不破坏）。

```
import "c/ngtcp2"

# M50 新增：QUIC 多流传输 API（runtime_quic.c per-stream 缓冲）
extern def quic_open_stream(conn: int) -> int              # 本地 open 新 bidi 流 → sid | -1
extern def quic_send_stream(conn: int, sid: int, data: str) -> int   # 写指定流 → 字节数 | -1
extern def quic_recv_stream(conn: int, sid: int, maxlen: int, timeout_ms: int) -> str  # 读指定流
extern def quic_poll(conn: int, timeout_ms: int) -> int    # 等任一活跃流有数据/FIN → sid | -1

# M50 新增：HTTP/3 多路复用语义 API（runtime_h3.c per-sid 帧缓冲）
extern def h3_client_open_stream(conn: int) -> int         # 客户端 open 一条请求流
extern def h3_client_send_request_stream(conn: int, sid: int, method: str, scheme: str, authority: str, path: str, headers: list, body: str) -> bool
extern def h3_client_read_response_stream(conn: int, sid: int, timeout_ms: int) -> dict  # 按流收响应
extern def h3_serve_poll_stream(conn: int, timeout_ms: int) -> int    # 服务端等新请求流 → sid
extern def h3_serve_read_request_stream(conn: int, sid: int, timeout_ms: int) -> dict    # 按流收请求
extern def h3_serve_send_response_stream(conn: int, sid: int, status: int, headers: list, body: str) -> bool
```

- **per-stream 缓冲**：`quic_conn.streams[]`（QUIC_STREAM_MAX=16 线性槽按 sid 精确匹配），
  `quic_recv_stream_data_cb` 按 sid 入队（对端首见建槽 peer=1，FIN flag 记录）；
  `quic_any_data()` 取"有数据/FIN 的最小 sid"保证确定性；旧 quic_send/quic_recv 与
  h3_serve_read_request 等映射"默认流 = 最小活跃 sid"（M47 单流场景逐字节兼容）。
- **H3 层 per-sid 帧缓冲**：`g_h3buf[conn][slot]`（H3_STREAM_SLOTS=16，used 标志，
  修复 static 数组 sid 零值不可作空槽的坑），`h3_take_frame(conn, sid, ...)` 按流消费帧。
- **服务端模型**：accept 后循环 `serve_poll_stream → read_request_stream(sid) →
  send_response_stream(sid)`——poll 返回的每条流只被该轮处理消费，流间互不干扰。
- **客户端模型**：connect（自带 sid 0）后 `h3_client_open_stream` 逐请求开新流（4/8/12…），
  全部发出（在途并发）再按 sid 逐流收响应 → 3 流 3 响应一一对应（无串扰）。
- **验证**：`examples/m50_h3_mux_verify.sh` 双模式 PASS（3 并发请求 /alpha /beta /gamma
  各得独立响应，body=`echo-mux:<path>:stream-<sid>` 一一对应，client 输出逐字节一致）+
  capability section 25 + `examples/m47_h3_verify.sh`（旧 API 单流回归 PASS）。

### 8.12 QPACK 会话接入线上（M51，编码器/解码器/控制流走真实 QUIC 单向流）

M49 的 QPACK 动态表会话是**进程内 A/B 手递**（`h3_qs_take_enc` 取出的编码器指令手动喂对端
`h3_qs_dec_ingest`）。M51 把它**接上真实线路**：每条 HTTP/3 连接按 RFC 9114 §6.2.1 建立三条
**QUIC 单向流**（stream id 次低位=1：client 2,6,10… / server 3,7,11…）——控制流（必须是
本端**第一条** uni 流，首字节 0x00，其上是 H3 帧：SETTINGS）、QPACK 编码器流（0x02，Insert/
SetCapacity 等指令）、QPACK 解码器流（0x03，MVP 预留不自动发 ack）。字段段动态表编码跨网络
真实生效：编码器指令经真实单向流传输、对端 ingest 镜像表；编码器流与请求流是**不同 QUIC 流、
无跨流顺序保证** → 解码遇缺指令（blocked）时泵对端编码器流补齐后重试（RFC 9204 §4.2）。

```python
import "c/ngtcp2"

# M51 新增：QUIC 单向流（HTTP/3 控制/编码器/解码器流）
extern def quic_open_uni_stream(conn: int) -> int          # 本地 open uni 流 → sid | -1

# M51 新增：连接级 HTTP/3 会话（自动开 3 条 uni + SETTINGS + QPACK 动态表）
extern def h3_conn_setup(conn: int, qpack_cap: int) -> bool  # 幂等；之后请求/响应自动走动态表
extern def h3_conn_close(conn: int) -> bool                  # 释放会话（QPACK 槽回收）
extern def h3_conn_peer(conn: int) -> dict|null              # 对端状态（uni sid / SETTINGS / ingest 统计）
extern def h3_conn_stats(conn: int) -> dict|null              # 本端统计（enc_sent/表大小/阻塞恢复）
```

- **接线模型**（复用 M49 `qd_sess` 双表状态机，每端一个会话）：本端编码字段段时 QPACK
  encoder 指令（eout）flush 到本端编码器 uni 流；对端从编码器流读字节 `ingest` 进镜像表后
  解码。SETTINGS（0x01=QPACK_MAX_TABLE_CAPACITY、0x07=QPACK_BLOCKED_STREAMS，RFC 9114
  §7.2.8）从对端控制流自动解析（`h3_conn_peer` 可查）；MVP 自闭环假设两端容量同配（真实
  互操作需等对端 SETTINGS 再启动编码 → 留待后续）。
- **QPACK blocked 恢复**：`px_qd_dec` 返回 -2（RIC 超出已 ingest 指令）时，接收端按对端
  uni 布局探测（对端首条 uni = 2 或 3，步进 4）读编码器流 ingest 后重试；连接状态记录
  `blocked_cnt` 统计。
- **旧 API 兼容**：未 `h3_conn_setup` 的连接走原无状态 codec（M47–M50 行为零变化）；
  `h3_serve_poll_stream` 增强为自动消费对端 uni 流（bidi 请求流照旧返回），旧客户端不开
  uni → 行为不变。
- **运行时修复（真 bug）**：`quic_pump` 增 `want_sid` 参数——读指定流时不再因"其他流先有
  数据"而空转不 recvfrom（M50 多流读路径的潜在死等隐患，M51 对端 uni 数据先于目标流到达
  时暴露）；`QUIC_STREAM_MAX`/`H3_STREAM_SLOTS` 16→24（容纳 6 条 uni + bidi）。
- **验证**：`examples/m51_h3_qpack_wire_verify.sh` 双模式 PASS——双端 setup 后：请求 1 插
  动态表（对端编码器流字节>0）、请求 2 同头复用（编码器流**零新增**指令、字段段全动态索引）、
  SETTINGS 容量经真实控制流协商（qcap=4096）、请求/响应字段跨线还原正确、client 输出逐字节
  一致；capability section 26 + M46–M50 回归全 PASS。

---

### 8.13 QPACK 解码器流 ack 线上化（M52，RFC 9204 §4.4 闭环 + 编码表驱逐安全化）

```
# M52 新增：解码器流承载 Section Ack 的完整闭环 + Known Received Count

extern def h3_conn_stats(conn: int) -> dict|null  # 增 krc/dec_sent/dec_sects/enc_acks 字段
extern def h3_qs_krc(sess: int) -> int            # 本端编码器 Known Received Count
extern def h3_qs_enc_ric(sess: int) -> int         # 最近编码字段段 RIC（>0 对端须 ack）
extern def h3_qs_dec_ric(sess: int) -> int         # 最近解码字段段 RIC（>0 本端须发 ack）
extern def h3_qs_ack_sec(sess: int, ric: int) -> bool  # Section Ack → KRC=max(KRC,ric)
extern def h3_qs_ack_inc(sess: int, inc: int) -> bool  # Insert Count Increment → KRC+=inc
extern def h3_qs_en_len(sess: int) -> int          # 本端编码表条目
extern def h3_qs_de_len(sess: int) -> int          # 对端镜像表条目
extern def h3_qs_ins(sess: int) -> int             # 已 ingest 插入计数
```

- **双向 ack 闭环模型**（RFC 9204 §4.4/§2.1.4/§2.2.2）：
  - **接收方向**（本端解码对端字段段）：`h3_read_section` 解码成功且字段段 Required Insert
    Count > 0（含动态引用）→ 立即在**本端解码器流**发 Section Ack（wire：`1` 1-bit + Stream ID
    7-bit prefix，RFC 9204 §4.4.1 Figure 9）——本端 `dec_sents++/dec_sects++`。
  - **发送方向**（本端编码字段段）：`h3_send_fields` 经 QPACK 会话编码成功后按流登记
    outstanding（`h3conn_state.out_ack[sid]=RIC`，RFC 9204 §4.4.1 的 Section Ack 只带 stream id、
    无 RIC——编码器靠发送时登记的 RIC 还原）；`h3_consume_peer_uni` 对 peer_dec 流解析指令：
    Section Ack（`0x80` 头）→ out_ack_take(sid) → `px_qd_ack_sec(ric)`（KRC=max）；Stream
    Cancellation（`01` 头）→ 移除该流 outstanding（不推 KRC）；Insert Count Increment（`00` 头）
    → `px_qd_ack_inc(inc)`（KRC+=inc）。
  - **Known Received Count（KRC）**：本端编码器已知对端确认的插入计数。h3_conn_stats.krc 可查。
- **编码表驱逐安全化**（RFC 9204 §2.1.1/§2.2.2，修复 M51"全条目可驱逐"互操作缺陷）：编码器
  插入需腾位时**只驱逐绝对索引 < KRC 的已确认条目**；未确认引用的条目不可驱逐 → 表满腾不出时
  **放弃插入**（不写编码器流 Insert 指令，字段段走字面量/既有条目编码）——eout 与本地表严格
  同步，保证 decoder 永不引用已驱逐条目。decoder 镜像表（de）无此约束（对端编码器已自行保证）。
- **会话 RIC 跟踪**：qd_sess 记录 en_last_ric（编码）/dec_ric（解码）；语言层 h3_qs_enc_ric/
  dec_ric/krc/en_len/de_len/ins 供断言；原纯函数 h3_qs_* / 未 setup 无状态路径语义零变化。
- **验证**：`examples/m52_qpack_decack_verify.sh` 双模式 PASS——3 轮请求（x-token 每轮新值、
  编码器先插表、字段段 RIC≥1）：双端 setup 后各自解码对方字段段发 Section Ack、各自 drain
  消费对方 ack 推进 KRC（server dec_sects=3/enc_acks=3/krc=6，client dec_sects=3/enc_acks=3/
  krc=10）、请求/响应字段跨线逐字节还原、client 输出双模式一致；capability section 27（qcap=120
  驱逐受限：f1/f2 插 2 条、f3 表满无 ack 不插 en_len=2、ack_sec(2) 后 f4 驱逐 abs0 插 abs2、
  Insert Count Increment 累计）+ M46–M51 回归全 PASS。

### 8.14 HTTP/3 服务端三栈合一（M53，px_serve opts.http3 + 公共 HTTP 管道 + 外部互操作）

```
# M53 新增：HTTP/3 从"语言层 API"升级为 px_serve 服务管道成员 ——
# HTTP/1.1(TCP) + HTTP/2 + HTTP/3(QUIC/UDP) 共用同一 vhost/路由/限流/访问日志/静态/.px 管道。

extern def quic_h3_listen(port: int, cert: str, key: str) -> int   # M53-S1：QUIC raw listener（多连接托管地基；cert/key 空→自签）
extern def h3_server_listen(port: int, cert: str, key: str) -> int  # M53-S3：HTTP/3 管道托管 listener（每连接线程 → 公共请求管道）
# M53-S4：px_serve(port, docroot, timeout, {http3: true | {port?, cert?, key?}})
#   http3=true（自签）或 dict：缺省同端口（UDP/TCP 不冲突）或指定 UDP 端口起 H3 托管 —— 三栈合一
```

- **输出抽象 PxHttpOut（M53-S2，runtime.h）**：请求管道（`px_http_dispatch` /
  `px_route_try_dispatch`）只面向 PxHttpOut 写响应（respond 一次性 / begin+write+end 流式），
  不再直接 send(fd)；传输后端可插拔：HTTP/1.1 实现（包 PxConn，行为与旧路径逐字节一致）与
  HTTP/3 实现（HEADERS/DATA 经 QPACK `h3_send_fields` 编码，>700KB 自动 HEADERS+多 DATA
  分帧、流结束 `writev_stream + FIN` 显式结束）。
- **接入桥 `px_http_dispatch_h3`（M53-S3）**：H3 请求流解码为 req dict（method/path/headers/
  body/remote/version="HTTP/3"）→ 补全 query 拆分+URL 解码 / cookie / form / body gzip 解压 /
  request_id / headers[Host]=:authority（vhost 与 handler 与 HTTP/1.1 一致）→ 送公共管道
  （CORS/限流/vhost/路由/静态/.px/访问日志）。
- **服务端多连接托管（M53-S1，runtime_quic.c）**：h3 listener 单 UDP fd，收包路由线程
  poll→recvfrom→短头按 DCID 路由到对应连接入包队列（长头 Initial 自动建连接）；每连接独立
  处理线程消费队列 pump ngtcp2。demo 级 quic_accept/quic_pump 路径（§8.7）原样保留。
- **证书与通告（M53-S2/S4）**：cert/key 非空走 PEM 加载（SSL_CTX_use_certificate_chain_file /
  use_PrivateKey_file），空→运行时自签兜底；http3 开启且未显式配置 alt_svc 时默认注入
  `Alt-Svc: h3=":port"`（route/middleware/静态/错误响应统一注入，M53-S2 起 route 路径也带）。
- **并发安全**：H3 连接线程（裸 pthread，不经 px_spawn）经 px_gc_thread_enter/leave 纳入
  stop-the-world GC；全局符号表/GC root 扫描互斥由 M55 保障（§7 并发）。
- **优雅关闭**：SIGTERM → 停收包路由线程 → 关托管连接 → 回收 listener，exit 0。
- **互操作修复（对拍 aioquic 独立实现暴露，RFC 9114/9000/9204）**：① fin-only 流不算活跃
  （防连接线程忙循环、优雅关闭挂死）② 无 DATA 请求（HEADERS+FIN）body 视为空（RFC 9114 §4.1）
  ③ 响应头字段名统一小写（大写触发对端 H3_MESSAGE_ERROR）④ 响应流 FIN 显式结束
  （标准客户端等待流结束，非 RST 语义）。
- **验证**：examples/m53_s3_pipe_verify.sh（同进程 px_serve + h3_server_listen 双栈，
  4 QUIC 连接并发 × 5 请求 = 20 全 PASS，H3 与 HTTP/1.1 curl 同管道输出一致）；
  examples/m53_s4_pxserve_h3_verify.sh（px_serve 三栈合一：自研 client + **aioquic 第三方
  互操作** 200/静态/404 一致 + Alt-Svc + SIGTERM 优雅关闭 + 生产应用 config http3 端到端）；
  examples/m53_s5_pxi_h3_smoke.px（pxi 重建后解释器含 h3_server_listen，id>0 PASS）；
  M46–M52 回归 + capability 双模式 253 PASS + diffcheck + 自举证明全绿。
- **边界（M54+ 方向）**：自研 MVP client 单响应帧缓冲（>700KB 多 DATA 需标准客户端全收验证）。

---

### 8.15 HTTP/3 生产化（M54，会话恢复 / 0-RTT / 连接迁移 / BLOCKED_STREAMS）

```
# M54 新增：HTTP/3 栈从"功能可用"推向"生产级传输语义"（RFC 9000/9114/9204）——
# TLS 1.3 会话恢复（1-RTT resumption）+ 0-RTT early data + 连接迁移 + 流上限协商，
# 全部以 PuXian 语言 API 落地 + 自研双端 + aioquic 互操作验证。

# —— M54-S1 · TLS1.3 会话恢复（1-RTT resumption，RFC 8446/9001）——
extern def quic_connect_resume(ip: str, port: int, alpn: str, session: str) -> int  # SSL_set_session → 1-RTT 握手
extern def quic_session_save(conn: int) -> str   # i2d_SSL_SESSION 导出含 NewSessionTicket 的 DER→hex（内部泵至多 3s 等 ticket）
extern def quic_conn_resumed(conn: int) -> bool  # SSL_session_reused（确为恢复而非全新握手）

# —— M54-S2 · 0-RTT early data（RFC 9001 §8 / 9114 §3.5 幂等 GET / 9204 §3.3.3 静态表）——
extern def quic_0rtt_save(conn: int) -> str      # TLS session DER hex + '|' + ngtcp2_conn_encode_0rtt_transport_params2
extern def quic_connect_0rtt(ip: str, port: int, alpn: str, session0rtt: str) -> int  # 握手完成前即可 quic_send
extern def quic_0rtt_rejected(conn: int) -> bool # ngtcp2_conn_tls_early_data_rejected → 0-RTT 数据按 1-RTT 重发
extern def quic_conn_handshake_done(conn: int) -> bool
extern def h3_server_listen_stateless(port: int, cert: str, key: str) -> int  # H3 无状态 0-RTT 子集（不 setup QPACK 动态表）

# —— M54-S3 · 连接迁移（client 换源 / server path 跟随，RFC 9000 §9）——
extern def quic_migrate(conn: int, local_ip: str, local_port: int) -> bool  # 新建 UDP fd 换源（被动迁移，NAT rebinding）
extern def quic_conn_path(conn: int) -> str   # 当前对端 ip:port（验证迁移生效）
extern def quic_conn_local(conn: int) -> str  # 本地源 ip:port（断言源端口变化）

# —— M54-S4 · 流上限协商（BLOCKED_STREAMS / MAX_STREAMS，RFC 9000 §19.11）——
extern def quic_set_max_client_streams(l: int, n: int) -> bool  # transport params.initial_max_streams_bidi 下发对端
extern def quic_extend_max_streams(l: int, add: int) -> bool    # → ngtcp2_conn_extend_max_streams_bidi → 发 MAX_STREAMS
extern def quic_streams_left(conn: int) -> int  # ngtcp2_conn_get_streams_bidi_left2
# quic_open_stream 达对端配额返回 -206（NGTCP2_ERR_STREAM_ID_BLOCKED），上层等待放行后重试
```

- **TLS 1.3 会话恢复（M54-S1）**：server SSL_CTX（自签/PEM 两处）开启 stateless session
  ticket（`SSL_SESS_CACHE_SERVER` + `session_id_context`，同 listener 内 ticket key 稳定）；
  client `quic_connect_resume` 载入上次 `quic_session_save` 导出的 session → 1-RTT 握手；
  `quic_conn_resumed==true` 断言确为恢复（m54_s1_resume_verify.sh）。
- **0-RTT early data（M54-S2，本里程碑最复杂一层）**：server `SSL_CTX_set_max_early_data`
  + `SSL_set_quic_early_data_enabled` 签发带 0-RTT 能力的 ticket；**收包路由修复**——托管
  server 建连接时除本端 scid 外还登记客户端 Initial 包头 DCID（vc.dcid），否则 0-RTT 长头包
  （与 Initial 同 DCID）被 router 丢弃 → early data 静默丢失；client `quic_connect_0rtt`
  session|tp 拆分 → decode_and_set_0rtt_transport_params（须在首次 write_pkt 前）→ 首次
  write_pkt 发 ClientHello（early_data 扩展 + 0-RTT key）→ 不等握手即返回，`quic_send`
  即 0-RTT 提前发送；tp 缺失/解码失败自动降级 1-RTT resume；握手完成回调检测
  `SSL_get_early_data_status==REJECTED` → `ngtcp2_conn_tls_early_data_rejected` 释放 0-RTT
  状态、后续按 1-RTT 重发。H3 0-RTT 子集：`h3_server_listen_stateless` 不 setup QPACK
  动态表（双端静态表/字面量 codec），0-RTT 请求限定幂等 GET（RFC 9114 §3.5）。
- **连接迁移（M54-S3）**：`quic_migrate` 新建 UDP fd 绑新源端口 → 切换 qc fd/local_sa →
  后续收发走新源（NAT rebinding 语义）；MVP 以被动换源完成（不调
  initiate_immediate_migration——ngtcp2 1.25.90 该路径 cwnd=0 断言崩溃），客户端直接换
  fd、ngtcp2 视角路径不变，服务器完成新路径验证并跟随（RFC 9000 §9 允许）；切换前
  pump 300ms 冲刷旧路径在途包，防服务器 remote_sa 回切死地址。连接创建四处注册
  handshake_confirmed 回调（迁移前提）；echo 服务端在 path validation 完成前 writev 失败
  时 pump 推进 PATH_CHALLENGE/RESPONSE 后重试补发（10×400ms）。
- **流上限协商（M54-S4）**：listener 级 `quic_set_max_client_streams(listener, n)` 经
  transport params.initial_max_streams_bidi 下发给对端（托管 quic_srv_new_conn + demo
  quic_accept 两路一致）；`quic_extend_max_streams(listener, add)` 遍历匹配连接调
  ngtcp2 extend → pump write_pkt 带出 MAX_STREAMS；client 达配额 `quic_open_stream` 返回
  ngtcp2 原始 -206（此前吞为 -1）；`quic_streams_left` 暴露剩余配额供断言。
- **验证**：examples/m54_s1_resume_verify.sh（二次连接 resumed=true + echo）、
  m54_s2_0rtt_verify.sh（transport 0-RTT：connect_0rtt 返回 handshake_done=false + 立即
  send 成功 + echo 正确；H3 0-RTT 静态表 GET → 200）、m54_s3_migrate_verify.sh（M1 echo
  基准 → migrate 换源（源端口变化断言）→ M2 echo 从新源收到，同 conn 无重握手）、
  m54_s4_streams_verify.sh（上限 2 → 开流 4 成功、开流 8 -206 → extend +4 → 重试成功）；
  S5 全量回归：pxi 重建 + capability 双模式 253 PASS + diffcheck --all/--errors rc=0 +
  自举证明 B.c==golden + m46–m54 端到端 14 项全 PASS。
- **边界（M55+ 方向）**：0-RTT + QPACK 动态表前缀（RFC 9204 深度语义）、服务端主动
  迁移、immediate migration（ngtcp2 断言待上游修复）、0-RTT 第三方互操作（aioquic 控制
  面弱）留待后续。

---

### 8.16 本地 HTTP 客户端内建 http_unix（M56，Unix domain socket）

```
# M56 新增：http_unix(socket_path, url_path, method[, body[, headers]]) → dict{status, headers, body}
# Unix domain socket 上的 HTTP 客户端（本地服务 / LLM 网关 / 容器 daemon 调用），
# 与 http_get/http_post（TCP/TLS）互补；响应解析复用 h_exchange（同一 HTTP/1.1 解析器）。
http_unix("/tmp/llm.sock", "/v1/chat/completions", "POST",
          '{"messages":[]}', {"Content-Type": "application/json"})   # → {status, headers, body}
```

- **签名**：`http_unix(socket_path: str, url_path: str, method: str[, body: str[, headers: dict]]) -> dict`。
  `url_path` 为请求路径（含 query，不含 scheme/host）；`method` 任意（GET/POST/...）；
  `headers` 为 `dict[str,str]`，逐行附加 `k: v\r\n`。
- **连接语义**：每次新建 AF_UNIX SOCK_STREAM 连接，`Connection: close` 用完即关（不池化，
  本地低频调用足够）；收发超时放宽至 180s（本地网关可能长响应，如 LLM 长文本生成）。
- **请求组装**：`Host: localhost` + `User-Agent: PuXian/0.1`；带 body 且 headers 未显式含
  Content-Length 时自动补 `Content-Type: application/x-www-form-urlencoded` + Content-Length
  （显式传 headers 可覆盖，JSON 等场景自设 Content-Type）。
- **返回 / 错误**：`{status: int, headers: dict, body: str}`；连接失败 panic（带 errno），
  对端关闭等请求失败 panic `net: http_unix 请求失败`。
- **背景与验证**：M56 由外部生产应用 LLM 接入词元缓存网关（unix socket 通道、key 零落盘）配套引入
  （runtime.c 内建，仓库外应用 .px dogfood 调用）；pxi 重建后解释器同能力支持；无独立示例，
  随 capability/diffcheck 双模式回归保障。

---

### 8.17 边缘设备层：fd 原语 + 数据通道 + mmap 活映射（M57，Linux 用户态设备接入）

```python
# M57-S1 新增：fd 原语（ioctl/read/write 不依赖 import，request 码为内核 ABI 常量，语言不内置常量表）
#   open(path[, mode]) → int fd（mode r/w/a/rw/w+ → O_*；失败 int -1 + os_errno()）
#   close(fd) → bool
#   ioctl(fd, request[, arg]) → int（原始返回值；失败 -1 + os_errno()）
#     arg 缺省/null → NULL（无数据 ioctl）
#     arg int       → 整值按 unsigned long 直传（整数型 ioctl，如 I2C_SLAVE 传从地址）
#     arg bytes/str → 就地 in/out 缓冲区（_IOR/_IOWR 类 ioctl 内核直接读写该内存，同一变量读回）
#   os_errno() → int（最近一次系统调用失败 errno，线程局部）
# M57-S2 新增：fd 数据通道 + mmap 设备映射
#   read(fd, maxlen) → bytes（read(2) 直通，实际读到的字节；0 长度=EOF；失败 int -1 + os_errno()）
#   write(fd, data)  → int（write(2) 直通，EINTR 重试；失败 -1 + os_errno()；data bytes/str）
#   mmap(fd, length[, offset]) → bytes（PROT_READ|PROT_WRITE + MAP_SHARED 活映射视图，
#     GC 自动回收时 munmap；失败 int -1 + os_errno()；length 1..INT_MAX-1，offset 须页对齐）
#   munmap(bytes) → bool（显式提前解除；非映射/已解除返回 false）
#   mem_write(mmap_bytes, offset, data) → int（就地写映射视图 [offset..]，超长截断到视图尾）

fd = open("/dev/i2c-1", "rw")            # 打开设备
ioctl(fd, 0x0703, 0x48)                  # I2C_SLAVE：int 形态直传从地址（0x0703 为 _IOC 32 位码）
write(fd, b"\x00")                       # 写器件寄存器命令
data = read(fd, 2)                       # 读器件数据
close(fd)

fb = open("/dev/fb0", "rw")
info = int_to_bytes(0, 160)              # 160B 就地 buffer
ioctl(fb, 0x4600, info)                  # FBIOGET_VSCREENINFO：内核填充结构（_IOR 就地写回）
view = mmap(fb, 128 * 64 * 4, 0)         # MAP_SHARED 活映射（帧缓冲像素区）
mem_write(view, 0, pixel_bytes)          # 就地写像素（bytes_set 是 COW 复制语义，改不了映射区）
munmap(view)
close(fb)
```

- **背景与定位（M57，Linux 用户态设备层）**：PuXian 在嵌入式方向只能到 **Linux 边缘设备层**
  （树莓派 / 网关 / 盒子——runtime 含 GC/线程/动态值，裸机 MCU 无 OS + 架构不符，明确不做）。
  此前文件 IO 为路径式（read_at/write_at 内部 open 用完即关），语言面无**持久 fd 句柄**；
  设备接入需要「打开设备 → ioctl 配置 → read/write 数据 / mmap 大块直访 → 关闭」的 fd 闭环，
  故 M57 一并补齐 fd 原语（open/close/ioctl/os_errno，清歌方案核查修正——原方案默认已有 fd 句柄）。
- **open/close/ioctl/os_errno（S1）**：mode 语义 `r`=O_RDONLY（默认）/`w`=O_WRONLY|O_CREAT|O_TRUNC/
  `a`=O_WRONLY|O_CREAT|O_APPEND/`rw`,`r+`=O_RDWR/`w+`=O_RDWR|O_CREAT|O_TRUNC；设备文件典型 `r`
  （只读查询）/`rw`（读写控制）。ioctl arg 三形态见上（int 直传 / bytes·str 就地 buffer / null），
  `_IOR` 类调用后同一对象内容被内核填充，用 `bytes_to_int`/`cstr_at`/`int_from_bytes` 解析。
  request 为 32 位 `_IOC` 码（方向位在最高 2 位可 >2^31，语言用 0x 字面量/十进制均可）。
- **read/write（S2）**：read(2)/write(2) 直通——设备文件顺序读写/收发的通用入口（与 socket 无关）；
  read 返回实际读到的字节（0 长度=EOF 空 bytes，与失败 int -1 类型区分）；write EINTR 自动重试。
- **mmap/munmap/mem_write（S2）**：`mmap(fd,len[,offset])` 建 **PROT_READ|PROT_WRITE + MAP_SHARED 活映射**
  （帧缓冲 /dev/fb0、共享内存、DMA 缓冲 → bytes 视图，配合 ioctl 成「配置 + 大数据块直接内存访问」双通道；
  ioctl 也可把 mmap 视图作就地 buffer——视图是活内存，内核写入立即可读）。
  **生命周期关键**：mmap bytes 的 LXObject 位域 `is_mmap=1`、data 指向映射区而非 xmalloc 堆块 →
  GC sweep 走 munmap 而非 xfree（构造先 gc_register 再置位，防 sweep 误回收）；`munmap` 显式提前解除后
  置 data=NULL/len=0/is_mmap=0（防 double-unmap，重复/非映射返回 false）；
  `mem_write(map, offset, data)` 就地写映射视图（普通 bytes 的 bytes_set 是 COW 复制语义，改不了映射内存；
  帧缓冲写像素/共享内存写数据必须就地写底层映射区）。
- **设备示例（S3）**：m57_s3_gpio.px（/dev/gpiochipN `GPIO_GET_CHIPINFO_IOCTL` 68B buffer 就地填充
  name[32]/label[32]/lines 解析，只读查询）；m57_s3_i2c.px（/dev/i2c-N `I2C_SLAVE` int 形态直传从地址 +
  write 寄存器命令/read 器件数据）；m57_s3_devctl.px **真内核替身硬断言**（loopback 网卡 ifreq：
  SIOCGIFADDR→family=2+127.0.0.1、SIOCGIFFLAGS→LOOPBACK、SIOCGIFHWADDR→family=772 + PTY `TIOCGPTN`）
  ——LD_PRELOAD mock 因 pxc 产物静态链接不可行，改内核自带用户态可访问设备走**同一胶水路径**，验证力度更强。
- **交叉编译与裁剪（S4）**：`px build --no-quic [--cc <交叉CC>] [--mbedtls-lib <dir>] [--sqlite-obj <file>]`
  —— M549 起 aarch64 也预置 QUIC 库（`lib-aarch64`）⇒ 不再自动裁（仅无库架构 armv7/riscv64 仍裁 · PX_NO_QUIC 条件编译 7 处）；
  > M85-S1（2026-09-06）泛化：`px build` 模块开关集 `--no-sqlite/--no-ws/--no-zip/--no-xml/--no-aes/--no-rsa/--no-ed25519/--no-route/--no-zlib/--no-h2`（与 `--no-quic` 正交可组合，`--min` 聚合）—— runtime.c 注册/调用段 14 处 `#ifndef PX_NO_<MOD>` 包裹 + 链接去 sqlite3.o/libz.a + 缓存 key 纳开关集；产物 9.0M→2.7M；裁剪态缺 native → 运行时未定义（R1001 口径）。详见 tools/px usage 与 docs/archive/M85_PLAN.md。
  > M86-S0/S1/S2（2026-09-06）：① **命令正名 `px`**（pxc 兼容别名 symlink，spec/install.sh 双装 `/usr/bin/px` + `/usr/bin/pxc → px`）；② **`px refs <file>`** 引用集子命令 + `runtime/native_mod_map.txt`（112 个可裁 native 名=模块，生成器 `tools/gen_native_map.sh`）；③ **裸 `px build` = 按引用集自动最小**（编译 C 产物提取 `px_get_global` 引用名 → map 反推被引用模块，未引用模块自动补裁——复用 M85 cuts/宏/缓存 key 链路；`--full/--max` 全能力逃生舱；显式 flag 优先级 > 自动，自动只补未声明模块；解析失败自动退全量保编译成功）。实测：裸 hello 2,713,472 B / `--full` 9,010,184 B / sqlite 程序自动保留 3,759,248 B。详见 docs/archive/M86_PLAN.md。
  mbedtls/sqlite 纯 C 交叉保留（tools/cross_aarch64.sh，mbedtls 3.6.2 + sqlite3 交叉入库）；
  musl 兼容 5 点（execinfo 条件包含 / GC `__aarch64__` 寄存器扫描分支 / getcontext→内联汇编 SP+setjmp
  spill / close_range→循环关闭）；qemu-aarch64 静态产物设备层 ioctl 与 x86 结果一致
  （asm-generic ioctl 码 + ifreq 布局**跨架构实证一致**）。
- **pxi 解释同能力（S5）**：解释器自举源码 `selfhost/interp.px` 内置白名单 +10（open/close/ioctl/os_errno/
  read/write/mmap/munmap/mem_write/http_unix）+ `selfhost/ibuiltin.px` `i_call_builtin` 补 10 个纯转发分支
  （直调同名 runtime C builtin，语义与编译模式天然一致；可选参数按实参个数透传对齐 C 签名）→
  `px build selfhost/interp.px` 重建 bootstrap/pxi。
- **验证**：examples/m57_s1_ioctl_verify.sh / m57_s2_mmap_verify.sh / m57_s3_verify.sh /
  m57_s4_cross_verify.sh / m57_s5_pxi_smoke.px 双模式全 PASS（真内核路径：TCP fd/文件/lo ifreq/PTY/mmap
  活映射双向可见/GC 自动 munmap 300 轮）；capability 双模式各 253 PASS 输出逐字节一致；
  diffcheck --all/--errors 全绿；自举证明 B.c==golden 逐字节一致（6381 行 C）。
- **边界**：ioctl request 码为内核 ABI 常量，x86_64 与 aarch64 的 asm-generic 大部分一致，特殊码按目标
  内核头适配（语言不内置常量表）；真实设备（GPIO/I2C）在 CI/容器不可用 → 条件探测 + 真内核替身验证
  （语义正确性以 TCP fd/lo ifreq/PTY 真实内核路径为准）；裸机 MCU（STM32/ESP32）明确不做；
  通用动态 FFI（dlsym）等「任意 C 库即插即用」真需求再上。

### 8.18 边缘设备深化：us 级时钟 + fd 控制 + 设备组小内置 + std.edge（M60，树莓派线深化）

> 在 §8.17 fd 原语之上收敛 GAP 树莓派线 #1–#5（GPIO 真控制/边沿中断/串口 termios/
> us 级时钟），M60（docs/archive/M60_PLAN.md）。新增 5 个 C 小内置（Linux 用户态边缘设备）：
> `sleep_us(us)` → null（us 级 nanosleep，EINTR 续睡，`<=0` 不睡）；`now_us()` → int
> （**CLOCK_MONOTONIC** 微秒，测量/计时语义，与 `now_ms` 的 REALTIME 墙钟用途区分，
> 两者数值起点不同不可比）；`fcntl(fd, cmd[, arg])` → int（标准 fcntl，O_NONBLOCK 等）；
> `tty_config(fd, baud, raw)` → bool（tcgetattr → raw=true 则 cfmakeraw 关 canonical/echo →
> cfsetispeed+cfsetospeed → tcsetattr(TCSANOW)，baud 常规档 9600…921600）；`fd_wait(fds,
> timeout_ms)` → list<就绪 fd>（内部 poll；fds 收 int/list<int> 上限 64，仅监听 POLLIN，
> revents 非 0 即事件返回——POLLHUP/ERR 由随后 read 判 EOF/-1；**超时空 list 非错误**；
> poll 系统错误 int -1 + os_errno；EINTR 自动续等）。失败语义延续 M57：-1/false +
> os_errno()（不杀进程）；参数个数/类型错 → px_error 终止（编程契约）。
>
> **stdlib `std.edge`（第 4 个 stdlib，纯语言封装，零新 C）**：GPIO V2 line uAPI
> （`gpio_input`/`gpio_output`/`gpio_input_edge`/`gpio_request` + `gpio_read`/`gpio_write`/
> `gpio_wait`/`gpio_event`，单线请求 592B 结构体布局按 linux/gpio.h 实测；边沿事件 24B
> 解析 timestamp/id/offset/seqno）、I2C（`i2c_open(bus,addr)` + `i2c_read_reg`/
> `i2c_write_reg`，write-then-read 两笔事务、无重复起始位）、串口（`serial_open(path,
> baud)` = open rw + tty_config raw 一站式）、PWM sysfs（`pwm_setup`/`pwm_enable`/
> `pwm_set_duty`，open 通道写失败不杀进程）。示例：m60_serial_pty.px（**x86 实跑 PTY
> 真内核串口 loopback**）、m60_gpio/i2c/pwm.px（真板段，x86 无设备 SKIP 通道）；
> dev_s3.px 布局常量断言（C offsetof 对照）。pxi 解释器白名单 +5 双模式同步 +
> aarch64 交叉 qemu 三态一致。边界：SPI_IOC_MESSAGE（transfer 数组含 u64 指针）现
> ioctl 无法承载语言 bytes 地址 → spidev read/write 半通、全双工留档；GPIO V2 结构体
> 布局按 2024+ 内核（offsets u32 版），旧内核需按目标头调整；真板物理回归单独立项。

---

### 8.19 外部系统库 FFI（zlib proof）+ 纯语言 2D 游戏内圈（M61，游戏线 0→1 地基）

> M61（docs/archive/M61_PLAN.md）双线收口 GAP 候选池（无真板）：A = **FFI 外部系统库绑定**
> proof（游戏窗口线 0→1 机制地基），B = **纯语言 2D 内圈**（零 FFI/零硬件、产出可见
> 图片与可玩 demo，最大程度 dogfood M59+M60）。

**A 线 · FFI 外部库机制（真缺口 = 只绑过内部库）**

> 机制认知（M42/M46 先例）：`extern def` 并非自动 dlsym 任意 C 符号，而是查 **C 侧手写
> 注册表**（px_ffi_register）。故「绑定外部库」= ① 写薄 C 胶水注册 → ② 外部静态 .a 进
> pxc 链接行 → ③ 入库约定。M61 以 zlib（最普适 C 库）打通全链路并立模板：

- **外部 .a 两版入库**：`runtime/third_party/zlib/{include, lib, lib-aarch64}`，zlib 1.3.1
  源码自编（x86_64 gcc / aarch64-linux-musl 交叉，`tools/build_zlib.sh` 一键重建 + ar 抽
  crc32.o 架构校验）；保持纯静态哲学，零动态依赖。
- **pxc 链接分支**：`--zlib-lib <dir>` 显式指定，缺省按 `--cc` **自动架构探测**（gcc →
  `lib/`，aarch64-* → `lib-aarch64/`，旧交叉脚本免改）；libz.a 无条件链（~150KB，无 zlib
  引用时不抽成员，向后兼容）。
- **薄胶水 runtime_zlib.c**（注册 3 函数，进 FFI 表，双模式统一 bi_ffi_call C 桥）：
  - `zlib_crc32(data)` → int：crc32(0,data,len)，已知值可校验；
  - `zlib_compress(data, level)` → bytes：compress2 + **uLongf\* 长度指针**（cap→实际），
    语言侧免预分配；
  - `zlib_uncompress(data)` → bytes：z_stream inflate **渐进扩容**（免预知解压大小）。
  - str/bytes 均走 union data/len（二进制安全含 NUL）；数据非法 → 返回 null 不杀进程
    （与 M57 设备层哲学一致），参数/类型错误 → px_error 终止。
- **语言面**：`import "c/zlib"` + `extern def zlib_*(...)`，双模式一致。
- **验证**：m61_zlib.px —— crc32("hello")=0x3610a686 / 标准 check 0xCBF43926 / **纯语言
  CRC32 查表 5 组互证**（真实调用 libz.a 的旁证）/ 长文本 roundtrip 10400→110B /
  NUL 安全 / 空串 / 非法流 null / level 0·6·9；`nm` 实证产物含 crc32/compress2/inflate
  符号；**aarch64 交叉 + qemu 输出与 x86 diff 逐字节一致**（aarch64 libz.a 生效）。

**B 线 · 纯语言 2D 内圈（第 5/6 个 stdlib）**

- **std.gfx**（stdlib/gfx.px，画布 = `[w,h,pixels]`，pixels 每像素 0xRRGGBB）：
  `canvas_create/w/h/pixels`、`set_px`/`get_px`（边界裁剪）、`line`（Bresenham 整数）、
  `rect`/`fill_rect`、`circle`（中点 8 对称）/`fill_circle`（sqrt 弦扫描）、
  `blit`（spr=[sw,sh,colors]，0=透明跳过）、`text`/`text_size`（内置 5x7 位图，
  0-9 A-Z . - 空格，小写自动转大写、未知→?，compact 编码 bit(x+5y)）。零新 C 零 FFI。
- **std.png**（stdlib/png.px，纯语言 PNG 编码器 8bit RGB stored 无压缩）：
  签名 + IHDR/IDAT/IEND chunk + 纯语言 CRC-32 查表 + ADLER-32 + zlib stored block
  （CMF 0x78 01，≤65535/块，BFINAL 正确）。零 FFI、可移植（A 线联动压缩见下）。
- **示例**：demo_mandelbrot.px（640x480 复数迭代 + 11 色调色板）、demo_scene.px
  （全原语合成 + 8x8 透明棋盘 blit + 3 行 5x7 文字）；**m61_snake.px raw 终端可玩贪吃蛇**
  （w/a/s/d 控向 q 退出，O/#/@；交互走 tty_config raw + fd_wait + read 单键 = M60 设备组
  dogfood；SNAKE_AUTO=1 无头确定性剧本 EAT/SELF/WALL 三断言）。
- **跨架构确定性**：m61_s4_det.px 纯整数绘制（无浮点）PNG，x86 == qemu-aarch64
  **sha256 逐字节一致**（gfx 整数原语 + PNG stored 编码器跨架构确定）。
- **FFI 压缩联动（A+B 交汇）**：m61_s4_zpng.px 用 extern zlib_compress(level6) 直接产出
  压缩 IDAT → 标准压缩 PNG（python zlib 独立解码 chunk CRC 全过 + 像素抽查）。

**验证**：python3 stdlib zlib 独立解码所有产出 PNG —— chunk 遍历 + 每 chunk CRC32 全校验
+ IDAT 解压 + filter=0 行结构 + 像素颜色抽查（scene 太阳黄/底/边框蓝；mandelbrot M 集内部
黑/外部有色/标题白字）；pxi（重建后）可解释 zlib extern（双模式一致）；pxi 可 import
std.gfx 走纯 list 路径（text/blit 依赖 pxi 未同步 builtin 仍受限，stdlib 完整能力主打编译
模式，MINI_SUBSET §十三.6）。QQ 富媒体发送通道被平台拒（40093007）→ 图片落盘供自取。

**性能 dogfood 教训（留档）**：640x480 单帧 PNG —— mandelbrot ~34s / scene ~14.5s
（编译模式逐像素 list 存储 + bytes concat 拷贝为主）→ B 线后续画布优化方向 = bytes
三字节/像素 + 批量 blit（M61-PLAN D5 预案，正确优先已验证、性能按需再评估）。

### 8.20 自举 wsAgent runtime 原语补全（M66，qg-issue 01/02/05 合入）

> M66（docs/archive/M66_PLAN.md）合入清歌（qingge）qg-issue 01/02/05 全部 L0 缺口——ws-core / ws-install /
> ws-todo 这些 wsAgent 生态模块被卡的原语族（unix socket 裸连接、子进程输出捕获/双向管道/进程组杀、
> 原子改名/递归删/安全随机/文件哈希、写文件权限位、密码 zip）。关键决策：D0 以官方仓库现状为准
> （issue 内旧基线认知如"os_exec M23 已有"不成立——官方从未有该 native）；D1 `os_capture` 与既有
> `os_spawn_capture`（M65，stdout+stderr 合并捕获）**并存**（os_spawn_capture 已是正式 API 零回归）；
> D2 `zip_unpack` 密码 **zipcrypto 与 WinZip AES-256 全实现**（不自限经典）。同名 native 均随
> `bootstrap/pxi`（解释）与编译模式同步可用（pxi 白名单 / ibuiltin dispatch / pxlint BUILTINS 三处同步）。

**新增/扩展 L0 native（C 写进 runtime）**：

- `unix_connect(path) → int fd`（Issue 1 / 06 T1）：socket(AF_UNIX, SOCK_STREAM) + connect(2) → fd，
  复用 M57 `read`/`write` 收发任意字节行协议（`http_unix` 只讲 HTTP 的裸连接补全）；失败 int -1 + `os_errno()`。
- `os_exec(cmd, args…)`（Issue 2）：execvp(2) **进程替换**，成功不返回（launcher 语义，PID 不变）；失败 px_error。
- `os_rename(old, new) → bool`（Issue 2）：rename(2) 原子改名/覆盖（免"写新→删旧"两步窗口）；失败 false + os_errno。
- `os_remove_all(path) → bool`（Issue 2）：递归删目录树/文件（符号链接 unlink）；**空串与 `/`、`//` 拒绝防删根**；
  失败 false + os_errno。
- `os_random_hex(n) → str`（Issue 2 / 05 G7）：/dev/urandom 读 n 字节 → 2n 小写 hex（n∈[1,1024]）；失败 null。
- `os_file_sha256(path) → str`（Issue 2）：文件内容 SHA-256 → 64 小写 hex（mbedtls）；失败 null。
- `os_capture(cmd, args…) → {rc:int, stdout:str, stderr:str}`（05 G1 / 06 T2）：子进程 **双管道**
  分离捕获 stdout/stderr（pipe×2 + fork/execvp + poll 双读净免死锁）；exec 失败 rc=127。
  **G6 which 用法示例**：`os_capture("command","-v","gcc")["rc"]==0` 即存在（不单独造 which 原语）。
- `os_popen(cmd, args…) → {stdin_fd:int, stdout_fd:int}`（05 G4 / 06 T2）：双向管道（pipe×2 + fork/execvp +
  setpgid 自成进程组 → 可由 os_kill group 组杀），对话式子进程 stdin 注入 + stdout 读回。
- `os_kill(pid, sig, group:bool)`（05 G5 / 06 T2）：group=true → `kill(-pid, sig)` 清整个进程组
  （卡死任务连 worker/sleep 子进程一起清）；两参旧调用 `os_kill(pid, sig)` 兼容。
- `write_file(path, content[, mode])` / `append_file(path, content[, mode])`（05 G3）：fopen 改
  `open(O_WRONLY|O_CREAT|O_TRUNC, mode)` + 显式 fchmod（防 umask 削 0600 类密钥权限）；
  不传 mode 保持原 0666 & umask 行为。
- `zip_unpack(path, out[, password])`（05 G2）：第三参可选密码；**zipcrypto 传统解密**（PKWARE CRC32 keys
  流）+ **WinZip AES-128/192/256**（local header extra 0x9901 探测 → PBKDF2-HMAC-SHA1 派生 +
  AES-CTR 解密 + HMAC-SHA1 auth code 校验，AE-1/AE-2）；非密码 zip 走原 miniz 路径零影响。

**验证（真实执行，examples/m66_proc/verify.sh ALL PASS）**：os_fs_test 16 PASS（Issue 2 交付断言）；
exec_demo os_exec 进程替换透传（PID 不变）；proc_test 14 PASS（write_file mode 0600 stat 验证 /
os_capture stdout·stderr 分离 / os_popen 双向回显 / os_kill group 组杀 + 两参兼容 / unix_connect 失败
-1+errno）；unix_test 本地 unix sock 行协议 daemon pong 回环；zipcrypto 密码 zip 解包 + **WinZip AES-256
（pyzipper 生成）解包** PASS；capability 双模式 253 PASS + diffcheck 全量 + m65_lsp/m65_mcp verify 零回归。

**stdlib 收编（qg-issue 03/04/06 T3，L1 纯 .px，随发布包分发，见 §10.3）**：`std.yaml`（YAML 子集解析）、
`std.pxml`（PXML 原生配置格式，规范 docs/PXML.md；加密能力 aes_gcm/base64/hex 依赖编译模式 native →
文件头注明主打编译模式，std.gfx 先例）、`std.lunar`（内嵌 1900-2100 农历数据表，公历/农历互转 +
ws-todo `lunar:M-D` 重复规则落点）。

### 8.21 多架构一等支持：GC 架构抽象 + 四档矩阵（M67，qg-issue 07）

> M67（docs/archive/M67_PLAN.md）落实 qg-issue 07 两阶段：阶段一 aarch64 交叉编译提升为一等支持
> （文档/CI/三用例）；阶段二 runtime GC 架构抽象层 + armv7/riscv64 扩展（CI 四档矩阵）。
> 关键决策：D1 armv7/riscv64 交叉库 **CI 现编 + actions/cache，不入库**控体积（aarch64 维持仓库预置）；
> D2 armv7 = **armhf**（linux-musleabihf，树莓派 2/3）；D3 GC 改动为**重构等价**（不做算法变更，
> x86_64 diffcheck/capability/gc_stress 全链回归 + 新架构 C 探针 + qemu 用例）；D4 两阶段一体入 M67。
> 实测修正（vs 07 原文）：apt `gcc-aarch64-linux-gnu` 是 glibc 交叉（缺交叉头文件 + 与预置 musl 库
> 混链 ABI 风险）→ 官方只背书 **musl.cc tarball / docker 两条路**；riscv64 musl 默认 static-pie 报
> "read-only segment has dynamic relocations" → pxc 对 riscv64 自动加 `-no-pie`。

**runtime/arch.h GC 架构抽象层（qg-issue 07 阶段二 #1）**：runtime.c 原 3 处 GC 架构 #if（gc_scan_stack /
gc_scan_registers / gc_scan_thread_stack）迁出为统一接口 `arch_read_sp()`（当前线程 SP，内联汇编跨
glibc/musl）+ `arch_scan_registers(uc, mark_cb, ctx)`（暂停线程 ucontext → 逐寄存器 word 回调）+ `arch_uc_sp(uc)`
（暂停线程 SP）；按架构分文件 `arch_x86_64.h` / `arch_aarch64.h`（原样迁出，**行为零变化**）+
新增 `arch_armv7.h`（armhf：arm_r0..arm_r12 + arm_sp，14 word 扫描）与 `arch_riscv64.h`
（mcontext `__gregs[32]` psABI 序，sp = `__gregs[2]`）——**GC 主逻辑不再见架构 #if**，以后加架构只新增
头文件 + arch.h 一行 include。

**多架构交叉编译通道（阶段一 + 阶段二 #2/#3）**：`px build --no-quic --cc <arch>-linux-musl-gcc
[--mbedtls-lib dir] [--sqlite-obj file] [--zlib-lib dir]` 支持 **x86_64 / aarch64 / armv7(armhf) /
riscv64** 四架构；aarch64 交叉库仓库预置（M57/M61），armv7/riscv64 由 `tools/cross_multiarch.sh
--arch <a> [--outdir dir]` 现编三件套（sqlite3.o + mbedtls + zlib，`cross_aarch64.sh` 保留为
--arch aarch64 兼容薄包装）；pxc zlib 自动探测扩三架构（`*aarch64*→lib-aarch64` 等）。

**验证（真实执行四档矩阵 examples/m67_multiarch/verify.sh ALL PASS）**：x86_64 native 全量
（hello/http/sqlite + **gc_stress** 并发 4 worker 深链 + stop-the-world 寄存器/栈扫描 + **gc_single**
3 万迭代单线程显式 gc）；aarch64/armv7/riscv64 qemu-user 各三用例（hello / HTTP qemu 起服宿主 curl
200 / SQLite CRUD）产物 `file` 断言（ARM aarch64 / ARM EABI5 / RISC-V）+ qemu 运行；armv7（14 regs）/
riscv64（32 regs）GC 架构头由 **C 层探针**（SIGUSR1 ucontext → arch_scan_registers/arch_uc_sp）qemu 实测
布局正确；x86_64 diffcheck --all + capability 双模式 253 PASS + m65/m66 verify 零回归（重构等价证明）。

**qemu-user 限制（实测记录，入文档）**：qemu-user 下并发 GC 的 stop-the-world 线程暂停信号协议 +
逐 word 栈扫描模拟开销极大（armv7 qemu 单次 GC ~15-25s）→ 并发 GC 压力只 x86_64 native 满量验证 +
新架构 arch 层 C 探针 + 真机（用户侧）；qemu 档跑三用例冒烟（架构可运行性）。

**GC 止血（issue28 批次，2026-09-07）**：① 服务模式 GC 延迟到**请求间安全点**（多线程越阈值置
`g_gc_pending`，fserve/px_pool worker 空闲经 `px_gc_poll` 回收；硬上限 阈值×4 强制内联兜底；
单线程 CLI/解释模式保持原内联零回归）；② sweep 免逐趟 sigprocmask + xfree 局部性 hint（单次 STW
~2-4× 缩短）；③ slab 空页归还 OS（sweep 后 munmap 完全空闲非头 slab）；④ 字符串拼接中间缓冲泄漏
修复（px_add/px_mul）；⑤ 全局符号表互斥锁 → 读写锁（读并发破 GIL）。环境变量：`PX_GC_INLINE=1`
强制还原 B1 前内联行为（对拍）；`PX_GC_DEBUG=1` 打印每轮 GC 摘要（含耗时）；GC 延迟只影响多线程
服务模式，语义/正确性不变（回收点后移，内存由硬上限保界）。

---

### 8.22 本地 HTTP 服务端内建 http_serve_unix（M82，Unix domain socket 服务端）

```
# M82 新增（qg-issue 15 GAP-SRV-1）：http_serve_unix(sock_path, handler)
# AF_UNIX socket 上的 HTTP 服务端——与 http_serve（TCP）同族、完全复用同一 HTTP
# 解析/路由/keep-alive 管道（http_conn_worker），仅监听面从 TCP 换成 Unix domain
# socket。服务于 ws-approve serve 等"本地 HTTP over unix socket"服务端场景
# （token-cache 等客户端 http_unix/unix_connect 已 M56/M66 落地，本内置补齐服务端半侧）。
def handler(req):
    return {"status": 200, "body": "{\"ok\":true}", "headers": {"Content-Type": "application/json"}}

spawn http_serve_unix("/tmp/approve.sock", handler)   # 编译模式运行（同 http_serve）
```

- **签名**：`http_serve_unix(sock_path: str, handler: func) -> 阻塞常驻（不可达返回）`。
  `sock_path` 为文件系统路径（长度 < sun_path 上限 107）；`handler` 同 http_serve 契约：
  入参 `req` dict（method/path/query/headers/body/form/files/remote…），返回
  str（200 text/plain）/ dict{status,body,headers} / int（状态码）/ file 流式响应。
- **与 http_serve 差异点**（服务端专用语义）：
  - 启动**自动清理残留 sock 文件**（上次异常退出遗留 → unlink 后 bind，避免 EADDRINUSE）；
  - bind 后 sock 文件 **chmod 0600**（审批/令牌等本地敏感数据，仅 owner 可读写）；
  - accept 循环**错误容忍**（EINTR 重试；EMFILE/ENFILE 等短暂让出避免忙循环）。
- **连接语义**（M88 起池化 + 事件驱动）：http_serve/http_serve_unix/sse_serve accept 不再**每连接 `px_spawn`**，
  统一投递**函数式 serve 常驻连接池**（accept → (fd,kind) 环形队列，常驻 worker 调 http_conn_worker/
  sse_conn_worker，连接处理语义不变；队满阻塞背压 → 服务进程永不因连接数/spawn 槽满 exit）。
  池容量 env `PX_SERVE_WORKERS`（默认 256，夹取 [8,4095]）。支持 keep-alive、HTTP/1.1 解析、
  multipart/urlencoded form、静态文件流式响应。
- **空闲连接事件驱动**（M88-B，Linux epoll 一等）：连接上下文表 `ConnCtx`（fd 索引，容量 env
  `PX_MAX_CONNS` 默认 16384 夹取 [1024,131072]）+ FREE/ACTIVE/IDLE 状态机（单持有者原则）。
  - http keep-alive：worker 处理完一个**请求突发**即把连接交还 IDLE（事件循环 epoll 照看可读/
    断开/超时），不再阻塞占 worker 至 15s 空闲超时 → **空闲连接不占线程**，进程 OS 线程数 ≈
    池容量 + 常数，与连接数解耦（压测：池 8 挂 1 万 idle keep-alive 线程恒 10）；
  - SSE 长连接：handler 返回后明文连接同样交还 IDLE（事件循环 detect 断开/`sse_close`/写失败统一
    清理；**SSE 空闲不超时**）；服务端 SSE 注册表容量 env `PX_MAX_SSE_CONNS`（默认 4096 夹取
    [64,65536]）。仅 TLS SSE 长连接仍走原阻塞保持路径（文档注明）；
  - 15s keep-alive 空闲超时语义保留（由事件循环 tick 对齐原 SO_RCVTIMEO）。
- **remote 字段**：AF_UNIX 连接无 IP → `req["remote"]` = `"unix"`（TCP http_serve 保持 `ip:port`；
  worker 的 getpeername 已按 sockaddr_storage 判族兼容，M82 顺带加固）。
- **约束**：http_serve_unix 与 http_serve 同为**编译模式 native**（内部常驻连接线程池；
  pxi Mini 子集无 spawn → 用 `px build`）。进程内 handler 槽位与 http_serve 共用
  `__http_handler`（同一进程一般只跑一个 serve 回调，勿与 http_serve 同进程异 handler 并用）。
- **背景与验证**：M82 由 qg-issue 15（ws-approve .px 化 GAP-SRV-1）立项——ws-approve 主客户端
  token-cache 是 fail-closed 直连 unix socket HTTP（1s 超时×3 重试），此前 PuXian 只有
  unix socket HTTP **客户端**（http_unix/unix_connect，M56/M66）无**服务端**，serve 接口无法
  .px 原样替代。示例 `examples/m82_http_serve_unix/`（curl --unix-socket 冒烟 + 进程内
  http_unix 自检 + sock 0600/残留清理/断连容忍 + TCP 同 handler 双跑）verify 全绿。

---

### 8.23 服务进程/环境原语补全（M115，ws-center / ws-ddns PuXian 化实测）

> M115（docs/archive/M115_PLAN.md）来自 **ws-center**（2717 行 Go · 中心管理服务）与 **ws-ddns**（1141 行 Go ·
> DNS 授权签名系统）两个真实模块的 PuXian 化开发：把 Go 服务端每次都要用、而 PuXian 缺的原语
> 当场补齐（**不许绕过** —— 绕过等于把"语言缺什么"这件事藏起来）。四条缺口均**无现成代偿**：
> ① `os.Setenv` 无对应原语（配置只读不写 ⇒ 子进程继承不到）② daemonize 三件套
> （`os.Executable` + `Setsid` + stdio 重定向）只能靠 `/bin/sh -c` 拼串（shell 依赖 + 拿不到真实 pid）
> ③ TTY 判定无处可查（`tty_config` 是**设置**语义，不能当查询）④ 缺"当前 Unix 秒"
> （`now()` 返回**本地时间字符串**，`time_format(now(), …)` 直接类型报错）。

**新增 native（C 写进 runtime；pxi 白名单 / ibuiltin dispatch / pxlint 名册三处同步）**：

- `env_set(name, value) → bool`：`setenv(…, 1)`。写进程环境，**`os_spawn` 子进程可继承**；
  name 为空或含 `=` → 参数错误（px_error）；底层失败 → false。
- `env_unset(name) → bool`：`unsetenv`（同上校验）。
- `os_self_path() → str | null`：当前可执行文件绝对路径（Linux `/proc/self/exe`）。
  守护化重新 exec 自身、自升级替换自身必需 —— 此前语言层拿不到"我是谁"。
- `isatty(fd) → bool`：`isatty(3)`。管道 / 重定向 / 后台 → false（交互式提示仅在终端弹出）。
- `now_sec() → int`：Unix 秒（UTC 基准，与 `time_format` / `time_parse` / `tz_offset` 同一时间轴）。

**扩展 native：`os_spawn(cmd, args[, opts])`**

- 第 3 参兼容旧语义（`bool`/`int` = `group`，零回归），**新增 dict 形式**：
  `{group: bool, setsid: bool, stdout: str, stderr: str, stdin: str|bool, cwd: str, env: dict}`。
- 子进程侧顺序：`setsid` → `setpgid` → `chdir` → stdio 重定向 → `execvpe`；
  `stdin: false` 等价 `/dev/null`（守护化必需：不占终端、`read` 立即 EOF）。
- **`env` 在 fork 之前**备成 `char** envp`（父侧分配）；fork 之后子进程只做 async-signal-safe 调用
  —— 不在 fork 后调 `setenv`（会摸 malloc 锁，多线程下可能死锁）。`execvpe` 保留 `PATH` 查找。
- `opts.env` **只作用于子进程**，不污染父进程环境；父侧沿用既有 `setpgid(pid, pid)` 同调约定。
- 收益：`os_spawn("/path/self", ["--serve"], {setsid: true, stdout: "/var/log/x.log",
  stdin: false, env: {"MODE": "daemon"}})` —— 守护化不再需要 shell 中转，且拿到**真实守护进程 pid**
  （pidfile / `--stop` 精确停机语义成立）。

**验证**：示例 `examples/m115_proc_env.px`（编译/解释双模式，9 组断言含"setsid 后 `ps -o sid= -p PID`
== PID"、"子进程继承 env_set"、"opts.env 不污染父进程"）+ 负控脚本 `examples/m115_proc_env.sh`；
名册门 / native 表漂移门 / 自举证明 / 引擎一致性门全绿。

---

## 9. 双模式执行

### 9.1 脚本模式
- `px run file.px [args...]`
- 解释执行（AST tree-walking / 字节码 VM，M2 定）
- 类型宽松：省略标注按 any 动态执行
- 用途：开发迭代、测试、工具脚本

### 9.2 编译模式
- `px build file.px -o out`
- 流水线：源码 → AST → 类型检查/推断 → C 代码生成 → `gcc -static` → 二进制
- 类型严格：全部静态确定
- 产物：静态链接、零运行时依赖、可复制部署

### 9.3 一致性保证
- 同一 AST 语义，两模式行为一致
- 差异仅限性能与静态检查时机：
  - 脚本模式：any 类型运行时检查（慢但行为相同）
  - 编译模式：编译期检查 + 推断（快，等价运行时检查前置）
- 测试套件必须在双模式下跑同一用例

> **M68 native 可达性根治（2026-09，docs/archive/M68_PLAN.md）**：解释器（pxi）对 runtime 内嵌
> native 的可达性与编译产物**完全一致，零 `extern def` 裸脚本即可调全部内置**。机制：
> C 侧 `ffi_call` 双表查找（① ffi 注册表 = extern def C 库 → ② 全局 PX_NATIVE 表 =
> `px_set_global` 注册的全部 runtime 内置，编译产物裸名调用同源），两表未命中返回可辨
> Err（`ffi_call: 未注册函数: <name>`，不杀进程）；pxi `i_eval_call` 用户作用域/注册
> builtin 均未命中时自动回退 `ffi_call(cname, args)`，宿主哨兵 Err（真拼错名）转
> R1001，业务返回值/Err 原样透传。差异表见 docs/archive/pxi_native_diff.md（281 runtime native
> vs 原 pxi 129 名白名单 → 差集 155 全量对齐，含 sqlite/aes/rsa/xml/zip/tcp/udp/ws/sse/
> cron/session/bus/http_serve/os_pid/now_ms 及 quic/h3 族）。

### 9.4 入口
```python
def main(args: list[str]) -> int:
    ...
    return 0
```
- `main` 可省略参数；返回 int 作为进程退出码（省略返回 0）

---

## 10. 标准库约定

> **HTTP 服务端的能力与口径（M180）**：`px_serve` / `http_serve` 的**生产协议 = HTTP/1.1**；
> **HTTP/2 不做**（长期）——`Upgrade: h2c` 会被**忽略并按 HTTP/1.1 正常服务**，
> `PRI * HTTP/2.0` 前导会被 **505 + 说明**拒绝（返一个与站点无关的演示页属"静默错值"，已删）；
> h2 的演示帧层仅在 `opts{"h2_demo": true}` 下可用（默认关，非生产）。
> **HTTP/3** 走 `opts{"http3": true}`（或 `{port,cert,key}`），与 HTTP/1.1 **同一条 handler 管道**
> （vhost/限流/日志/静态/`.px`），并自动下发 `Alt-Svc`；**QUIC 预置静态库仅 x86_64**
> ⇒ 非 x86_64 构建自动 `--no-quic`，此时若要求 H3 会**响亮报错**（不会静默不服务）。
> `PX_BUILD_FEATURES=1 px build …` 会在 stderr 打一行能力（`quic=on|off`；**默认静默** ——
> 成功路径不加噪声，见 engine_parity 的「正例 stderr 必须为空」判据）。口径全文见
> [`HTTP2_DECISION.md`](HTTP2_DECISION.md)。

### 10.1 命名
- 全小写下划线 `snake_case`
- 缩写不转大写：`std.io`、`std.net.http`
- 常量 `UPPER_SNAKE_CASE`

### 10.2 内置函数（builtin）
```python
print(*args)          # 输出到 stdout（空格分隔，自动换行）
len(x)                # 长度
range(n) / range(a, b, step)
type(x)               # 类型名
str(x) int(x) float(x) bool(x)   # 显式转换
input(prompt)         # 读一行（可选）
assert(cond, msg)     # 断言，失败 panic
panic(msg)            # 致命错误，退出码 1
```

> **M59 数学/随机内置（2026-09，C libm，docs/archive/M59_PLAN.md）**：`sin(x)`/`cos(x)`/`tan(x)`
> （弧度）、`atan2(y,x)`（**先 y 后 x**）→ float；`floor(x)`/`ceil(x)`/`round(x)`
> （C99 .5 远离零，**返回 float**，需整数用 `int()`）→ float；`log(x)`（自然对数 ln）/
> `log10(x)`/`exp(x)`；`random()` → float∈[0,1)、`random_int(n)` → int∈[0,n)（n>0）、
> `random_seed(s)`（splitmix64 确定性，同 seed 同序列）；常量 `pi`/`e`（全精度 float）。
> 错误语义：参数个数/类型错误 → 终止（编程契约，同 abs/sqrt）；**域错误透传 C 不终止**
> （log(-1)→NaN、log(0)→-inf、exp(1000)→+inf）。返回的 float 一律按 IEEE754 全精度参与
> 运算；打印走**最短 roundtrip 全精度**（M63-L9：十进制指数∈[-4,15) 定点舒适区内
> `%.*f` 定点、区外 `%.*e` 科学，逐位 + strtod 回读取最短 roundtrip——0.1+0.2→
> "0.30000000000000004"、1/3→
> "0.3333333333333333"、1e15→"1e+15"、250.0→"250.0"；替代早期 `%g` 6 位截断）；
> **M62-L1（2026-09）起整值浮点打印补 `.0` 后缀**、M63-L9 起小数全精度
> （编译/解释双模式同根 fmt_num，见 MINI_SUBSET §十三.7/§十三.8）。

> **M216（2026-09-26 · 第 95 轮 · 缺陷 308）浮点→int 转换的规范口径**（权威实现 = runtime 的 `px_f2i`）：
> - `int(f)`（`f` 为 float）：**非有限（NaN / ±Inf）或落在 `[INT64_MIN, 2^63)` 之外 ⇒ `R1003` 响亮**；
>   区间内 ⇒ **向零截断**。
> - ⚠️ 上界是 `2^63` 而非 `2^63-1` —— `9223372036854775807.0` 在 double 里**本身就是** `2^63`
>   （该整数不可表示）⇒ `int(float(INT64_MAX))` **报错**（那个 double 不等于该整数）。
> - 良定义端点：`int(-9223372036854775808.0)` → `INT64_MIN` · `int(9223372036854774784.0)` → `2^63−1024`。
> - 浮点 `//` 的结果**同样**受此约束（`1e30 // 1.0` ⇒ `R1003`）。
> - **切片界（含 `step`）必须是 `int`**：非 int ⇒ `R1002: 切片索引必须是整数，实际是 <t>`
>   （与索引位同口径）；`bytes_slice` 的界同理。
> - 依据：C 的 `(int64_t)f` 在越界时是 **C11 6.3.1.4p1 的未定义行为** —— x86_64 `cvttsd2si`
>   给 `INT64_MIN`、aarch64 `fcvtzs` **饱和**，同一份源码两个架构结果不同（且静默）。
>   这是「转换」面，**不**走整数回绕（回绕是算术面 M215 的选择）。

### 10.3 核心模块（v0.1 范围）
| 模块 | 内容 |
|------|------|
| `std.io` | print、read_file、write_file、read_stdin |
| `std.fs` | 文件系统：list、mkdir、remove、exists |
| `std.net` | http client/server、tcp（基础） |
| `std.json` | parse / stringify |
| `std.time` | now、sleep、duration |
| `std.string` | split、join、trim、upper、lower、contains、replace |
| `std.math` | abs、sqrt、min、max、pow（M59 起另有全局数学内置：sin/cos/tan/atan2、floor/ceil/round、log/log10/exp、random 族、pi/e，见 §10.2 注） |
| `std.collections` | list/map 扩展操作 |
| `std.edge` | 边缘设备（M60）：GPIO V2 line 控制/边沿、I2C 寄存器读写、串口 raw（serial_open）、PWM sysfs —— 见 §8.18 |
| `std.gfx` | 纯语言 2D 画布（M61）：line/rect/circle/fill_*/blit/text（5x7 字形）+ 精灵 —— 见 §8.19 |
| `std.png` | 纯语言 PNG 编码器（M61）：8bit RGB stored 无压缩，落盘可见图 —— 见 §8.19 |
| `std.os` | env、args、exit |
| `std.process` | run 子进程（捕获输出） |
| `std.yaml` | YAML 子集解析（M66 收编，qg-issue 03）：`yaml_parse` —— 见 §8.20 |
| `std.pxml` | PXML 原生配置格式（M66 收编，qg-issue 04）：解析 + ENC 加密还原（主打编译模式），规范 docs/PXML.md —— 见 §8.20 |
| `std.lunar` | 农历（M66 收编，qg-issue 06 T3）：1900-2100 公历/农历互转 + 闰月 + `lunar:M-D` 落点 —— 见 §8.20 |

### 10.4 错误分类
- 可能失败的函数返回 `Result[T, E]`，E 为 `str` 或标准错误类型
- 错误消息格式：`模块名: 描述`（如 `io: file not found: /x`）
- 标准错误带错误码：`E_IO_NOT_FOUND`、`E_JSON_PARSE` 等

---

## 11. 错误码体系

### 11.1 编译错误
| 区间 | 类别 |
|------|------|
| E1xxx | 词法错误 |
| E2xxx | 语法错误 |
| E3xxx | 类型错误 |
| E4xxx | 语义错误 |

常用错误码：
```
E1001 无法识别的字符
E1002 字符串未闭合
E1003 tab 混用缩进
E2001 语法错误
E2002 缩进错误
E3001 类型不匹配
E3002 对不可变变量赋值
E3003 null 赋给非可空类型
E3004 函数缺少 return
E3005 未定义的名字
E3006 match 未穷尽
E3007 泛型约束不满足    # 【保留码 · M510】当前不做编译期约束检查；不满足时运行期报 R1007（见 §3.6）
E4001 重复定义
E4002 不可达代码
E4003 ? 用于非 Result/Option 函数
E4004 import 模块顶层非声明语句被跳过（M466；PX_STRICT_MODULE=1 时致命）
E4005 模块 main 不导出（M466；同上）
E4006 顶层 return：return 只能在函数体内使用（M523 · D1067）
E4007 循环外 break/continue：只能在 for/while 循环体内使用（M523 · D1068）
E4008 选择性导入列出了模块里不存在的名字（M523 · D1066；默认告警，PX_STRICT_MODULE=1 时致命）
```

### 11.2 运行时错误（R1xxx）

> **口径**（M116 起贯通，M163–M167 收口）：同一种错误在**三轨**（解释 / VM / C）**同码同文**；
> 拿不准时**响亮报错**，绝不静默给错值（例：字典缺键 `R1008`、字典非字符串键 `R1002`）。
> 渲染格式：解释轨 `错误 [R1002] 行:列: msg`；编译轨 `运行时错误 [函数 行N]: R1002: msg`（带 `.px` 源行号）。

```
R1001 未定义名字        # 未定义变量 / 未注册的 native（含 --no-xxx 裁剪后不可达的模块）
R1002 值与形状不符      # 参数个数或类型不符 / 字典键非字符串 / 解包形状不符 /
                        #   该类型不支持此操作（索引 / 方法 / 内置调用）
R1003 越界与长度        # 索引越界 / 迭代期间被迭代容器长度变化（进入循环时长度快照，§17.2）
R1004 不可调用          # 值不可调用 / 枚举类型直接调用（须 X.Variant）/ unwrap 失败（Err）
R1005 调用形状错误      # **方法**调用的实参个数不符 / 字段过多 / 缺形参 / 非法控制流
                        #   （函数·内置的实参个数不符归 R1002；分码规则见 ERROR_CODES.md §2.3）
R1006 数值域错误        # 除零 / range step 为 0
R1007 类型无此成员      # 类型没有该字段或方法
R1008 缺键 / 缺字段     # 字典缺键、结构体缺字段（M116 起三轨统一，不再静默返回 null）
R1011 通道已关闭        # 向已关闭通道发送 / 从已关闭且为空的通道接收

R2001 panic 调用 / assert 失败（M191 起：`assert(false)` ⇒ `R2001: 断言失败`）
R2002 协程崩溃（未捕获错误）
R2003 栈溢出（M523 起：解释轨调用深度超 30000 帧 / VM 轨超 200000 帧；M528 起 C 轨亦有栈深守卫）
```

> **R2xxx 不可被 `try/catch` 捕获**（M523 · D1081，对齐 ERROR_CODES.md §2.2）：三轨一致。
> 协程（`spawn`）内的 R2 默认识别为隔离（该协程终止，宿主继续，退出码 1；`PX_SPAWN_ISOLATE=0` 关闭）。

> R1002 / R1003 / R1008 是三条**最常被踩**的码：语义边界见 §17（语义一致性收口）与
> [`DICT_STRICT_MIGRATION.md`](DICT_STRICT_MIGRATION.md)。
> **实现与表的对齐（M179）**：本表此前有几格"写着但发不出来" —— 整数除零/取模除零两侧都
> **不带码**（应为 `R1006`）、算术族的类型错在编译轨**没有码**（解释轨有 `R1002`）、
> VM 轨的索引越界**连码都没有**。M179 按本表收口，并由 `examples/m179_arith_diag/` 逐格判红
> （20 个错误用例 × 三轨）。运算族的完整真值表见 §17.13。
> （R1009 / R1010 未分配；R2001–R2003 为进程级致命错误。）
>
> **M191（第 69 轮）：诊断面「三族口径 + 码的单一真相」** —— 本条目的权威版是
> [`ERROR_CODES.md`](ERROR_CODES.md)（判据：**用户改自己的代码就能避免 ⇒ 语言层，必须带 R 码；
> 只有换环境/文件/网络才能避免 ⇒ 库·环境族，带域前缀、不带码**）。
> 本轮落地：① §11.2 表里「个数」一格的自相矛盾按 ERROR_CODES §2.3 定档
> （**方法**调用 ⇒ `R1005`，**函数/内置**调用 ⇒ `R1002`，两侧同批对齐）；
> ② `assert` 失败在解释轨曾被错标 `R1003`（越界）⇒ 两侧统一 `R2001`；`panic(msg)` 补码
> `R2001: msg`；③ native 侧 **42 处语言层错误补齐 R 码**（`切片步长 0`⇒R1006、`此类型不支持切片`
> ⇒R1002、`范围/负间隔`⇒R1006、`env_set name`/`json_path 非法路径`/`目标不是通道`⇒R1002 …），
> 并把 3 处「个数+类型」混写守卫拆开；
> ④ 域前缀族登记为**闭集**（`io:/fs:/net:/json:/regex:/te…/资源上限/沙箱` 等 7 族），
> 由 `examples/m191_error_codes/` 的静态判据强制「新增无码站点必须补码或显式登记域名」。
> ⑤ 已知差异如实登记：解释轨里由 **native `px_error`** 抛出的错误拿不到用户行
> （`px_error` 不可捕获、进程直接终止 ⇒ 渲染的是解释器自身的函数/行）—— 要按用户行定位请用编译轨。

### 11.3 错误输出格式（对标 Rust，AI 可消化）
```
error[E3001]: type mismatch: expected int, got str
  --> src/main.px:12:5
   |
12 | let x: int = "abc"
   |               ^^^^^ expected int
   = help: use int("abc") to convert, or change annotation to str
```
每条错误必带：错误码、消息、位置（文件:行:列）、帮助建议。

---

## 12. AI 工具链接口

| 工具 | 命令 | 说明 |
|------|------|------|
| 格式化 | `px fmt` | 确定性格式化（同输入必同输出） |
| 静态检查 | `px lint` | 含"AI 代码"风格检查（禁二义性构造等） |
| 测试 | `px test` | 运行 `@test` 标注的函数 |
| 文档 | `px doc` | 从 `##` 注释生成文档 |
| 基准 | `px bench` | 基准测试，输出对比 |
| AST 输出 | `px ast file.px` | JSON 输出 AST，供 AI 工具分析/重构 |
| LSP | `px lsp` | 诊断/补全/跳转/悬停，编辑器与 agent 集成 |
| 可复现构建 | `px build --locked` | 锁定构建参数，产物带版本哈希 |

**实现状态（M64/M65 工具链全自举）**：上表 `fmt`（M64a）/`lint`（M64b）/`test`/`doc`/
`bench`（M64c）/`lsp`（M65-S2/S3）/`mcp`（M65-S4）均已由 PuXian 自举实现
（`.px` 源码 → `bootstrap/px*` → `tools/px` 子命令：`px fmt / lint / doc / test /
bench / lsp / mcp`）；`ast` 已有 `astdump.px`（JSON/Debug AST），`pkg` 已有
`pxpkg`（M45）。**spec §12 表内 8 工具全部自举完成**。Rust 版全套留档
`archive/rust-compiler/`（只读）。

### 12.1 面向 AI agent 的协议
- 优先支持 **MCP**（Model Context Protocol），AI agent 可直接调用 `px` 工具链
- **已实现（M65-S4）**：`px mcp` —— MCP 2024-11-05 stdio transport，tools/list
  暴露 8 工具（run/fmt/lint/test/bench/doc/ast/version，带 inputSchema），
  tools/call 子进程执行（崩溃隔离不污染协议通道）。
- 错误信息机器可读（JSON 模式 `px build --json` / `px lint --json`），AI 可直接解析修复

---

## 13. 明确不做（砍掉清单）

| # | 功能 | 理由 |
|---|------|------|
| 1 | 宏系统 / 元编程 | AI 本身是代码生成器，语言内再套生成器无意义且幻觉率高 |
| 2 | 包管理器 / 第三方依赖树 | 标准库全内置 + 单二进制零依赖，pip/npm 依赖地狱消失 |
| 3 | 借用检查 / 手动内存管理 | AI 在 borrow checker 上循环是最大效率杀手，GC 默认 |
| 4 | 手动线程 / 锁原语 | channel 优先，线程抽象对 AI 负担重 |
| 5 | 交互式断点调试器（gdb 式） | AI 需要结构化错误 + trace + 修复建议，不需要单步 |
| 6 | 类继承体系 | 继承层次是 AI 难推理的 spaghetti，trait + 组合替代 |
| 7 | 异常 try/catch/throw | ~~与 Result 双轨制让 AI 困惑，只留 Result + ?~~ → **M392 推翻**：try/catch 已实现（edition 2026），throw 仍不做；理由：跨层错误收敛缺少非 Result 表达，AI 写 px 时反复绕路。Result + `?` 仍是主推通道 |
| 8 | 三元表达式 a if b else c | 二义性，用 if 表达式 / match |
| 9 | 隐式类型转换 | AI 易写错，显式转换 |
| 10 | 运算符重载 | 魔法行为不可预测，v0.1 不做（后续 trait 化可选） |
| 11 | 复杂正则表达式 | 简单字符串方法 + glob 足够，std.regex v0.2 可选 |
| 12 | 属性 / 魔法方法（__xxx__） | 隐式行为违背"显式优于隐式" |
| 13 | 动态 monkey-patching | 破坏确定性 |
| 14 | 多范式自由混用 | 单一范式，禁止花式混搭 |
| 15 | CGO/FFI | ✅ **M42 已实现**（`import "c/xxx"` + `extern def` + FFI 注册表，双模式一致） |
| 16 | 构建脚本（Makefile/CMake） | `px build` 一条命令，无需构建系统 |
| 17 | set 类型 | v0.1 用 list/map 组合（可后续加） |
| 18 | 联合类型 / 函数重载 | enum / 泛型替代 |

**设计原则一句话**：
> 传统语言优化"人类写代码的体验"，普贤优化"AI 生成准确率 + 人类审阅可读性 + 部署确定性"。

---

## 14. 版本化与演进（edition）

- 语法演进走 edition：`px 2026`、`px 2028`……
- 源码首行可声明：`# px 2026`
- 默认 edition = 当前 px 工具链最新稳定版
- 新语法特性只进新 edition；旧 edition 语法永久兼容
- 标准库 API 只做向后兼容增强，不 breaking

---

## 15. 语法与 Python 的兼容边界

### 15.1 兼容（AI 直接照 Python 写）
缩进、注释、字符串、列表/字典/元组字面量、`for/while/if/elif/else`、`def`、默认参数、列表推导、切片、`break/continue`、`and/or/not`、`//`、`**`。（**关键字参数 ✗** —— 函数/方法调用不接受 Python 风格 `f(a=1)`：`E2001`；`f(a: 1)` 命名参数仅支持结构体构造 `T(x: 1)`（§3.7）——见 D1099。）

### 15.2 扩展（PX 独有，AI 需提示后使用）
类型标注、`struct/enum/trait/impl`、`match/case`、协程 `spawn/chan/select`、管道 `|>`、可选链 `?.`、空合并 `??`、错误传播 `?`、可空类型 `T?`、`let/let mut`。

### 15.3 不兼容（AI 需避免）
`class`/继承、异常 `try/except/raise`、装饰器、`lambda`（用 `fn`）、动态添加属性、`set` 字面量、`import` 副作用执行。

**Python 能跑、PX 会响亮报错的写法（严格性差异，详见 §17）**：

- **字典键必须字符串**：`{1: "a"}` / 推导式非字符串键 ⇒ `R1002`；`d[0]`（非字符串键读）⇒ `R1002` —— 要键序请用 `d.keys()`；
- **迭代期间不得修改被迭代容器**：`for x in xs: xs.append(9)` ⇒ `R1003`（Python 对 list 静默跳过、对 dict 抛 RuntimeError）；
- **解包形状必须匹配**：`for a, b in xs` 要求每个元素是长度恰为 2 的 list/tuple ⇒ 否则 `R1002`（Python 对多余元素静默忽略）；
- **`sorted` 按值比较且稳定**（不是把元素渲染成字符串再比）；
- **求值顺序固定为词法左→右**（含函数实参），不随宿主编译器（C 标准未定义求值顺序）。

### 15.4 目标
> 提示"用普贤语言写代码，它像 Python 但类型更严格"时，AI 一次生成通过率 > 90%。

---

## 16. 示例程序

### 16.1 Hello World
```python
def main():
    print("Hello, 普贤!")
```

### 16.2 斐波那契
```python
def fib(n: int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

def main(args: list[str]) -> int:
    n = int(args[0]) if len(args) > 0 else 10
    for i in range(n):
        print(i, fib(i))
    return 0
```

### 16.3 结构体 + match
> ✅ **本示例已按实测修正（M373，2026-11-03）**：`Circle(radius: float)` 语法（M367-S1）
> + 载荷构造/解构（M372/S3）+ 复合载荷（M373）都已落地，
> 门 = `examples/m372_data_enum` 与 `examples/m373_data_enum_nested`。
>
> ⚠️ **旧示例写的是 `case Circle(radius: r):`（模式内**命名**绑定）—— M374 起已支持**，
> 但必须写出类型名：`case Shape.Circle(radius: r):`。裸 `case Circle(radius: r):` 会报
> `R2001 具名解构需要写出枚举类型名`（字段表按 `类型.变体` 索引）。构造侧与解构侧现在都支持命名，
> 两侧共用 `argmap_fields` 同一份装配与报文（见 §3.8）。
> 另注 §3.8 末尾两条限制：类型标注不参与校验 · list/dict 字面量不能作模式。
>
> ⚠️ **另有一条独立限制（M362 实测，2026-10-30）**：即使把 data enum 换成 `struct`，
> 下面的 `case ...: return ...` 写法**仍然不可编译** —— 报
> `E2001: 期望 换行，实际得到 return`。`case` 体**不能与 `case` 同行**（必须换行并缩进，
> 体本身是表达式）。
> ✅ **M365 更正**：`Point(kind: 1, ...)` 这种**命名参数构造已实现**（M362 时确实报
> `E2001: 期望 ')'`，现按 §3.7 的语义工作；三轨一致，门 = examples/m365_named_args）。
> 正确写法（M362 双轨实测：解释 `6.0` / 编译 `6.0`，逐字节一致）：
> ```python
> struct Point:
>     kind: int
>     w: float
>     h: float
>
> def area(s: Point) -> float:
>     return match s.kind:
>         case 1:
>             s.w * s.h
>         case _:
>             0.0
>
> def main():
>     let p = Point(1, 2.0, 3.0)
>     print(str(area(p)))
> ```

```python
enum Shape:
    Circle(radius: float)
    Rect(w: float, h: float)

def area(s: Shape) -> float:
    match s:
        case Shape.Circle(r):            # 位置绑定（M407 复核：**命名绑定同样已实现**，见 §3.8）
            return 3.14159 * r * r
        case Shape.Rect(w, h):
            return w * h
        case _:
            return 0.0

def main():
    let shapes = [Shape.Circle(1.0), Shape.Rect(2.0, 3.0)]
    for s in shapes:
        print(area(s))                   # 3.14159 / 6.0（三轨逐字节一致）
```

### 16.4 并发（协程 + channel）
```python
def worker(id: int, ch: chan[int]):
    ch.send(id * 100)

def main():
    ch = chan[int](4)
    for i in range(4):
        spawn worker(i, ch)
    total = 0
    for i in range(4):
        total += ch.recv()
    print("total:", total)    # 600
```

### 16.5 Result + ? 错误传播
```python
import std.fs

def read_config(path: str) -> Result[str]:
    return std.fs.read_file(path)

def main() -> Result[int]:
    content = read_config("/etc/px.conf")?
    print(content)
    return Ok(0)
```

---

## 17. 语义一致性收口（三轨同一真相）

> **背景**：PuXian 有三条执行轨 —— **解释轨**（`px run`，树遍历）· **VM 字节码轨**（`px build` 默认）·
> **C 文本轨**（`px build --c`）。**同一份源码在三轨上必须行为一致**，不一致按 bug 处理。
> 但有一类缺口不是「实现没对齐」，而是**语义真空**：C 标准不规定实参求值顺序、Python 的 list 迭代
> 允许静默跳过、各家对「迭代期间改容器」处理不同……**只要规范不写死，三轨必然分叉**。
> 本章把这类角落逐条收成**一条真相**（M159–M169）。总原则：**响亮优于静默** —— 宁可报错，不给静默错值。

### 17.1 求值顺序 = 词法左→右（M165）

- 表达式、函数/方法实参、运算符两侧、容器字面量元素、索引赋值与字段赋值的「目标 → 键 → 右值」，
  一律按**源码词法顺序左→右**求值（与 Go 规范同向；C 标准未定义，因此 C 轨显式序列化求值）。
- **短路运算保持短路**：`and` / `or` / `??` 的右操作数**不会**被提前求值。
  （⚠️ 本行 M220 更正：此前还列了 `?:` —— **`?:` 不是本语言的运算符**，见 §4「❌ 三元表达式」。）

```python
def tag(log, t):
    log.append(t)
    return 0

def main():
    let log = []
    let n = tag(log, "A") + tag(log, "B")
    print(log)          # [A, B]（不是 [B, A]）
```

### 17.2 迭代期间修改被迭代容器 ⇒ `R1003`（M166）

- 进入 `for … in xs` / 推导式时对容器**取一次长度快照**；迭代期间容器长度发生任何变化（增或减）⇒
  `R1003 迭代期间被迭代容器长度变化: <n0> → <n1>`，**三轨一致**。
- 需要边遍历边收集 ⇒ 遍历**副本**，或先收集再改。
- `dict` 迭代产出**键**（插入序）；`[k, v]` 对请用 `d.items()`（§17.3）。

```python
def main():
    let xs = [1, 2, 3]
    for x in xs:
        xs.append(9)     # R1003 迭代期间被迭代容器长度变化: 3 → 4
        print(x)
```

### 17.3 解包：`for a, b in xs` 与 `dict.items()`（M167）

- 语句形式与推导式**同一入口**：变量数 N ≥ 2 ⇒ 逐元素解包；要求元素是 **list/tuple 且长度恰为 N**。
  否则 `R1002 解包需要 list/tuple，实际是 <t>` 或 `R1002 解包需要 N 个元素，实际是 M`。
- `dict.items()` → `[[k, v], …]`（插入序快照），等价 Go 的 `for k, v := range m`。
- **直接迭代 dict 只产键** ⇒ `for k, v in d` **响亮报错** `R1002`（指引改用 `.items()`，不静默给错值）。

```python
def main():
    for k, v in [["a", 1], ["b", 2]]:
        print(k, v)
    let d = {"x": 1, "y": 2}
    for k, v in d.items():
        print(k, v)
```

### 17.4 字典键必须是字符串：构造位置 ⇒ `R1002`（M163）

- **构造位置**（字面量 `{k: v}`、推导式 `{k: v for …}`）出现非字符串键 ⇒
  `R1002 字典键必须是字符串，实际是 <t>`。修复前 VM/C 轨**静默丢弃**该项（混合键时只丢那一项，最难排查）。
- **索引位置**：`d["k"]` 读、`d["k"] = v` 写（键为字符串时均可用）；`d[i]`（非字符串）⇒
  `R1002 字典索引键必须是字符串`。要「第 i 个键」请用 `d.keys()[i]`（`for k in d` 走独立迭代入口，不受影响）。
- **方法族**：`d.set/d.get/d.has(k, …)` 的键非字符串 ⇒ `R1002 方法 <m> 参数 1 需要 string`。

```python
def main():
    print({1: 11, 2: 22})        # R1002 字典键必须是字符串，实际是 int
    let d = {"a": 1}
    print(d[0])                  # R1002 字典索引键必须是字符串
    d["b"] = 2                   # OK
```

### 17.5 `sorted` = 值比较 + 稳定排序（M162）

- 比较依据是**值**（数值按大小、字符串按字典序、list 逐元素、其余类型按定义好的比较三态），
  **不是**先渲染成字符串再比（修复前解释轨 `sorted([10, 9, 2])` = `[10, 2, 9]`）。
- 排序**稳定**：比较器判相等的元素保持原相对顺序。同一比较器下三轨输出**唯一**（算法可不同，结果必须一致）。

```python
def main():
    print(sorted([10, 9, 2]))            # [2, 9, 10]
    print(sorted([[1, "a"], [1, "a2"]])) # [[1, a], [1, a2]]（稳定，不反转）
    print(sorted([1.0, 1, 0.5]))         # [0.5, 1.0, 1]（1.0 与 1 判等 ⇒ 保持原序）
```

### 17.6 闭包按引用 · 生成器捕获按值快照（M160 / M161）

- **闭包**（`fn` 捕获外层局部）：**按引用**（共享 cell）—— 外层后来改了值，闭包看得到。
- **生成器表达式 / 推导式里的隐式 lambda**：捕获 = **创建时的值快照** —— 之后改外层变量**不影响**已建生成器。

```python
def main():
    let mut k = 1
    let f = fn(): k
    k = 7
    print(f())                    # 7（闭包按引用）
    let g = (x + k for x in [1, 2])
    k = 8
    print(list(g))                # [8, 9]（捕获的是创建时的 k = 7）
```

### 17.7 验证与门（怎么相信上面这些）

每条规则都配**专属门**（`examples/m159_hostarch` … `examples/m167_unpack`），判据三条：

1. 三轨 stdout **逐字节一致**；
2. 严格性用例在**三轨同码同文**且 `rc≠0`；
3. **负控**（把修复改回旧行为）必须**各自独立判红**。

全量门入口：`selfhost/m116_gates.sh`（本地）/ CI 各里程碑步（远端）。本文件 §17.1–§17.6 的示例
**均已三轨实跑核对**（x86_64 / 2026-09-21）。

### 17.8 模块体 / 帧的「绑定归属」（M169）

**一条规则**（参考语义 = 解释轨的单一 env）：

1. **模块体（顶层，含嵌套块）里的所有绑定都是模块级全局** —— `var/let/const`、`for`
   循环变量、嵌套 `def`、`chan`；**模块体没有块作用域**（`if true: let x = 42` 之后
   `print(x)` 合法；`for p in l:` 之后 `print(p)` 保留最后值）。
2. 帧（函数体 / 闭包体）捕获这些绑定 ⇒ **按引用**（与 §17.6 同一条）。
3. **闭包体（lambda 体）也是帧**：体内绑定提升到帧顶（声明处仅赋值）、体内被**内层闭包**
   捕获的局部先装箱成 cell —— 与函数体同口径。
4. 帧内绑定归属：**声明式**绑定（`var/let/const`、嵌套 `def`、`for` 变量）⇒ **帧局部**
   （遮蔽同名模块全局）；**赋值式**绑定（`x = …`，无声明）⇒ 名字是模块绑定则写**模块全局**，
   否则也是帧局部（解释轨同判）。
5. **类型名（`enum` / `struct`）与变量同名时，变量胜**（M369 · 缺陷 635）：同一作用域内
   （模块体或帧，都按上一条的函数级口径），**变量绑定优先于类型名**，与二者**声明先后无关**；
   类型名不覆盖已存在的值绑定（`let Color = {…}` 在 `enum Color:` 之前声明时，之后仍按变量解）。
   解释轨本来就是这个结果（类型名是放进同一个 env 的普通绑定，变量遮蔽它）；编译两轨修前
   **按名字查类型表先命中** ⇒ `let Color = {"Red": 7}` 之后 `Color.Red` 在 VM/C 轨仍取枚举值
   （实测三轨分叉：解释轨 `7` · VM/C 轨 `Color.Red`；同族 `let Shape = Box(1)` + `Shape.Circle(2)`
   是解释轨 `102` · VM/C 轨 `R1005`）。**遮蔽按帧生效**（声明在块内/分支内也算），
   函数内「先用后声明」仍按 §17.14 报 `R1001`（三轨同码同文）。

```python
enum Color:
    Red

def shadowed() -> int:
    let Color = {"Red": 7}     # 变量遮蔽类型名（本帧内）
    return Color.Red           # 7

def plain():
    print(Color.Red)           # Color.Red（另一帧，未被遮蔽）

enum Shape:
    Circle

struct Box:
    n: int

impl Box:
    def Circle(self, k: int) -> int:
        return k + 100

def main():
    let Shape = Box(1)
    print(Shape.Circle(2))     # 102（方法调用，不是枚举变体）
    print(shadowed())          # 7
    plain()
main()
```

门：`examples/m369_name_shadow/`（6 正控 × 三轨逐字节一致 + 错误面同码同文 + 跨函数回归 + 覆盖度自证 + 3 道负控）。

```python
for p in [1, 2, 3]:
    0
print(p)                     # 3（模块级绑定：循环后仍可引用）
if true:
    let x = 42
print(x)                     # 42（模块体无块作用域）
for q in [10, 20]:
    fs.append(fn (): q)
print(fs[0]())               # 20（闭包按引用捕获模块级绑定）
let lam = fn ():
    var s = 0
    for k in [1, 2, 3]:
        s += k
    return s + k             # 9（闭包体内循环变量是**帧**局部）
print(lam())
```

修前实测（同一份源码三轨四种行为）：C 轨把**嵌套块**内的绑定就地声明成帧局部
（`if true: let x = 42` 后引用 ⇒ `error: '_v1' undeclared`），VM 轨顶层循环变量占帧局部槽
（同模块函数读它 ⇒「未定义变量」），C 轨闭包帧既无 hoist 也无装箱（lambda 体 `for` 后引用
编译失败；闭包内闭包按**值**捕获 ⇒ 写丢失）；帧内赋值归属在 VM 轨还**依赖发射顺序**
（`bc_is_global` 惰性登记）。

门：`examples/m169_toplevel_scope/`（三轨逐字节一致 15 断言 + 严格性 3 用例 × 三轨 + 4 道负控）。

### 17.9 尚未收口（如实登记）

- ~~**诊断通道与措辞**（缺陷 186 · 未修）~~ ⇒ **已由 M172 收口**（见下），保留原文记录修前形态：
  运行期「未定义变量」这类错误，解释轨写 **stdout**
  且带 `错误 [R1001] 行:列:` 与引号（`未定义变量: 'x'`），编译轨写 **stderr**、格式为
  `运行时错误 [fn 行N]: 未定义变量: x`。**语义（响亮报错）三轨一致，通道与措辞不一致** ——
  影响自动化脚本按 stderr 判断、以及跨轨文本对拍。规避：判据用 `rc≠0` + 关键字匹配。
- **缺陷 186 的收口（M172）与保留边界**：解释轨三处诊断出口改 `print_err`（**stderr**）·
  编译轨 `未定义变量` 两处（`px_get_global` / VM `GETG`）补 `R1001:` 码与引号 ⇒
  三轨**同通道（stderr）+ 同错误码 + 同消息体（`未定义变量: 'x'`）+ rc≠0**；
  `print_err` 先 `fflush(stdout)` 以保住 `2>&1` 合并流里「程序输出在前、诊断在后」的因果。
  **保留的边界（有意，非遗漏）**：**位置前缀**各轨保留最优信息 ——
  解释轨 `错误 [R1001] 行:列:`（AST 行**列**），编译轨 `[函数 行N]:`（runtime `px_srcline`
  追踪**无列号**）。要逐字节一致就得给 runtime 补列号（全语料重定基）或让解释轨丢掉列号
  （**减少**信息）⇒ 本轮选择保住信息，判据只断言上述四项，**不按整行对拍**。
  门 `examples/m172_diag_channel/`（41 断言 + 负控 2 道：通道 / 措辞）。
- **仍未收口的通道类同族**：`tools/` 各 CLI（pxtest/pxbench/pxdoc/pxfmt）的
  `错误: 无法读取文件 …` 仍走 **stdout**（本轮范围限「语言运行期诊断」）。
  若要一律 stderr，须同步其自测门（`examples/m64_*`）的捕获口径。
- **多变量解包 `for k, v in xs` 的死代码面**（缺陷 181 邻域 · 已由 M167 收口主体）：
  `bc_emit` / `cg_stmt` 中「多变量分支」的若干历史分支已在 M167 起走同一条真相，剩余未覆盖面
  见 `docs/GAP_ANALYSIS.md`。
- **桥的根面尚未「逐一审计」**（M170 的诚实边界）：本轮修的是**被 stress 筛出来的**那几处
  （sqlite/xml/onnx/rsa/h3/qpack 与隔离点）。其余 native 桥**没有逐个人工过一遍** ——
  判据是「`PX_GC_STRESS=1` 跑得到的语料都绿」，**不是**「已证明全仓无漏登记」。
  后续若要更强保证：把 `PX_GC_STRESS=1` 铺到全部 `examples/*/verify.sh`（成本见 §17.10 的 O(n²) 说明）。
- **差分筛只跑到一部分样例**（M170 本轮的诚实边界之二）：`sweep.sh`（正常 vs `PX_GC_STRESS=1`
  输出逐字节一致）本轮只覆盖顶层 `examples/*.px` 的前 ~20 个（长任务被打断），
  且按名字跳过了服务器类样例 ⇒ 结论是「**被筛到的都绿**」，不是「全仓都绿」。
- ~~**缺陷 192（未修 · 已确定复现）**~~ ⇒ **已由 M182 收口**（规范见 §17.10 第 3 条硬约束），
  保留原文记录修前形态：`m23c_http_adv.px` 在 `PX_GC_STRESS=1 PX_GC_INLINE=1`
  （两个调试开关同时开、**都非默认**）下**必**丢响应头 `X-Test`（`R1008`）。**A/B 判定**（同机 3 连跑）：
  A 组（含修复）3/3 红 · B 组（去掉 `h_exchange` 的 KEEP）3/3 红 ⇒ **病因不在 `h_exchange`**，
  是另一处漏登记。默认 / `PX_GC_THRESHOLD=50|200` / `200+INLINE` / `200+STRESS` 全 PASS
  ⇒ 影响面限于「inline 回收 + 每次分配即 GC」。下一轮从「INLINE 模式下**协程帧槽** /
  `HttpPend.resp` 回填的根面」入手。
  **M182 定论（修正上面这条推断）**：A/B 那两组都红是因为**它们改的都不是出事的那一处** ——
  真形状在**调用方**：`LXValue d = px_dict(); px_root_push(); PX_KEEP(headers);`（登记**迟到**），
  即「M170 第一条硬约束」没覆盖到的**返回值窗口**（见 §17.10 第 3 条）。修后双开 **3/3 绿**。
- ~~**缺陷 197（M182 新登记 · 未修）**~~ ⇒ **已由 M183 收口**（规范见 §17.10 第 4 条硬约束），
  保留原文记录修前形态：**进程内** `http_serve` + `http_request` 在 `PX_GC_STRESS=1`
  （**单开**，勿加 INLINE）下**响应头间歇丢失**（40 轮样例修前实测 **1/6 通过**；
  同结构的服务端被 `curl` 打 40/40 全带该头 ⇒ 差异在「同进程 GC 压力 + 安全点」这一条件）。
  **M183 定论（修正上面这条推断）**：不在服务端、也不在客户端解析 —— 是**根栈「交棒」有缝**：
  `h_exchange` 末尾 `px_root_pop()` 的出口安全点恰是暂停点，而返回值 `headers` 那一刻
  既不在被调用方的帧里、也还没进调用方的帧 ⇒ 被回收后其槽**立即被 `px_dict()` 复用**
  ⇒ `d.as.obj == headers.as.obj` ⇒ `d["headers"] = d`（自引用环）⇒ 读头得「字典没有键」/
  json 报 `encountered a cycle via dict`。修法 = **收缩延迟**（`g_px_trunc_pending`）。修后 10/10。
- ~~**缺陷 198（M182 新登记 · 未修 · 3/3 确定性复现）**~~ ⇒ **已由 M183 收口**，
  保留原文记录修前形态：`examples/m37_s3.px` 与 `examples/s3_neterr_result.px` 在
  `PX_GC_STRESS=1 PX_GC_INLINE=1` 下 **SIGSEGV**（基线 / 单开 STRESS / 单开 INLINE 均绿）。
  gdb 现场：`xmalloc` ← `px_dict` ← `http_conn_worker.constprop.0.isra` ← `fserve_worker`
  （**堆已被写坏** ⇒ 元凶在更早的一次「回收后仍被写」）。M182 的分流推断「指向服务端 worker 路径」
  **不对**：真凶在**客户端桥** `bi_s3_list`（`LXValue l = px_list(0);` **从未登记**，
  循环里 `px_str(key)` 每次分配 ⇒ `l` 被回收 ⇒ `px_list_push` 往已释放的 list 写元素）
  —— 崩溃点与服务端无关，只是「谁先撞上被写坏的 slab 空闲链表」。修后 0/6 绿。
- ~~**缺陷 199（M183 新登记 · 由新检测器 `PX_GC_UAFDET` 筛出）**~~ ⇒ **已由 M183 同轮收口**：
  `bi_px_exec` 的 `env` / `srv` 两个 dict 是裸 C 局部（其后 `px_dict()`×4 / `px_str` /
  `px_call(json_stringify)` 全都分配）⇒ 回收后 `px_dict_set` 写进已成空闲槽的 **keys 数组**
  （class 64）。实测 `examples/m32_hot_reload` 修前 3/3 UAFDET+core、修后 0/4。
- **缺陷 191 不设反向负控**（纪律：**不设假负控**）：去掉 `h_exchange` 的 `PX_KEEP(*out_headers)`
  后症状**时序相关**（5 连跑：1 丢头 / 3 绿 / 1 SIGSEGV）⇒ 若当负控会让门偶发变红。
  191 改由正判据锁症状：`examples/m23c_http_adv.px` 在 `PX_GC_STRESS=1` 下必须
  `HTTP-ADV TESTS PASSED`（修前 core dump，正向复现 2/2）。
- ~~**缺陷 193（未修 · 已实测）· 同一帧内「先读后声明」三轨分叉**~~ ⇒ **已由 M181 收口**
  （规范见 §17.14），保留原文记录修前形态：
  `def f(): print(x); let x = 42` —— 解释轨报 `R1001 未定义变量`（**响亮**），
  VM/C 轨给 **`null`**（帧顶 hoist 已分配槽，未初始化槽读作 null）⇒ 三轨对同一份源码
  给出**不同答案**（一响亮 + 两静默）。**这与 §17.7/§17.8 的取舍同轴：静默给错值 = 最坏一类**。
  · **lint 侧仍按「合法」处理**（M171 的判据不报「读在声明之前」）：运行期已是响亮的 `R1001`，
    而**静态**判定「读在声明前」在本仓的作用域模型下有**合法反例**（闭包先创建、后声明、再调用；
    `if c: let z = 1` 后读 `z` 在 c=true 时完全合法）⇒ lint 若照报会**假红**。
    「lint 严格化」列后续轮次（届时只对**同块直线、无控制流跨越**的形态报，见 §17.11）。
- **`px lint` 对 selfhost 子模块的 L002（缺陷 116 的残余面）**：单文件检查看不到
  「宿主提供名」（`i_eval_expr` / `LAYOUT` / `QUIC 内建` 等由 `compiler.px` / `interp.px`
  import 链合入），M64 起即留档。项目级守护 = `pxlint selfhost/compiler.px`（import 链合并后 0/0）。
  M171 把仓库总体从 151 文件 3651 条降到 21 文件 801 条，**这 774 条属已知边界、非误报**。
- **缺陷 195（M407 部分收口 · 措辞面转 798）· 算术/比较运算的「错误码 + 措辞」三轨不同**：
  ~~解释轨 `错误 [R1002] 2:9: + 不支持: int + string`（带码），编译轨 `运行时错误 [<top> 行2]: 无法相加: int + string`（无码）~~
  —— **M407 实测：前缀与 R 码已三轨统一**（`运行时错误 [<fn> 行<N>]: R1002: …`，门 = m407_rt_error_format）。
  **仍分叉的是「消息体措辞」**（缺陷 798，实测 `examples/m178_iterable_args/err_sum_str.px`：
  解释轨 `sum 参数需要 list/tuple/生成器，实际是 string` vs 编译两轨 `无法相加: int + string`，
  码与位置一致、文本不同）。修法方向：在「门侧谓词」（只判码 + 关键词）与
  「统一到一套措辞」之间**选一条**；代价 = 一批诊断文本的门要重定基。**归下一轮**。

### 17.10 运行期 GC 根面（M170）

> 前九节收的是**语言语义**（同一份源码在三轨必须同一个答案）；本节收的是**运行期纪律**
> —— 「谁保活」这件事在三轨里本来就不同（见下），但**不能有第三种答案**：要么登记住，
> 要么就是 use-after-free。

**三轨的根面（事实，不是约定）**：

| 轨 | GC 策略 | 根面 |
|---|---|---|
| 解释轨 | —（无 JS/runtime GC 对象，解释器自己管值） | — |
| **VM 轨（默认）** | **precise**（`px_gc_set_precise(1)`，**不扫 C 栈**） | 全局槽 + VM 帧槽 + TLS 登记根栈（`px_root_push`/`PX_KEEP`） |
| C 轨（逃生舱） | conservative（扫整条 C 栈） | 栈扫描（**不需要**手工登记） |

⇒ **只有 VM 轨需要桥自己登记**，所以「三轨一致」这类判据**看不见**这类缺陷：
C 轨与解释轨天然绿，**红只红在 VM 轨**（默认轨！用户面走的就是它）。

**三条硬约束**（native 桥 / runtime C 代码写 `LXValue` 时必须遵守）：

1. **容器创建后必须登记**：只活在 C 局部的 `LXValue`（列表/字典/字符串/bytes…）在没有别的
   可达路径时必须 `PX_KEEP`；漏登记 ⇒ 下一次分配触发 GC 时被回收 ⇒ 返回的是**已释放对象**
   （轻则错值，重则写坏 slab 空闲链 ⇒ SIGSEGV）。
2. **登记必须紧跟创建、先于下一次分配**：
   ```c
   LXValue d = px_dict(); LXValue hdr = px_dict(); PX_KEEP(d); PX_KEEP(hdr);   // ❌ hdr 那次分配可能回收 d
   LXValue name = px_null(); PX_KEEP(name); name = px_str_len(s, n);           // ❌ 登记的是 null，等于没登记
   ```
   正确写法：创建完**立刻**登记，再创建下一个 / 再调用可能分配的函数。
3. **登记作用域必须建立在该值的第一个「跨分配窗口」之前**（M182 · 缺陷 192）——
   上一条只管「自己创建的值」，**管不住「从别处接手的值」**：函数**返回**容器、或经
   `out-param` 填充容器时，值的生命是从**被调用方**的登记帧里出来的（被调用方返回前会
   `px_root_pop()` 自己的帧），调用方**接手的那一瞬间它是裸的**。
   ```c
   // ❌ 缺陷 192：d 的那次分配就可能回收 headers
   if (h_exchange(&slot, …, &headers, …) == 0) {
       if (keep_alive) hpool_put(key, slot);
       LXValue d = px_dict();
       px_root_push(); PX_KEEP(headers); PX_KEEP(d);      // ← 登记迟到
   }
   // ✅ 登记作用域先于第一个分配
   if (h_exchange(&slot, …, &headers, …) == 0) {
       px_root_push(); PX_KEEP(headers);
       if (keep_alive) hpool_put(key, slot);
       LXValue d = px_dict(); PX_KEEP(d);                 // 紧跟创建
   }
   ```
   **为什么它长期只在调试开关组合下发作**：`px_alloc` 里
   `deferrable = (g_active_threads > 0) && !g_gc_force_inline` —— 多线程服务模式默认把 GC
   **延迟到安全点**（ISSUE28-B1），延迟期间窗口恰好被「稍后的登记」补上 ⇒ **靠运气遮住**；
   `PX_GC_INLINE=1` 强制内联回收 ⇒ 窗口必现（实测：基线绿 / 单开 `PX_GC_STRESS=1` 绿 /
   单开 `PX_GC_INLINE=1` 绿 / **双开 3/3 红**）。⇒ **筛这类缺陷的判据是「STRESS + INLINE 双开」**，
   单开 STRESS 在多线程程序里会漏检（GC 走安全点）。
   同族（M182 一并收口，各有独立负控）：`json_path_set_at` 的 dict 分支、
   `bi_http_unix`（与 `bi_http_request` 同形）。门：`examples/m182_hdr_root/`。
4. **根栈的「交棒」不能有缝 —— 收缩必须推迟到调用方接住的那一刻**（M183 · 缺陷 197）——
   上一条管的是「**接手**容器」的时刻，这条管「**交出去**」的时刻。native 桥的惯用法是
   `px_root_push(); PX_KEEP(x); …; px_root_pop(); return x;`，而 `px_root_pop()` 的出口
   （`gc_unblock_stop` → `gc_pause_if_requested`，M110-S2 协作式安全点）**本身就是一个暂停点**：
   ```c
   // ❌ 缺陷 197 的真形状（修前）：暂停恰好落在 pop 之后、调用方 PX_KEEP 之前
   static int h_exchange(…) { px_root_push(); PX_KEEP(*out_headers); … px_root_pop(); return 0; }
   //                          ↑ 此处被 GC 暂停 ⇒ *out_headers 既不在本帧也不在调用方帧 ⇒ 被回收
   LXValue headers;  if (h_exchange(…, &headers, …) == 0) { px_root_push(); PX_KEEP(headers); …
   ```
   修法**不在调用方、也不在桥里**，而在**根栈本身**：`px_root_pop()` 只记「待收缩深度」
   （TLS `g_px_trunc_pending`），**物理根条目留到调用方 `PX_KEEP`（= 接住动作）时**才回收，
   且收缩点由**本帧逻辑基**（`min(物理深度, 待收缩)`）钳制（绝不删本帧自己的根）。
   ⇒ 暂停窗口内物理根栈是**超集**：只多标、不少标（over-approximate = 安全）；
   全帧弹出后下一次 `keep` 即收缩到 0 ⇒ 物理栈有界（`PX_GC_DEBUG=1` 的根栈峰值可验）。
   ⚠️ 与「多出口用 `px_root_restore`」那条**不冲突**（两者都只收缩、都受帧基约束）。
   门：`examples/m183_gc_root_handover/`（含 197/198/199 三层 + 4 道负控）。

**多出口函数**（循环内十余个早退分支，如 QPACK 解码）用**深度式**登记：

```c
int rd_marks = 0;
int rd_roots = px_root_depth(&rd_marks);        // 记录进入深度
#define BAIL() do { px_root_restore(rd_roots, rd_marks); return px_null(); } while (0)
...
px_root_restore(rd_roots, rd_marks);            // 每个出口都归还
```

⚠️ **不要与帧式 `px_root_push/pop` 混用**：`pop` 弹的是**本帧**（会连带弹掉调用者登记的根
⇒ 提前回收）。`px_root_restore` 只**收缩**到记录深度，**不建帧**，故多出口函数一律用它。

**隔离点 longjmp（缺陷 188）**：`px_error` 的 longjmp **不展开 C 帧** ⇒ 被跳过的作用域里的登记
会留在 TLS 根栈里指向**已释放对象**（**野根**：之后每轮 GC 都去标记它；长跑服务里线性累积）。
⇒ 每个 `setjmp` 隔离点必须在 setjmp **之前**记深度、落点 **`px_root_restore`**（本仓 5 处全接：
json_opt / thread / spawn / coro / native_call）。

**检测器**：
- `PX_GC_STRESS=1` —— **每次分配即 GC**。把「靠阈值凑巧发作」（用户报障那颗跑了 **16388 轮**）
  变成「必然发作」，可对语料**批量扫**漏登记的桥。代价 O(n²)，只用于小语料/门。
- ⚠️ **`PX_GC_STRESS=1` 必须与 `PX_GC_INLINE=1` 双开才可靠**（M182 实测口径修正）：
  多线程程序（`spawn`/连接池活跃）里 `px_alloc` 的 `deferrable` 为真 ⇒ **GC 仍被延迟到安全点**，
  单开 STRESS 会**漏检**「登记迟到」类窗口（实测 m23c：单开绿 / **双开 3/3 红**）。
  单线程程序里单开即内联（这就是 M170 用 sqlite/xml 用例能筛出来的原因）。
- `PX_GC_DEBUG=1` —— 隔离点打印 `[px-gc] root 还原 marks=… roots=…`、退出打印根登记栈峰值。
- **`PX_GC_UAFDET=1`**（M183）—— **空闲链表 UAF 检测**。两张直映射账本（槽 → 释放时的链表值 /
  归属对象类型），`xmalloc` 弹出槽时比对；命中 ⇒ **带槽地址 + 归属类型的响亮报错**
  （报错文案会直接告诉你是「哪一个类型的对象被回收后又被写」）。把「写坏 slab 空闲链表」
  从**远距离崩溃**（真凶与崩点相隔很远）变成**当场指名**。M183 的 198/199 都靠它一次点明。
- **`PX_GC_LIVECHK=1`**（M183）—— **读/写已回收对象**即时响亮（O(1) 存活位，`px_dict_get/set`、
  `px_list_push`、`px_index`、`px_len` 五个入口）。抓「只读不写」型漏根 —— 这类**不崩溃**，
  表现为**静默错值**（197 就是：容器被回收后槽被复用 ⇒ 读到垃圾键值 / 自引用环）。
- **`PX_GC_TRACE=1`**（M183）—— **硬不变量**：回收「仍登记在**本轮**根栈里」的对象 ⇒ 响亮。
  直接判「根面漏扫」（未暂停线程 / 单线程快路径）。⚠️ 只看**本轮已暂停**线程的快照：
  非本轮暂停线程的 `ti->roots/root_n` 是上一轮遗留的，拿它判会**假报**。
- ⚠️ **检测器自身必须验证「不假报」**（M183 教训）：`PX_GC_UAFDET` 第一版按**槽地址**记账，
  而 slab 会被回收后**地址复用**（`slab_reclaim_empty` → 新 `slab_create` 落在同一地址）
  ⇒ 「上一世」的记录会假报（特征：`槽内首字` 恰为相邻槽地址）。修法 = 建 slab 时清这些槽的账本
  + 比对时要求 `freed` 位。**本轮实测因此被带偏 8 个样例**（其中 `m33_route_rate_limit` 已复核为假报）。
- 回归门：`examples/m170_gc_bridge_root/`（5 层正判据 + 4 道负控；见 `verify.sh` 头部注释）、
  `examples/m182_hdr_root/`（M182：登记窗口 · 含**本仓第一个 `http_unix` 成功路径**用例）、
  `examples/m183_gc_root_handover/`（M183：**根栈交棒窗口** + 桥漏登记 197/198/199 · 4 道负控）。

**批量用法（差分筛）**：对样例逐个「正常跑 vs `PX_GC_STRESS=1`（**+`PX_GC_INLINE=1`**）跑」，
判据 = **程序自身输出逐字节一致**（正常轨本就非 0 / 超时的样例跳过）。用它抓到缺陷 191
（`http_request` 响应头丢头 + 堆写坏 SIGSEGV）与 192（登记迟到的返回值窗口）。
⚠️ **抓输出一律用临时文件重定向，不要用 `$( )` 命令替换**：样例自己留下的后台服务器进程会
握住管道写端 ⇒ 判据永远等不到 EOF ⇒ **脚本卡死**（M170 那次 sweep 因此卡了 26 小时，
表面现象是「只覆盖了前 ~20 例」）。另需给每个样例独立进程组并在跑完 `kill` 整组。

**⚠️ 改 `runtime/*.c` 也要重烘入库件**（M182 教训）：14 件入库二进制**静态链接 runtime**
⇒ 只动 runtime 也会让源码链 / 运行时链指纹变化。不重烘的后果是「行为门全绿、**指纹门红**」
（实测 `m158_interp_fn` 收尾步）。处置固定：`./selfhost/rebake_bin.sh --rebake-all` ⇒
`--check-all` / `--check` / `--check-vm` 三闸复核。

**验证过的等价关系**（本轮实测）：`sqlite_query` 的行 dict 完整性 —— 解释轨 / VM 轨（默认）/
C 轨同一输出；VM 轨在 `PX_GC_THRESHOLD=800` 下跑 20000 轮 × 20 行 = **400000 次断言零破坏**；
`PX_GC_STRESS=1` 下 sqlite/xml/onnx/rsa 四桥 + H3/QPACK codec 全绿。

**隔离点归还的正确形态（M170 收尾修订 · 由全量门抓回的自伤）**

`px_error` 走 `longjmp` 跳回捕获点，**不展开 C 帧** ⇒ `px_root_push`/`PX_KEEP` 与
`px_root_pop` 的配对被跳过 ⇒ 那些条目成为**野根**（指向已被正常回收的对象）。归还它们时
必须满足两条硬约束（都是本轮实测出来的，违反即 SIGSEGV，实测 60% 必现）：

| 约束 | 违反的后果（实测） |
|---|---|
| **记录值必须存 TLS，不得用栈局部**（写成 `int rd_marks = 0; int rd_roots = px_root_depth(&rd_marks);` 再在落点读） | longjmp 后读到**垃圾**（实测 `marks_depth = -1811936416`）⇒ 根栈深度被设成负数 ⇒ 下一次 `px_root_push` 写 `marks[负数]` ⇒ 崩 |
| **不得收缩 marks 栈**（`g_px_root_marks_n`） | 它是**线程级 TLS**，而执行流是**协程级**（M93 帧协程 M:N：同线程多协程交替、协程可迁移）⇒ 弹掉「隔离作用域内让出期间**其它协程** push 的条目」⇒ 那些协程 pop 弹到错误 mark ⇒ 根面被破坏 |

⇒ 接口按用途**分成两套**（`runtime.h` 已写明用途边界，**不可混用**）：

- **隔离点专用**：`px_root_iso_mark()` / `px_root_restore_iso()` —— 记录进 TLS（哨兵 `-1` =
  本线程无记录即**不动作**）、归还**只收缩根栈**。5 个 `setjmp` 落点（`json_opt` / `thread` /
  `spawn` / `coro` / `native_call`）全部走它。
- **同函数正常出口**：`px_root_depth(&m)` / `px_root_restore(roots, m)` —— 同时归还 marks，
  供 h3 桥十余个早退分支做「出口归一」（同函数内、不让出、不经 longjmp，语义不同）。

量化验收：同一用例连跑 30 次 —— 修前 **18 次 SIGSEGV** → 修后 **0 次**
（M169 干净树基线 1 次且非 SIGSEGV；`m120_dict_strict` 门 `PASS=29 FAIL=2` → `PASS=31 FAIL=0`）。

### 17.11 `px lint` 的作用域模型（M171 · 工具侧与语言同一条真相）

**判据来源**：lint 的名字可见性规则**必须是** §17.1–17.8 的语言语义，而不是另定一套。
M64 的模型（「一个函数体一个干净上下文 + 逐语句顺序」）在 M169 之后**结构性过时**，
对合法程序报假 `L002` ⇒ 生态代码用新能力就过不了 CI（`stdlib/collections.px` 曾 46 处）。

**四条规则（与语言一一对应）**：

| # | lint 规则 | 对应语言语义 |
|---|---|---|
| ① | **ctx 增 `outer`（名字 → 拥有者 ctx）**：进新帧时挂上「外层帧已声明名 + 更外层可见名」；内层读/写外层名 ⇒ 不报 L002，且 `used` **回写拥有者**（否则外层 `L001` 反向误报） | §17.1 帧捕获按引用；§17.4 内层帧可见外层帧 |
| ② | **帧顶声明 hoist**（`lc_collect_frame_decls`）：进帧先收齐**声明式**绑定（`var/let/const/def/chan`/`for` 变量/赋值式左值，沿块结构递归、**不进入**嵌套帧）；模块体同样收 | 编译器的 `cg_collect_decl_vars` / `bc_collect_decl_vars`（M169） |
| ③ | **赋值式绑定就地声明**（`lc_bind_assign`）：左值裸名先查可见链，命中 ⇒ 写该绑定并记 used；未命中 ⇒ 就地声明。**左值不报 L002** | §17.6 ④：赋值式命中可见绑定则写它，否则成为本帧新绑定 |
| ④ | **推导式变量先声明**：`lc_decl_comp_vars` 提前到结果表达式/iterable/cond **之前** | 推导式变量在整个推导式内可见 |

**附带两处口径修正**：

- **导入候选补 `.px_modules`**：`<base>/.px_modules[/<pkg>]/<segs>.px|/mod.px`，
  与编译器 `module_search_paths`（§8.6）同口径。
  ⚠️ 实现坑：`list_dir` 返回**目录项名**（非全路径）⇒ 必须补 `root + "/"` 前缀。
- **名册增第 ④ 源「宿主注入全局」**：`px_serve` / `px_exec` 用
  `px_dict_set(env, "REQUEST"|"GET"|"POST"|"SERVER", …)` 注入的 Web 语境全局
  **既不经 `px_set_global` 也不经 `px_ffi_register`** ⇒ 派生名册漏收（`examples/webapp/*.px` 假 L002）。
  修法：`tools/gen_builtin_list.sh` 按同一口径派生出第 ④ 源；
  门 `selfhost/builtin_list_check.sh` 相应独立判据（名册 382 → 386）。

**验收**：`examples/m171_lint_scope/`（`M171-VERIFY-OK` · 26 断言）——
合法侧 5 例「lint 0/0 **且** 三轨 stdout 逐字节一致」+ 真阳性侧 2 例
+ 仓内 8 个真实文件 0 错误 + 负控 3 道（顶层帧顶 hoist / 推导式变量声明 / 外层帧可见链，
各自独立判红并逐字节还原）。

---

### 17.12 可迭代实参面 = list / tuple / 生成器 / 字符串（M178）

**判据来源**：同一族「容器类内置」在两个引擎里各有一套**实参接受面** ⇒ 同一份源码三轨分叉。
M178 之前实测（细节见 CHANGELOG M178）：`join("-", gen)` 解释轨报**与 join 无关**的
`R1002 字典索引键必须是字符串`（解释轨内生成器是 `dict{"__gen__"}`，而实现直接 `args[1][i]`）；
`sorted`/`join`/`reversed`/`contains` 对 tuple / 生成器 / 字符串的接受面三轨各不相同；
**`reversed("中文")` 在编译轨产出非法 UTF-8**（旧实现按**字节**反转）。

**一条规则**（入口 × 形态的完整面）：

| 入口 | 接受的实参 | 返回 | 说明 |
|---|---|---|---|
| `join(sep, xs)` | list · tuple · 生成器 · **str** | str | str 按 rune（= Python `"-".join("abc")` ⇒ `a-b-c`） |
| `sorted(xs)` | 同上 | list | 值比较 + 稳定（§17.5） |
| `reversed(xs)` | 同上 | **str 入参 ⇒ str**；其余 ⇒ list | str 走 **rune 级**反转（`reversed("中文") == "文中"`） |
| `contains(c, v)` | 容器 str ⇒ **子串**；list/tuple/生成器 ⇒ 成员 | bool | 对 str 针两模型等价 |
| `min` `max` `sum` `unique` `flatten` | 同上（M177 已定，`px_as_list` 同一入口） | — | `sum` 收 str 后成员相加必然类型不符（缺陷 195） |

**拒绝文案统一**：`R1002: <名> 参数需要 list/tuple/生成器/字符串，实际是 <t>`
（`contains` 沿用 `不支持类型 <t>`）。

**为什么 str 也算可迭代**：语言里 str 的长度/索引都是 **rune** 口径（`len("中文")==2`、
`"中文"[0]=="中"`），且 M177 已把 `min`/`max` 定为收 str ⇒ 若其余入口拒绝，「可迭代」就有了两套定义。
`reversed(str)` 返回 str（而非 list）是**保留既有 runtime 契约**：它是「字符串操作」，
而 `sorted(str)` 返 list 是「排序结果」，两者不冲突。

**与 `for x in xs` 同源**：实现层共用 `px_as_list`（= `px_len` + `px_iter_at`），
即「可迭代」在三个地方（for 语句 / M177 的聚合内置 / M178 的四个入口）只有一份定义。

**门**：`examples/m178_iterable_args/`（`M178-VERIFY-OK` · 73 断言 = 31 行矩阵 +
12 行 str 面含 emoji 与内嵌 NUL + 4 个真拒绝类型 + 缺陷 195 取证 + 负控 3 道）。

### 17.13 运算族：一条真相（M179）

**判据来源**：运算族在三种实现里各留了一套「宽松」路径（`num_val` 直接读 union、`compare_values`
的类型名兜底、`int_val` 的浮点截断）⇒ 同一份源码三种行为，其中编译轨两轨各给**不同的垃圾值**
（`1.0 * "x"`：VM 轨 `6.905411902715e-310` / C 轨 `6.95199933934835e-310` —— 读的是
PX_STR 的 union 里那个**对象指针**的位模式）。

| 运算族 | 要求 | 违反 ⇒ 统一诊断（三轨同码同文） |
|---|---|---|
| `+ - * / // % **`、一元 `-` | 数值（**`str * int` 例外 = 重复**，`n <= 0` ⇒ `""`） | `R1002: 无法相加/相减/相乘/相除/整除/取模/幂运算: <ta> <op> <tb>`；一元 ⇒ `无法取负: -<t>` |
| `< <= > >=`（用户面次序比较） | 双数值 **或** 同类型 | `R1002: 无法比较: <ta> vs <tb>` |
| `& \| ^ << >> >>> ~` | int | `R1002: <运算> 需要整数，实际是 <t>` |
| 索引位置 `x[i]` / `x[i] = v` | int | `R1002: 索引必须是整数，实际是 <t>` |
| 越界 | — | `R1003: 索引越界: <i> (len=<n>)` |
| 整数除零 / 取模除零 | — | `R1006: 除零错误` |
| **`sorted` / `min` / `max`** | 无（**内部比较器 = 全序**，跨型按类型名） | — |

**为什么 `sorted`/`min`/`max` 是例外**：排序/取最值必须有一个**全序**才可能给出确定答案
（`sorted([1,"a",2])` ⇒ `[1, 2, a]`，M162 起三轨一致）。而**用户面**的 `<` 回答的是
「谁大」，跨型没有数学含义 ⇒ 响亮报错。这与 Python 3 删掉跨型次序比较是同一个取舍
（Python 2 按类型名比较，藏 bug）。

**`==` / `!=` 不受影响**：跨型相等是有意义的答案（`1 == "x"` ⇒ `false`，与 §17.12 的
`contains` 成员判定同源）。

**修前实测**（细节见 CHANGELOG M179）：`1 / "x"` ⇒ `inf`；`1.0 + "x"` ⇒ `1.0`；
`2 ** "x"` ⇒ `1.0`；`1 < "x"` ⇒ `true`；`1.5 & 1` ⇒ `1`（截断）；`[10,20][1.5]` ⇒ `20`；
`"ab" * 3` 解释轨直接拒绝；整数除零两侧都**无错误码**；索引越界三轨三种文。

**门**：`examples/m179_arith_diag/`（`M179-VERIFY-OK`：28 行合法侧矩阵三轨逐字节一致 +
20 个错误用例同码同文 + 负控 3 道）。

### 17.14 帧内绑定的初始化：读到「声明尚未执行」⇒ `R1001`（M181）

**一条规则（三轨同一真相，参考 = 解释轨）**：在帧（函数体 / 闭包体）内读一个**本帧绑定**，
而其**声明尚未执行** ⇒ 通道 stderr · 码 `R1001` · 消息体 `未定义变量: '<名>'` · `rc ≠ 0`。
**初始化是单调的**：声明执行过之后的任何读都合法（含被闭包按引用捕获后的读）。

| 写法（`f` 体内） | 修前 解释轨 | 修前 VM/C 轨 | 修后三轨 |
|---|---|---|---|
| `print(x)` 后 `let x = 42` | `R1001 未定义变量: 'x'` | **`null`**（静默） | `R1001` ✅ |
| 闭包引用 `x`、**声明前**调用 | `R1001` | **`null`** | `R1001` ✅ |
| `for i in []` 后读 `i` | `R1001` | **`null`** | `R1001` ✅ |
| `if c: let z = 1`（c=false）后读 `z` | `R1001` | **`null`** | `R1001` ✅ |
| `while t > 100: let u = 1` 后读 `u`（0 次迭代） | `R1001` | **`null`** | `R1001` ✅ |
| `let x = x + 1` | `R1001` | **`R1002 无法相加: null + int`**（与根因无关） | `R1001` ✅ |
| `var x = 99` + `f` 体内 `print(x)` 后 `let x = 1` | **`99`**（穿到模块全局） | `null` → **`R1001`** | `R1001` ✅ |
| 外层帧 `var y` + 内层 `print(y)` 后 `let y = 9` | **`1`**（穿到外层帧） | `null` → **`R1001`** | `R1001` ✅ |
| （合法）闭包先创建、后声明、**再调用** | `1` | `1` | `1` ✅ |
| （合法）`for i in [1,2,3]` 后读 `i` | `3` | `3` | `3` ✅ |

**为什么是运行期判而不是编译期拒**：本仓从 M62-L5 / M169 起是 Python 式**函数级作用域**
（帧内声明式绑定归帧、遮蔽同名模块/外层绑定）。上表第 9 行是**合法程序**（Go/Python 都跑），
静态拒绝会**误拒**；故只能运行期判 —— 与 Python 的 `UnboundLocalError` 同向。
（Go 是词法作用域，同一份源码在 Go 里读到**外层**的 `x`；PuXian 选了 Python 那一支，
故第 7/8 行**必须**报错而不是穿链 —— 修前解释轨正是从这处漏掉的，M181 同批收口。）

**实现（哨兵 + 按需检查）**：

| 层 | 机制 |
|---|---|
| 值层 | 新类型 `PX_UNINIT` + `px_uninit()`；`px_chk_uninit(v, "名")`（哨兵 ⇒ `R1001`，返回原值 ⇒ 可包在任意表达式位置） |
| 帧入口 | **每个 hoist 局部槽**初值 = 哨兵（C 轨 `LXValue _vN = px_uninit();`；VM 轨 `PXOP_UNINIT`，且必须**先于**装箱 `CELLNEW` ⇒ cell 内层是哨兵）。**参数槽不在此列**（参数永远已初始化） |
| 读点 | **只在编译器无法证明「声明必已执行」的位置**包检查（C 轨 `px_chk_uninit(...)`；VM 轨 `PXOP_CHKINIT`）⇒ 其余发射文本**一字不变**（常规代码零代价、零 diff） |
| 判定 | 发射顺序维护 `inited` 集：`if/elif/else` 之后取**各分支交集**；`while`/`for` 之后**回退入口集**（可能 0 次迭代）；闭包/嵌套 def 体是**新帧**，起点 = 形参 ∪「创建点已初始化的捕获名」（初始化单调 ⇒ 合法的那一支天然不被误报） |
| 方向纪律 | **多判**只多一条指令（真值已初始化则检查必过，语义无害）；**少判**就是漏报 = 缺陷本身 ⇒ 一律取保守 |
| 解释轨 | 帧入口把**声明式绑定名**登记为「已声明、尚未执行」（`env_mark_unbound`；env 的独立 `ub` 层）⇒ `env_get` 停在本层报 `R1001`、`env_set` 写本层（= 遮蔽），与 §17.8 的归属规则对齐 |

**门**：`examples/m181_uninit_read/`（`M181-VERIFY-OK`：合法侧 7 例三轨逐字节一致 +
严格性 8 例 × 三轨同码同文 + 负控 3 道**各自独立判红**（VM 去哨兵 / C 轨退 `px_null` / 解释轨不登记）。

**家族归一证明（改发射路径的纪律）**：用**新编译器**编**旧源码**，产物经
`px_uninit()→px_null()` + 剥 `px_chk_uninit(…, "名")` 归一回旧基准 ⇒
C 轨 `golden/compiler.c`（35894 行）**零差异**；BC 轨去掉帧入口 `UNINIT` 后 **273/273 函数**
指令名序列逐字节相同（UNINIT 计数 1239 = 旧基准里 hoist 声明数 1239，互为佐证）。
⇒ 本轮的发射改动**全部**属于「哨兵 + 按需检查」两族。

## 附录 A：关键字速查

```
let var const          # 变量声明（不可变/可变/常量）
def fn                 # 具名函数 / 匿名函数
struct enum trait impl # 类型系统
match case             # 模式匹配
if elif else for while in return break continue  # 控制流
import from pub as     # 模块
spawn chan send recv select  # 并发
true false null self   # 字面量/特殊
type                   # 类型别名
capture                # 闭包捕获声明
```

## 附录 B：运算符优先级（高 → 低）
```
后缀: () [] . ?. ! 调用/下标/成员/解包
一元: - not ~
** 
* / // %
+ -
<< >>
&
^
|
比较: == != < <= > >=
and
or
??
|>
= += -= ...
```

## 附录 C：标准库 API 草案（v0.1 简要）
见 §10.3；详细签名在 M5 里程碑输出 `stdlib_api.md`。

---

*本文档为 M0 交付物。变更须走文档修订记录；与实现冲突时以本文档为准，冲突处提 issue 修订。*
