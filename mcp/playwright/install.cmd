@echo off
pwsh -NoLogo -NoProfile -File "%~dp0Install-PlaywrightMcp.ps1" %*
exit /b %errorlevel%
