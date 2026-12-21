@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-pwsh-constrained-mode.ps1" %*
exit /b %errorlevel%
