@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-sys-run-regression-tests.ps1" %*
exit /b %errorlevel%
