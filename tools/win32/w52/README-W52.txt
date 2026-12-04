W52 -- 真实模型（m311）Windows 真机首验：生产 int8 bge 端到端 ⇄ 可信真值
======================================================================

一、这一步验的是什么
--------------------
m156/m308/m306（W51）跑的都是**构造模型**——算子清单是我们挑的、shape 是我们定的、
属性写法我们知道。m311 用的是**生产在用的那个 int8 量化 bge**
（model.onnx · 102,407,793 B · 1177 节点 · 363 initializer，onnx.quantize 产物），
属于「外人出的卷子」：属性写法、量化 scale/zp 粒度、initializer 共享、
Constant folding 之后的怪形状，全不在我们控制内。

为什么这件事属于「Windows 移植」而不是「加戏」：PORTING_WINDOWS.md 的验收标准
不是「能编译、能跑 hello.px」，而是**同一份代码在 Windows 上跑同一个真实负载、
得到同一份结果**。ONNX 就是 P3 里那条能力线，而 PORTING 自己把
「真实模型 m311/m315 未跑」写进了未验清单。

二、真机结果（hongfuyuan · Windows 10 build 19045 · ACP=936 · 4 核 · zig 0.16.0）
------------------------------------------------------------------------------
| 面 | 判据 | 结果 |
|---|---|---|
| 结构 | 解析 + 执行成功 | rc=0，加载+单批 2.81 s（第二次 2.25 s） |
| 结构 | 输出形状 | DIMS [1, 4, 768] ✔ |
| 结构 | 输出字节数 | NBYTES 12288 = 4×768×float32 ✔ |
| 结构 | 算子集合 | 21 个，**全部是已注册算子**：Add Cast Concat DequantizeLinear Div
                       DynamicQuantizeLinear Erf Gather MatMul MatMulInteger Mul Pow
                       ReduceMean Reshape Shape Slice Softmax Sqrt Sub Transpose Unsqueeze |
| 数值 | [A] 主判据：PuXian ⇄ truth_bge_fixed.npy | **max_abs_err 5.01e-06**（阈值 1e-4，余量 20 倍）· corr **1.000000** |
| 数值 | [B] 辅判据：PuXian ⇄ onnxruntime 原始 | 5.01e-06 ≤ 基线 0.477361×1.25 ✔ |
| 跨平台 | Windows C 轨输出 ⇄ Linux C 轨输出 | **逐字节相同**（24,576 字节 HEX 完全一致，不是「误差内相等」） |
| 确定性 | 同一输入跑两次 | 输出文件逐字节相同 ✔ |
| 负控 | 改一个 token（102 → 103） | 输出必变 ✔（防常量 / 防缓存假绿） |
| 判据强度 | 篡改真值一个元素（+0.5）⇒ [A] 必须红 | 红：max_abs_err 0.49999992 > 1e-4 ✔ |

三、必须先说清的一件事（否则会误记成 Windows 缺陷）
----------------------------------------------------
m311 门里有一条「自洽」判据：`onnxruntime ⇄ 可信真值` 的偏差必须落在 [0.25, 1.0]。
这条区间是当初为 ORT 的 `MatMulInteger(u8s8)` kernel 缺陷（缺陷 533，0.477）设的。
W52 在与登记基线**同一台机器**上实测，这个偏差只剩 **4.8e-07** ——
M315 登记为「必须偏离」的两个最小装置（mmi_k3_ortbad / mmi_k16_hi）现在与规范一致，
`check_truth.py ort` 直接报「登记可能已过期」。

⇒ 该判据现在**必然误红**，而且**与 Windows 毫无关系**：同一份输出在 Linux 侧同样判红
（证据 compare_linux.txt / compare_win.txt 两条并列）。
附带的好消息：ORT 独立实现与真值只差 4.8e-07，说明 [A] 那条绿比原先更有分量。

四、怎么跑（真机侧）
--------------------
    w52-real-model.cmd [sdk_dir] [work_dir] [upload_dir]
      sdk_dir    默认 D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64
      work_dir   默认 D:\Temp\w52\m311      （里面必须有 model.onnx）
      upload_dir 可选；给了就把 px1.out / alt.out / 日志复制过去（ws-win 自动上传）

它做五件事：① 铺 probe.px / alt.px ② build 两个驱动 ③ 连跑两次（判确定性）
④ 跑 alt 做负控 ⑤ 结构断言 + 汇总。**判读不在 Windows 上做**——compare.py 要 numpy，
Windows 侧没有 Python，这是设计而不是缺陷：把 HEX 拿回服务器判，判据只有一份。

model.onnx 的获取：sha256 必须是
    c11bdcfad37eaf53e43362885cbe5fad1b44d5b704da753a04f8c0b2f7768064（102,407,793 B）
实测最快的路子是**从服务器 HTTP 拉到本机 15.75 MB/s（6.2 s）**；
网关推送（device_send_file）也在路上，但约 0.1 MB/s 量级，102 MB 不划算。

五、这次踩到的传输事实（下次别再猜）
----------------------------------
· 从服务器到 hongfuyuan 的 SMB 方向**当前不通**：服务器 ping 192.168.1.52 全丢、
  445 超时；而反过来 hongfuyuan → 服务器 ping 通（RTT 1 ms）、8080/8443/9322 都可连。
  查本机：网络配置文件是 Private，但「文件和打印机共享」的入站规则**没有任何一条启用**
  ⇒ 445 被入站挡住。要用 SMB 就把 SMB-In 入站规则打开（安全面变更，需本人点头）。
· 反方向（机器 → 服务器）是可用的，所以「本机拉」比「服务器推」快两个数量级。
· `D:\GreenApp\ws-win` 在这台机上**不存在**；真实的 ws-win 在 `D:\ws-win`
  （inbox / upload 都在它下面）。老脚本里的 D:\GreenApp 前缀是从另一台机器抄来的。

六、未覆盖（不许写成已验）
------------------------
· **性能**：2.81 s 是「首次加载 + 单批 seq=4」的一次性数字，不是吞吐判据。
· 多批 / 变长 / padding / 并发：一条都没测。
· 只验这一个 int8 量化 bge；fp32 模型与其它架构不在面内。
· 真实模型走的是 C 轨（build 后直跑 exe）；VM 轨未在这个模型上对拍。
