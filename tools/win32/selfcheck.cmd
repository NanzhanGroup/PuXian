@echo off
rem ============================================================
rem  selfcheck.cmd -- PuXian (PuXian/普贤) Windows capability self-check  v@PXVER@
rem ------------------------------------------------------------
rem  WHY: the Linux build server can only verify against wine, and wine has
rem  structural limits (wineserver is a single-threaded dispatcher; cmd.exe's
rem  CreateFileW rejects >MAX_PATH; see docs/W25_GATE_AUDIT.md). This script is
rem  the ONE thing to run on a REAL Windows box: it builds and runs 6
rem  self-asserting programs and tells you which capability works.
rem
rem  Usage:   selfcheck.cmd            (build + run each case)
rem           selfcheck.cmd -keep      (keep .exe after run)
rem
rem  Output: one PASS/FAIL line per case + a summary. Exit code 0 = all pass.
rem
rem  NOTE 1: the name is selfcheck, not "verify" -- Windows has a BUILT-IN
rem  `verify on|off` command and wine's cmd resolves the bare name to it
rem  ("Verify must be ON or OFF", verified 2026-12-01 12:17).
rem  NOTE 2: all messages are ASCII on purpose (cmd code page 437/936 would
rem  turn UTF-8 Chinese into mojibake). Expected substrings are ASCII only,
rem  for the same reason -- do NOT put Chinese in the anchors below.
rem ============================================================
setlocal EnableExtensions EnableDelayedExpansion
set "PX_VERSION=@PXVER@"
set "PXROOT=%~dp0"
if "%PXROOT:~-1%"=="\" set "PXROOT=%PXROOT:~0,-1%"
set "VW=%PXROOT%\verify"
set "OUT=%VW%\build"
set "PASS=0"
set "FAIL=0"
set "KEEP=0"
if /i "%~1"=="-keep" set "KEEP=1"

if not exist "%OUT%" mkdir "%OUT%" >nul 2>&1

echo ============================================================
echo  PuXian Windows capability self-check  %PX_VERSION%
echo  root: %PXROOT%
echo ============================================================
echo.

call :check hello    "HELLO"             hello.px
call :check trycatch "W01 TRY/CATCH ALL PASSED" w01_trycatch.px
call :check afunix   "W08"               w08_afunix.px
call :check paths    "PATHS OK"          paths.px
call :check spawn    "W13 DONE"          w13_spawn_gc.px
call :check net      "NET OK"            net.px
call :tools
call :probe_iocp

echo ============================================================
if "%FAIL%"=="0" (
  echo  RESULT: ALL PASS   -- %PASS% cases
  echo ============================================================
  endlocal & exit /b 0
)
echo  RESULT: %PASS% PASS / %FAIL% FAIL
echo  ^(quote the failing case's output when reporting a bug^)
echo ============================================================
endlocal & exit /b 1

rem ------------------------------------------------------------
rem  :check <name> <expect-substring> <source>
rem ------------------------------------------------------------
:check
set "NAME=%~1"
set "WANT=%~2"
set "SRC=%~3"
echo [case] %NAME%  ^(%SRC%^)
call "%PXROOT%\px.cmd" build "%VW%\%SRC%" -o "%OUT%\%NAME%.exe" >"%OUT%\%NAME%.build.log" 2>&1
if not exist "%OUT%\%NAME%.exe" (
  echo   FAIL: build failed -- see "%OUT%\%NAME%.build.log"
  type "%OUT%\%NAME%.build.log" 2>nul | more +0
  set /a FAIL+=1
  goto :eof
)
"%OUT%\%NAME%.exe" >"%OUT%\%NAME%.run.log" 2>&1
set "RC=!ERRORLEVEL!"
set "FOUND=0"
findstr /C:"%WANT%" "%OUT%\%NAME%.run.log" >nul 2>&1
if not errorlevel 1 set "FOUND=1"
if "%FOUND%"=="1" if "%RC%"=="0" (
  echo   PASS  ^(rc=0, found "%WANT%"^)
  set /a PASS+=1
) else (
  echo   FAIL  ^(rc=%RC%, want "%WANT%"^)
  echo   ---- last 15 lines ----
  type "%OUT%\%NAME%.run.log" 2>nul
  set /a FAIL+=1
)
if "%KEEP%"=="0" del /q "%OUT%\%NAME%.exe" >nul 2>&1
goto :eof

rem ------------------------------------------------------------
rem  :probe_iocp -- IOCP (completion port) probe. NOT counted in PASS/FAIL.
rem  Why a separate diagnostic: whether docs/IOCP_DESIGN.md option B (a
rem  completion-port backend inside the shim) is worth building depends on ONE
rem  fact about the real machine: does AcceptEx post a completion packet, and
rem  does CancelIoEx report ERROR_OPERATION_ABORTED(995)?
rem  wine 8.0 (our CI): AcceptEx never posts (err=258) and cancel reports 997
rem  => "IOCP RESULT: nfail=2". A REAL Windows box should print nfail=0.
rem  Please send the two "IOCP ..." lines back when reporting.
rem ------------------------------------------------------------
:probe_iocp
echo [diag] iocp  (completion port probe -- not counted in PASS/FAIL)
if not exist "%VW%\iocp_probe.c" (
  echo   SKIP: verify\iocp_probe.c missing
  goto :eof
)
call :detect_cc
if not defined CC (
  echo   SKIP: no C compiler found ^(the probe itself is C^)
  goto :eof
)
%CC% -O2 -o "%OUT%\iocp_probe.exe" "%VW%\iocp_probe.c" -lws2_32 -lmswsock >"%OUT%\iocp.build.log" 2>&1
if not exist "%OUT%\iocp_probe.exe" (
  echo   SKIP: probe build failed -- see "%OUT%\iocp.build.log"
  type "%OUT%\iocp.build.log" 2>nul
  goto :eof
)
"%OUT%\iocp_probe.exe" >"%OUT%\iocp.run.log" 2>&1
set "IRC=!ERRORLEVEL!"
type "%OUT%\iocp.run.log" 2>nul
echo   IOCP exit=!IRC!  ^(wine expects 2; a real Windows box should expect 0^)
if "%KEEP%"=="0" del /q "%OUT%\iocp_probe.exe" >nul 2>&1
goto :eof

rem ------------------------------------------------------------
rem  :detect_cc -- same order as px.cmd (PX_CC, mingw on PATH, zig on PATH)
rem ------------------------------------------------------------
:detect_cc
set "CC="
if defined PX_CC set "CC=%PX_CC%"
if not defined CC (
  where x86_64-w64-mingw32-gcc >nul 2>nul
  if not errorlevel 1 set "CC=x86_64-w64-mingw32-gcc"
)
if not defined CC (
  where zig >nul 2>nul
  if not errorlevel 1 set "CC=zig cc -target x86_64-windows-gnu"
)
goto :eof

rem ------------------------------------------------------------
rem  :tools -- 7 个原生工具 exe 能否在本机启动
rem  为什么单列一条：这些是 B 目标（在 Windows 上编码开发）的实体，
rem  任何一个在本机起不来（缺 DLL / 架构不对 / 被杀软拦）都要立刻看见。
rem  ⚠️ 刻意**不用 for 循环**：wine 的 cmd 处理 `for %%T in (...) do (...)` 嵌套
rem  会漏展开（实测 `%%T` 退化成 `%T`、`do` 被当命令），真机与台架行为不一致。
rem  展开成 7 次 call 最笨也最稳。
rem ------------------------------------------------------------
:tools
echo [case] tools  (7 binaries respond to --version)
set "TOOLSOK=1"
call :toolone pxc
call :toolone pxi
call :toolone pxfmt
call :toolone pxlint
call :toolone pxlsp
call :toolone pxcheck
call :toolone pxtest
if "%TOOLSOK%"=="1" (
  echo   PASS  ^(all 7 binaries ran^)
  set /a PASS+=1
) else (
  echo   FAIL  ^(see above^)
  set /a FAIL+=1
)
goto :eof

:toolone
if not exist "%PXROOT%\bin\%~1.exe" (
  echo   MISSING: bin\%~1.exe
  set "TOOLSOK=0"
  goto :eof
)
"%PXROOT%\bin\%~1.exe" --version >"%OUT%\tool_%~1.log" 2>&1
if errorlevel 1 (
  echo   FAIL: %~1.exe --version
  type "%OUT%\tool_%~1.log" 2>nul
  set "TOOLSOK=0"
  goto :eof
)
echo   %~1 ok
goto :eof
