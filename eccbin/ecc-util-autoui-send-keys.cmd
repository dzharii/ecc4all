@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-autoui-send-keys.ps1" %*
exit /b %errorlevel%
