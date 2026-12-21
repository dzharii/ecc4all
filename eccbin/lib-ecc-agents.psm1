Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

# The canonical filename for an agent instruction file anywhere in the ECC tree.
$script:AgentsFileName = 'AGENTS.md'

<#
.SYNOPSIS
    Resolves the path to the repository-wide (system) AGENTS.md.

.DESCRIPTION
    The system AGENTS.md lives at the repository root and carries guidance and
    directions that affect every ECC user. This helper only computes the path;
    it does not test for existence.

.PARAMETER RepositoryRoot
    Absolute path to the ECC repository root.

.OUTPUTS
    [string] The absolute path to the repository-root AGENTS.md file.
#>
function Get-EccSystemAgentsFilePath {
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot
    )

    Join-EccPath $RepositoryRoot $script:AgentsFileName
}

<#
.SYNOPSIS
    Resolves the path to the current user's own AGENTS.md.

.DESCRIPTION
    The user AGENTS.md lives at the root of the user's profile folder and carries
    guidance specific to that user's workspace. This helper only computes the
    path; it does not test for existence.

.PARAMETER UserProfilePath
    Absolute path to the current user's profile folder (user/<alias>).

.OUTPUTS
    [string] The absolute path to the user's AGENTS.md file.
#>
function Get-EccUserAgentsFilePath {
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath
    )

    Join-EccPath $UserProfilePath $script:AgentsFileName
}

<#
.SYNOPSIS
    Resolves the path to a topic's AGENTS.md.

.DESCRIPTION
    A topic AGENTS.md lives at the root of that topic's folder and carries guidance
    shared by everyone who has joined the topic. This helper only computes the
    path; it does not test for existence.

.PARAMETER TopicPath
    Absolute path to the topic folder (topic/<topic-name>).

.OUTPUTS
    [string] The absolute path to the topic's AGENTS.md file.
#>
function Get-EccTopicAgentsFilePath {
    param(
        [Parameter(Mandatory)]
        [string] $TopicPath
    )

    Join-EccPath $TopicPath $script:AgentsFileName
}

<#
.SYNOPSIS
    Builds a single AGENTS.md scope entry describing one discovered (or absent)
    agent instruction file.

.DESCRIPTION
    Internal factory that produces the uniform record shape emitted by every
    AGENTS.md discovery function and aggregated by Get-EccAgentsFileScope. It
    resolves whether the file currently exists on disk so callers can decide
    whether to render the corresponding section.

.PARAMETER Scope
    The scope classification: 'System', 'Topic', or 'User'.

.PARAMETER Title
    A short human-readable label for the entry (e.g. the topic name, or a generic
    label such as 'System' / 'User').

.PARAMETER Path
    Absolute path to the candidate AGENTS.md file.

.PARAMETER Description
    A one-line explanation of what this AGENTS.md governs, used verbatim in the
    rendered output.

.OUTPUTS
    [pscustomobject] with properties Scope, Title, Path, Exists, Description.
#>
function New-EccAgentsScopeEntry {
    param(
        [Parameter(Mandatory)]
        [ValidateSet('System', 'Topic', 'User')]
        [string] $Scope,

        [Parameter(Mandatory)]
        [string] $Title,

        [Parameter(Mandatory)]
        [string] $Path,

        [Parameter(Mandatory)]
        [string] $Description
    )

    [PSCustomObject]@{
        Scope       = $Scope
        Title       = $Title
        Path        = $Path
        Exists      = (Test-EccFilePath $Path)
        Description = $Description
    }
}

<#
.SYNOPSIS
    Discovers the repository-wide (system) AGENTS.md scope entry.

.PARAMETER RepositoryRoot
    Absolute path to the ECC repository root.

.OUTPUTS
    [pscustomobject] A single scope entry (Scope = 'System'). Its Exists property
    reports whether the file is actually present.
#>
function Get-EccSystemAgentsScope {
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot
    )

    $path = Get-EccSystemAgentsFilePath -RepositoryRoot $RepositoryRoot

    $arguments = @{
        Scope       = 'System'
        Title       = 'System'
        Path        = $path
        Description = 'Repository-wide instructions that affect all users; contains useful information and directions shared across the whole workspace.'
    }
    New-EccAgentsScopeEntry @arguments
}

<#
.SYNOPSIS
    Discovers a topic AGENTS.md scope entry for each topic the user has joined.

.DESCRIPTION
    Enumerates the supplied topic membership records (as returned by
    Get-EccUserTopics) and, for each, resolves the topic's AGENTS.md path into a
    scope entry. One entry is emitted per topic, unrolled into the pipeline;
    callers wrap the result with @(...) to guarantee an array.

.PARAMETER Topics
    Topic membership records (each having TopicName and TopicPath), typically the
    output of Get-EccUserTopics.

.OUTPUTS
    [pscustomobject] One scope entry per topic (Scope = 'Topic'), each with an
    Exists property reporting whether that topic's AGENTS.md is present.
#>
function Get-EccTopicAgentsScope {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Topics
    )

    foreach ($topic in $Topics) {
        $path = Get-EccTopicAgentsFilePath -TopicPath $topic.TopicPath

        $arguments = @{
            Scope       = 'Topic'
            Title       = $topic.TopicName
            Path        = $path
            Description = "Topic-specific instructions shared by everyone who has joined the '$($topic.TopicName)' topic."
        }
        New-EccAgentsScopeEntry @arguments
    }
}

<#
.SYNOPSIS
    Discovers the current user's own AGENTS.md scope entry.

.PARAMETER UserProfilePath
    Absolute path to the current user's profile folder (user/<alias>).

.OUTPUTS
    [pscustomobject] A single scope entry (Scope = 'User'). Its Exists property
    reports whether the file is actually present.
#>
function Get-EccUserAgentsScope {
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath
    )

    $path = Get-EccUserAgentsFilePath -UserProfilePath $UserProfilePath

    $arguments = @{
        Scope       = 'User'
        Title       = 'User'
        Path        = $path
        Description = 'Personal instructions for the current user; applies to this user''s own workspace.'
    }
    New-EccAgentsScopeEntry @arguments
}

<#
.SYNOPSIS
    Aggregates every AGENTS.md file in scope for the current user session, in
    priority order: System, then each joined Topic, then User.

.DESCRIPTION
    The single entry point the whoami command uses to build its "AGENTS.md scope"
    section. It composes the per-scope discovery helpers (system, topic, user) and
    emits their entries unrolled into the pipeline. Entries are returned whether
    or not the underlying file exists (the caller inspects each entry's Exists
    property to decide whether to render it). Callers wrap the result with @(...)
    to guarantee an array.

.PARAMETER RepositoryRoot
    Absolute path to the ECC repository root.

.PARAMETER UserProfilePath
    Absolute path to the current user's profile folder (user/<alias>).

.PARAMETER Topics
    Topic membership records for the user (output of Get-EccUserTopics). May be
    empty when the user has joined no topics.

.OUTPUTS
    [pscustomobject] An ordered sequence of scope entries (System, Topic*, User),
    each with Scope, Title, Path, Exists, and Description properties.
#>
function Get-EccAgentsFileScope {
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [string] $UserProfilePath,

        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [object[]] $Topics
    )

    Get-EccSystemAgentsScope -RepositoryRoot $RepositoryRoot
    Get-EccTopicAgentsScope -Topics $Topics
    Get-EccUserAgentsScope -UserProfilePath $UserProfilePath
}

Export-ModuleMember -Function @(
    'Get-EccSystemAgentsFilePath',
    'Get-EccUserAgentsFilePath',
    'Get-EccTopicAgentsFilePath',
    'Get-EccSystemAgentsScope',
    'Get-EccTopicAgentsScope',
    'Get-EccUserAgentsScope',
    'Get-EccAgentsFileScope'
)
