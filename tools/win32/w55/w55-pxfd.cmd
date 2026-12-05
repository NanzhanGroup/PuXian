@echo off
rem =====================================================================
rem  W55 真机复现：pxfd（PuXian 写的下载器）在 Windows 上的编译与运行
rem  用法：
rem     w55-pxfd.cmd <pxfd 源目录> <HTTP 源前缀> [--matrix]
rem  例：
rem     w55-pxfd.cmd D:\tmp\pxfd http://192.168.1.5:8901 --matrix
rem  <HTTP 源前缀> 需提供：small.txt（小文件）、big.bin（>=8 MiB，支持 Range）
rem  本脚本只做「能复现的判据」，不做压测。
rem =====================================================================
setlocal enabledelayedexpansion
set PX=%~dp0..\..\..\tools\win32\px.cmd
if not exist "%PX%" set PX=D:\tmp\pxtest-0316\px.cmd
set SRC=%~1
set ORIGIN=%~2
set MODE=%~3
if "%SRC%"=="" ( echo 用法: w55-pxfd.cmd ^<pxfd 源目录^> ^<HTTP 源前缀^> [--matrix] & exit /b 2 )
set LOG=%~dp0w55-result.log
echo ==== W55 pxfd on Windows ==== > "%LOG%"
echo src=%SRC% origin=%ORIGIN% >> "%LOG%"

echo [1] 分隔符判据（陷阱 #32）：反斜杠应当失败、正斜杠应当成功
pushd "%SRC%"
call "%PX%" build src\main.px > "%TEMP%\w55_bs.txt" 2>&1
findstr /C:"E3005" "%TEMP%\w55_bs.txt" >nul && (echo   [OK]   反斜杠路径 => E3005（符合预期）>> "%LOG%") || (echo   [FAIL] 反斜杠路径竟然编过了 —— 该缺陷已修，请更新台账>> "%LOG%")
call "%PX%" build src/main.px > "%TEMP%\w55_fs.txt" 2>&1
findstr /C:"build OK" "%TEMP%\w55_fs.txt" >nul && (echo   [OK]   正斜杠路径 => build OK>> "%LOG%") || (echo   [FAIL] 正斜杠路径也编不过>> "%LOG%")
set EXE=%SRC%\src\build\main.exe

echo [2] 协程错误隔离（陷阱 #33）：Windows 预期进程被打死
call "%PX%" build "%~dp0repro-coro-spawn.px" > "%TEMP%\w55_coro.txt" 2>&1
"%~dp0build\repro-coro-spawn.exe" > "%TEMP%\w55_coro_run.txt" 2>&1
echo   exit=!ERRORLEVEL!（Linux 上应能看到 HOST-ALIVE-1；Windows 上多半是 -1073741784）>> "%LOG%"
findstr /C:"HOST-ALIVE-1" "%TEMP%\w55_coro_run.txt" >nul && (echo   [OK]   宿活在（隔离生效）>> "%LOG%") || (echo   [BUG]  宿主被打死（隔离未生效）>> "%LOG%")

if /i not "%MODE%"=="--matrix" goto done

echo [3] 功能矩阵（源=%ORIGIN%）
if "%ORIGIN%"=="" ( echo   跳过：未给 HTTP 源 & goto done )
"%EXE%" version >nul 2>&1 && (echo   [OK]   version>> "%LOG%") || (echo   [FAIL] version>> "%LOG%")
"%EXE%" get %ORIGIN%/small.txt -o small.txt -d "%SRC%\out\w55" >nul 2>&1 && (echo   [OK]   单连接 get>> "%LOG%") || (echo   [FAIL] 单连接 get>> "%LOG%")
"%EXE%" get %ORIGIN%/big.bin -o big.bin -d "%SRC%\out\w55" -x 4 >nul 2>&1 && (echo   [OK]   多连接分段>> "%LOG%") || (echo   [FAIL] 多连接分段>> "%LOG%")
"%EXE%" get %ORIGIN%/small.txt -o 中文.txt -d "%SRC%\out\w55\dir with space" >nul 2>&1 && (echo   [OK]   中文名+空格目录>> "%LOG%") || (echo   [FAIL] 中文名+空格目录>> "%LOG%")
"%EXE%" get %ORIGIN%/small.txt -o ck.txt -d "%SRC%\out\w55" --checksum sha256:0000000000000000000000000000000000000000000000000000000000000000 >nul 2>&1
if !ERRORLEVEL! NEQ 0 (echo   [OK]   checksum 不符被判红>> "%LOG%") else (echo   [FAIL] checksum 不符却没判红>> "%LOG%")
echo   -- 以下两项在 Linux 上本来就红（源码↔运行时契约漂移，不是 Windows 的账）
"%EXE%" dash %ORIGIN%/stream.mpd -o dash.mp4 -d "%SRC%\out\w55" >nul 2>&1 && (echo   [OK]   DASH>> "%LOG%") || (echo   [红-Linux同红] DASH>> "%LOG%")
echo   -- HTTPS 预期失败（陷阱 #34：没有 Windows CA 路径）
"%EXE%" get https://example.com/ -o ex.html -d "%SRC%\out\w55" > "%TEMP%\w55_https.txt" 2>&1
findstr /C:"R1010" "%TEMP%\w55_https.txt" >nul && (echo   [已知] HTTPS => R1010 无 CA>> "%LOG%") || (echo   [?]    HTTPS 竟然通了 —— CA 候选已加，更新台账>> "%LOG%")
popd

:done
echo 结果写入 %LOG%
type "%LOG%"
exit /b 0
