@echo off
rem  baseline.cmd -- W33 real-machine latency baseline (capture + compare)
rem ------------------------------------------------------------
rem  Why it exists:
rem    On the Linux server only wine is available (wineserver is a
rem    single-threaded dispatcher; absolute latency at 700/2000 concurrency
rem    is structurally unmeasurable, see docs/W25_GATE_AUDIT.md).
rem    A real-machine latency baseline can only be taken on real hardware --
rem    this script is that one thing you run once on the real machine.
rem
rem  Usage:
rem    baseline.cmd            run once; records a baseline if none, else compares
rem    baseline.cmd -record    re-record the baseline (overwrite)
rem    baseline.cmd --quick    only c=1 / c=10 tiers (smoke, under 30s)
rem    baseline.cmd -sim-bad 1000   [self-test only] raise measured value by 1000ms
rem                                 (proves the comparison arithmetic fires)
rem
rem  Criteria (relative, not absolute milliseconds):
rem    p50 <= baseline*tol + 10ms   (tight: steadiest metric, real regressions caught)
rem    p90 <= baseline*tol + 10ms   (tight)
rem    p99 <= baseline*3 + 50ms     (loose: only catches coarse tail regressions;
rem                                  with c*10 samples per tier p99 is the 1/100 tail)
rem    and ok full count, bad=0, and the baseline itself must be one complete round
rem    (base_ok must match); first run with no baseline => prints NOBASE and writes
rem    the baseline (that step is not judged red)
rem
rem  Notes:
rem    - ASCII only -- cmd code pages 437/936 turn UTF-8 Chinese into garbage
rem    - the server runs from a uniquely named copy (baseline\pxbase_srv.exe);
rem      cleanup kills by image name, so your own pxi.exe is never touched
rem ============================================================
setlocal
set "VER=@PXVER@"
set "PORT=18099"
set "MODE=check"
set "QUICK=0"
set "TOL=2.0"
set "FORCE="
set "SIMBAD=0"

:parse
if "%~1"=="" goto :run
if /I "%~1"=="-record" goto :opt_record
if /I "%~1"=="--quick" goto :opt_quick
if /I "%~1"=="-tol" goto :opt_tol
if /I "%~1"=="-sim-bad" goto :opt_simbad
goto :opt_next
:opt_record
set "MODE=record"
set "FORCE=-force"
goto :opt_next
:opt_quick
set "QUICK=1"
goto :opt_next
:opt_tol
shift
set "TOL=%~1"
:opt_simbad
shift
set "SIMBAD=%~1"
goto :opt_next
:opt_next
shift
goto :parse

:run
cd /d "%~dp0"
echo ============================================================
echo  PuXian Windows latency baseline   %VER%   mode=%MODE%
echo ============================================================
if not exist "bin\pxi.exe" goto :nopxi
if not exist "bin\win_loadgen.exe" goto :nopxi
if not exist "baseline\site\index.html" goto :nofix
if not exist "baseline\base" mkdir "baseline\base"

if not exist "baseline\pxbase_srv.exe" copy /y "bin\pxi.exe" "baseline\pxbase_srv.exe" >nul
taskkill /f /im pxbase_srv.exe >nul 2>&1
echo starting server on port %PORT% ...
start "pxbase" /b "baseline\pxbase_srv.exe" "baseline\server.px" >"baseline\server.log" 2>&1
bin\win_loadgen.exe -p %PORT% -c 1 -r 1 -u /index.html -wait 20 -quiet >nul
if errorlevel 1 goto :nosrv
echo server ready.
echo.

call :tier 1 10
call :tier 10 10
if "%QUICK%"=="1" goto :finish
call :tier 100 10
call :tier 300 10
call :tier 700 10

:finish
taskkill /f /im pxbase_srv.exe >nul 2>&1
echo.
if defined FAILED goto :bad
echo RESULT: BASELINE OK
exit /b 0
:bad
echo RESULT: BASELINE FAIL  (a CHECK line said FAIL, or a tier had bad responses)
exit /b 1

:tier
set "C=%~1"
set "R=%~2"
set "BF=baseline\base\c%C%.txt"
if "%MODE%"=="record" if exist "%BF%" del "%BF%"
echo --- tier c=%C% r=%R%
bin\win_loadgen.exe -p %PORT% -c %C% -r %R% -u /index.html -save "%BF%" -check "%BF%" -tol %TOL% -sim-bad %SIMBAD% %FORCE%
if errorlevel 3 set "FAILED=1"
if errorlevel 2 set "FAILED=1"
if errorlevel 1 set "FAILED=1"
echo.
exit /b 0

:nopxi
echo ERROR: bin\pxi.exe or bin\win_loadgen.exe missing -- unpack the whole zip.
exit /b 2
:nofix
echo ERROR: baseline\site\index.html missing -- unpack the whole zip.
exit /b 2
:nosrv
taskkill /f /im pxbase_srv.exe >nul 2>&1
echo ERROR: server did not come up on port %PORT% within 20s.
echo        see baseline\server.log
exit /b 2
