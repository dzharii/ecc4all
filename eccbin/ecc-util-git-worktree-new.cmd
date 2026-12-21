@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-git-worktree-new.ps1" %*
exit /b %errorlevel%
