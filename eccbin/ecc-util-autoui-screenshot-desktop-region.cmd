@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-autoui-screenshot-desktop-region.ps1" %*
exit /b %errorlevel%
