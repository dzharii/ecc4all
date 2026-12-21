@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-sys-user-path-add-linux.ps1" %*
exit /b %errorlevel%
