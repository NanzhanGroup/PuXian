W49 -- Windows file-system semantics battery
=============================================
WHAT THIS IS
  A FUNCTIONAL check (no load, no storm, no concurrent connections).
  It pins down where Windows and POSIX disagree on file-system semantics,
  which is the class of bug that "does not throw, just does something else".

  9 groups / 15 assertions:
    A  trailing dot  / trailing space in name   (Win32 silently strips)
    B  reserved device names  CON / NUL         (writes go to the null device)
    C  case insensitivity    a.txt == A.txt      (POSIX: two files)
    D  mixed separators      "dir\sub/leaf"      (backslash is a char on POSIX)
    E  single-component length limit (255 UTF-16; a DIFFERENT limit from 260)
    F  unlink a read-only file                   (POSIX yes; Win32 ACCESS_DENIED)
    G  rename onto an existing target            (POSIX overwrites; silences data loss)
    H  names with cmd metachars  %  !  &
    I  non-ASCII output bytes (ACP=936 console / redirected file)
    L  mkdir on an existing dir (idempotent?)
    I2 illegal chars  ':' (ADS!) and '*'
    M  long path + trailing dot  -> ghost directory check
       (shim adds \\?\ only when len >= MAX_PATH-12, so the SAME mkdir has
        two different name semantics depending on path LENGTH -- group M is
        designed to expose that split; verdict comes from the disk side)

TWO TRACKS + DISK SIDE
  track A  bin\pxi.exe  (interpreter)
  track B  px.cmd build -> exe  (compiled)
  Disk side (w49-disk.ps1) is the real judge:
    - real names via .NET, with UTF-16 code points printed as numbers
      (mojibake shows up as numbers, not as "looks fine to me")
    - attributes (ReadOnly)
    - GHOST scan: any entry whose name ends with '.' or ' '
    - the log is decoded BOTH as UTF-8 and as GBK(936)
  Lesson from W35: a .px that reads back its own list_dir is self-consistent
  and will bless its own mojibake. Always judge from the disk side.

HOW TO RUN
  double-click  D:\Temp\w49\w49-run.cmd
  (or let the resident runner do it: a job002 is queued in D:\Temp\w45\jobs)

OUTPUTS  (all in D:\Temp\w49)
  fsedge-ip.log     fsedge-bt.log     fsedge-build.log
  disk-ip.txt       disk-bt.txt

EXPECTED DIFFERENCES linux bench vs this Windows box
  C1 (case)      Linux FAIL / Windows expect PASS
  D1 (separator) Linux FAIL / Windows expect PASS
  A1 A2          both PASS, but the OBSERVED names differ:
                 Linux creates a literal "t_pt." ; Windows strips to "t_pt"
  F1             Linux remove succeeds ; Windows may throw EACCES
                 (either is accepted, but the two must be CONSISTENT on disk)
  I2 colon       Linux makes a real file ; Windows may silently create an
                 alternate data stream (file "t_ill" + stream ":colon.txt")
                 -> file NOT visible in the directory listing. Disk side decides.

BASELINE ALREADY RUN ON THE LINUX BENCH (2026-12-01 23:5x, bootstrap/pxi)
  15 PASS / 2 FAIL, the 2 FAIL being exactly C1 and D1 (correct on Linux).
  So: syntax is proven, the battery is runnable, and any extra FAIL on the
  Windows box is a real Windows-side finding.
