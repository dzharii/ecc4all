@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-autoui-screenshot-desktop-active-window.ps1" %*
exit /b %errorlevel%
