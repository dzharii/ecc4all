@echo off
rem Feature: Terminal-safe interactive ECC startup; delegates platform-specific
rem terminal selection to ecc-launch.ps1 while preserving the caller's directory.
setlocal

set "ECC_INVOCATION_DIRECTORY=%CD%"
set "ECC_ROOT=%~dp0"

call "%ECC_ROOT%check-software-requirements.cmd" >nul 2>&1
if errorlevel 1 (
    call "%ECC_ROOT%check-software-requirements.cmd"
    exit /b 1
)

pwsh -NoLogo -ExecutionPolicy Bypass -File "%ECC_ROOT%eccbin\ecc-launch.ps1" %*
if errorlevel 1 (
    exit /b %errorlevel%
)