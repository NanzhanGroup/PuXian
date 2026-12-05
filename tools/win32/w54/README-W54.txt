W54 -- rename(2) over a readonly target, and the 0.3.16 rebuild
================================================================

WHAT THIS IS
  The fourth member of the same family as W50/W53: a Windows call that does
  not fail loudly, it just does something else. On POSIX, rename(2) replaces
  the DIRECTORY ENTRY; the readonly bit on the target protects its CONTENT,
  not the entry. `mv src dst` onto a readonly dst succeeds on Linux.
  MoveFileExW(REPLACE_EXISTING) returns ACCESS_DENIED instead.

  Why it matters in practice: "write tmp, rename over the target" is the
  standard atomic-write idiom. It breaks the first time the destination has
  ever been marked readonly -- which is exactly what code checkouts, files
  copied off a CD, and some installers leave behind. The failure is at the
  end of the write, after the data is already on disk.

FILES
  w54-rename.px   8 assertions (A1 x3, B1, R1-R4). Prints "W54 ok=N fail=M".
                  Leaves its artifacts behind on purpose.
  w54-disk.ps1    4 disk-side judgements with .NET (content / attributes /
                  source consumed / no ghost names). Run AFTER the .px.
  w54-run.cmd     two-arm orchestration: OLD shim -> A red, NEW shim -> A green,
                  then the disk verdict.

HOW TO RUN
  w54-run.cmd [sdk_dir] [work_dir]
    sdk_dir   default D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64
              needs px.cmd, bin\pxi.exe, lib\win32_compat.o and
              lib\win32_compat.pre_w53.o (the pre-W53 object, i.e. also pre-W54)
    work_dir  default %TEMP%\w54

  Or by hand:
    px run w54-rename.px
    powershell -NoProfile -ExecutionPolicy Bypass -File w54-disk.ps1 -Work .

MEASURED (hongfuyuan, Windows 10 19045, ACP 936, 4 cores, zig 0.16.0)
  arm OLD (lib\win32_compat.pre_w53.o):    W54 ok=4 fail=4
      A1 renamed=false, dst still "OLD", src still there
      B1 write threw: io: 写入文件失败 dst_ro.txt
      R1-R4 green (the change is narrow)
  arm NEW (lib\win32_compat.o, W53+W54):   W54 ok=8 fail=0
      disk side:                             ok=4 fail=0
      dst_ro.txt = "AGAIN", ReadOnly=False, src.txt gone, no ghost names

  Same-family regression, run through the shipped binaries:
      W53 suite OLD (0.3.15 bins)  ok=8  fail=8
      W53 suite NEW (0.3.16 bins)  ok=16 fail=0   ALL-PASS

  The px.cmd argv fix (W51 trap #28), same command line:
      0.3.15: px run hello.px foo bar -> 运行时错误 [main 行328]: io: 读取文件失败 bar  (rc=1)
      0.3.16: px run hello.px foo bar -> HELLO, 普贤                                  (rc=0)

  Real model m311 (int8 bge, 1177 nodes) with the rebuilt binaries:
      DIMS [1, 4, 768] / NBYTES 12288 / HEX 24,576 chars
      HEX sha256 8b8099d15722278e... identical to the 0.3.15 baseline
      (the only line that differed was the [PuXian/gc] diagnostic, which the
       W52 run had merged in from stderr; stdout payload is byte-identical)

  selfcheck: 11/11 ALL PASS, IOCP nfail=0.

WHY THE REBUILD IS PART OF THIS ITEM
  W53 fixed the shim source but shipped only lib/win32_compat.o. On the same
  box, `px run` (the prebuilt pxi.exe inside the package) still silently
  overwrote while `px build` (linking the new object) correctly rejected.
  Two tracks, opposite answers, for one line of user code. A fix that is not
  in the shipped binaries is not a fix -- so 0.3.16 rebuilds all seven exes
  (zig cc + the same lib/*.o) and re-registers PROVENANCE.tsv.

RELEASE 0.3.16
  dist/PuXianWin-0.3.16-x86_64.zip   18,111,399 B
  sha256 fca8d398edb981d2187723af22f9e86f2edd170522ef57fa6551798a9592bada
  bin/  pxc        4,414,464  a67c1341c3e95870...
        pxi        3,868,672  cd759d44e224d1e2...
        pxcheck    3,641,856  699fadff0d5e5c29...
        pxfmt      3,500,544  9007ec9e845e6db7...
        pxlint     3,644,416  cd54a0a4a9be01b1...
        pxlsp      3,483,648  95636bc492646c38...
        pxtest     3,446,272  128636fb69405d07...
  lib/win32_compat.o  271,421  75797a8034fae670...  (source 423c7ac65e6c951a...)
  check_bin_src.sh: 7/7 OK (import table + mtime + content digest vs sources)

  Built on the real box, not cross-built on the server: the server has no
  mingw and no zig, and zig is installed on hongfuyuan. Same provenance
  discipline applies (PROVENANCE.tsv = exe hash + source digest).

OPEN / NOT DONE
  * macOS kqueue port (24 sites) -- still unstarted, no mac box to verify on.
  * ONNX performance -- out of scope by direction (no load testing).
  * QUIC -- capability gap, see docs/QUIC_WINDOWS_GAP.md.
