#!/usr/bin/env pwsh
#requires -Version 7.0
# Non-interactive tests for the testable parts of lib-ecc-select.psm1:
# matching, the pure frame builder, the interactivity gate, and the numbered
# fallback. The interactive ANSI loop itself must be verified by a human in a
# real terminal (see ecc-sys-diag-terminal.ps1).

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module -Name (Join-Path $PSScriptRoot 'lib-ecc-select.psm1') -Force -WarningAction SilentlyContinue

$script:Pass = 0
$script:Fail = 0

function Assert-True {
    param([string] $Name, [bool] $Condition, [string] $Detail = '')
    if ($Condition) {
        $script:Pass++
        Write-Host "  PASS  $Name" -ForegroundColor Green
    }
    else {
        $script:Fail++
        Write-Host "  FAIL  $Name $Detail" -ForegroundColor Red
    }
}

# Strip ANSI escape sequences so we can assert on visible text/structure.
function Strip-Ansi {
    param([string] $Text)
    return ($Text -replace "$([char]27)\[[0-9;]*[A-Za-z]", '')
}

$items = @('alpha-topic', 'beta-topic', 'demo-project-inventory', 'test-topic', 'test-topic-2', 'zeta')

Write-Host 'Find-EccCliSelectionMatches' -ForegroundColor Cyan
$r = @(Find-EccCliSelectionMatches -Items $items -Search '')
Assert-True 'empty search returns all' ($r.Count -eq $items.Count) "got $($r.Count)"

$r = @(Find-EccCliSelectionMatches -Items $items -Search 'topic')
Assert-True 'substring topic -> 4' ($r.Count -eq 4) "got $($r.Count): $($r -join ',')"

$r = @(Find-EccCliSelectionMatches -Items $items -Search 'TEST')
Assert-True 'case-insensitive TEST -> 2' ($r.Count -eq 2) "got $($r.Count)"

$r = @(Find-EccCliSelectionMatches -Items $items -Search 'pnv')
Assert-True 'fuzzy pnv -> demo-project-inventory' ($r.Count -eq 1 -and $r[0] -eq 'demo-project-inventory') "got $($r -join ',')"

$r = @(Find-EccCliSelectionMatches -Items $items -Search 'zzzzz')
Assert-True 'no match -> empty' ($r.Count -eq 0) "got $($r.Count)"

Write-Host 'Get-EccCliFrame' -ForegroundColor Cyan
$rows = 4
$frame = Get-EccCliFrame -Filtered $items -SelectedIndex 0 -SearchText '' -Prompt 'Pick' -RowsForItems $rows -Width 80
$lines = (Strip-Ansi $frame) -split "`r`n"
# split on CRLF leaves a trailing empty element after the last CRLF
$lineCount = ($lines | Where-Object { $_ -ne '' -or $true }).Count - 1
Assert-True 'frame emits prompt + RowsForItems lines' ($lineCount -eq (1 + $rows)) "got $lineCount lines"

Assert-True 'frame line 0 contains prompt' ((Strip-Ansi $frame).Contains('Pick:')) ''
Assert-True 'selected marker present on first item' (((Strip-Ansi $frame) -split "`r`n")[1].Contains('> alpha-topic')) "line1=$((((Strip-Ansi $frame) -split "`r`n")[1]))"

# Selected index in the middle: marker should move.
$frame2 = Get-EccCliFrame -Filtered $items -SelectedIndex 2 -SearchText 'cr' -Prompt 'Pick' -RowsForItems $rows -Width 80
$plain2 = Strip-Ansi $frame2
Assert-True 'filter text shown in prompt' ($plain2.Contains('Pick: cr')) ''
Assert-True 'item index 2 is marked' (($plain2 -split "`r`n")[3].Contains('> ')) "line3=$((($plain2 -split "`r`n")[3]))"

# Scrolling: many items, selection near the end, small window.
$many = 1..20 | ForEach-Object { "topic-$_" }
$frameScroll = Get-EccCliFrame -Filtered $many -SelectedIndex 19 -SearchText '' -Prompt 'Pick' -RowsForItems 5 -Width 80
$plainScroll = Strip-Ansi $frameScroll
Assert-True 'scroll keeps last item visible' ($plainScroll.Contains('topic-20')) ''
Assert-True 'scroll hides first item' (-not $plainScroll.Contains('topic-1 ')) ''

# No matches case.
$frameEmpty = Get-EccCliFrame -Filtered @() -SelectedIndex 0 -SearchText 'zzz' -Prompt 'Pick' -RowsForItems 4 -Width 80
Assert-True 'empty filtered shows (no matches)' ((Strip-Ansi $frameEmpty).Contains('(no matches)')) ''

# Narrow terminal: every visible line must fit within width.
$frameNarrow = Get-EccCliFrame -Filtered $items -SelectedIndex 0 -SearchText '' -Prompt 'Pick' -RowsForItems 3 -Width 20
$plainNarrow = Strip-Ansi $frameNarrow
$tooWide = @($plainNarrow -split "`r`n" | Where-Object { $_.Length -gt 20 })
Assert-True 'narrow width truncates lines' ($tooWide.Count -eq 0) "overflow lines: $($tooWide.Count)"

Write-Host 'Test-EccCliInteractive' -ForegroundColor Cyan
# This test harness runs under a redirected console (output captured), so the
# gate must report non-interactive here.
Assert-True 'redirected console is non-interactive' (-not (Test-EccCliInteractive)) ''

Write-Host 'Select-EccCliItem fallback path' -ForegroundColor Cyan
# Single item short-circuits without any prompt.
$one = Select-EccCliItem -Items @('only-topic') -Title 'X' -Prompt 'Pick'
Assert-True 'single item auto-selected' ($one -eq 'only-topic') "got '$one'"

# Empty list returns null.
$none = Select-EccCliItem -Items @() -Title 'X' -Prompt 'Pick'
Assert-True 'empty list returns null' ($null -eq $none) "got '$none'"

Write-Host ''
$resultColor = if ($script:Fail -eq 0) { 'Green' } else { 'Red' }
Write-Host "Results: $script:Pass passed, $script:Fail failed" -ForegroundColor $resultColor
if ($script:Fail -gt 0) { exit 1 }
