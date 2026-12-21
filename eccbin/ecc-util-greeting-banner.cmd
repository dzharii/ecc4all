@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-greeting-banner.ps1" %*
exit /b %errorlevel%
