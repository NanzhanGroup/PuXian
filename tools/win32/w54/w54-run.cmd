@echo off
setlocal enabledelayedexpansion
rem ============================================================
rem W54 -- rename(2) over a readonly target, two arms
rem ------------------------------------------------------------
rem POSIX: rename(2) replaces the DIRECTORY ENTRY. The readonly bit on the
rem target protects its CONTENT, not the entry => `mv src dst` onto a readonly
rem dst succeeds on Linux. Windows' MoveFileExW(REPLACE_EXISTING) returns
rem ACCESS_DENIED, which breaks the atomic-write idiom ("write tmp, rename over
rem the target") as soon as the destination has ever been marked readonly.
rem
rem arm OLD : lib\win32_compat.pre_w53.o   (pre-W53, also pre-W54)  -> A must be RED
rem arm NEW : lib\win32_compat.o           (W53 + W54)              -> A must be GREEN
rem
rem The verdict on disk state (real name, content, attributes) is made by
rem w54-disk.ps1 with .NET -- a .px process reading back its own view is
rem self-consistent by construction (same discipline as W49/W50/W53).
rem
rem Usage: w54-run.cmd [sdk_dir] [work_dir]
rem   sdk_dir  default D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64
rem            (must contain px.cmd, bin\pxi.exe, lib\win32_compat*.o)
rem   work_dir default %TEMP%\w54
rem
rem Exit: 0 both arms as expected / 1 otherwise
rem ============================================================

set "SDK=%~1"
if "%SDK%"=="" set "SDK=D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64"
set "W=%~2"
if "%W%"=="" set "W=%TEMP%\w54"

if not exist "%SDK%\px.cmd"      ( echo [FAIL] no px.cmd under %SDK% & exit /b 2 )
if not exist "%SDK%\bin\pxi.exe" ( echo [FAIL] no bin\pxi.exe under %SDK% & exit /b 2 )
if not exist "%SDK%\lib\win32_compat.o" ( echo [FAIL] no lib\win32_compat.o & exit /b 2 )

if not exist "%W%" mkdir "%W%"
copy /y "%~dp0w54-rename.px" "%W%\w54-rename.px" >nul
copy /y "%~dp0w54-disk.ps1"  "%W%\w54-disk.ps1"  >nul

if not exist "%SDK%\lib\win32_compat.pre_w53.o" goto arm_new
echo ==== arm OLD (pre-W53 shim object) ====
copy /y "%SDK%\lib\win32_compat.o" "%SDK%\lib\win32_compat.w54.o" >nul
copy /y "%SDK%\lib\win32_compat.pre_w53.o" "%SDK%\lib\win32_compat.o" >nul
pushd "%W%"
call "%SDK%\px.cmd" run w54-rename.px > arm_old.out 2>&1
set "RC_OLD=!errorlevel!"
popd
copy /y "%SDK%\lib\win32_compat.w54.o" "%SDK%\lib\win32_compat.o" >nul
del "%SDK%\lib\win32_compat.w54.o" >nul 2>nul
findstr /C:"W54 ok=" "%W%\arm_old.out"
goto arm_new

:arm_new
echo ==== arm NEW (W53+W54 shim object) ====
pushd "%W%"
call "%SDK%\px.cmd" run w54-rename.px > arm_new.out 2>&1
set "RC_NEW=!errorlevel!"
popd
findstr /C:"W54 ok=" "%W%\arm_new.out"

echo ==== disk-side verdict (NEW arm) ====
powershell -NoProfile -ExecutionPolicy Bypass -File "%W%\w54-disk.ps1" -Work "%W%"
set "RC_DISK=!errorlevel!"

echo.
echo arm OLD rc=!RC_OLD!  arm NEW rc=!RC_NEW!  disk rc=!RC_DISK!
if "!RC_NEW!"=="0" if "!RC_DISK!"=="0" ( echo W54 RESULT: PASS ) else ( echo W54 RESULT: FAIL & exit /b 1 )
exit /b 0
