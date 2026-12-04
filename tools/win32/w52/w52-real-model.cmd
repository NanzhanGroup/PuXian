@echo off
setlocal enabledelayedexpansion
rem ============================================================
rem W52 -- REAL-MODEL first acceptance on Windows (m311/m315)
rem ------------------------------------------------------------
rem What it does: runs the production int8 bge model (102,407,793 B,
rem 1177 nodes, 363 initializers) end-to-end through PuXian on this
rem box and dumps last_hidden_state byte-for-byte, so the numerical
rem judgement can be made OFF-BOX (compare.py needs numpy; Windows
rem here has no Python -- that is by design, not a limitation).
rem
rem Usage: w52-real-model.cmd [sdk_dir] [work_dir] [upload_dir]
rem   sdk_dir    default D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64
rem   work_dir   default D:\Temp\w52\m311   (must contain model.onnx)
rem   upload_dir optional; when given, px1.out/alt.out/the log are
rem              copied there (ws-win auto-uploads the folder)
rem
rem Prerequisite: model.onnx in %WORK%. Get it either by
rem   - copying it from the Linux box over HTTP (fastest on LAN,
rem     measured 15.75 MB/s = 6.2 s for 102 MB), or
rem   - dropping it into the ws-win inbox and moving it into %WORK%.
rem   Expect sha256 c11bdcfad37eaf53e43362885cbe5fad1b44d5b704
rem   da753a04f8c0b2f7768064 -- the script verifies size only,
rem   check the hash yourself if the box is not trusted.
rem
rem Judgement is NOT done here (deliberately):
rem   [A] main  : PuXian <=> truth_bge_fixed.npy   max_abs_err <= 1e-4
rem   [B] drift : PuXian <=> onnxruntime raw       baseline * 1.25
rem   both live in examples/m311_real_model/compare.py on the Linux
rem   box, fed with px1.out fetched back from this run.
rem
rem Output: %WORK%\w52-real-model.log  + px1.out / px2.out / alt.out
rem ============================================================

set "SDK=%~1"
if "%SDK%"=="" set "SDK=D:\tmp\pxtest-0315\PuXianWin-0.3.15-x86_64"
set "WORK=%~2"
if "%WORK%"=="" set "WORK=D:\Temp\w52\m311"
set "UP=%~3"

if not exist "%SDK%\px.cmd" ( echo [FAIL] sdk not found: %SDK%\px.cmd & exit /b 2 )
if not exist "%WORK%\model.onnx" ( echo [FAIL] missing %WORK%\model.onnx & exit /b 2 )

set "LOG=%WORK%\w52-real-model.log"
echo ==== W52 real-model acceptance (Windows) ==== > "%LOG%"
ver >> "%LOG%"
echo SDK=%SDK% >> "%LOG%"
echo WORK=%WORK% >> "%LOG%"
echo MODEL_BYTES= >> "%LOG%"
for %%A in ("%WORK%\model.onnx") do echo   size=%%~zA >> "%LOG%"
echo. >> "%LOG%"

rem ---------- 1. probe sources (self-contained copies) ----------
echo [1] stage probe sources >> "%LOG%"
if not exist "%WORK%\probe.px" copy /y "%~dp0probe.px" "%WORK%\probe.px" >nul
if not exist "%WORK%\alt.px"   copy /y "%~dp0alt.px"   "%WORK%\alt.px"   >nul
if not exist "%WORK%\probe.px" ( echo [FAIL] probe.px missing & exit /b 3 )
if not exist "%WORK%\alt.px"   ( echo [FAIL] alt.px missing & exit /b 3 )
echo   probe.px / alt.px in place >> "%LOG%"

rem ---------- 2. build both drivers ----------
echo [2] build >> "%LOG%"
pushd "%WORK%"
call "%SDK%\px.cmd" build "%WORK%\probe.px" >> "%LOG%" 2>&1
if errorlevel 1 ( echo [FAIL] build probe & popd & exit /b 4 )
call "%SDK%\px.cmd" build "%WORK%\alt.px" >> "%LOG%" 2>&1
if errorlevel 1 ( echo [FAIL] build alt & popd & exit /b 4 )
popd
if not exist "%WORK%\build\probe.exe" ( echo [FAIL] probe.exe missing & exit /b 4 )
if not exist "%WORK%\build\alt.exe"   ( echo [FAIL] alt.exe missing   & exit /b 4 )

rem ---------- 3. run the real model (twice => determinism) ----------
echo [3] run probe x2 >> "%LOG%"
set "M311_MODEL=%WORK%\model.onnx"
set "T0=%TIME%"
"%WORK%\build\probe.exe" > "%WORK%\px1.out" 2>&1
if errorlevel 1 ( echo [FAIL] run1 rc=%errorlevel% & exit /b 5 )
"%WORK%\build\probe.exe" > "%WORK%\px2.out" 2>&1
if errorlevel 1 ( echo [FAIL] run2 rc=%errorlevel% & exit /b 5 )
echo   started at %T0% finished at %TIME% >> "%LOG%"

rem ---------- 4. negative control: one token changed => output must change ----------
echo [4] negative control (token 103) >> "%LOG%"
"%WORK%\build\alt.exe" > "%WORK%\alt.out" 2>&1
if errorlevel 1 ( echo [FAIL] run alt rc=%errorlevel% & exit /b 5 )

rem ---------- 5. structural assertions ----------
echo [5] structural >> "%LOG%"
set /a FAIL=0
findstr /c:"DIMS [1, 4, 768]" "%WORK%\px1.out" >nul || ( echo [FAIL] DIMS != [1, 4, 768] & set /a FAIL+=1 )
findstr /c:"NBYTES 12288"     "%WORK%\px1.out" >nul || ( echo [FAIL] NBYTES != 12288 & set /a FAIL+=1 )
findstr /c:"OPS ["            "%WORK%\px1.out" >nul || ( echo [FAIL] no OPS line & set /a FAIL+=1 )

rem determinism: the two probe runs must be byte-identical
fc /b "%WORK%\px1.out" "%WORK%\px2.out" >nul 2>&1
if errorlevel 1 ( echo [FAIL] two runs differ => non-deterministic & set /a FAIL+=1 ) else ( echo   determinism OK >> "%LOG%" )

rem negative control: HEX must differ from the probe run
findstr /b /c:"HEX " "%WORK%\px1.out" > "%WORK%\h_probe.txt"
findstr /b /c:"HEX " "%WORK%\alt.out" > "%WORK%\h_alt.txt"
fc /b "%WORK%\h_probe.txt" "%WORK%\h_alt.txt" >nul 2>&1
if not errorlevel 1 ( echo [FAIL] token change did NOT change the output & set /a FAIL+=1 ) else ( echo   negative control OK >> "%LOG%" )

rem ---------- 6. summary ----------
echo. >> "%LOG%"
if %FAIL%==0 (
    echo [PASS] W52 real-model run: structure + determinism + negative control
    echo [PASS] W52 real-model run: structure + determinism + negative control >> "%LOG%"
) else (
    echo [FAIL] W52: %FAIL% assertion^(s^) failed -- see "%LOG%"
    echo [FAIL] W52: %FAIL% assertion^(s^) failed >> "%LOG%"
)

if not "%UP%"=="" (
    if exist "%UP%" (
        copy /y "%WORK%\px1.out" "%UP%\w52-px1.out" >nul
        copy /y "%WORK%\alt.out" "%UP%\w52-alt.out" >nul
        copy /y "%LOG%" "%UP%\w52-real-model.log" >nul
        echo   uploaded px1/alt/log to %UP% >> "%LOG%"
    )
)

exit /b %FAIL%
