@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-git-create-local-branch.ps1" %*
exit /b %errorlevel%
