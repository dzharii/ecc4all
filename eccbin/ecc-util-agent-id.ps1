#!/usr/bin/env pwsh
#requires -Version 7.0

param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-progress-reports.psm1') -Force

(Get-EccProgressAgentIdentity).AgentId
