@echo off
setlocal EnableExtensions
cd /d "%~dp0"
echo [*] Remote-desktop-control bootstrap
powershell -NoProfile -ExecutionPolicy Bypass -File "%~dp0scripts\Bootstrap.ps1"
set "RC=%errorlevel%"
echo [*] Bootstrap exited %RC%
exit /b %RC%
