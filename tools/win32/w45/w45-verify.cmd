@echo off
rem ============================================================
rem  w45-verify.cmd -- PuXian 0.3.15 real-box battery
rem  Target box : hongfuyuan / 192.168.1.52  (D:\Temp is the SMB share)
rem  Everything is written to D:\Temp\w45 so the server reads it back.
rem  ASCII only (ACP=936 box).  No admin rights needed.
rem
rem  Stages: [1] zig 0.16.0   [2] unpack 0.3.15   [3] px version/doctor
rem          [4] storm x3 (file / nul / neg-probe)   [5] selfcheck
rem ============================================================
setlocal enabledelayedexpansion
set "SHARE=D:\Temp\w45"
set "PKGZIP=%SHARE%\PuXianWin-0.3.15-x86_64.zip"
set "WORK=D:\tmp\pxtest-0315"
set "LOG=%SHARE%\verify-0315.log"
set "ZIGDIR="
set "ZIGVER="

if not exist "%SHARE%" mkdir "%SHARE%" >nul 2>&1
if exist "%LOG%" del /q "%LOG%" >nul 2>&1

call :stamp "===== W45 REAL-BOX BATTERY / PuXian 0.3.15 ====="
call :log "computer : %COMPUTERNAME%"
call :log "user     : %USERNAME%"
call :log "share    : %SHARE%"
powershell -NoProfile -Command "$p=Get-CimInstance Win32_Processor; $c=Get-CimInstance Win32_ComputerSystem; $o=Get-CimInstance Win32_OperatingSystem; 'cpu      : ' + $p.Name.Trim() + ' / ' + $c.NumberOfProcessors + ' socket ' + $c.NumberOfLogicalProcessors + ' threads'; 'ram      : ' + [math]::Round($c.TotalPhysicalMemory/1GB,1) + ' GB'; 'os       : ' + $o.Caption + ' build ' + $o.BuildNumber" >>"%LOG%" 2>&1
call :log ""

rem ---------------- [1/5] zig ----------------
call :stamp "----- 1of5 zig 0.16.0 -----"
if exist "D:\GreenApp\zig-x86_64-windows-0.16.0\zig.exe" (
  set "ZIGDIR=D:\GreenApp\zig-x86_64-windows-0.16.0"
  call :log "zig already on disk: !ZIGDIR!"
) else (
  call :log "zig not unpacked yet -- try local zip D:\Temp\zig-win-x86_64-0.16.0.zip first"
  powershell -NoProfile -ExecutionPolicy Bypass -File "%SHARE%\w45-zig.ps1" -LocalZip "D:\Temp\zig-win-x86_64-0.16.0.zip" >>"%LOG%" 2>&1
  if exist "D:\GreenApp\zig-x86_64-windows-0.16.0\zig.exe" set "ZIGDIR=D:\GreenApp\zig-x86_64-windows-0.16.0"
)
if defined ZIGDIR (
  set "PATH=%PATH%;!ZIGDIR!"
  for /f "delims=" %%V in ('"!ZIGDIR!\zig.exe" version 2^>nul') do set "ZIGVER=%%V"
  call :log "zig dir  : !ZIGDIR!"
  call :log "zig ver  : !ZIGVER!"
  call :log "where zig:"
  where zig >>"%LOG%" 2>&1
) else (
  call :log "[WARN] no usable zig -- selfcheck C-compiler cases cannot pass"
)
call :log ""

rem ---------------- [2/5] unpack ----------------
call :stamp "----- 2of5 verify and unpack 0.3.15 -----"
if not exist "%PKGZIP%" (
  call :log "[FAIL] missing %PKGZIP%"
  goto :end
)
call :log "package  : %PKGZIP%"
for %%A in ("%PKGZIP%") do call :log "size     : %%~zA bytes"
for /f "delims=" %%H in ('powershell -NoProfile -Command "(Get-FileHash -Algorithm SHA256 -LiteralPath '%PKGZIP%').Hash.ToLower()" 2^>nul') do call :log "sha256   : %%H"
if exist "%WORK%" rd /s /q "%WORK%" >nul 2>&1
mkdir "%WORK%" >nul 2>&1
tar.exe -xf "%PKGZIP%" -C "%WORK%" >>"%LOG%" 2>&1 || powershell -NoProfile -Command "Expand-Archive -LiteralPath '%PKGZIP%' -DestinationPath '%WORK%' -Force" >>"%LOG%" 2>&1
set "PKG=%WORK%\PuXianWin-0.3.15-x86_64"
if not exist "%PKG%\px.cmd" (
  call :log "[FAIL] unpack failed, no %PKG%\px.cmd"
  goto :end
)
call :log "unpacked : %PKG%"
call :log ""

cd /d "%PKG%"

rem ---------------- [3/5] px doctor ----------------
call :stamp "----- 3of5 px version and doctor -----"
call px.cmd version >>"%LOG%" 2>&1
call px.cmd doctor  >>"%LOG%" 2>&1
call :log ""

rem ---------------- [4/5] storm x3 ----------------
call :stamp "----- 4of5 storm x3, c=700 r=100 rounds=3 -----"
call :stamp "run A: default, server stderr written to file"
call storm.cmd >>"%LOG%" 2>&1
taskkill /f /im pxstorm_srv.exe >nul 2>&1
ping -n 3 127.0.0.1 >nul 2>&1
call :stamp "run B: -log nul, server stderr dropped, control arm"
call storm.cmd -log nul >>"%LOG%" 2>&1
taskkill /f /im pxstorm_srv.exe >nul 2>&1
ping -n 3 127.0.0.1 >nul 2>&1
call :stamp "run C: -neg-probe, negative control, MUST go red"
call storm.cmd -neg-probe >>"%LOG%" 2>&1
taskkill /f /im pxstorm_srv.exe >nul 2>&1
call :log ""

rem ---------------- [5/5] selfcheck ----------------
call :stamp "----- 5of5 selfcheck -----"
call selfcheck.cmd >>"%LOG%" 2>&1

:end
taskkill /f /im pxstorm_srv.exe >nul 2>&1
call :log ""
call :stamp "===== END ====="
if not exist "%SHARE%\archive" mkdir "%SHARE%\archive" >nul 2>&1
set "STAMP=%DATE:~0,4%%DATE:~5,2%%DATE:~8,2%-%TIME:~0,2%%TIME:~3,2%%TIME:~6,2%"
set "STAMP=%STAMP: =0%"
copy /y "%LOG%" "%SHARE%\archive\verify-0315-%STAMP%.log" >nul 2>&1
call :log "log kept : %LOG%"
echo.
echo == tail of log ==
powershell -NoProfile -Command "Get-Content -LiteralPath '%LOG%' -Tail 60"
echo.
echo full log: %LOG%
echo archive : %SHARE%\archive
echo.
rem  pause only when double-clicked; a job runner passes "nopause"
if /i not "%~1"=="nopause" pause
goto :eof

:log
if "%~1"=="" (>>"%LOG%" echo.) else (>>"%LOG%" echo %~1)
goto :eof

:stamp
>>"%LOG%" echo [%DATE% %TIME%] %~1
goto :eof
