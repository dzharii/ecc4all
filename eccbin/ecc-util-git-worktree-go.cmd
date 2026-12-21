@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-git-worktree-go.ps1" %*
exit /b %errorlevel%
