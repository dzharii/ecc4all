@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-sys-topic-join.ps1" %*
exit /b %errorlevel%
