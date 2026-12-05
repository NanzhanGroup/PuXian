W53 -- Windows 名字守门 + 只读删除（把「静默改写」变成显式错误）
================================================================

背景（W50 真机实测，hongfuyuan / Win10 19045 / ACP=936）
--------------------------------------------------------
Windows 会在**不报错**的前提下改写名字，这是移植里最贵的一类 bug：

  · write_file("a.txt ", "HIJACK")  实际改写的是 a.txt     ⇒ 静默覆盖、数据丢失
  · write_file("x:y")               落盘是 x（0 字节）+ 数据流 y
                                    ⇒ 资源管理器/备份/sha256 看到的是个空文件
  · mkdir("d_sp ") → d_sp，mkdir("d_pt.") → d_pt
  · remove(只读文件) → ACCESS_DENIED，而 POSIX 允许（只看父目录写权限）

本轮把这三类在 **shim 层**定契约，不再只"测出来放着"。

改了什么（runtime/win32/shim/win32_compat.c）
---------------------------------------------
1) 名字守门，挂在**唯一转换点** px_win_path_w()：
     组件以空格结尾 / 以点结尾 / 含 ':'  →  errno=EINVAL，返回 NULL
   一处生效于 open/fopen/stat/mkdir/rename/opendir/unlink/truncate/access/chdir
   ⇒ 不存在"漏改一处"的余地。"." / ".." / 盘符 X: / \\?\ 前缀不参与判定。
   拿到的效果：`write_file("a.txt ")` 变成 `io: 写入文件失败 a.txt `，
   而不是悄悄覆盖 a.txt。

2) 删除对齐 POSIX（unlink / rmdir / remove）：
   ACCESS_DENIED 且目标确实带 FILE_ATTRIBUTE_READONLY ⇒ 清位重试一次；
   仍失败则**把属性还原**（不在用户文件上留副作用）再如实报错。
   影响面：examples/ 里有 7 处 remove() 没包 try（W49 静态发现），
   以前在 Windows 上一遇到只读/被占用就抛 R2001。

逃逸阀 / 负控
-------------
  set PX_WIN_PATH_STRICT=0    关闭名字守门（逐进程，仅回退第 1 条；
                              只读删除不受影响 —— 两条改动彼此独立，已被 off 臂证明）

怎么跑（真机，三个臂）
----------------------
  w53-run.cmd [sdk_dir]
    arm OLD  lib\win32_compat.pre_w53.o（改前对象）  → A 组必须全红
    arm NEW  lib\win32_compat.o（本轮）              → A 组必须全绿
    arm OFF  NEW + PX_WIN_PATH_STRICT=0              → A 组重新变红、B 组保持绿
  产出 out\w53*.exe、log\arm_{old,new,off}.txt，最后跑 w53-disk.ps1 判磁盘侧。

  arm OLD 需要事先保留改前对象：
    copy /y lib\win32_compat.o lib\win32_compat.pre_w53.o
  （本轮真机就是这么做的；pre 对象不在时该臂自动跳过，其余两臂照跑。）

真机结果（hongfuyuan / Win10 19045 / zig 0.16.0 / SDK 0.3.15 对象位）
---------------------------------------------------------------------
  arm OLD  W53 ok=9  fail=8   A1..A6 全红（= W50 基线），R1..R8 全绿
  arm NEW  W53 ok=17 fail=0   W53 ALL-PASS
  arm OFF  W53 ok=12 fail=5   A1/A2/A3/A5 红、A4/A6（只读删除）保持绿
  磁盘侧（.NET 直读，不信 .px 自己的视图）：
    arm NEW  W53DISK ok=9 fail=0
    arm OFF  W53DISK ok=5 fail=4  ← a.txt 内容=HIJACK、ADS "adsbase :colon.txt"
                                    真实存在、d_pt / d_sp 被建出来

回归（同一台真机，同一份 SDK）
------------------------------
  · m311 真实模型（int8 bge / 1177 节点）：px1.out 与 W52 基线**逐字节相同**
    （sha256 4f27b92c…），即 shim 改动对数值零影响
  · selfcheck：11/11 ALL PASS，IOCP nfail=0
  · W50 套件在新 shim 下的读法变了（它写的是"改前契约"）：
      T2/T4/T6 变绿；T1/T3 报 "threw" —— 那个 throw 正是本轮要的行为；
      T5 仍红，因为 M184 把 mkdir 定义成 MkdirAll（已存在 ⇒ true），
      与 W50 当年的断言相反，属**另一件事**，不在本轮范围。

已知未落地（必须说清）
----------------------
  · 本轮的改动只进了**源码 + lib\win32_compat.o**。包里预编译的 7 个 exe
    （pxc/pxi/pxcheck/pxfmt/pxlint/pxlsp/pxtest）仍是改前的垫片：
    实测 `px run` 走 pxi.exe ⇒ 仍旧静默覆盖（PROBE content=[HIJACK]），
    而 `px build` 出来的 exe ⇒ 正确拒绝（content=[ORIG]）。
    ⇒ 要真正对外生效，必须重出 0.3.16（重编这 7 个 bin）。这是 W32/W36
    「包里的二进制与源码不一致」同一类问题，不能含糊过去。
  · rename 覆盖只读目标仍会 ACCESS_DENIED（POSIX 可覆盖）—— 同类问题，
    本轮**没动**，留作 W54 候选。

文件
----
  w53-winonly.px   探针（只打印观测 + 断言新契约；末行 W53 ok=N fail=M）
  w53-disk.ps1     磁盘侧判决（原始名码点 / ADS / 属性 / 日志 UTF-8）
  w53-prepare.ps1  建 >260 字符目录树（R7 用）
  w53-run.cmd      三臂编排
