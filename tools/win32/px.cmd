@echo off
rem ============================================================
rem  px.cmd -- PuXian Windows development driver  v@PXVER@
rem ------------------------------------------------------------
rem  Goal (docs/PORTING_WINDOWS.md, objective B): one command to build/run .px on Windows.
rem  This is the Windows counterpart of tools/px (bash), core paths only:
rem
rem    px build hello.px          -> <dir of hello.px>\build\hello.exe
rem    px build hello.px --pxe    -> <dir>\build\hello.pxe (bytecode; needs only bin\pxvm.exe to run)
rem    px build hello.px -full    -> link the full runtime (bigger, every native available)
rem    px build hello.px -o x.exe -> explicit output
rem    px run   hello.px [args]   -> interpret via pxi.exe (instant feedback)
rem    px run   hello.pxe [args]  -> run bytecode module via pxvm.exe (M532)
rem    px doctor                  -> self-check (compiler / interp / runtime / C compiler)
rem    px version
rem
rem  Requires one Windows C compiler (auto-detected, in order):
rem    1) env PX_CC (e.g. set PX_CC=zig cc -target x86_64-windows-gnu)
rem    2) x86_64-w64-mingw32-gcc (MSYS2 / mingw-w64 on PATH)
rem    3) zig (ziglang.org zip, put the folder on PATH; ships the mingw target)
rem
rem  Why .cmd and not .ps1: PowerShell's default execution policy (RemoteSigned)
rem  blocks downloaded scripts until the user runs Set-ExecutionPolicy; .cmd just
rem  double-clicks -- and wine's cmd can run it, so this whole flow stays
rem  regression-testable on the Linux build server.
rem
rem  NOTE: all messages are ASCII on purpose. cmd.exe's default code page is
rem  437/936 depending on the system, so a UTF-8 batch file with Chinese text
rem  prints mojibake (verified under wine). ASCII output is codepage-proof.
rem ============================================================
setlocal EnableExtensions EnableDelayedExpansion
set "PX_VERSION=@PXVER@"

set "PXROOT=%~dp0"
if "%PXROOT:~-1%"=="\" set "PXROOT=%PXROOT:~0,-1%"
set "PXBIN=%PXROOT%\bin"
set "PXINC=%PXROOT%\include"
set "PXLIB=%PXROOT%\lib"

set "ACT=%~1"
if "%ACT%"=="" goto usage
shift

if /i "%ACT%"=="version"   goto do_version
if /i "%ACT%"=="-v"        goto do_version
if /i "%ACT%"=="--version" goto do_version
if /i "%ACT%"=="doctor"    goto do_doctor
if /i "%ACT%"=="-d"        goto do_doctor
if /i "%ACT%"=="build"     goto do_build
if /i "%ACT%"=="run"       goto do_run
if /i "%ACT%"=="fmt"       goto do_fmt
if /i "%ACT%"=="lint"      goto do_lint
if /i "%ACT%"=="lsp"       goto do_lsp
if /i "%ACT%"=="test"      goto do_test
if /i "%ACT%"=="help"      goto usage
if /i "%ACT%"=="-h"        goto usage
if /i "%ACT%"=="--help"    goto usage
echo px: unknown command "%ACT%"
goto usage

rem ============================================================
rem  version
rem ============================================================
:do_version
echo px.cmd %PX_VERSION%  (PuXian Windows driver)
if exist "%PXBIN%\pxc.exe" for /f "delims=" %%V in ('"%PXBIN%\pxc.exe" --version 2^>nul') do echo   %%V
if exist "%PXBIN%\pxi.exe" for /f "delims=" %%V in ('"%PXBIN%\pxi.exe" --version 2^>nul') do echo   %%V
if exist "%PXBIN%\pxvm.exe" for /f "delims=" %%V in ('"%PXBIN%\pxvm.exe" --version 2^>nul') do echo   %%V
exit /b 0

rem ============================================================
rem  doctor
rem ============================================================
:do_doctor
set "BAD=0"
echo px doctor %PX_VERSION%
echo   root      : %PXROOT%
if exist "%PXBIN%\pxc.exe"  (echo   compiler  : bin\pxc.exe  OK) else (echo   compiler  : bin\pxc.exe   MISSING ^<-- bad & set "BAD=1")
if exist "%PXBIN%\pxi.exe"  (echo   interp    : bin\pxi.exe  OK) else (echo   interp    : bin\pxi.exe   MISSING ^<-- bad & set "BAD=1")
if exist "%PXBIN%\pxvm.exe" (echo   pxe host  : bin\pxvm.exe OK) else (echo   pxe host  : bin\pxvm.exe  MISSING ^<-- bad & set "BAD=1")
if exist "%PXLIB%\objs.rsp" (echo   runtime   : lib\objs.rsp OK) else (echo   runtime   : lib\objs.rsp MISSING ^<-- bad & set "BAD=1")
if exist "%PXBIN%\msquic.dll" echo   quic      : bin\msquic.dll OK ^(Windows QUIC/H3 ^= msquic^)

call :detect_cc
if "%CC%"=="" (
  echo   c compiler: NOT FOUND ^<-- build unavailable ^(run still works^)
  echo               install MSYS2 mingw-w64, or put zig on PATH
  echo               see README.txt
  set "BAD=1"
) else (
  echo   c compiler: %CC%
)

if "%BAD%"=="0" (echo   verdict   : OK) else (echo   verdict   : missing pieces, see above)
exit /b 0

rem ============================================================
rem  build <file.px> [-full] [-o out.exe] [-v]
rem ============================================================
:do_build
set "SRC=%~1"
if "%SRC%"=="" ( echo px build: missing source file & exit /b 2 )
shift
set "FULL=0"
set "VERBOSE=0"
set "OUT="
set "PXE=0"
:build_opts
if "%~1"=="" goto build_go
if /i "%~1"=="-full"    ( set "FULL=1" & shift & goto build_opts )
if /i "%~1"=="-pxe"     ( set "PXE=1" & shift & goto build_opts )
if /i "%~1"=="--pxe"    ( set "PXE=1" & shift & goto build_opts )
if /i "%~1"=="-v"       ( set "VERBOSE=1" & shift & goto build_opts )
if /i "%~1"=="-verbose" ( set "VERBOSE=1" & shift & goto build_opts )
if /i "%~1"=="-o"       ( set "OUT=%~2" & shift & shift & goto build_opts )
echo px build: unknown option %~1
exit /b 2

:build_go
if not exist "%SRC%" ( echo px build: source not found "%SRC%" & exit /b 2 )
for %%F in ("%SRC%") do (
  set "SRCDIR=%%~dpF"
  set "NAME=%%~nF"
)
if "%SRCDIR:~-1%"=="\" set "SRCDIR=%SRCDIR:~0,-1%"
set "BUILDDIR=%SRCDIR%\build"
if not exist "%BUILDDIR%" mkdir "%BUILDDIR%" >nul 2>nul
if "%PXE%"=="1" goto build_pxe_go
if "%OUT%"=="" set "OUT=%BUILDDIR%\%NAME%.exe"

echo [1/3] emit C: %SRC%  -^>  %NAME%.c
"%PXBIN%\pxc.exe" --emit-c "%SRC%" > "%BUILDDIR%\%NAME%.c"
if errorlevel 1 (
  echo px build: compiler failed ^(pxc --emit-c^) ^<-- see error above
  exit /b 3
)
for %%S in ("%BUILDDIR%\%NAME%.c") do set "CSIZE=%%~zS"
if "%CSIZE%"=="0" (
  echo px build: emitted C is empty ^<-- broken toolchain
  exit /b 3
)

call :detect_cc
if "%CC%"=="" (
  echo px build: no C compiler found.
  echo   install MSYS2 mingw-w64, or put zig on PATH,
  echo   or set PX_CC=^<your compiler command^>. See README.txt.
  exit /b 4
)

echo [2/3] compile: %NAME%.c  -^>  %NAME%.o
%CC% -O2 -c -o "%BUILDDIR%\%NAME%.o" "%BUILDDIR%\%NAME%.c" -I"%PXINC%" -I"%PXINC%\shim"
if errorlevel 1 (
  echo px build: C compile failed ^<-- see error above
  exit /b 5
)

echo [3/3] link: %NAME%.o + runtime  -^>  %OUT%
pushd "%PXROOT%"
%CC% -static -O2 -pthread -o "%OUT%" "%BUILDDIR%\%NAME%.o" @"%PXLIB%\objs.rsp" -lws2_32 -lbcrypt
set "LRC=!errorlevel!"
popd
if not "%LRC%"=="0" (
  echo px build: link failed ^<-- see error above
  exit /b 6
)

rem M530 S3: QUIC package -- msquic.dll must sit next to the output exe
if exist "%PXBIN%\msquic.dll" (
  for %%O in ("%OUT%") do copy /y "%PXBIN%\msquic.dll" "%%~dpOmsquic.dll" >nul
)
for %%S in ("%OUT%") do echo build OK: %%~fS  ^(%%~zS bytes^)
exit /b 0

rem ============================================================
rem  build --pxe (M532): emit portable bytecode with pxc.exe --emit-pxe
rem     .pxe is platform independent; run it with bin\pxvm.exe (px run x.pxe)
rem ============================================================
:build_pxe_go
if not exist "%PXBIN%\pxc.exe" ( echo px build: missing bin\pxc.exe & exit /b 4 )
if "%OUT%"=="" set "OUT=%BUILDDIR%\%NAME%.pxe"
"%PXBIN%\pxc.exe" --emit-pxe --out "%OUT%" "%SRC%"
if errorlevel 1 (
  echo px build: pxe emit failed ^(pxc --emit-pxe^) ^<-- see error above
  exit /b 3
)
for %%S in ("%OUT%") do echo build OK: %%~fS  ^(%%~zS bytes^)
exit /b 0

rem ============================================================
rem  run <file.px> [args...]
rem ============================================================
:do_run
set "SRC=%~1"
if "%SRC%"=="" ( echo px run: missing source file & exit /b 2 )
if not exist "%SRC%" ( echo px run: source not found "%SRC%" & exit /b 2 )
if /i "%~x1"==".pxe" goto run_pxe
if not exist "%PXBIN%\pxi.exe" ( echo px run: missing bin\pxi.exe & exit /b 4 )
shift
set "REST="
:run_args
if "%~1"=="" goto run_go
set "REST=!REST! %1"
shift
goto run_args
:run_go
rem W54 (P0): interpreter contract is "script is the LAST argument"
rem   (selfhost/interp.px: let f = a[len(a) - 1]).  tools/px fixed the same
rem   thing in M106-S4; this driver still put the script first, so
rem   "px run file.px arg" interpreted the FIRST ARG as the script and died
rem   with "io: cannot read file <arg>".  Both are equivalent only when the
rem   script takes no arguments -- which is why every probe until W51 missed it.
"%PXBIN%\pxi.exe" !REST! "%SRC%"
exit /b !errorlevel!

rem ============================================================
rem  run <file.pxe> [args...] (M532) -> bin\pxvm.exe (module FIRST, then args)
rem ============================================================
:run_pxe
if not exist "%PXBIN%\pxvm.exe" ( echo px run: missing bin\pxvm.exe & exit /b 4 )
shift
set "REST="
:run_pxe_args
if "%~1"=="" goto run_pxe_go
set "REST=!REST! %1"
shift
goto run_pxe_args
:run_pxe_go
"%PXBIN%\pxvm.exe" "%SRC%" !REST!
exit /b !errorlevel!

rem ============================================================
rem  :detect_cc  -- sets CC (may contain spaces, e.g. "zig cc -target ...")
rem ============================================================
:detect_cc
set "CC="
if defined PX_CC set "CC=%PX_CC%"
if not defined CC (
  where x86_64-w64-mingw32-gcc >nul 2>nul
  if not errorlevel 1 set "CC=x86_64-w64-mingw32-gcc"
)
if not defined CC (
  where zig >nul 2>nul
  if not errorlevel 1 set "CC=zig cc -target x86_64-windows-gnu"
)
goto :eof

rem ============================================================
rem ============================================================
rem  fmt / lint / lsp / test  (v0.2.0: the editing-side toolchain)
rem ------------------------------------------------------------
rem  These forward to the self-hosted tools built as native PE32+:
rem    fmt  -> bin\pxfmt.exe   (format in place with -w, else stdout)
rem    lint -> bin\pxlint.exe
rem    lsp  -> bin\pxlsp.exe   (stdio LSP; editors launch this)
rem    test -> bin\pxtest.exe
rem  Env: PX_PXCHECK points pxlsp at bin\pxcheck.exe for deep diagnostics.
rem ============================================================
:do_fmt
if not exist "%PXBIN%\pxfmt.exe" ( echo px fmt: missing bin\pxfmt.exe & exit /b 4 )
"%PXBIN%\pxfmt.exe" %*
exit /b %ERRORLEVEL%

:do_lint
if not exist "%PXBIN%\pxlint.exe" ( echo px lint: missing bin\pxlint.exe & exit /b 4 )
"%PXBIN%\pxlint.exe" %*
exit /b %ERRORLEVEL%

:do_lsp
if not exist "%PXBIN%\pxlsp.exe" ( echo px lsp: missing bin\pxlsp.exe & exit /b 4 )
if exist "%PXBIN%\pxcheck.exe" set "PX_PXCHECK=%PXBIN%\pxcheck.exe"
"%PXBIN%\pxlsp.exe" %*
exit /b %ERRORLEVEL%

:do_test
if not exist "%PXBIN%\pxtest.exe" ( echo px test: missing bin\pxtest.exe & exit /b 4 )
"%PXBIN%\pxtest.exe" %*
exit /b %ERRORLEVEL%

:usage
echo PuXian Windows development driver %PX_VERSION%
echo.
echo   px build ^<file.px^> [-full] [-pxe] [-o out] [-v]  compile to .exe (or .pxe bytecode)
echo   px run   ^<file.px^|.pxe^> [args...]                    interpret / run .pxe via pxvm
echo   px fmt   ^<file.px^> [-w]                         format (stdout unless -w)
echo   px lint  ^<file.px^>                             static check
echo   px test  ^<dir^>                                  run tests
echo   px lsp                                              LSP server on stdio (editors)
echo   px doctor                                        self-check
echo   px version                                       version
echo.
echo build needs a C compiler (mingw-w64 or zig); run only needs bin\pxi.exe.
exit /b 1
