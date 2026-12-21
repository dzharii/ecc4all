@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-random-get-tag.ps1" %*
exit /b %errorlevel%
