@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-git-worktree-help.ps1" %*
exit /b %errorlevel%
