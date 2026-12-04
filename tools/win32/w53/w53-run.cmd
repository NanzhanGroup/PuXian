@echo off
rem ============================================================
rem  W53 runner -- name gate + readonly delete, A/B on the real box
rem ------------------------------------------------------------
rem  Contract: runtime/win32/shim/win32_compat.c (W53)
rem    A  name gate: trailing space / trailing dot / ':' in a component -> EINVAL
rem    B  delete ignores the target's readonly bit (POSIX unlink/rmdir)
rem
rem  Three arms, same source, same box:
rem    arm OLD : lib\win32_compat.pre_w53.o  (pre-fix)   -> A must be RED
rem    arm NEW : lib\win32_compat.o          (fix)       -> A must be GREEN
rem    arm OFF : NEW + PX_WIN_PATH_STRICT=0  (gate off)  -> A must be RED again,
rem              B stays GREEN (proves gate and delete are independent changes)
rem
rem  arm OLD only runs if the pre-fix object was preserved next to the fix:
rem    copy /y lib\win32_compat.o lib\win32_compat.pre_w53.o   (before installing the fix)
rem
rem  Usage: w53-run.cmd [sdk_dir]
rem  Output: out\w53.exe, out\w53_old.exe, log\arm_{old,new,off}.txt
rem          + w53-disk.ps1 verdict (independent of what .px believes)
rem  All messages ASCII on purpose (cmd code page 437/936, see px.cmd header).
rem ============================================================
setlocal EnableExtensions
set "SDK=%~1"
if "%SDK%"=="" set "SDK=D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64"
set "HERE=%~dp0"
if "%HERE:~-1%"=="\" set "HERE=%HERE:~0,-1%"
set "W=%HERE%\work"
set "OUT=%HERE%\out"
set "LOG=%HERE%\log"

if not exist "%SDK%\px.cmd"        ( echo [FAIL] sdk not found: %SDK%\px.cmd & exit /b 2 )
if not exist "%SDK%\lib\win32_compat.o" ( echo [FAIL] sdk lib missing win32_compat.o & exit /b 2 )
for %%D in ("%W%" "%OUT%" "%LOG%") do if not exist %%D mkdir %%D >nul 2>nul

rem ---- deep tree (>260 chars) is prepared by PowerShell; .px only writes inside ----
powershell -NoProfile -ExecutionPolicy Bypass -File "%HERE%\w53-prepare.ps1" -Work "%W%" > "%LOG%\prepare.txt" 2>&1
if errorlevel 1 ( echo [FAIL] prepare deep tree failed, see log\prepare.txt & exit /b 3 )
set "W53_DEEP="
set /p W53_DEEP=<"%W%\_deep.txt"
if "%W53_DEEP%"=="" ( echo [FAIL] deep path not produced & exit /b 3 )
echo deep = %W53_DEEP%

rem ============================================================
rem  arm OLD (pre-fix baseline) -- optional
rem ============================================================
if exist "%SDK%\lib\win32_compat.pre_w53.o" goto arm_old
echo [skip] arm OLD: %SDK%\lib\win32_compat.pre_w53.o not present
goto arm_new

:arm_old
echo.
echo ==== arm OLD (pre-fix win32_compat.o) ====
copy /y "%SDK%\lib\win32_compat.o" "%SDK%\lib\win32_compat.w53.o" >nul
copy /y "%SDK%\lib\win32_compat.pre_w53.o" "%SDK%\lib\win32_compat.o" >nul
call "%SDK%\px.cmd" build "%HERE%\w53-winonly.px" -o "%OUT%\w53_old.exe" > "%LOG%\build_old.txt" 2>&1
copy /y "%SDK%\lib\win32_compat.w53.o" "%SDK%\lib\win32_compat.o" >nul
del "%SDK%\lib\win32_compat.w53.o" >nul 2>nul
if not exist "%OUT%\w53_old.exe" ( echo [FAIL] arm OLD build failed, see log\build_old.txt & exit /b 4 )
pushd "%W%"
"%OUT%\w53_old.exe" > "%LOG%\arm_old.txt" 2>&1
popd
echo   -> log\arm_old.txt

rem ============================================================
rem  arm NEW (fix in place)
rem ============================================================
:arm_new
echo.
echo ==== arm NEW (W53 win32_compat.o) ====
call "%SDK%\px.cmd" build "%HERE%\w53-winonly.px" -o "%OUT%\w53.exe" > "%LOG%\build_new.txt" 2>&1
if not exist "%OUT%\w53.exe" ( echo [FAIL] arm NEW build failed, see log\build_new.txt & exit /b 4 )
pushd "%W%"
"%OUT%\w53.exe" > "%LOG%\arm_new.txt" 2>&1
popd
echo   -> log\arm_new.txt

rem ---- verdict on disk for arm NEW *before* arm OFF pollutes the tree ----
echo.
echo ==== disk-side verdict (arm NEW) ====
powershell -NoProfile -ExecutionPolicy Bypass -File "%HERE%\w53-disk.ps1" -Work "%W%" -Log "%LOG%\arm_new.txt" -Arm new

echo.
echo ==== arm OFF (NEW binary, PX_WIN_PATH_STRICT=0) ====
set "PX_WIN_PATH_STRICT=0"
pushd "%W%"
"%OUT%\w53.exe" > "%LOG%\arm_off.txt" 2>&1
popd
set "PX_WIN_PATH_STRICT="
echo   -> log\arm_off.txt

rem ============================================================
rem  verdict on disk (independent of the .px view)
rem ============================================================
echo.
echo ==== disk-side verdict (arm OFF) ====
powershell -NoProfile -ExecutionPolicy Bypass -File "%HERE%\w53-disk.ps1" -Work "%W%" -Log "%LOG%\arm_off.txt" -Arm off

rem ---- clean the junk arm OFF left behind (dotted/spaced dirs, ADS file) ----
rem NOTE: the non-ASCII file name is built from code points on purpose --
rem       a batch file is read in the OEM code page, so a UTF-8 literal would
rem       arrive as mojibake and silently fail to match.
powershell -NoProfile -ExecutionPolicy Bypass -Command "$u=[string][char]0x4E2D+[string][char]0x6587+'.txt'; foreach($n in @('d_pt','d_sp','adsbase','a.txt','n2.txt','rn_dst.txt','d_nest',$u)){ $p=Join-Path '%W%' $n; if(Test-Path -LiteralPath $p){ Remove-Item -LiteralPath $p -Recurse -Force -ErrorAction SilentlyContinue } }" >nul 2>nul

endlocal
exit /b 0
