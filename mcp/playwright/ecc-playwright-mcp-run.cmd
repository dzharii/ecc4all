@echo off
pwsh -NoLogo -NoProfile -File "%~dp0Start-PlaywrightMcp.ps1" %*
exit /b %errorlevel%
