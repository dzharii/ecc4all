@echo off
pwsh -NoLogo -NoProfile -File "%~dp0Test-PlaywrightMcp.ps1" %*
exit /b %errorlevel%
