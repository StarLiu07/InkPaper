@echo off
setlocal
chcp 65001 >nul
set "PYTHONUTF8=1"
cd /d "%~dp0"

set "PY="
for %%N in (python3.13.exe python3.exe python.exe) do (
  if not defined PY (
    for /f "delims=" %%P in ('where %%N 2^>nul') do (
      if not defined PY (
        "%%P" -c "import sys" >nul 2>nul
        if not errorlevel 1 set "PY=%%P"
      )
    )
  )
)

if not defined PY (
  echo [错误] 未找到可用的 Python 3.13。
  echo        请安装 Python 3.13 并加入 PATH，注意避开 Microsoft Store 的 python.exe 占位程序。
  echo.
  pause
  exit /b 1
)

set "DRYRUN="
:parse
if "%~1"=="" goto run
if /i "%~1"=="--dry-run" set "DRYRUN=1"
shift
goto parse

:run
"%PY%" -B "%~dp0scripts\release_current.py" %*
set "RC=%ERRORLEVEL%"
if not defined DRYRUN pause
exit /b %RC%
