@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-random-get-guid.ps1" %*
exit /b %errorlevel%
