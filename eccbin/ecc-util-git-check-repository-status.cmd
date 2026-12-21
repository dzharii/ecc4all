@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-git-check-repository-status.ps1" %*
exit /b %errorlevel%
