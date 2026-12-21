Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

# lib-ecc-skills.psm1
#
# Helpers for the canonical ECC skills directories that feed the Copilot CLI's
# COPILOT_SKILLS_DIRS environment variable (a COMMA-separated list of additional
# directories to load skills from — see the Copilot CLI command reference). Two
# jobs live here:
#   1. Building the ordered set of ECC skill directories (user → topics → system)
#      that vibe.ps1 appends to COPILOT_SKILLS_DIRS before launching Copilot.
#   2. Parsing COPILOT_SKILLS_DIRS back into a list so ecc-sys-user-whoami can
#      show which skill directories are in scope.

# The separator required by COPILOT_SKILLS_DIRS. The Copilot CLI reference defines
# this variable as a COMMA-separated list, so it MUST be a comma — not the Windows
# PATH separator ';'. Using ';' would make the CLI treat the whole value as one
# (non-existent) path and silently load no additional skills.
$script:EccCopilotSkillsDirsSeparator = ','

# Returns the ordered set of candidate ECC skill directories for the current user,
# highest priority first: the user's own skills, then each joined topic's skills,
# then the repository-wide (system) skills. Each record reports whether the folder
# actually exists on disk so callers can include only the real ones.
#   Scope  - 'User' | 'Topic' | 'System'
#   Title  - human label (topic name for topic scopes)
#   Path   - absolute path to the skills directory
#   Exists - $true when that directory is present
function Get-EccSkillsDirectoryScope {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [string] $UserProfilePath,

        # Topic membership records as produced by Get-EccUserTopics (each with a
        # TopicName and TopicPath). Optional: an empty set simply yields no topic rows.
        [object[]] $Topics = @()
    )

    # 1. Current user's skills — highest priority.
    $userSkillsPath = Join-EccPath $UserProfilePath 'skills'
    [PSCustomObject]@{
        Scope  = 'User'
        Title  = 'User skills'
        Path   = $userSkillsPath
        Exists = (Test-EccDirectoryPath $userSkillsPath)
    }

    # 2. Each joined topic's skills — in the order the topic records arrive.
    foreach ($topic in $Topics) {
        if ($null -eq $topic) { continue }
        $topicSkillsPath = Join-EccPath $topic.TopicPath 'skills'
        [PSCustomObject]@{
            Scope  = 'Topic'
            Title  = $topic.TopicName
            Path   = $topicSkillsPath
            Exists = (Test-EccDirectoryPath $topicSkillsPath)
        }
    }

    # 3. Repository-wide / system skills — lowest priority.
    $systemSkillsPath = Join-EccPath $RepositoryRoot 'skills'
    [PSCustomObject]@{
        Scope  = 'System'
        Title  = 'System skills'
        Path   = $systemSkillsPath
        Exists = (Test-EccDirectoryPath $systemSkillsPath)
    }
}

# Convenience wrapper that returns only the EXISTING skill directory paths, in
# priority order (user → topics → system), as bare strings ready to be joined into
# COPILOT_SKILLS_DIRS. Emits paths unrolled; callers wrap with @(...).
function Get-EccExistingSkillsDirectoryPaths {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [string] $UserProfilePath,

        [object[]] $Topics = @()
    )

    Get-EccSkillsDirectoryScope -RepositoryRoot $RepositoryRoot -UserProfilePath $UserProfilePath -Topics $Topics |
        Where-Object { $_.Exists } |
        ForEach-Object { $_.Path }
}

# Appends additional directories onto an existing COPILOT_SKILLS_DIRS value using
# the required comma separator. If the existing value is empty the additions
# become the whole value; otherwise the additions are appended after it (existing
# entries keep their place, the additions follow in the given order). Returns the
# combined value; returns the existing value unchanged when there is nothing to add.
function Join-EccSkillsDirs {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string] $ExistingValue,

        [string[]] $AdditionalDirs = @()
    )

    $additions = @($AdditionalDirs | Where-Object { -not (Test-EccStringBlank $_) })
    if ($additions.Count -eq 0) {
        return $ExistingValue
    }

    $appended = $additions -join $script:EccCopilotSkillsDirsSeparator

    if (Test-EccStringBlank $ExistingValue) {
        return $appended
    }

    return $ExistingValue + $script:EccCopilotSkillsDirsSeparator + $appended
}

# Parses a COPILOT_SKILLS_DIRS value (defaults to the live environment variable)
# into individual directory entries. Handles the undefined/empty case gracefully
# by emitting nothing. Trims whitespace and drops empty segments. Emits entries
# unrolled; callers wrap with @(...).
function Get-EccCopilotSkillsDirs {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string] $Value = $env:COPILOT_SKILLS_DIRS
    )

    if (Test-EccStringBlank $Value) {
        return
    }

    $Value -split $script:EccCopilotSkillsDirsSeparator |
        ForEach-Object { $_.Trim() } |
        Where-Object { -not (Test-EccStringBlank $_) }
}

function Publish-EccSkillsToCopilot {
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string] $ExistingValue,

        [string[]] $AdditionalDirs = @()
    )

    # COPILOT_SKILLS_DIRS accepts a comma-separated list of additional skill roots.
    $joinArguments = @{
        ExistingValue = $ExistingValue
        AdditionalDirs = $AdditionalDirs
    }
    $env:COPILOT_SKILLS_DIRS = Join-EccSkillsDirs @joinArguments
}

function Initialize-EccSkillsProjectionDirectory {
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    # .agents/skills is a discovery projection, not an authoring location.
    # Keep only its explanatory files under version control; generated links
    # remain ignored and source skills stay in the adjacent canonical skills/.
    New-EccDirectory $Path
    $files = @{
        '.gitignore' = @'
*
!.gitignore
!ecc-note.md
!ecc-warning-do-not-create-skills-here.md
'@
        'ecc-note.md' = @'
# ECC skill discovery projection

This directory is reserved for agent-CLI discovery. It may contain generated
symbolic links to skill folders, but canonical skills must be authored in the
sibling `skills/` directory.

Keep the three tracked explanation files in this directory. Do not manually
add skill folders or files here.
'@
        'ecc-warning-do-not-create-skills-here.md' = @'
# Do not create skills here

`.agents/skills/` is a generated discovery projection, not a source directory.
Create or edit skills under the sibling `skills/` directory instead.

Do not replace generated symbolic links, and do not copy shared skills into
this directory. ECC startup treats every symbolic link or junction here as
generated projection state and may unlink links that do not match the current
desired state. The source skill directories are never touched.
'@
    }

    foreach ($file in $files.GetEnumerator()) {
        $filePath = Join-EccPath $Path $file.Key
        $item = Get-Item -LiteralPath $filePath -Force -ErrorAction SilentlyContinue
        if ($null -eq $item) {
            Write-EccTextFile -Path $filePath -Content $file.Value
            continue
        }
        if (-not $item.PSIsContainer -and
            ($item.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -eq 0) {
            continue
        }
        throw "Reserved Codex skill projection metadata must be a regular file: '$filePath'."
    }
}

Export-ModuleMember -Function @(
    'Get-EccSkillsDirectoryScope',
    'Get-EccExistingSkillsDirectoryPaths',
    'Join-EccSkillsDirs',
    'Get-EccCopilotSkillsDirs',
    'Publish-EccSkillsToCopilot',
    'Initialize-EccSkillsProjectionDirectory'
)
