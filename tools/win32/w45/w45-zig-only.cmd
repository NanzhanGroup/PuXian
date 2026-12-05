@echo off
rem ============================================================
rem  w45-zig-only.cmd -- install zig 0.16.0 on hongfuyuan ONLY
rem  Source zip : D:\Temp\zig-win-x86_64-0.16.0.zip  (already on disk)
rem  Result     : D:\GreenApp\zig-x86_64-windows-0.16.0\zig.exe
rem               + that folder appended to the SYSTEM PATH
rem  Needs      : one UAC "Yes" (machine PATH lives in HKLM)
rem  ASCII only (ACP=936 box).  Log: D:\Temp\w45\zig-install.log
rem ============================================================
setlocal
set "SHARE=D:\Temp\w45"
set "LOG=%SHARE%\zig-install.log"
set "ZIGDIR=D:\GreenApp\zig-x86_64-windows-0.16.0"
if not exist "%SHARE%" mkdir "%SHARE%" >nul 2>&1
echo. >>"%LOG%"
echo [%DATE% %TIME%] ===== W45 zig install ===== >>"%LOG%"

powershell -NoProfile -ExecutionPolicy Bypass -File "%SHARE%\w45-zig.ps1" -LocalZip "D:\Temp\zig-win-x86_64-0.16.0.zip" >>"%LOG%" 2>&1
echo rc=%ERRORLEVEL% >>"%LOG%"

echo.
echo == result ==
powershell -NoProfile -Command "$m=[Environment]::GetEnvironmentVariable('Path','Machine'); if(($m -split ';') -contains 'D:\GreenApp\zig-x86_64-windows-0.16.0'){'SYSTEM PATH : present'}else{'SYSTEM PATH : MISSING'}; if(Test-Path 'D:\GreenApp\zig-x86_64-windows-0.16.0\zig.exe'){'zig.exe     : found'; 'zig version : ' + ((& 'D:\GreenApp\zig-x86_64-windows-0.16.0\zig.exe' version 2>&1) -join ' ')}else{'zig.exe     : not found'}"
echo.
echo log : %LOG%
echo.
echo == tail of log ==
powershell -NoProfile -Command "Get-Content -LiteralPath '%LOG%' -Tail 25"
echo.
pause
