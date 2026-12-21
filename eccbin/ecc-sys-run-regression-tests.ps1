#!/usr/bin/env pwsh
#requires -Version 7.0

<#
.SYNOPSIS
Runs every ECC regression suite supported by the current operating system.

.DESCRIPTION
Runs the same regression suites used by CI, without downloading dependencies.
All temporary files are redirected to one disposable operating-system temporary
directory. The command compares tracked, untracked, and ignored repository state
before and after the run and fails if the tests leave repository changes.
#>

param(
    [ValidateRange(1, 3600)]
    [int] $SuiteTimeoutSeconds = 300
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-regression.psm1') -Force
$repositoryRoot = Split-Path $PSScriptRoot -Parent
Invoke-EccRegressionTests -RepositoryRoot $repositoryRoot -TimeoutSeconds $SuiteTimeoutSeconds
