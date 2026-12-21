#requires -Version 7.0

Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib-ecc-skills.psm1') -Force

<#
lib-ecc-codex-skills.psm1

Codex discovers skills in .agents/skills, while Copilot can consume ECC's
canonical skills roots directly. This module is therefore imported only by the
Codex vibe launcher. It projects the already-ordered canonical roots into the
user profile's .agents/skills directory.

Resolution is deterministic and intentionally resembles override inheritance:
the first root owns a skill name. Callers provide user, joined topics in their
configured order, and system roots, so the effective priority is:

    user > first joined topic > later joined topics > system

Only one top-level link is created for each name. A lower-priority skill is
ignored when a same-named higher-priority folder already owns the link.

Safety is more important than making the projection visually complete:
  - the .agents/skills root must be a real directory, never a link;
  - regular files and directories are never removed or replaced;
  - every existing symbolic link or junction belongs to the projection;
  - only links are unlinked, without recursion or access to their source;
  - broken, stale, and wrong-target links are unlinked and may be recreated;
  - source files are never deleted, copied, or modified.

No persistent manifest is used. The current projection and desired canonical
skills are both complete, disposable views of state, so the launcher computes
the diff in memory on every startup. The current projection is intentionally
treated as ECC-owned because .agents/skills is documented and ignored as a
generated discovery directory, not as a user authoring directory. A manually
created link there can therefore be unlinked when it disagrees with the desired
state. Its target is never touched. A manually created regular file or directory
is outside the ownership contract and is preserved even when it blocks a skill.

Relative symbolic links are preferred on Unix-like systems because they survive
moving the ECC checkout. Windows first attempts a symbolic link, then uses an
absolute-target junction because directory junctions do not require elevation.
If neither can be created, the module fails rather than copying skill content.

The public `vercel-labs/skills` and `getsentry/dotagents` projects informed the
reconciliation and link-boundary review. Their code was not copied.
This implementation adds ECC-specific user/topic/system precedence and stricter
non-replacement behavior; the design rationale is documented in
docs/integrations.md.
#>

function Test-EccCodexSkillLink {
    param(
        [Parameter(Mandatory)]
        $Item
    )

    return $Item.LinkType -eq 'SymbolicLink' -or $Item.LinkType -eq 'Junction'
}

function Unlink-EccCodexSkill {
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    if ($null -eq $item) {
        return $false
    }
    if (-not (Test-EccCodexSkillLink -Item $item)) {
        throw "Refusing to unlink non-link Codex skill path '$Path'."
    }

    # No -Recurse is intentional. Remove-Item acts on the link object itself,
    # so a broken target and a valid source directory are equally protected.
    Remove-Item -LiteralPath $Path -Force -ErrorAction Stop
    return $true
}

function Get-EccCodexSkillLinkTarget {
    param(
        [Parameter(Mandatory)]
        [string] $LinkPath,

        [Parameter(Mandatory)]
        [string] $SourcePath
    )

    $relative = [System.IO.Path]::GetRelativePath(
        (Get-EccFullPath (Get-EccParentPath $LinkPath)),
        (Get-EccFullPath $SourcePath)
    )

    if ([System.IO.Path]::IsPathRooted($relative)) {
        return Get-EccFullPath $SourcePath
    }

    return $relative
}

function New-EccCodexSkillLink {
    param(
        [Parameter(Mandatory)]
        [string] $LinkPath,

        [Parameter(Mandatory)]
        [string] $SourcePath
    )

    $target = Get-EccCodexSkillLinkTarget -LinkPath $LinkPath -SourcePath $SourcePath
    try {
        New-Item -ItemType SymbolicLink -Path $LinkPath -Target $target -ErrorAction Stop | Out-Null
        return
    }
    catch {
        if (-not $IsWindows) {
            throw
        }
    }

    # A directory junction is Windows-specific and needs an absolute target.
    # It is used only after symbolic-link creation is unavailable.
    New-Item -ItemType Junction -Path $LinkPath -Target (Get-EccFullPath $SourcePath) -ErrorAction Stop | Out-Null
}

function Get-EccCodexDesiredSkillMap {
    param(
        [string[]] $SkillPaths = @()
    )

    $desired = @{}
    foreach ($root in $SkillPaths) {
        $rootFullPath = Get-EccFullPath $root
        if (-not (Test-EccDirectoryPath $rootFullPath)) {
            continue
        }
        $rootItem = Get-Item -LiteralPath $rootFullPath -Force
        if (Test-EccCodexSkillLink -Item $rootItem) {
            Write-Warning "Codex skill root '$rootFullPath' is a link and was ignored."
            continue
        }

        foreach ($skillDirectory in Get-ChildItem -LiteralPath $rootFullPath -Directory -Force |
            Sort-Object -Property Name) {
            $attributes = $skillDirectory.Attributes
            if (($attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                Write-Warning "Codex skill source '$($skillDirectory.FullName)' is a link and was ignored."
                continue
            }

            $skillFile = Join-EccPath $skillDirectory.FullName 'SKILL.md'
            if (-not (Test-EccFilePath $skillFile)) {
                continue
            }

            if (-not $desired.ContainsKey($skillDirectory.Name)) {
                $desired[$skillDirectory.Name] = $skillDirectory.FullName
            }
        }
    }

    return $desired
}

function Publish-EccSkillsToCodex {
    param(
        [string[]] $SkillPaths = @(),

        [Parameter(Mandatory)]
        [string] $CodexSkillsPath
    )

    if (Test-Path -LiteralPath $CodexSkillsPath) {
        $projectionItem = Get-Item -LiteralPath $CodexSkillsPath -Force
        if ((Test-EccCodexSkillLink -Item $projectionItem) -or
            -not $projectionItem.PSIsContainer) {
            throw "Codex skill projection must be a real directory, not a link or file: '$CodexSkillsPath'."
        }
    }
    else {
        New-EccDirectory $CodexSkillsPath
    }

    Initialize-EccSkillsProjectionDirectory -Path $CodexSkillsPath

    # Phase 1 is actual-state collection. It deliberately inspects only
    # top-level entries in the projection; canonical source directories are
    # never traversed or modified here.
    $desired = Get-EccCodexDesiredSkillMap -SkillPaths $SkillPaths
    $projectionItems = @(Get-ChildItem -LiteralPath $CodexSkillsPath -Force)

    foreach ($item in $projectionItems) {
        if (-not (Test-EccCodexSkillLink -Item $item)) {
            continue
        }

        $linkPath = $item.FullName
        $linkName = $item.Name
        $currentTarget = Get-EccSymbolicLinkTarget -Path $linkPath

        # A broken link has no usable desired target. Because the projection
        # directory is ECC-owned, unlink only the link and leave any current or
        # future target path untouched.
        if ((Test-EccStringBlank $currentTarget) -or
            -not (Test-EccDirectoryPath $currentTarget)) {
            Unlink-EccCodexSkill -Path $linkPath | Out-Null
            continue
        }

        $desiredTarget = if ($desired.ContainsKey($linkName)) {
            [string] $desired[$linkName]
        }
        else {
            $null
        }

        # This is the desired/current-state diff. A valid link is unlinked when
        # its name disappeared from the desired map or now resolves elsewhere.
        # Unlinking never follows or recurses into the target.
        $shouldUnlink = (Test-EccStringBlank $desiredTarget) -or
            -not (Test-EccPathEqual $currentTarget $desiredTarget)

        if ($shouldUnlink) {
            Unlink-EccCodexSkill -Path $linkPath | Out-Null
        }
    }

    # Phase 2 applies the desired state. A regular path is never overwritten:
    # it may be a user's data and blocks only that one projected skill.
    foreach ($entry in $desired.GetEnumerator()) {
        $linkPath = Join-EccPath $CodexSkillsPath $entry.Key
        $target = [string] $entry.Value
        $item = Get-Item -LiteralPath $linkPath -Force -ErrorAction SilentlyContinue

        if ($null -eq $item) {
            New-EccCodexSkillLink -LinkPath $linkPath -SourcePath $target
            continue
        }

        $currentTarget = Get-EccSymbolicLinkTarget -Path $linkPath
        if (-not (Test-EccStringBlank $currentTarget) -and
            (Test-EccPathEqual $currentTarget $target)) {
            continue
        }

        Write-Warning "Codex skill path '$linkPath' is a regular file or directory and was left unchanged."
    }
}

function Publish-EccSkillsToAntigravity {
    param(
        [string[]] $SkillPaths = @(),

        [Parameter(Mandatory)]
        [string] $AntigravityManifestPath
    )

    $manifestParent = Get-EccParentPath $AntigravityManifestPath
    if (Test-Path -LiteralPath $manifestParent) {
        $parentItem = Get-Item -LiteralPath $manifestParent -Force
        if (-not $parentItem.PSIsContainer -or
            (Test-EccCodexSkillLink -Item $parentItem)) {
            throw "Antigravity skill manifest parent must be a real directory: '$manifestParent'."
        }
    }
    else {
        New-EccDirectory $manifestParent
    }

    $manifestItem = Get-Item -LiteralPath $AntigravityManifestPath -Force -ErrorAction SilentlyContinue
    if ($null -ne $manifestItem -and
        ($manifestItem.PSIsContainer -or (Test-EccCodexSkillLink -Item $manifestItem))) {
        throw "Antigravity skill manifest must be a regular file: '$AntigravityManifestPath'."
    }

    $desired = Get-EccCodexDesiredSkillMap -SkillPaths $SkillPaths
    $entries = @()
    foreach ($root in $SkillPaths) {
        $rootPath = Get-EccFullPath $root
        $includeOnly = @(
            $desired.GetEnumerator() |
                Where-Object {
                    (Get-EccFullPath (Get-EccParentPath $_.Value)) -eq $rootPath
                } |
                ForEach-Object { $_.Key } |
                Sort-Object
        )
        if ($includeOnly.Count -eq 0) {
            continue
        }

        $entries += [ordered]@{
            path = $rootPath
            include_only = $includeOnly
        }
    }

    $ownershipPath = "$AntigravityManifestPath.ecc-managed.json"
    $ownedEntries = @()
    $manifest = [ordered]@{
        entries = @()
    }
    if (Test-EccFilePath $ownershipPath) {
        $ownership = Get-Content -LiteralPath $ownershipPath -Raw | ConvertFrom-Json -AsHashtable
        $ownedEntries = @($ownership['entries'])
    }
    elseif (Test-EccFilePath $AntigravityManifestPath) {
        $existing = Get-Content -LiteralPath $AntigravityManifestPath -Raw |
            ConvertFrom-Json -AsHashtable
        $generated = [ordered]@{
            entries = $entries
        }
        $existingJson = $existing | ConvertTo-Json -Depth 10 -Compress
        $generatedJson = $generated | ConvertTo-Json -Depth 10 -Compress
        if ($existingJson -ne $generatedJson) {
            throw "Antigravity skill manifest already exists and is not ECC-managed: '$AntigravityManifestPath'."
        }
        $ownedEntries = @($entries)
    }

    if (Test-EccFilePath $AntigravityManifestPath) {
        $manifest = Get-Content -LiteralPath $AntigravityManifestPath -Raw |
            ConvertFrom-Json -AsHashtable
    }

    $ownedIdentities = @{}
    foreach ($entry in $ownedEntries) {
        $ownedIdentities[($entry | ConvertTo-Json -Depth 10 -Compress)] = $true
    }
    $customEntries = @(
        @($manifest['entries']) |
            Where-Object {
                -not $ownedIdentities.ContainsKey(
                    ($_ | ConvertTo-Json -Depth 10 -Compress)
                )
            }
    )
    $manifest['entries'] = @($customEntries) + @($entries)

    $ownership = [ordered]@{
        entries = $entries
    }
    Write-EccTextFile -Path $ownershipPath -Content ($ownership | ConvertTo-Json -Depth 10)
    $json = $manifest | ConvertTo-Json -Depth 10
    Write-EccTextFile -Path $AntigravityManifestPath -Content $json
}

Export-ModuleMember -Function @(
    'Publish-EccSkillsToCodex'
    'Publish-EccSkillsToAntigravity'
)
