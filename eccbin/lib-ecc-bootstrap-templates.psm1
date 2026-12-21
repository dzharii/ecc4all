Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

# This is the reviewed starter surface for every newly initialized user.
# Keep the list explicit so adding a file to the template directory cannot
# silently distribute that file to all future users. Adding a starter file is a
# deliberate two-step change: commit the file under user/template-user-home/,
# then add its relative path here. Paths use forward slashes for readability and
# are normalized to the platform separator when resolved.
$script:EccUserHomeTemplateManifest = @(
    '.gitignore'
    'AGENTS.md'
    'ecc.user.settings.ps1'
    'on-after-ecc-init.ps1'
    'vibe.cmd'
    'vibe'
    'vibe.ps1'
    'vibe-copilot-cli.ps1'
    'vibe-codex-cli.ps1'
    'vibe-antigravity-cli.ps1'
    'shadow-vibe/ecc-note.md'
    'skills/ecc-note.md'
    '.agents/skills/.gitignore'
    '.agents/skills/ecc-note.md'
    '.agents/skills/ecc-warning-do-not-create-skills-here.md'
    'eccbin/ecc-note.md'
)

function Get-EccUserHomeTemplateManifest {
    <#
    .SYNOPSIS
        Returns the explicit relative-path manifest of starter files copied into
        a newly created user home.
    #>
    [CmdletBinding()]
    param()

    return $script:EccUserHomeTemplateManifest
}

function Assert-EccPathWithinRoot {
    <#
    .SYNOPSIS
        Verifies that a candidate path resolves to a location inside an approved
        root directory, so a manifest entry can never be used for path traversal.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RootFullPath,

        [Parameter(Mandatory)]
        [string] $CandidateFullPath,

        [Parameter(Mandatory)]
        [string] $Because
    )

    $separator = [System.IO.Path]::DirectorySeparatorChar
    $rootWithSeparator = $RootFullPath.TrimEnd($separator) + $separator

    $comparison = if ($IsWindows) { [StringComparison]::OrdinalIgnoreCase } else { [StringComparison]::Ordinal }
    if (-not $CandidateFullPath.StartsWith($rootWithSeparator, $comparison)) {
        throw "$Because resolves outside its approved root. Candidate: '$CandidateFullPath'. Root: '$RootFullPath'."
    }
}

function Copy-EccUserHomeTemplate {
    <#
    .SYNOPSIS
        Copies the committed new-user starter template into a freshly created
        user home directory.

    .DESCRIPTION
        The template is a starter snapshot, not a synchronization source: this
        function is meant to run only when the destination user profile was just
        created by the current bootstrap invocation. It never overwrites an
        existing destination file, so an existing user home is never repaired,
        merged, or backfilled.

        The complete source manifest is validated before any destination file is
        written, so a missing or unsafe template file fails the whole operation
        cleanly rather than leaving a half-populated profile.

    .OUTPUTS
        The list of copied relative paths (forward-slash form).
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $TemplateRoot,

        [Parameter(Mandatory)]
        [string] $DestinationRoot
    )

    $templateRootFull = Get-EccFullPath $TemplateRoot
    $destinationRootFull = Get-EccFullPath $DestinationRoot

    if (-not (Test-EccDirectoryPath $templateRootFull)) {
        throw "New-user template root does not exist: '$templateRootFull'."
    }

    $relativeFiles = Get-EccUserHomeTemplateManifest
    $directorySeparator = [System.IO.Path]::DirectorySeparatorChar

    # Phase 1: validate the entire manifest before touching the destination.
    # Resolve each source, confirm it is a real file under the template root, and
    # reject links/reparse points whose target escapes the template root.
    $plannedCopies = [System.Collections.Generic.List[object]]::new()

    foreach ($relativeFile in $relativeFiles) {
        $normalizedRelative = $relativeFile.Replace('/', $directorySeparator).Replace('\', $directorySeparator)

        $sourceFull = Get-EccFullPath (Join-EccPath $templateRootFull $normalizedRelative)
        Assert-EccPathWithinRoot -RootFullPath $templateRootFull -CandidateFullPath $sourceFull -Because "Template source '$relativeFile'"

        if (-not (Test-EccFilePath $sourceFull)) {
            throw "Template manifest references a missing source file: '$relativeFile' (expected at '$sourceFull')."
        }

        $sourceItem = Get-Item -LiteralPath $sourceFull -Force
        if (($sourceItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
            # A shared bootstrap template must not become a path-traversal mechanism,
            # so a link is only allowed if its real target still lives under the root.
            $linkTarget = $sourceItem.ResolveLinkTarget($true)
            if ($null -eq $linkTarget) {
                throw "Template source '$relativeFile' is a reparse point that could not be resolved."
            }

            $linkTargetFull = Get-EccFullPath $linkTarget.FullName
            Assert-EccPathWithinRoot -RootFullPath $templateRootFull -CandidateFullPath $linkTargetFull -Because "Template source '$relativeFile' link target"
        }

        $destinationFull = Get-EccFullPath (Join-EccPath $destinationRootFull $normalizedRelative)
        Assert-EccPathWithinRoot -RootFullPath $destinationRootFull -CandidateFullPath $destinationFull -Because "Template destination '$relativeFile'"

        $plannedCopies.Add([pscustomobject]@{
            RelativePath    = $relativeFile
            SourceFull      = $sourceFull
            DestinationFull = $destinationFull
        })
    }

    # Phase 2: copy. Create parent directories as needed and refuse to overwrite.
    # A pre-existing destination file during a new-profile copy signals an
    # unexpected partial profile or concurrent modification and is treated as an
    # error rather than silently overwritten.
    $copiedRelativePaths = [System.Collections.Generic.List[string]]::new()

    foreach ($plannedCopy in $plannedCopies) {
        New-EccParentDirectory $plannedCopy.DestinationFull

        if (Test-Path -LiteralPath $plannedCopy.DestinationFull) {
            throw "Refusing to overwrite an existing destination file during new-profile creation: '$($plannedCopy.DestinationFull)'."
        }

        # Copy without -Force and preserve bytes/encoding; the guard above already
        # guarantees the destination does not exist.
        [IO.File]::Copy($plannedCopy.SourceFull, $plannedCopy.DestinationFull, $false)
        if ($IsLinux -and $plannedCopy.RelativePath -eq 'vibe') {
            & chmod u+x -- $plannedCopy.DestinationFull
            Assert-EccExitCode -ExitCode $LASTEXITCODE -Message 'Could not make the user vibe launcher executable.'
        }

        $copiedRelativePaths.Add($plannedCopy.RelativePath)
    }

    return $copiedRelativePaths.ToArray()
}

Export-ModuleMember -Function @(
    'Get-EccUserHomeTemplateManifest',
    'Copy-EccUserHomeTemplate'
)
