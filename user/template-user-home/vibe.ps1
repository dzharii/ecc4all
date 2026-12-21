#!/usr/bin/env pwsh
#requires -Version 7.0

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# Choose vibe-copilot-cli.ps1, vibe-codex-cli.ps1, or vibe-antigravity-cli.ps1.
$providerLauncher = Join-Path $PSScriptRoot 'vibe-copilot-cli.ps1'
& $providerLauncher @args
exit $LASTEXITCODE
