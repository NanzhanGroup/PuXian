@echo off
rem ============================================================
rem  storm.cmd -- W43 real-machine storm forensics
rem ------------------------------------------------------------
rem  Why: docs/W39_TAIL_ATTRIBUTION.md 7-1 / docs/W40_ACCEPT_STALL.md 6
rem   recorded on the wine bench that after a load storm the server
rem   "sticks": the process is alive, the port is bound, but it serves
rem   nothing (ok=0 / failconn=570).  That is an availability bug, not a
rem   performance bug, and it can only be judged on a real Windows box.
rem
rem  What it measures (all at once, same server instance):
rem    1) N rounds of c=700 r=100 (70k requests each): does round 2/3
rem       collapse to 0?
rem    2) post-storm liveness probe: right after the last round, 10 plain
rem       requests on a fresh connection -- this is exactly the ok=0 moment;
rem    3) cost of access-log-on-disk: server stderr -> file vs -> nul,
rem       same round, compare bad/failconn (bench repro: 155-166 extra).
rem
rem  Usage:
rem    storm.cmd                 default: 3 rounds c=700 r=100 + probe
rem    storm.cmd -c 300 -r 100   smaller storm
rem    storm.cmd -rounds 1       single round (smoke, ~30 s)
rem    storm.cmd -log nul        drop server stderr (control arm)
rem    storm.cmd -diag 0         do not enable PX_SERVE_DIAG
rem    storm.cmd -neg-probe      NEGATIVE CONTROL: kill the server right
rem                              before the probe -> the probe MUST report
rem                              failure, otherwise criterion (3) is a gate
rem                              that can never fire.
rem
rem  Criteria (machine judged, printed as PASS/FAIL):
rem    (1) every round ok >= 57% of c*r   (70000 -> 39900, same basis as W40)
rem    (2) round k ok >= 0.8 * round 1    ("stuck" => 0)
rem    (3) probe ok = 10 / 10
rem    (4) negative control: probe not full  (only in -neg-probe mode)
rem
rem  Exit code: 0 pass / 1 fail / 2 environment error
rem
rem  Notes (all three are W43 bench findings, keep them):
rem   * ASCII only -- cmd code page 437/936 turns UTF-8 Chinese into garbage
rem   * NO findstr: wine 8.0's findstr returns nothing at all (even on a
rem     CRLF file), so any findstr-based script is untestable on the bench.
rem     Parsing is pure `for /f` + token slicing.
rem   * NO file access inside a `call :label` subroutine: wine's cmd cannot
rem     open a relative path there ("File not found"), so all file reading
rem     stays in the main flow.  Subroutines only shuffle strings.
rem   * the server runs as a UNIQUE image copy (storm\pxstorm_srv.exe) and is
rem     killed by image name, so your own pxi.exe is never touched
rem   * port 18099 is fixed by baseline\server.px (px_serve(18099, ...))
rem ============================================================
setlocal enabledelayedexpansion
set "VER=@PXVER@"
set "C=700"
set "R=100"
set "ROUNDS=3"
set "PORT=18099"
set "LOG=file"
set "DIAG=1"
set "MODE=run"
rem 0 = auto: 57% of c*r
set "MINPERROUND=0"

:parse
if "%~1"=="" goto :run
if /i "%~1"=="-c" goto :o_c
if /i "%~1"=="-r" goto :o_r
if /i "%~1"=="-rounds" goto :o_rounds
if /i "%~1"=="-log" goto :o_log
if /i "%~1"=="-diag" goto :o_diag
if /i "%~1"=="-neg-probe" goto :o_neg
if /i "%~1"=="-min" goto :o_min
if /i "%~1"=="-h" goto :usage
if /i "%~1"=="--help" goto :usage
goto :o_next
:o_c
shift
set "C=%~1"
goto :o_next
:o_r
shift
set "R=%~1"
goto :o_next
:o_rounds
shift
set "ROUNDS=%~1"
goto :o_next
:o_log
shift
set "LOG=%~1"
goto :o_next
:o_diag
shift
set "DIAG=%~1"
goto :o_next
:o_min
shift
set "MINPERROUND=%~1"
goto :o_next
:o_neg
set "MODE=neg-probe"
goto :o_next
:o_next
shift
goto :parse

:usage
echo usage: storm.cmd [-c N] [-r N] [-rounds N] [-log file^|nul] [-diag 0^|1] [-neg-probe]
exit /b 2

:run
cd /d "%~dp0"
echo ============================================================
echo  PuXian W43 storm forensics   %VER%   mode=%MODE%
echo  c=%C% r=%R% rounds=%ROUNDS% log=%LOG% diag=%DIAG% port=%PORT%
echo ============================================================
if not exist "bin\pxi.exe" goto :noenv
if not exist "bin\win_loadgen.exe" goto :noenv
if not exist "bin\pxkill.exe" goto :noenv
if not exist "baseline\server.px" goto :noenv
if not exist "baseline\site\index.html" goto :noenv
if not exist "storm" mkdir "storm"

bin\pxkill.exe pxstorm_srv.exe >nul 2>&1
rem always refresh the copy: the image must be the one shipped in bin\
copy /y "bin\pxi.exe" "storm\pxstorm_srv.exe" >nul

set "SRVOUT=storm\srv.log"
if /i "%LOG%"=="nul" set "SRVOUT=nul"
if /i "%LOG%"=="file" type nul > "storm\srv.log"
if /i not "%DIAG%"=="0" set "PX_SERVE_DIAG=1"

echo starting server (stderr -^> %SRVOUT%) ...
start "pxstorm" /b "storm\pxstorm_srv.exe" "baseline\server.px" >"%SRVOUT%" 2>&1
bin\win_loadgen.exe -p %PORT% -c 1 -r 1 -u /index.html -wait 40 -quiet >nul 2>&1
if errorlevel 1 goto :nosrv
echo server ready.

set "OK1=0"
set "OK2=0"
set "OK3=0"
set "BAD1=0"
set "BAD2=0"
set "BAD3=0"
set "FC1=0"
set "P991=0"
set "OKP=-1"
set "P99P=0"
set "RPS=0"

rem ---- run helper state machine: I = "1".."N" for rounds, "P" for probe ----
set "I=0"
:nextrun
if /i "%I%"=="P" goto :runprobe
set /a I+=1
if %I% GTR %ROUNDS% goto :probeprep
echo.
echo -- round %I% : c=%C% r=%R% --
bin\win_loadgen.exe -p %PORT% -c %C% -r %R% -u /index.html -wait 20 -quiet >"storm\r%I%.txt" 2>&1
goto :parseout

:probeprep
set "I=P"
:runprobe
echo.
echo -- post-storm liveness probe (fresh connection, c=1 r=10) --
if /i "%MODE%"=="neg-probe" goto :killfirst
goto :doprobe
:killfirst
echo [NEG] killing server before probe on purpose ...
bin\pxkill.exe pxstorm_srv.exe >nul 2>&1
bin\win_loadgen.exe -p %PORT% -c 1 -r 1 -u /index.html -wait 2 -quiet >nul 2>&1
:doprobe
bin\win_loadgen.exe -p %PORT% -c 1 -r 10 -u /index.html -wait 10 -quiet >"storm\probe.txt" 2>&1
goto :parseout

rem ---- echo raw lines (loadgen prints RESULT / FIRSTERR / INCOMPLETE only) --
:parseout
if /i "%I%"=="P" goto :parseprobe
for /f "usebackq delims=" %%L in ("storm\r%I%.txt") do echo   %%L
for /f "usebackq tokens=1,4,5,6,9,11 delims= " %%a in ("storm\r%I%.txt") do call :setvals "%%a" "%%b" "%%c" "%%d" "%%e" "%%f"
goto :nextrun

:parseprobe
for /f "usebackq delims=" %%L in ("storm\probe.txt") do echo   %%L
for /f "usebackq tokens=1,4,5,6,9,11 delims= " %%a in ("storm\probe.txt") do call :setvals "%%a" "%%b" "%%c" "%%d" "%%e" "%%f"
bin\pxkill.exe pxstorm_srv.exe >nul 2>&1
goto :afterprobe

:afterprobe
set "REJ=?"
if /i not "%LOG%"=="file" goto :noRejCount
set "PS=$(Get-Content -LiteralPath 'storm\srv.log' ^| Select-String -SimpleMatch 'accept-reject-queue-full' ^| Measure-Object).Count"
for /f "usebackq delims=" %%n in (`powershell -NoProfile -Command "%PS%" 2^>nul`) do set "REJ=%%n"
for /f "usebackq delims=" %%L in (`powershell -NoProfile -Command "Get-Content -LiteralPath 'storm\srv.log' ^| Select-String -SimpleMatch 'px-serve:diag' ^| Select-Object -Last 3" 2^>nul`) do echo DIAG %%L
:noRejCount

echo.
echo W43-RESULT mode=%MODE% c=%C% r=%R% rounds=%ROUNDS% log=%LOG%
echo W43-ROUNDS ok1=%OK1% bad1=%BAD1% fc1=%FC1% p99_1=%P991% ok2=%OK2% bad2=%BAD2% ok3=%OK3% bad3=%BAD3% probe_ok=%OKP% probe_exp=10 reject=%REJ% rps=%RPS%

set "FAIL=0"
set "M=%MINPERROUND%"
if %M% EQU 0 set /a M=%C%*%R%*57/100
set "ROUNDSX=%ROUNDS%"
call :chk1
call :chk2
if /i "%MODE%"=="neg-probe" goto :chk4
call :chk3
goto :verdict
:chk4
call :chk4x
:verdict
if "%FAIL%"=="0" goto :pass
echo W43 STORM: FAIL
exit /b 1
:pass
echo W43 STORM: PASS
exit /b 0

rem ------------------------------------------------------------
rem  setvals: %%a=REST-of-line token1 (RESULT/FIRSTERR/..) token4=ok=..
rem  Only reached for lines that tokenized; ignore non-RESULT lines.
:setvals
set "T1=%~1"
if /i not "%T1%"=="RESULT" exit /b 0
set "V=%~2"
if "%V%"=="" set "V=ok=0"
set "OKA=%V:~3%"
set "V=%~3"
if "%V%"=="" set "V=bad=0"
set "BADA=%V:~4%"
set "V=%~4"
if "%V%"=="" set "V=failconn=0"
set "FCA=%V:~9%"
set "V=%~5"
if "%V%"=="" set "V=p99=0"
set "P99A=%V:~4%"
if /i "%I%"=="P" goto :setvals_p
if /i "%I%"=="1" set "OK1=%OKA%"
if /i "%I%"=="1" set "BAD1=%BADA%"
if /i "%I%"=="1" set "FC1=%FCA%"
if /i "%I%"=="1" set "P991=%P99A%"
if /i "%I%"=="2" set "OK2=%OKA%"
if /i "%I%"=="2" set "BAD2=%BADA%"
if /i "%I%"=="3" set "OK3=%OKA%"
if /i "%I%"=="3" set "BAD3=%BADA%"
set "V=%~6"
if "%V%"=="" set "V=rps=0"
set "RPS=%V:~4%"
exit /b 0
:setvals_p
set "OKP=%OKA%"
set "P99P=%P99A%"
exit /b 0

rem ------------------------------------------------------------
:chk1
set "BAD=0"
if %OK1% LSS %M% set "BAD=1"
if %ROUNDS% GEQ 2 if %OK2% LSS %M% set "BAD=1"
if %ROUNDS% GEQ 3 if %OK3% LSS %M% set "BAD=1"
if "%BAD%"=="0" goto :chk1ok
echo   FAIL (1) rounds below capacity basis: ok1=%OK1% ok2=%OK2% ok3=%OK3% need ^>= %M%
set "FAIL=1"
exit /b 0
:chk1ok
echo   PASS (1) every round ok ^>= %M%
exit /b 0

:chk2
set /a T2=%OK1%*8/10
set "BAD=0"
if %ROUNDS% GEQ 2 if %OK2% LSS %T2% set "BAD=1"
if %ROUNDS% GEQ 3 if %OK3% LSS %T2% set "BAD=1"
if "%BAD%"=="0" goto :chk2ok
echo   FAIL (2) round 2/3 collapsed (stuck?): ok1=%OK1% ok2=%OK2% ok3=%OK3% need2 ^>= %T2%
set "FAIL=1"
exit /b 0
:chk2ok
echo   PASS (2) round 2/3 not stuck (need ^>= %T2%)
exit /b 0

:chk3
if "%OKP%"=="10" goto :chk3ok
echo   FAIL (3) post-storm probe not served: probe_ok=%OKP%/10  ^<-- STICKY
set "FAIL=1"
exit /b 0
:chk3ok
echo   PASS (3) post-storm probe served 10/10
exit /b 0

:chk4x
if "%OKP%"=="10" goto :chk4bad
echo   PASS (4) negative control: probe correctly saw a dead server (probe_ok=%OKP%)
exit /b 0
:chk4bad
echo   FAIL (4) negative control could not fire: probe served 10/10 with server killed
set "FAIL=1"
exit /b 0

rem ------------------------------------------------------------
:noenv
echo ENV ERROR: missing bin\pxi.exe / bin\win_loadgen.exe / bin\pxkill.exe / baseline\server.px
exit /b 2

:nosrv
echo ENV ERROR: server did not become ready on port %PORT%
bin\pxkill.exe pxstorm_srv.exe >nul 2>&1
if /i "%LOG%"=="file" if exist "storm\srv.log" type "storm\srv.log"
exit /b 2
