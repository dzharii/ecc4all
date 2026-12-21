@echo off
pwsh -NoLogo -NoProfile -File "%~dp0ecc-util-git-worktree-ls.ps1" %*
exit /b %errorlevel%
