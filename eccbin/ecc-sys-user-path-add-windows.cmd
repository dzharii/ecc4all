@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-sys-user-path-add-windows.ps1" %*
exit /b %errorlevel%
