@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-sys-info-cmd-tools-installed.ps1" %*
exit /b %errorlevel%
