@echo off
setlocal EnableExtensions

set "MISSING=0"

echo.
echo Environment & Command Center - software requirements check
echo -------------------------------------------------

where git >nul 2>nul
if errorlevel 1 (
  set /a MISSING+=1
  echo [MISSING] Git
) else (
  for /f "delims=" %%V in ('git --version 2^>nul') do echo [OK]      %%V
)

where pwsh >nul 2>nul
if errorlevel 1 (
  set /a MISSING+=1
  echo [MISSING] PowerShell 7 ^(pwsh^)
) else (
  for /f "delims=" %%V in ('pwsh --version 2^>nul') do echo [OK]      %%V
)

echo.
if "%MISSING%"=="0" (
  echo OK: Required software is available.
  exit /b 0
)

echo ERROR: %MISSING% required software item(s) are missing.
echo Review README.md for installation guidance.
exit /b 1

