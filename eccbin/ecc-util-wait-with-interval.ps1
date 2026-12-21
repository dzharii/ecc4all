#!/usr/bin/env pwsh
# ecc-util-wait-with-interval.ps1
# Sleeps for a specified number of seconds. Reusable delay utility.
# Usage: .\ecc-util-wait-with-interval.ps1 -Seconds 300

param(
    [Parameter(Mandatory = $true)]
    [int]$Seconds
)

Write-Host "Waiting $Seconds seconds (until $(([DateTime]::Now.AddSeconds($Seconds)).ToString('HH:mm:ss')))..."
Start-Sleep -Seconds $Seconds
Write-Host "Wait complete."
