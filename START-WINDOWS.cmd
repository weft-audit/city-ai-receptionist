@echo off
setlocal
cd /d "%~dp0"
set PYTHONNOUSERSITE=1

if exist ".venv\Scripts\python.exe" goto run

where py >nul 2>nul
if errorlevel 1 goto use_python
py -3.14 -m venv .venv
if errorlevel 1 goto fail
goto install

:use_python
python -m venv .venv
if errorlevel 1 goto fail

:install
".venv\Scripts\python.exe" -m pip install --disable-pip-version-check -r runtime\requirements-windows.lock
if errorlevel 1 goto fail

:run
".venv\Scripts\python.exe" -s -m runtime.run
exit /b %errorlevel%

:fail
echo.
echo SAIG setup failed. Check Python 3.14 and network access.
pause
exit /b 1
