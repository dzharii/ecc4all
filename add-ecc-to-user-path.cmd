@echo off
setlocal

set "ECC_ROOT=%~dp0"

where pwsh >nul 2>nul
if errorlevel 1 (
    echo [ERROR] PowerShell 7 ^(pwsh^) is required to update the current-user PATH.
    exit /b 20
)

pwsh -NoLogo -NoProfile -ExecutionPolicy Bypass -File "%ECC_ROOT%eccbin\ecc-sys-user-path-add-windows.ps1" %*
exit /b %errorlevel%
