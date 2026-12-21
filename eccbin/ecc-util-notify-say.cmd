@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-notify-say.ps1" %*
exit /b %errorlevel%
