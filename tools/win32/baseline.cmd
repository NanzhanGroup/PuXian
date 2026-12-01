@echo off
rem ============================================================
rem  baseline.cmd —— W33 真机时延基线（本机自建基线 + 回归比较）
rem ------------------------------------------------------------
rem  为什么需要它：
rem    Linux 服务器上只能用 wine 验（wineserver 单线程分派器，700/2000 并发
rem    的绝对时延结构性不可判，见 docs/W25_GATE_AUDIT.md）。真机的时延基线
rem    只能在真机上取 —— 这个脚本就是那一件“在真机上敲一次”的事。
rem
rem  用法：
rem    baseline.cmd            跑一次；没有基线时自动记录，有基线时比较
rem    baseline.cmd -record    重新记录基线（覆盖）
rem    baseline.cmd --quick    只跑 c=1 / c=10 两档（冒烟，30 秒内）
rem    baseline.cmd -sim-bad 1000   【仅自测】把实测值抬高 1000ms ⇒ 必须判红
rem                                 （证明比较算术真会开火；任何机器上都可重现）
rem
rem  判据（相对，不看绝对毫秒）：
rem    p50 <= 基线×tol + 10ms  （紧：最稳的指标，真回归逃不掉）
rem    p90 <= 基线×tol + 10ms  （紧）
rem    p99 <= 基线×3 + 50ms    （松：只拦粗尾回归；每档 c×10 个样本时
rem                             p99 是 1/100 尾部，受调度抳动极大）
rem    且 ok 满额、bad=0、基线本身必须是完整的一轮（base_ok 对得上）
rem    第一次跑没有基线 ⇒ 打印 NOBASE 并写基线（这一步不判红）
rem
rem  注意：
rem    · 只输出 ASCII —— cmd 代码页 437/936 会把 UTF-8 中文变乱码
rem    · 服务端用「唯一镜像名副本」跑（baseline\pxbase_srv.exe），
rem      收尾按镜像名杀，绝不会误伤你自己开的 pxi.exe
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
