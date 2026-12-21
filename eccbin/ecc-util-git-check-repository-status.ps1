#!/usr/bin/env pwsh
#requires -Version 7.0

$ErrorActionPreference = 'Continue'

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

# --- ANSI capability detection (mirrors ecc-util-greeting-banner.ps1) ---------
function Test-AnsiAvailable {
    if ([Console]::IsOutputRedirected) {
        return $false
    }

    if ($env:NO_COLOR) {
        return $false
    }

    if ($env:TERM -eq 'dumb') {
        return $false
    }

    if ($env:FORCE_COLOR) {
        return $true
    }

    try {
        if ($Host.UI.SupportsVirtualTerminal) {
            return $true
        }
    }
    catch {
    }

    if ($IsWindows) {
        if ($env:WT_SESSION) {
            return $true
        }

        if ($env:ConEmuANSI -eq 'ON') {
            return $true
        }

        if ($env:ANSICON) {
            return $true
        }

        if ($env:TERM_PROGRAM) {
            return $true
        }

        return $false
    }

    if ($env:TERM) {
        return $true
    }

    return $false
}

$script:Esc = [char]27
$script:Ansi = Test-AnsiAvailable

$script:Color = @{
    Green  = '92'
    Yellow = '93'
    Red    = '91'
    Cyan   = '96'
    Gray   = '90'
}

function Get-Colored {
    param(
        [string]$Text,
        [string]$Code
    )

    if (-not $script:Ansi -or (Test-EccStringBlank $Code)) {
        return $Text
    }

    return ('{0}[{1}m{2}{0}[0m' -f $script:Esc, $Code, $Text)
}

function Write-Colored {
    param(
        [string]$Text,
        [string]$Code
    )

    Write-Output (Get-Colored $Text $Code)
}

function Get-StatusCodeColor {
    param([string]$Code)

    $conflict = @('DD', 'AA', 'UU', 'AU', 'UA', 'DU', 'UD')

    if ($conflict -contains $Code) {
        return $script:Color.Red
    }

    if ($Code -eq '??') {
        return $script:Color.Yellow
    }

    if ($Code.Contains('U')) {
        return $script:Color.Red
    }

    if ($Code.Contains('D')) {
        return $script:Color.Red
    }

    if ($Code.Contains('R')) {
        return $script:Color.Cyan
    }

    if ($Code.Contains('C')) {
        return $script:Color.Cyan
    }

    if ($Code.Contains('A')) {
        return $script:Color.Green
    }

    if ($Code.Contains('M')) {
        return $script:Color.Yellow
    }

    return ''
}

function Invoke-Git {
    $output = & git @args 2>$null
    $script:GitExit = $LASTEXITCODE
    return $output
}

$insideWorkTree = Invoke-Git rev-parse --is-inside-work-tree

if ($script:GitExit -ne 0 -or (Get-EccFirstNonBlankLine $insideWorkTree) -ne 'true') {
    Write-Output 'Git status: not inside a Git repository.'
    return
}

Write-Colored 'Git status' $script:Color.Cyan

# --- Branch / detached HEAD ---------------------------------------------------
$branch = Get-EccFirstNonBlankLine (Invoke-Git branch --show-current)

if (Test-EccStringBlank $branch) {
    $shortHash = Get-EccFirstNonBlankLine (Invoke-Git rev-parse --short HEAD)

    if (Test-EccStringBlank $shortHash) {
        Write-Output ('Branch: ' + (Get-Colored 'detached HEAD (unknown commit)' $script:Color.Cyan))
    }
    else {
        Write-Output ('Branch: ' + (Get-Colored "detached HEAD at $shortHash" $script:Color.Cyan))
    }
}
else {
    Write-Output ('Branch: ' + (Get-Colored $branch $script:Color.Cyan))
}

# --- Working tree -------------------------------------------------------------
$porcelain = @(Invoke-Git status --porcelain=v1)
$changes = @($porcelain | Where-Object { $_ -ne '' })

$conflictCodes = @('DD', 'AA', 'UU', 'AU', 'UA', 'DU', 'UD')
$hasConflict = $false

foreach ($line in $changes) {
    $code = if ($line.Length -ge 2) { $line.Substring(0, 2) } else { $line }

    if ($conflictCodes -contains $code -or $code.Contains('U')) {
        $hasConflict = $true
        break
    }
}

if ($changes.Count -eq 0) {
    Write-Colored 'Working tree: clean' $script:Color.Green
}
else {
    $summaryColor = if ($hasConflict) { $script:Color.Red } else { $script:Color.Yellow }
    Write-Colored "Working tree: $($changes.Count) uncommitted change(s)" $summaryColor
    Write-Output ''

    foreach ($line in $changes) {
        if ($line.Length -ge 2) {
            $code = $line.Substring(0, 2)
            $rest = $line.Substring(2)
            Write-Output ((Get-Colored $code (Get-StatusCodeColor $code)) + $rest)
        }
        else {
            Write-Output $line
        }
    }

    Write-Output ''
}

# --- Upstream detection (needed before fetch, printed after) ------------------
$upstream = Get-EccFirstNonBlankLine (Invoke-Git rev-parse --abbrev-ref --symbolic-full-name '@{u}')
$hasUpstream = -not ($script:GitExit -ne 0 -or (Test-EccStringBlank $upstream))

# --- Resolve fetch remote -----------------------------------------------------
# Prefer the remote associated with the configured upstream; otherwise fall back
# to 'origin' when that remote exists. If neither is available, skip the fetch.
$remotes = @(Invoke-Git remote | Where-Object { $_ -ne '' })
$fetchRemote = $null

if ($hasUpstream -and -not (Test-EccStringBlank $branch)) {
    $configuredRemote = Get-EccFirstNonBlankLine (Invoke-Git config --get "branch.$branch.remote")

    if (-not (Test-EccStringBlank $configuredRemote)) {
        $configuredRemote = $configuredRemote.Trim()

        if ($remotes -contains $configuredRemote) {
            $fetchRemote = $configuredRemote
        }
    }
}

if ($null -eq $fetchRemote -and ($remotes -contains 'origin')) {
    $fetchRemote = 'origin'
}

# --- Best-effort fetch (refresh remote-tracking refs only) --------------------
# Never uses 'git pull': this must not merge, rebase, or touch the working tree,
# staged files, current branch contents, or local commits. It only updates
# remote-tracking refs (origin/main, origin/<branch>, ...). The fetch is bounded
# by a short timeout and suppresses credential prompts so a startup/hook path is
# never blocked by a network or auth problem.
$fetchState = 'skipped'
$fetchTimeoutSeconds = 5

if ($null -ne $fetchRemote) {
    $oldGitTerminalPrompt = $env:GIT_TERMINAL_PROMPT
    $env:GIT_TERMINAL_PROMPT = '0'

    try {
        $job = Start-Job -ScriptBlock {
            param($RepoPath, $Remote)

            Set-Location -LiteralPath $RepoPath
            $env:GIT_TERMINAL_PROMPT = '0'
            & git fetch --quiet --no-tags $Remote 2>$null
            $LASTEXITCODE
        } -ArgumentList (Get-Location).Path, $fetchRemote

        $completed = Wait-Job -Job $job -Timeout $fetchTimeoutSeconds

        if ($null -eq $completed) {
            $fetchState = 'timeout'
            Stop-Job -Job $job -ErrorAction SilentlyContinue | Out-Null
        }
        else {
            $exitCode = Receive-Job -Job $job -ErrorAction SilentlyContinue | Select-Object -Last 1

            if ($exitCode -eq 0) {
                $fetchState = 'success'
            }
            else {
                $fetchState = 'failed'
            }
        }

        Remove-Job -Job $job -Force -ErrorAction SilentlyContinue | Out-Null
    }
    finally {
        $env:GIT_TERMINAL_PROMPT = $oldGitTerminalPrompt
    }
}

# --- Remote refs status -------------------------------------------------------
switch ($fetchState) {
    'success' {
        Write-Colored "Remote refs: refreshed from $fetchRemote." $script:Color.Green
    }
    'failed' {
        Write-Colored "Remote refs: fetch from $fetchRemote failed; divergence may be based on stale local refs." $script:Color.Red
    }
    'timeout' {
        Write-Colored "Remote refs: fetch from $fetchRemote timed out; divergence may be based on stale local refs." $script:Color.Red
    }
    default {
        Write-Colored 'Remote refs: no fetch target available; divergence is based on local Git refs.' $script:Color.Yellow
    }
}

# --- Upstream divergence ------------------------------------------------------
if (-not $hasUpstream) {
    Write-Colored 'Upstream: none configured' $script:Color.Yellow
}
else {
    $counts = Get-EccFirstNonBlankLine (Invoke-Git rev-list --left-right --count 'HEAD...@{u}')

    if ($script:GitExit -ne 0 -or (Test-EccStringBlank $counts)) {
        Write-Colored "Upstream: $upstream, divergence unavailable" $script:Color.Gray
    }
    else {
        $parts = $counts -split '\s+' | Where-Object { $_ -ne '' }
        $ahead = [int]$parts[0]
        $behind = [int]$parts[1]

        if ($ahead -eq 0 -and $behind -eq 0) {
            Write-Colored "Upstream: $upstream, up to date" $script:Color.Green
        }
        elseif ($behind -gt 0) {
            Write-Colored "Upstream: $upstream, behind by $behind, ahead by $ahead" $script:Color.Red
        }
        else {
            Write-Colored "Upstream: $upstream, behind by $behind, ahead by $ahead" $script:Color.Yellow
        }
    }
}

# --- Main divergence ----------------------------------------------------------
$mainRef = $null

foreach ($candidate in @('main', 'origin/main')) {
    Invoke-Git rev-parse --verify --quiet "$candidate^{commit}" | Out-Null

    if ($script:GitExit -eq 0) {
        $mainRef = $candidate
        break
    }
}

if ($null -eq $mainRef) {
    Write-Colored 'Main reference: none found (no local main or origin/main)' $script:Color.Yellow
}
else {
    $counts = Get-EccFirstNonBlankLine (Invoke-Git rev-list --left-right --count "HEAD...$mainRef")

    if ($script:GitExit -ne 0 -or (Test-EccStringBlank $counts)) {
        Write-Colored "Main reference: $mainRef, divergence unavailable" $script:Color.Gray
    }
    else {
        $parts = $counts -split '\s+' | Where-Object { $_ -ne '' }
        $ahead = [int]$parts[0]
        $behind = [int]$parts[1]

        if ($behind -gt 0) {
            Write-Colored "Main reference: $mainRef, behind by $behind, ahead by $ahead" $script:Color.Red
        }
        elseif ($ahead -gt 0) {
            Write-Colored "Main reference: $mainRef, behind by $behind, ahead by $ahead" $script:Color.Yellow
        }
        else {
            Write-Colored "Main reference: $mainRef, behind by $behind, ahead by $ahead" $script:Color.Green
        }
    }
}
