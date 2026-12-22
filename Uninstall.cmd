@echo off
setlocal
if "%~1"=="" (
    powershell.exe -NoLogo -NoProfile -File "%~dp0mod.ps1" -Action Remove
) else (
    powershell.exe -NoLogo -NoProfile -File "%~dp0mod.ps1" -Action Remove -GameDir "%~f1"
)
set "rc=%errorlevel%"
pause
exit /b %rc%
