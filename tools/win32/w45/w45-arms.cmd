@echo off
rem w45-arms.cmd -- arm comparison: access-log to FILE vs to NUL, 3 reps each
rem target box: hongfuyuan (84RM-UR2N). ASCII only. No admin needed.
setlocal enabledelayedexpansion
set "PKG=D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64"
set "OUT=D:\Temp\w45"
set "PATH=%PATH%;D:\GreenApp\zig-x86_64-windows-0.16.0"
if not exist "%PKG%\storm.cmd" (
  echo [FAIL] no %PKG%\storm.cmd
  goto :eof
)
cd /d "%PKG%"
if exist "%OUT%\arm-compare.log" del /q "%OUT%\arm-compare.log" >nul 2>&1
for %%A in (file nul) do (
  for %%N in (1 2 3) do (
    echo ==== arm=%%A rep=%%N !DATE! !TIME! ====
    call storm.cmd -c 700 -r 100 -rounds 3 -log %%A
    taskkill /f /im pxstorm_srv.exe >nul 2>&1
    ping -n 3 127.0.0.1 >nul 2>&1
  )
)>>"%OUT%\arm-compare.log" 2>&1
echo ==== ARM COMPARE DONE %DATE% %TIME% ====>>"%OUT%\arm-compare.log"
