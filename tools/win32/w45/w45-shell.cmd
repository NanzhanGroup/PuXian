@echo off
rem ============================================================
rem  w45-shell.cmd -- OPTIONAL resident command runner for W45
rem  Only run this if you want the assistant to iterate on this box
rem  WITHOUT asking you to double-click every time.
rem
rem  Job protocol (all inside D:\Temp\w45, the SMB share):
rem    put     D:\Temp\w45\jobs\jobNNN.txt   <- a batch snippet
rem    runner  -> D:\Temp\w45\out\jobNNN.txt  (stdout+stderr)
rem    runner  -> D:\Temp\w45\out\jobNNN.rc   (exit code)
rem    job file is moved to jobs\done\ afterwards
rem    a job whose first line is  stop  makes the runner exit
rem  Heartbeat: D:\Temp\w45\runner.alive  (rewritten every 2 s)
rem  Close the window (or make a job with "stop") to end it.
rem ============================================================
setlocal enabledelayedexpansion
set "SHARE=D:\Temp\w45"
set "JOBS=%SHARE%\jobs"
set "OUT=%SHARE%\out"

if not exist "%JOBS%\done" mkdir "%JOBS%\done" >nul 2>&1
if not exist "%OUT%" mkdir "%OUT%" >nul 2>&1
if exist "%SHARE%\runner.stopped" del /q "%SHARE%\runner.stopped" >nul 2>&1

echo == W45 resident runner ==
echo share : %SHARE%
echo drop jobNNN.txt into %JOBS% ; write "stop" in one to quit.
echo.

:loop
> "%SHARE%\runner.alive" echo %DATE% %TIME%
set "JOB="
for /f "delims=" %%F in ('dir /b /o:n "%JOBS%\*.txt" 2^>nul') do if not defined JOB set "JOB=%%F"
if not defined JOB (
  ping -n 3 127.0.0.1 >nul 2>&1
  goto loop
)

for %%A in ("%JOB%") do set "JOBID=%%~nA"
echo [job] !JOBID!
move /y "%JOBS%\%JOB%" "%JOBS%\done\%JOB%" >nul 2>&1

set "FIRSTLINE="
set /p FIRSTLINE=<"%JOBS%\done\%JOB%"
if /i "!FIRSTLINE!"=="stop" (
  echo [stop] exiting on request
  > "%SHARE%\runner.stopped" echo %DATE% %TIME%
  goto :eof
)

copy /y "%JOBS%\done\%JOB%" "%TEMP%\w45job.bat" >nul 2>&1
call "%TEMP%\w45job.bat" >"%OUT%\!JOBID!.txt" 2>&1
set "RC=!ERRORLEVEL!"
>"%OUT%\!JOBID!.rc" echo !RC!
echo [done] !JOBID! rc=!RC!
taskkill /f /im pxstorm_srv.exe >nul 2>&1
goto loop
