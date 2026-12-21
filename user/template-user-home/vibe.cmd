@echo off
pwsh -NoLogo -NoProfile -File "%~dp0vibe.ps1" %*
exit /b %errorlevel%
