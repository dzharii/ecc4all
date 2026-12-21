@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-wait-with-interval.ps1" %*
exit /b %errorlevel%
