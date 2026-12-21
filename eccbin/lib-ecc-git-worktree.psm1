#requires -Version 7.0

<#
.SYNOPSIS
    Shared git-worktree helpers for the ecc-util-git-worktree-* command family.

.DESCRIPTION
    This module is the single reusable back-end for the four thin front-end
    command scripts:

        ecc-util-git-worktree-new.ps1   -> New-EccGitWorktree
        ecc-util-git-worktree-ls.ps1    -> Get-EccGitWorktrees / Write-EccGitWorktreeList
        ecc-util-git-worktree-go.ps1    -> Get-EccLatestGitWorktree
        ecc-util-git-worktree-help.ps1  -> Write-EccGitWorktreeHelp

    It is a faithful, condensed port of the standalone gitwt.ps1 tool into the
    ECC "shared module + one file per command" convention. All git access goes
    through Invoke-EccGit so exit codes are checked explicitly and nothing here
    ever mutates a branch, commits, or pushes -- the worktree commands are purely
    additive (create a sibling worktree, list worktrees, jump to one).

    Worktrees created by this family are placed next to the repository as
    siblings, named:

        <repo-name>-wt-<yyyyMMdd-HHmmss>

    The timestamped naming lets "go" reliably find the most recently created
    ECC worktree for the current repository.
#>

Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

# PowerShell 7 can promote native command failures to terminating errors. This
# module checks $LASTEXITCODE manually for every git call, so disable that here.
if (Get-Variable -Name PSNativeCommandUseErrorActionPreference -ErrorAction SilentlyContinue) {
    $PSNativeCommandUseErrorActionPreference = $false
}

# Single source of truth for the worktree folder-name timestamp. new/go MUST use
# the same format + regex so "go" can recognise what "new" created.
$script:EccWorktreeSuffix = '-wt-'
$script:EccWorktreeTimestampFormat = 'yyyyMMdd-HHmmss'
$script:EccWorktreeTimestampRegex = '(\d{8}-\d{6})'

# ---------------------------------------------------------------------------
# git plumbing
# ---------------------------------------------------------------------------

function Invoke-EccGit {
    <#
    .SYNOPSIS
        Runs git with the given argument array and returns exit code + output.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]] $GitArgs,

        [switch] $AllowFailure,

        [switch] $LogCommand
    )

    $commandLine = 'git ' + ($GitArgs -join ' ')

    if ($LogCommand) {
        Write-Host "  > $commandLine" -ForegroundColor DarkGray
    }

    $result = Invoke-EccNativeCommand -Command 'git' -Arguments $GitArgs
    $exitCode = $result.ExitCode
    $output = $result.Output

    if (($exitCode -ne 0) -and (-not $AllowFailure)) {
        Assert-EccExitCode -ExitCode $exitCode -Output $output -Message "'$commandLine' failed."
    }

    return [pscustomobject]@{
        ExitCode    = $exitCode
        Output      = @($output)
        CommandLine = $commandLine
    }
}

function Test-EccGitAvailable {
    [CmdletBinding()]
    param()
    if (-not (Test-EccCommandAvailable -Name 'git' -Application)) {
        return $false
    }

    $result = Invoke-EccNativeCommand -Command 'git' -Arguments @('--version')
    return $result.ExitCode -eq 0
}

function Assert-EccGitAvailable {
    [CmdletBinding()]
    param()
    if (-not (Test-EccGitAvailable)) {
        throw 'git was not found on PATH. Install git or open a shell where git is available.'
    }
}

function Get-EccGitRepositoryRoot {
    <#
    .SYNOPSIS
        Returns the absolute repository root, or $null if not inside a repo.
    #>
    [CmdletBinding()]
    param()

    Assert-EccGitAvailable
    $result = Invoke-EccGit -GitArgs @('rev-parse', '--show-toplevel') -AllowFailure
    if ($result.ExitCode -ne 0) { return $null }

    $root = Get-EccFirstNonBlankLine $result.Output
    if (Test-EccStringBlank $root) { return $null }
    return $root
}

function Assert-EccInGitRepository {
    [CmdletBinding()]
    param()
    $root = Get-EccGitRepositoryRoot
    if (-not $root) {
        throw 'This command must be run inside a git repository. Change into a git working tree and try again.'
    }
    return $root
}

function Get-EccGitCurrentBranchName {
    [CmdletBinding()]
    param()
    $result = Invoke-EccGit -GitArgs @('branch', '--show-current') -AllowFailure
    if ($result.ExitCode -ne 0) { return $null }
    $branch = Get-EccFirstNonBlankLine $result.Output
    if (Test-EccStringBlank $branch) { return $null }
    return $branch
}

function Get-EccGitShortHead {
    [CmdletBinding()]
    param()
    $result = Invoke-EccGit -GitArgs @('rev-parse', '--short', 'HEAD') -AllowFailure
    if ($result.ExitCode -ne 0) { return $null }
    $short = Get-EccFirstNonBlankLine $result.Output
    if (Test-EccStringBlank $short) { return $null }
    return $short
}

function Get-EccGitBranchDisplay {
    [CmdletBinding()]
    param()
    $branch = Get-EccGitCurrentBranchName
    if ($branch) { return $branch }
    $short = Get-EccGitShortHead
    if ($short) { return "detached:$short" }
    return 'unknown'
}

function Get-EccGitStartPoint {
    <#
    .SYNOPSIS
        The ref a detached worktree should start from (current branch or HEAD).
    #>
    [CmdletBinding()]
    param()
    $branch = Get-EccGitCurrentBranchName
    if ($branch) { return $branch }
    $short = Get-EccGitShortHead
    if ($short) { return 'HEAD' }
    throw 'Could not resolve the current git branch or HEAD.'
}

function Get-EccGitStatusInfo {
    <#
    .SYNOPSIS
        Working-tree cleanliness summary for the current repository.
    #>
    [CmdletBinding()]
    param()

    $result = Invoke-EccGit -GitArgs @('status', '--porcelain') -AllowFailure
    if ($result.ExitCode -ne 0) {
        return [pscustomobject]@{ Display = 'unknown'; ChangedCount = 0; IsClean = $false }
    }

    $lines = @($result.Output | Where-Object { ($null -ne $_) -and ($_.ToString().Length -gt 0) })
    $count = $lines.Count

    if ($count -eq 0) {
        return [pscustomobject]@{ Display = 'clean'; ChangedCount = 0; IsClean = $true }
    }

    $suffix = if ($count -eq 1) { 'file' } else { 'files' }
    return [pscustomobject]@{ Display = "$count changed $suffix"; ChangedCount = $count; IsClean = $false }
}

function Test-EccGitRefExists {
    <#
    .SYNOPSIS
        True when the given fully-qualified ref (e.g. refs/heads/x) resolves.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Ref
    )
    $result = Invoke-EccGit -GitArgs @('rev-parse', '--verify', '--quiet', $Ref) -AllowFailure
    return ($result.ExitCode -eq 0)
}

# ---------------------------------------------------------------------------
# repository / worktree context
# ---------------------------------------------------------------------------

function Get-EccWorktreeContext {
    <#
    .SYNOPSIS
        Everything the commands need about the current repo and the next target
        worktree path. Returns $null when not inside a git repository.
    #>
    [CmdletBinding()]
    param()

    $root = Get-EccGitRepositoryRoot
    if (-not $root) { return $null }

    $rootItem = Get-Item -LiteralPath $root
    $repoName = $rootItem.Name
    $parentPath = Get-EccParentPath $root

    $timestamp = Get-Date -Format $script:EccWorktreeTimestampFormat
    $targetName = "$repoName$($script:EccWorktreeSuffix)$timestamp"
    $targetPath = Join-EccPath $parentPath $targetName

    return [pscustomobject]@{
        Root          = $root
        RepoName      = $repoName
        ParentPath    = $parentPath
        BranchDisplay = Get-EccGitBranchDisplay
        StartPoint    = Get-EccGitStartPoint
        ShortHead     = Get-EccGitShortHead
        Status        = Get-EccGitStatusInfo
        TargetName    = $targetName
        TargetPath    = $targetPath
    }
}

function Convert-EccBranchRefToDisplay {
    [CmdletBinding()]
    param(
        [AllowNull()] [string] $BranchRef,
        [AllowNull()] [string] $Head,
        [bool] $Detached
    )
    if ($BranchRef) {
        if ($BranchRef -like 'refs/heads/*') {
            return $BranchRef.Substring('refs/heads/'.Length)
        }
        return $BranchRef
    }
    if ($Detached) {
        if ($Head) { return 'detached:' + $Head.Substring(0, [Math]::Min(7, $Head.Length)) }
        return 'detached'
    }
    return '(unknown)'
}

function Get-EccGitWorktrees {
    <#
    .SYNOPSIS
        Parsed list of the current repository's worktrees.
    #>
    [CmdletBinding()]
    param([switch] $LogCommand)

    $result = Invoke-EccGit -GitArgs @('worktree', 'list', '--porcelain') -AllowFailure -LogCommand:$LogCommand
    if ($result.ExitCode -ne 0) { return @() }

    $records = New-Object System.Collections.Generic.List[object]
    $current = @{}

    foreach ($rawLine in $result.Output) {
        $line = $rawLine.ToString()

        if (Test-EccStringBlank $line) {
            if ($current.ContainsKey('worktree')) { [void]$records.Add([hashtable]$current) }
            $current = @{}
            continue
        }
        if ($line -match '^worktree\s+(.+)$') { $current['worktree'] = $Matches[1]; continue }
        if ($line -match '^HEAD\s+(.+)$')     { $current['HEAD'] = $Matches[1]; continue }
        if ($line -match '^branch\s+(.+)$')   { $current['branch'] = $Matches[1]; continue }
        if ($line -eq 'detached')             { $current['detached'] = $true; continue }
        if ($line -eq 'bare')                 { $current['bare'] = $true; continue }
        if ($line -match '^locked')           { $current['locked'] = $true; continue }
        if ($line -match '^prunable')         { $current['prunable'] = $true; continue }
    }
    if ($current.ContainsKey('worktree')) { [void]$records.Add([hashtable]$current) }

    $repoRoot = Get-EccGitRepositoryRoot
    $repoRootFull = if ($repoRoot) { (Resolve-Path -LiteralPath $repoRoot).Path.TrimEnd('\', '/') } else { $null }

    $items = New-Object System.Collections.Generic.List[object]
    foreach ($record in $records) {
        $path = [string]$record['worktree']
        $head = if ($record.ContainsKey('HEAD')) { [string]$record['HEAD'] } else { $null }
        $branchRef = if ($record.ContainsKey('branch')) { [string]$record['branch'] } else { $null }
        $detached = $record.ContainsKey('detached')
        $bare = $record.ContainsKey('bare')

        $pathFull = try { (Resolve-Path -LiteralPath $path -ErrorAction Stop).Path.TrimEnd('\', '/') } catch { $path.TrimEnd('\', '/') }
        $isCurrent = ($repoRootFull) -and ($pathFull -ieq $repoRootFull)

        $kind = if ($isCurrent) { 'current' } elseif ($bare) { 'bare' } elseif ($detached) { 'detached' } else { 'worktree' }
        if ($record.ContainsKey('prunable')) { $kind = 'stale' }

        $commit = if ($head) { $head.Substring(0, [Math]::Min(7, $head.Length)) } else { '' }

        [void]$items.Add([pscustomobject]@{
            Kind      = $kind
            Branch    = (Convert-EccBranchRefToDisplay -BranchRef $branchRef -Head $head -Detached $detached)
            Commit    = $commit
            Path      = $path
            IsCurrent = [bool]$isCurrent
        })
    }

    return $items.ToArray()
}

function Invoke-EccWorktreePrune {
    [CmdletBinding()]
    param([switch] $LogCommand)
    $result = Invoke-EccGit -GitArgs @('worktree', 'prune') -AllowFailure -LogCommand:$LogCommand
    return ($result.ExitCode -eq 0)
}

function Get-EccWorktreeNamePattern {
    <#
    .SYNOPSIS
        Regex matching a ECC-created worktree folder name for the given repo.
    #>
    [CmdletBinding()]
    param([Parameter(Mandatory)] [string] $RepoName)
    return '^' + (ConvertTo-EccRegexLiteral $RepoName) +
        (ConvertTo-EccRegexLiteral $script:EccWorktreeSuffix) +
        $script:EccWorktreeTimestampRegex + '$'
}

function Get-EccLatestGitWorktree {
    <#
    .SYNOPSIS
        The most recently created ECC worktree for this repo, optionally filtered
        by a substring matched against the worktree path leaf or branch name.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)] [object] $Context,
        [AllowNull()] [string] $Match,
        [switch] $LogCommand
    )

    $worktrees = @(Get-EccGitWorktrees -LogCommand:$LogCommand)
    $pattern = Get-EccWorktreeNamePattern -RepoName $Context.RepoName
    $candidates = New-Object System.Collections.Generic.List[object]

    foreach ($wt in $worktrees) {
        if ($wt.IsCurrent) { continue }
        if (-not (Test-Path -LiteralPath $wt.Path)) { continue }

        $leaf = Split-Path -Leaf $wt.Path
        $m = [regex]::Match($leaf, $pattern)
        if (-not $m.Success) { continue }

        if ($Match) {
            $needle = $Match.ToLowerInvariant()
            if (($leaf.ToLowerInvariant().Contains($needle)) -or ($wt.Branch.ToLowerInvariant().Contains($needle))) {
                # keep
            }
            else {
                continue
            }
        }

        $timestamp = [DateTime]::MinValue
        $parsed = [DateTime]::TryParseExact(
            $m.Groups[1].Value,
            $script:EccWorktreeTimestampFormat,
            [System.Globalization.CultureInfo]::InvariantCulture,
            [System.Globalization.DateTimeStyles]::None,
            [ref]$timestamp)
        if (-not $parsed) { continue }

        [void]$candidates.Add([pscustomobject]@{ Worktree = $wt; Timestamp = $timestamp; Path = $wt.Path })
    }

    if ($candidates.Count -eq 0) { return $null }

    $latest = $candidates | Sort-Object -Property Timestamp, Path -Descending | Select-Object -First 1
    return $latest.Worktree
}

# ---------------------------------------------------------------------------
# create
# ---------------------------------------------------------------------------

function New-EccGitWorktree {
    <#
    .SYNOPSIS
        Creates a sibling worktree for the current repository.

    .DESCRIPTION
        Additive only: it runs `git worktree add` and never commits, pushes, or
        rewrites history. Behaviour depends on -Branch:

          * No -Branch          -> detached worktree from the current branch/HEAD
                                   (or -StartPoint when given).
          * -Branch (local)     -> checks out the existing local branch.
          * -Branch (origin/x)  -> creates a local tracking branch from origin/x.
          * -Branch (new)       -> creates a new local branch from -StartPoint
                                   (or HEAD).

        Returns an object describing the created worktree (Path, Branch, Mode).
    #>
    [CmdletBinding()]
    param(
        [AllowNull()] [string] $Branch,
        [AllowNull()] [string] $StartPoint,
        [AllowNull()] [string] $Path,
        [switch] $LogCommand
    )

    $context = Get-EccWorktreeContext
    if (-not $context) {
        throw 'ecc-util-git-worktree-new must be run inside a git repository.'
    }

    $targetPath = if ($Path) { $Path } else { $context.TargetPath }
    if (Test-Path -LiteralPath $targetPath) {
        throw "Target worktree folder already exists: $targetPath"
    }

    if ($context.Status.ChangedCount -gt 0) {
        Write-Host "Note: this repository has uncommitted changes; they are NOT copied into the new worktree." -ForegroundColor Yellow
    }

    $gitArgs = @('worktree', 'add')
    $mode = ''
    $branchDisplay = ''

    if ($Branch) {
        $localRef = "refs/heads/$Branch"
        $remoteRef = "refs/remotes/origin/$Branch"

        if (Test-EccGitRefExists -Ref $localRef) {
            # Existing local branch -> check it out in the worktree.
            $gitArgs += @($targetPath, $Branch)
            $mode = "existing local branch '$Branch'"
            $branchDisplay = $Branch
        }
        elseif (Test-EccGitRefExists -Ref $remoteRef) {
            # Remote branch only -> create a local tracking branch from origin/x.
            $gitArgs += @('-b', $Branch, $targetPath, "origin/$Branch")
            $mode = "new local branch '$Branch' tracking origin/$Branch"
            $branchDisplay = $Branch
        }
        else {
            # Brand-new branch off StartPoint (or HEAD).
            $start = if ($StartPoint) { $StartPoint } else { 'HEAD' }
            $gitArgs += @('-b', $Branch, $targetPath, $start)
            $mode = "new local branch '$Branch' from $start"
            $branchDisplay = $Branch
        }
    }
    else {
        # No branch requested -> detached, matching classic gitwt behaviour.
        $start = if ($StartPoint) { $StartPoint } else { $context.StartPoint }
        $gitArgs += @('--detach', $targetPath, $start)
        $mode = "detached from $start"
        $branchDisplay = "detached:$start"
    }

    Write-Host "Creating worktree for '$($context.RepoName)'..." -ForegroundColor DarkGray
    $result = Invoke-EccGit -GitArgs $gitArgs -AllowFailure -LogCommand:$LogCommand
    if ($result.ExitCode -ne 0) {
        $message = ConvertTo-EccSingleLine $result.Output
        if (-not $message) { $message = 'Unable to create worktree.' }
        throw "'$($result.CommandLine)' failed. $message"
    }

    $resolved = (Resolve-Path -LiteralPath $targetPath).Path

    return [pscustomobject]@{
        RepoName = $context.RepoName
        Path     = $resolved
        Branch   = $branchDisplay
        Mode     = $mode
    }
}

# ---------------------------------------------------------------------------
# console rendering (kept plain; commands may print their own summaries)
# ---------------------------------------------------------------------------

function Write-EccGitWorktreeList {
    [CmdletBinding()]
    param([object[]] $Worktrees)

    if ((-not $Worktrees) -or ($Worktrees.Count -eq 0)) {
        Write-Host '  (no worktrees found)' -ForegroundColor DarkGray
        return
    }

    foreach ($wt in $Worktrees) {
        $marker = if ($wt.IsCurrent) { '*' } else { ' ' }
        $color = if ($wt.IsCurrent) { 'Green' } elseif ($wt.Kind -eq 'stale') { 'Yellow' } else { 'Gray' }
        Write-Host ("{0} [{1,-9}] {2,-24} {3}" -f $marker, $wt.Kind, $wt.Branch, $wt.Path) -ForegroundColor $color
    }
}

function Write-EccGitWorktreeHelp {
    <#
    .SYNOPSIS
        Prints the help text shared by ecc-util-git-worktree-help.
    #>
    [CmdletBinding()]
    param()

    $lines = @(
        'ecc-util-git-worktree-* -- create and navigate git worktrees (ECC).',
        '',
        'Worktrees let you check out another branch into a separate sibling folder',
        'without disturbing your current working tree. ECC worktrees are created next',
        "to the repository and named  <repo>$($script:EccWorktreeSuffix)<yyyyMMdd-HHmmss>.",
        '',
        'Commands:',
        '  ecc-util-git-worktree-new [<branch>] [-StartPoint <ref>] [-Path <dir>]',
        '        Create a new sibling worktree. With a branch: checks out the existing',
        '        local branch, creates a local tracking branch from origin/<branch>, or',
        '        creates a new branch from -StartPoint/HEAD. Without a branch: detached.',
        '',
        '  ecc-util-git-worktree-ls',
        '        Prune stale entries, then list this repository''s worktrees.',
        '',
        '  ecc-util-git-worktree-go [<match>]',
        '        Print the path of the most recently created ECC worktree (optionally',
        '        filtered by a path/branch substring) and the cd command to enter it.',
        '',
        '  ecc-util-git-worktree-help',
        '        Show this help.',
        '',
        'These commands are additive and read-only with respect to history: they never',
        'commit, never push, and never rewrite branches.'
    )
    Write-Output ($lines -join [Environment]::NewLine)
}

Export-ModuleMember -Function @(
    'Invoke-EccGit',
    'Test-EccGitAvailable',
    'Assert-EccGitAvailable',
    'Get-EccGitRepositoryRoot',
    'Assert-EccInGitRepository',
    'Get-EccGitCurrentBranchName',
    'Get-EccGitShortHead',
    'Get-EccGitBranchDisplay',
    'Get-EccGitStartPoint',
    'Get-EccGitStatusInfo',
    'Test-EccGitRefExists',
    'Get-EccWorktreeContext',
    'Convert-EccBranchRefToDisplay',
    'Get-EccGitWorktrees',
    'Invoke-EccWorktreePrune',
    'Get-EccWorktreeNamePattern',
    'Get-EccLatestGitWorktree',
    'New-EccGitWorktree',
    'Write-EccGitWorktreeList',
    'Write-EccGitWorktreeHelp'
)
