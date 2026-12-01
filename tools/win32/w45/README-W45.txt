W45 REAL-BOX TEST KIT  (target box: hongfuyuan / 192.168.1.52)
==============================================================
Everything here is ASCII on purpose (cmd code page 936 would
mangle UTF-8). Files in this folder:

  PuXianWin-0.3.15-x86_64.zip   the package under test
                                sha256 b450f87aec51886941abfac8e3fbcb44
                                       9476c0083d0f279bc8e10866ddabe1
                                size   14763625 bytes

  w45-verify.cmd                MAIN. Double-click it.
                                Runs the whole battery, ~4-8 min.
                                Log -> D:\Temp\w45\verify-0315.log
                                plus a stamped copy in w45\archive\

  w45-zig.ps1                   fetch + verify + unpack zig 0.16.0
                                (called by w45-verify.cmd automatically;
                                 needs no admin, installs to D:\GreenApp)

  zig-setup.cmd / .ps1          OPTIONAL: put zig on the SYSTEM PATH
                                (asks for admin / UAC once)

  w45-shell.cmd                 OPTIONAL resident runner. Start it only
                                if you want the assistant to run follow-up
                                commands here by dropping job files into
                                D:\Temp\w45\jobs\ instead of asking you to
                                click each time. Close the window to stop.

What the battery does, in order
  1  zig 0.16.0: use it if present, else download (sha256 checked)
  2  verify the zip hash, unpack to D:\tmp\pxtest-0315
  3  px.cmd version + px.cmd doctor
  4  storm.cmd            3 rounds c=700 r=100, server log -> file
     storm.cmd -log nul   3 rounds, server log -> nul   (control arm)
     storm.cmd -neg-probe negative control, MUST go red
  5  selfcheck.cmd        needs a C compiler; zig provides one

Nothing outside D:\Temp\w45, D:\tmp\pxtest-0315, D:\GreenApp\zig-*
is touched. No service is installed; the storm server copy is killed
after every run (taskkill /f /im pxstorm_srv.exe).
