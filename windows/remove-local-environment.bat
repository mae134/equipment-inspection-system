@echo off
setlocal
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%~dp0..\scripts\launcher\full-compose.ps1" remove
set "launcher_status=%errorlevel%"
pause
exit /b %launcher_status%
