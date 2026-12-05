@echo off
rem One-click launcher for LanFT (Windows). Double-click, or run: start-lanft.cmd -Restart
setlocal
set "PS1=%~dp0scripts\start-windows.ps1"
if not exist "%PS1%" (
  echo [ERROR] %PS1% not found.
  pause
  exit /b 1
)
powershell -NoProfile -ExecutionPolicy Bypass -File "%PS1%" %*
set "RC=%ERRORLEVEL%"
if "%~1"=="" (
  echo.
  pause
)
exit /b %RC%
