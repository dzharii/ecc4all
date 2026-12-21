@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-sys-topic-new.ps1" %*
exit /b %errorlevel%
