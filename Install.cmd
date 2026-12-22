@echo off
setlocal
if "%~1"=="" (
    powershell.exe -NoLogo -NoProfile -File "%~dp0mod.ps1" -Action Install
) else (
    powershell.exe -NoLogo -NoProfile -File "%~dp0mod.ps1" -Action Install -GameDir "%~f1"
)
set "rc=%errorlevel%"
pause
exit /b %rc%
