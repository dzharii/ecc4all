@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-sys-diag-terminal.ps1" %*
exit /b %errorlevel%
