@echo off
rem ============================================================
rem  w49-run.cmd -- W49 file-system semantics battery (functional, NO load)
rem  Two tracks (interp pxi.exe / compiled via px.cmd) + disk-side check.
rem  Outputs in D:\Temp\w49\ : fsedge-ip.log fsedge-bt.log
rem                             fsedge-build.log disk-ip.txt disk-bt.txt
rem  Usage: w49-run.cmd [nopause]
rem ============================================================
setlocal enabledelayedexpansion
set "W49=D:\Temp\w49"
set "ZIP=D:\Temp\w45\PuXianWin-0.3.15-x86_64.zip"
set "PKGROOT="

echo == W49 file-system semantics battery ==
echo.

rem ---- 1) locate package root ----
if exist "D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64\bin\pxi.exe" set "PKGROOT=D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64"
if not defined PKGROOT if exist "D:\tmp\w43\PuXianWin-0.3.15-x86_64\bin\pxi.exe" set "PKGROOT=D:\tmp\w43\PuXianWin-0.3.15-x86_64"
if not defined PKGROOT if exist "D:\tmp\w45\PuXianWin-0.3.15-x86_64\bin\pxi.exe" set "PKGROOT=D:\tmp\w45\PuXianWin-0.3.15-x86_64"
if not defined PKGROOT if exist "%ZIP%" (
  echo [pkg] unpacking "%ZIP%" ...
  if not exist "D:\tmp\pxtest-0315" mkdir "D:\tmp\pxtest-0315" >nul 2>&1
  tar.exe -xf "%ZIP%" -C "D:\tmp\pxtest-0315"
  if exist "D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64\bin\pxi.exe" set "PKGROOT=D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64"
)
if not defined PKGROOT (
  echo [FAIL] cannot locate PuXianWin-0.3.15-x86_64 ^(no unpacked copy, no zip^)
  goto theend
)
echo [pkg] root = %PKGROOT%
if exist "%PKGROOT%\bin\pxi.exe" echo [pkg] pxi  = present
if exist "%PKGROOT%\px.cmd" echo [pkg] px   = present
echo.

rem ---- 2) clean work dirs ----
if exist "%W49%\work" rmdir /s /q "%W49%\work" >nul 2>&1
mkdir "%W49%\work\ip" >nul 2>&1
mkdir "%W49%\work\bt" >nul 2>&1
del /q "%W49%\fsedge-ip.log" "%W49%\fsedge-bt.log" "%W49%\fsedge-build.log" "%W49%\disk-ip.txt" "%W49%\disk-bt.txt" >nul 2>&1

rem ---- 3) track A: interpreter ----
echo [track] interp : bin\pxi.exe
cd /d "%W49%\work\ip"
"%PKGROOT%\bin\pxi.exe" "%W49%\w49-fsedge.px" > "%W49%\fsedge-ip.log" 2>&1
set "RCIP=!ERRORLEVEL!"
echo [track] interp rc=!RCIP!
echo.

rem ---- 4) track B: compiled ----
echo [track] build  : px.cmd build
cd /d "%W49%\work\bt"
call "%PKGROOT%\px.cmd" build "%W49%\w49-fsedge.px" -o "%W49%\work\bt\fsedge.exe" > "%W49%\fsedge-build.log" 2>&1
set "RCB=!ERRORLEVEL!"
echo [track] build rc=!RCB!
if exist "%W49%\work\bt\fsedge.exe" (
  cd /d "%W49%\work\bt"
  fsedge.exe > "%W49%\fsedge-bt.log" 2>&1
  set "RCBT=!ERRORLEVEL!"
  echo [track] built  rc=!RCBT!
) else (
  echo [track] BUILD FAILED -- see fsedge-build.log
  echo [track] build log tail:
  if exist "%W49%\fsedge-build.log" more +0 "%W49%\fsedge-build.log"
)
echo.

rem ---- 5) disk side (real names + dual-decode) ----
echo [disk] ip ...
powershell -NoProfile -ExecutionPolicy Bypass -File "%W49%\w49-disk.ps1" -Dir "%W49%\work\ip" -Log "%W49%\fsedge-ip.log" > "%W49%\disk-ip.txt" 2>&1
echo [disk] bt ...
powershell -NoProfile -ExecutionPolicy Bypass -File "%W49%\w49-disk.ps1" -Dir "%W49%\work\bt" -Log "%W49%\fsedge-bt.log" > "%W49%\disk-bt.txt" 2>&1
echo.

rem ---- 6) summary ----
set "PIP=0"
set "FIP=0"
set "PBT=0"
set "FBT=0"
if exist "%W49%\fsedge-ip.log" for /f %%C in ('findstr /B /C:"PASS " "%W49%\fsedge-ip.log" ^| find /c /v ""') do set "PIP=%%C"
if exist "%W49%\fsedge-ip.log" for /f %%C in ('findstr /B /C:"FAIL " "%W49%\fsedge-ip.log" ^| find /c /v ""') do set "FIP=%%C"
if exist "%W49%\fsedge-bt.log" for /f %%C in ('findstr /B /C:"PASS " "%W49%\fsedge-bt.log" ^| find /c /v ""') do set "PBT=%%C"
if exist "%W49%\fsedge-bt.log" for /f %%C in ('findstr /B /C:"FAIL " "%W49%\fsedge-bt.log" ^| find /c /v ""') do set "FBT=%%C"

echo ============================================================
echo  W49 SUMMARY
echo   interp  : PASS=!PIP!  FAIL=!FIP!  rc=!RCIP!
echo   compiled: PASS=!PBT!  FAIL=!FBT!  build_rc=!RCB!
echo   logs    : %W49%\fsedge-ip.log  fsedge-bt.log
echo             %W49%\disk-ip.txt     disk-bt.txt
echo ============================================================
echo [track] interp tail:
if exist "%W49%\fsedge-ip.log" more +0 "%W49%\fsedge-ip.log"
echo.

:theend
if /i not "%~1"=="nopause" pause
endlocal
exit /b 0
