@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-sys-user-init-welcome.ps1" %*
exit /b %errorlevel%
