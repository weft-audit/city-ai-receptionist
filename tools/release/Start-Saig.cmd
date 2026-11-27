@echo off
setlocal
cd /d "%~dp0"
chcp 65001 >nul
set "PYTHONUTF8=1"
set "PYTHONPATH="
set "PYTHONNOUSERSITE=1"

if exist "python\python.exe" (
  set "SAIG_PYTHON=python\python.exe"
  set "PYTHONHOME=%CD%\python"
  goto :run
)

set "SAIG_PYTHON=.venv\Scripts\python.exe"
if not exist "%SAIG_PYTHON%" (
  echo [SAIG] Bundled runtime not found; creating a local Python environment...
  where py >nul 2>nul
  if not errorlevel 1 (
    py -3 -m venv .venv
  ) else (
    python -m venv .venv
  )
  if errorlevel 1 goto :setup_failed
)

if not exist ".venv\.saig_dependencies_installed_v2" (
  echo [SAIG] Installing pinned dependencies...
  "%SAIG_PYTHON%" -m pip install --disable-pip-version-check --only-binary=:all: -r runtime\requirements-windows.lock
  if errorlevel 1 goto :setup_failed
  > ".venv\.saig_dependencies_installed_v2" echo installed
)

:run
if defined SAIG_PORT (
  set "SAIG_PORT_DISPLAY=%SAIG_PORT%"
) else (
  set "SAIG_PORT_DISPLAY=8766"
)
echo [SAIG] Starting at http://127.0.0.1:%SAIG_PORT_DISPLAY%
echo [SAIG] Close this window or press Ctrl+C to stop the Host.
"%SAIG_PYTHON%" tools\release\run_release.py
goto :eof

:setup_failed
echo.
echo [SAIG] Setup failed. Install Python 3.11 or newer, then run again.
pause
exit /b 1
