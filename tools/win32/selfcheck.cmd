@echo off
rem ============================================================
rem  selfcheck.cmd -- PuXian (PuXian) Windows capability self-check  v@PXVER@
rem ------------------------------------------------------------
rem  WHY: the Linux build server can only verify against wine, and wine has
rem  structural limits (wineserver is a single-threaded dispatcher; cmd.exe's
rem  CreateFileW rejects >MAX_PATH; see docs/W25_GATE_AUDIT.md). This script is
rem  the ONE thing to run on a REAL Windows box: it builds and runs 8
rem  self-asserting programs (six on the compiled track + the same path case and a
rem  BOM case on the interpreter track) plus an 8-binary toolchain check.
rem
rem  Usage:   selfcheck.cmd                 build + run every case
rem           selfcheck.cmd -keep           keep the .exe after running
rem           selfcheck.cmd -only <name>    run a single case (hello/trycatch/
rem                                         afunix/paths/spawn/net/bom/crlf/
rem                                         tools/interp/bomi)
rem
rem  Output: one line per case (PASS/FAIL) + a summary table. Exit code:
rem          0 = all cases passed        1 = at least one FAIL or a case went
rem          missing (INCOMPLETE)        2 = bad command line
rem
rem  FAIL-CLOSED RULE (0.3.5): the summary line now prints "PASS/EXPECT", and a
rem  case that produces neither PASS nor FAIL is reported as INCOMPLETE. 0.3.4
rem  printed "RESULT: ALL PASS -- 5 cases" while 2 of 7 cases printed nothing at
rem  all -- a false green. Never again: a missing case is a failure.
rem
rem  NOTE 1: the name is selfcheck, not "verify" -- Windows has a BUILT-IN
rem  `verify on|off` command and wine's cmd resolves the bare name to it
rem  ("Verify must be ON or OFF", verified 2026-12-01 12:17).
rem  NOTE 2: all messages are ASCII on purpose (cmd code page 437/936 would
rem  turn UTF-8 Chinese into mojibake). Expected substrings are ASCII only.
rem  NOTE 3: no pipes and no `for` loops inside blocks -- wine's cmd mis-expands
rem  both (verified 2026-12-01). Plain `call` + `goto` only.
rem ============================================================
setlocal EnableExtensions EnableDelayedExpansion
set "PX_VERSION=@PXVER@"
set "PXROOT=%~dp0"
if "%PXROOT:~-1%"=="\" set "PXROOT=%PXROOT:~0,-1%"
set "VW=%PXROOT%\verify"
set "OUT=%VW%\build"
set "PASS=0"
set "FAIL=0"
set "NCASE=0"
set "EXPECT=11"
set "KEEP=0"
set "ONLY="
set "SUMMARY="

:args
if "%~1"=="" goto args_done
if /i "%~1"=="-keep" ( set "KEEP=1" & shift & goto args )
if /i "%~1"=="-only" ( set "ONLY=%~2" & shift & shift & goto args )
echo selfcheck: unknown option %~1
exit /b 2
:args_done

if not exist "%OUT%" mkdir "%OUT%" >nul 2>&1

echo ============================================================
echo  PuXian Windows capability self-check  %PX_VERSION%
echo  root: %PXROOT%
echo  cwd : %CD%
echo ============================================================
echo.

call :check hello    "HELLO"                    hello.px
call :check trycatch "W01 TRY/CATCH ALL PASSED" w01_trycatch.px
call :check afunix   "W08"                      w08_afunix.px
call :check paths    "PATHS OK"                 paths.px
call :check spawn    "W13 DONE"                 w13_spawn_gc.px
call :check net      "NET OK"                   net.px
rem W37: a source file saved as "UTF-8 with BOM" (Notepad / VS Code default) used
rem to fail on BOTH tracks with a message that pointed at 'print' instead of at the
rem encoding. Two cases, because pxc.exe and pxi.exe are different binaries: 'bom'
rem builds it, 'bomi' interprets it.
call :check bom    "BOM OK"                     bom.px
call :check crlf   "CRLF OK"                    crlf.px
rem W36: the interpreter track (bin\pxi.exe) is a DIFFERENT code path from the
rem compiled one; 0.3.9 shipped a pre-W11 pxi.exe (imports CRT _mkdir) and every
rem non-ASCII path landed as mojibake on a real ACP=936 box while wine stayed green.
call :check_ip interp "PATHS OK" paths.px
call :check_ip bomi   "BOM OK"   bom.px
call :tools
call :probe_iocp

echo.
echo ============================================================
echo  summary
if defined SUMMARY echo !SUMMARY!
set /a TOTAL=PASS+FAIL
rem -only <name> runs ONE case on purpose -> the "all EXPECT cases reported" rule
rem must not turn a deliberate single-case run into INCOMPLETE (0.3.11 fix:
rem `-only interp` used to print "RESULT: INCOMPLETE -- 1 of 8" with exit 1).
if defined ONLY goto summary_only
if not "%TOTAL%"=="%EXPECT%" goto incomplete

if not "%FAIL%"=="0" goto somefail
if not "%PASS%"=="%EXPECT%" goto incomplete
echo  RESULT: ALL PASS   -- %PASS%/%EXPECT% cases
echo ============================================================
endlocal & exit /b 0

:summary_only
if "%PASS%"=="0" goto incomplete
if not "%FAIL%"=="0" goto somefail
echo  RESULT: ALL PASS   -- %PASS%/%TOTAL% ("-only %ONLY%": single case, not a full run)
echo ============================================================
endlocal & exit /b 0

:somefail
echo  RESULT: %PASS% PASS / %FAIL% FAIL   -- of %EXPECT% cases
echo  ^(quote the failing case's block above when reporting a bug^)
echo ============================================================
endlocal & exit /b 1

:incomplete
echo  RESULT: INCOMPLETE  -- %PASS% PASS / %FAIL% FAIL / %TOTAL% reported of %EXPECT%
echo  A case that printed neither PASS nor FAIL is a BUG in this script or a
echo  crash of cmd/console -- report the whole run, do not read it as success.
echo ============================================================
endlocal & exit /b 1

rem ------------------------------------------------------------
rem  :check <name> <expect-substring> <source>
rem ------------------------------------------------------------
:check
set "NAME=%~1"
set "WANT=%~2"
set "SRC=%~3"
set /a NCASE+=1
if defined ONLY if /i not "%ONLY%"=="%NAME%" goto :eof
echo [case %NCASE%/%EXPECT%] %NAME%  (verify\%SRC%)
set "EXE=%OUT%\%NAME%.exe"
set "BLOG=%OUT%\%NAME%.build.log"
set "RLOG=%OUT%\%NAME%.run.log"
if exist "%EXE%" del /q "%EXE%" >nul 2>&1
if exist "%RLOG%" del /q "%RLOG%" >nul 2>&1
call "%PXROOT%\px.cmd" build "%VW%\%SRC%" -o "%EXE%" >"%BLOG%" 2>&1
set "BRC=!ERRORLEVEL!"
if not exist "%EXE%" goto build_failed
for %%S in ("%EXE%") do set "ESZ=%%~zS"

"%EXE%" >"%RLOG%" 2>&1
set "RC=!ERRORLEVEL!"
set "LSZ=0"
if exist "%RLOG%" for %%S in ("%RLOG%") do set "LSZ=%%~zS"
set "FOUND=0"
findstr /C:"%WANT%" "%RLOG%" >nul 2>&1
if not errorlevel 1 set "FOUND=1"
if "%FOUND%"=="1" if "%RC%"=="0" goto case_pass
goto case_fail

:case_pass
echo   PASS  rc=0  exe=!ESZ!B  log=!LSZ!B  found "%WANT%"
set /a PASS+=1
set "SUMMARY=!SUMMARY!  %NAME%:PASS"
goto case_done

:case_fail
echo   FAIL  rc=!RC!  found=!FOUND!  exe=!ESZ!B  log=!LSZ!B  (want "%WANT%")
echo   ---- run output: "%RLOG%" ----
if exist "%RLOG%" type "%RLOG%"
set /a FAIL+=1
set "SUMMARY=!SUMMARY!  %NAME%:FAIL(rc=!RC!,found=!FOUND!)"
goto case_done

:build_failed
echo   FAIL  build rc=!BRC!  -- no exe produced
echo   ---- build log: "%BLOG%" ----
if exist "%BLOG%" type "%BLOG%"
set /a FAIL+=1
set "SUMMARY=!SUMMARY!  %NAME%:FAIL(build rc=!BRC!)"

:case_done
if "%KEEP%"=="0" if exist "%EXE%" del /q "%EXE%" >nul 2>&1
goto :eof

rem ------------------------------------------------------------
rem  :check_interp -- the SAME path case, but on the interpreter track.
rem  Why it must exist: `px run` / `bin\pxi.exe` is not the compiled path -- it
rem  is a separate binary with its own build history. 0.3.9's pxi.exe turned out
rem  to be a pre-W11 artifact (CRT _mkdir / ANSI, ACP-decoded) so Chinese names
rem  were written as mojibake on a real 936-codepage box, while every compiled
rem  case stayed green and wine could not see it (wine ACP = 65001).
rem  The disk-side codepoint check still has to be done from PowerShell by hand
rem  (see docs/W35_PXI_ACP.md) -- a .px that reads back its own list_dir is
rem  self-consistent and would bless its own mojibake.
rem ------------------------------------------------------------
:check_ip
rem  %1 = case name   %2 = expected substring   %3 = source under verify\
set "NAME=%~1"
set "WANT=%~2"
set "SRC=%~3"
set /a NCASE+=1
if defined ONLY if /i not "%ONLY%"=="%NAME%" goto :eof
echo [case %NCASE%/%EXPECT%] !NAME!  (bin\pxi.exe verify\%SRC%)
if not exist "%PXROOT%\bin\pxi.exe" goto interp_missing
set "RLOG=%OUT%\!NAME!.run.log"
if exist "%RLOG%" del /q "%RLOG%" >nul 2>&1
"%PXROOT%\bin\pxi.exe" "%VW%\%SRC%" >"%RLOG%" 2>&1
set "RC=!ERRORLEVEL!"
set "LSZ=0"
if exist "%RLOG%" for %%S in ("%RLOG%") do set "LSZ=%%~zS"
set "FOUND=0"
findstr /C:"%WANT%" "%RLOG%" >nul 2>&1
if not errorlevel 1 set "FOUND=1"
if "%FOUND%"=="1" if "%RC%"=="0" goto interp_pass
goto interp_fail

:interp_pass
echo   PASS  rc=0  log=!LSZ!B  found "%WANT%"
set /a PASS+=1
set "SUMMARY=!SUMMARY!  !NAME!:PASS"
goto :eof

:interp_fail
echo   FAIL  rc=!RC!  found=!FOUND!  log=!LSZ!B  (want "%WANT%")
echo   ---- run output: "%RLOG%" ----
if exist "%RLOG%" type "%RLOG%"
set /a FAIL+=1
set "SUMMARY=!SUMMARY!  !NAME!:FAIL(rc=!RC!,found=!FOUND!)"
goto :eof

:interp_missing
echo   FAIL  bin\pxi.exe is missing
set /a FAIL+=1
set "SUMMARY=!SUMMARY!  !NAME!:FAIL(no pxi.exe)"
goto :eof

rem ------------------------------------------------------------
rem  :probe_iocp -- IOCP (completion port) probe. NOT counted in PASS/FAIL.
rem  Honest label: it is a DIAGNOSTIC, not a gate. The gate-worthy part of IOCP
rem  is covered by the network case; the probe answers the narrower design
rem  question "can a completion-port backend be built here".
rem  wine 8.0 with the v2 probe (W32) prints "IOCP RESULT: nfail=0" -- the v1
rem  probe's two failures were probe bugs, not platform limits. Please still
rem  send the two "IOCP ..." lines back: numbers from a real box are the point.
rem ------------------------------------------------------------
:probe_iocp
echo [diag ] iocp  (completion port probe -- not counted in PASS/FAIL)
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
if exist "%OUT%\iocp.run.log" type "%OUT%\iocp.run.log"
echo   IOCP exit=!IRC!  ^(0 = completion ports fully usable on this box^)
if "%KEEP%"=="0" if exist "%OUT%\iocp_probe.exe" del /q "%OUT%\iocp_probe.exe" >nul 2>&1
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
rem  :tools -- 7 native tool exe: can they even start on this box?
rem  These are the substance of goal B (develop ON Windows): any one of them
rem  failing to start (missing DLL / wrong arch / AV block) must be visible.
rem  Deliberately NO `for` loop: wine's cmd mis-expands nested for-in-do.
rem ------------------------------------------------------------
:tools
set /a NCASE+=1
if defined ONLY if /i not "%ONLY%"=="tools" goto :eof
echo [case %NCASE%/%EXPECT%] tools  (7 binaries respond to --version)
set "TOOLSOK=1"
call :toolone pxc
call :toolone pxi
call :toolone pxfmt
call :toolone pxlint
call :toolone pxlsp
call :toolone pxcheck
call :toolone pxtest
if "%TOOLSOK%"=="1" (
  echo   PASS  all 7 binaries ran
  set /a PASS+=1
  set "SUMMARY=!SUMMARY!  tools:PASS"
) else (
  echo   FAIL  see above
  set /a FAIL+=1
  set "SUMMARY=!SUMMARY!  tools:FAIL"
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
