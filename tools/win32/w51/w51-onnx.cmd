@echo off
setlocal enabledelayedexpansion
rem ============================================================
rem W51 -- ONNX parse-surface + op-surface real-box check (Windows)
rem ------------------------------------------------------------
rem Scope: examples/m156_onnx (parse: 16 models, 12 positive + 4 negative)
rem        examples/m308_onnx_ops (run: 5 positive + 7 negative)
rem
rem Prerequisite: a 0.3.15 SDK (px.cmd + bin + lib + include) and a C
rem   compiler on PATH (zig cc works), plus the two unpacked example
rem   trees under %WORK%.
rem
rem Usage: w51-onnx.cmd [sdk_dir] [work_dir]
rem   sdk_dir  default D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64
rem   work_dir default D:\tmp\w51     (must contain m156_onnx\ and m308_onnx_ops\)
rem
rem IMPORTANT -- argv convention of the interpreter:
rem   pxi takes the SCRIPT AS THE LAST ARGUMENT  (selfhost/interp.px:
rem   a[len(a)-1]).  Calling "pxi script.px data out" makes pxi treat
rem   "out" as the script and die with "io: read failed <out>".
rem   So every direct pxi call below is: pxi <data...> <script.px>
rem   (tools/px on Linux re-orders automatically; tools/win32/px.cmd
rem    does NOT -- see the W51 ledger entry for the patch.)
rem
rem Output: %WORK%\w51-onnx-out.tgz  (parse/run JSON + rc log)
rem ============================================================

set "SDK=%~1"
if "%SDK%"=="" set "SDK=D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64"
set "WORK=%~2"
if "%WORK%"=="" set "WORK=D:\tmp\w51"

if not exist "%SDK%\px.cmd" ( echo [FAIL] sdk not found: %SDK%\px.cmd & exit /b 2 )
if not exist "%WORK%\m156_onnx" ( echo [FAIL] missing %WORK%\m156_onnx & exit /b 2 )
if not exist "%WORK%\m308_onnx_ops" ( echo [FAIL] missing %WORK%\m308_onnx_ops & exit /b 2 )

set "LOG=%WORK%\w51-onnx.log"
echo W51 ONNX real-box check > "%LOG%"
ver >> "%LOG%"
echo SDK=%SDK% >> "%LOG%"
echo WORK=%WORK% >> "%LOG%"
echo. >> "%LOG%"

rem ---------- 1. build both drivers ----------
echo [1] build onnx_dump.px >> "%LOG%"
pushd "%WORK%\m156_onnx"
call "%SDK%\px.cmd" build onnx_dump.px >> "%LOG%" 2>&1
if errorlevel 1 ( echo [FAIL] build onnx_dump & popd & exit /b 3 )
popd

echo [1] build onnx_exec.px >> "%LOG%"
pushd "%WORK%\m308_onnx_ops"
call "%SDK%\px.cmd" build onnx_exec.px >> "%LOG%" 2>&1
if errorlevel 1 ( echo [FAIL] build onnx_exec & popd & exit /b 3 )
popd

rem ---------- 2. m156 parse surface: 16 models ----------
echo. >> "%LOG%"
echo [2] m156 parse surface >> "%LOG%"
pushd "%WORK%\m156_onnx"
if not exist out mkdir out
set /a P_OK=0
set /a P_NG=0
for %%f in (models\*.onnx) do (
    build\onnx_dump.exe "%%f" "out\%%~nf.json" > "out\%%~nf.stdout" 2>&1
    if errorlevel 1 (
        echo   neg/err %%~nf rc=!errorlevel! >> "%LOG%"
        set /a P_NG+=1
    ) else (
        echo   pos     %%~nf ok >> "%LOG%"
        set /a P_OK+=1
    )
)
echo   parse: positive-ish=!P_OK! error-path=!P_NG!  ^(expect 12 / 4^) >> "%LOG%"

rem head16 checks
build\onnx_dump.exe models\t01_basic.onnx out\t01b.json W  > out\t01b.stdout 2>&1
build\onnx_dump.exe models\t04_narrow.onnx out\t04b.json f16 > out\t04b.stdout 2>&1

rem three-track: interpreter must place the script LAST
"%SDK%\bin\pxi.exe" "models\t02_attrs.onnx" "out\tr_it.json" "onnx_dump.px" > out\tr_it.stdout 2>&1
if errorlevel 1 ( echo   [FAIL] interp track failed ^(check argv order: script must be last^) >> "%LOG%" ) else ( echo   interp track ok >> "%LOG%" )
popd

rem ---------- 3. m308 op surface ----------
echo. >> "%LOG%"
echo [3] m308 op surface >> "%LOG%"
pushd "%WORK%\m308_onnx_ops"
if not exist out mkdir out
if not exist negout mkdir negout
set /a R_OK=0
for %%f in (models\*.onnx) do (
    build\onnx_exec.exe "%%f" "models\feeds\%%~nf.json" "out\%%~nf.json" "onnx_exec.px" > "out\%%~nf.stdout" 2>&1
    if errorlevel 1 (
        echo   [FAIL] run %%~nf >> "%LOG%"
    ) else (
        echo   run ok  %%~nf >> "%LOG%"
        set /a R_OK+=1
    )
)
echo   run: ok=!R_OK! / 5 >> "%LOG%"
set /a N_OK=0
for %%f in (models\neg\*.onnx) do (
    build\onnx_exec.exe "%%f" "models\neg\%%~nf.json" "negout\%%~nf.json" "onnx_exec.px" > "negout\%%~nf.stdout" 2>&1
    if errorlevel 1 (
        echo   neg rejected %%~nf >> "%LOG%"
        set /a N_OK+=1
    ) else (
        echo   [FAIL] neg NOT rejected %%~nf >> "%LOG%"
    )
)
echo   neg: rejected=!N_OK! / 7 >> "%LOG%"
popd

rem ---------- 4. pack ----------
echo. >> "%LOG%"
echo [4] packing >> "%LOG%"
pushd "%WORK%"
if exist w51-onnx-out.tgz del w51-onnx-out.tgz
tar -czf w51-onnx-out.tgz m156_onnx\out m308_onnx_ops\out m308_onnx_ops\negout w51-onnx.log
popd

echo.
echo W51 done. package: %WORK%\w51-onnx-out.tgz
echo Judge it on the Linux side with examples/m308_onnx_ops/tools/*.py
exit /b 0
