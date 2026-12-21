@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-sys-user-whoami.ps1" %*
exit /b %errorlevel%
