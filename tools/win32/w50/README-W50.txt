W50 · Windows-only 语义陷阱套件（真机：84RM-UR2N / hongfuyuan / Win10 19045）

一句话：这是「POSIX 语义一致性」套件，在 Windows 上预期 6/6 全红。
红不是回归，红是基线。任何一条变绿 = shim 语义被改动，合并前必须解释。

怎么跑（在 hongfuyuan 上，解包目录以 0.3.15 为例）：

  set PKG=D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64
  mkdir D:\Temp\w50\work
  cd /d D:\Temp\w50\work
  "%PKG%\bin\pxi.exe" D:\Temp\w50\w50-winonly.px > D:\Temp\w50\w50.out 2> D:\Temp\w50\w50.err
  pwsh -NoProfile -File D:\Temp\w50\w50-disk.ps1 -Work D:\Temp\w50\work -Deep <深层目录，可选>

为什么要两份文件：
  w50-winonly.px  只打印观测（语言内部视角）
  w50-disk.ps1    判决（.NET 直读原始名、列 ADS 数据流、看属性）

因为 Windows 会静默改写名字：尾随点/空格被剥掉、':' 之后变成数据流。
被改写的那一侧从语言内部看完全正常 —— 只有磁盘侧看得见真相。

实测结果（2026-12-04，0.3.15，hongfuyuan）：

  T1 尾随空格写 "a.txt " → a.txt 内容变 HIJACK      静默覆盖，数据丢失
  T2 mkdir("d_pt.")        → 落盘 d_pt             同一目录，两种名
  T3 写 "adsbase:colon.txt"→ adsbase 0 字节 + 数据流 colon.txt 7 字节
  T4 只读文件 remove()     → 抛 "fs: 删除失败"，文件仍在
  T5 mkdir 已存在          → 第二次返回 true
  T6 mkdir("d_sp ")        → 落盘 d_sp
  T7 深层路径 + 尾随点      → 落盘 dotdir（带 \\?\ 也一样，NTFS 仍剥尾点）

  W50 ok=0 fail=6

补充（控制台编码，独立证据，见 evidence/W50/console-codepage.txt）：
  系统 ACP=936，pxi.exe 不调 SetConsoleOutputCP、不调 WriteConsoleW，
  print 走 printf → 裸 UTF-8 字节；控制台按 936 解码 ⇒ 中文全部乱码。
  用 ReadConsoleOutputCharacterW 直读控制台缓冲区取证：
  "中文·测试 ★ → ° 度数 花体" 实际显示为 "涓枃路娴嬭瘯 鈽?鈫?掳 搴︽暟 鑺变綋"。
  连 [PuXian/gc] 的诊断行本身也是乱码 —— 中文 Windows 用户看到的第一句话就是烂的。
