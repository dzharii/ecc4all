Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib-ecc-skills.psm1') -Force

$script:TopicMinNameLength = 3
$script:TopicMaxNameLength = 100
$script:TopicsCsvFileName = 'ecc-topics.csv'

function Get-EccTopicRootPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot
    )

    Join-EccPath $RepositoryRoot 'topic'
}

function Get-EccTopicPath {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [string] $TopicName
    )

    if (-not (Test-EccTopicNameValid -TopicName $TopicName)) {
        throw "Invalid topic name: $TopicName"
    }

    $root = Get-EccTopicRootPath -RepositoryRoot $RepositoryRoot
    $path = Join-EccPath $root $TopicName
    if ($IsLinux -and -not (Test-EccDirectoryPath $path) -and
        (Test-EccDirectoryPath $root)) {
        $matches = @(Get-ChildItem -LiteralPath $root -Directory | Where-Object { $_.Name -ieq $TopicName })
        if ($matches.Count -gt 1) { throw "Topic name '$TopicName' matches multiple directories." }
        if ($matches.Count -eq 1) { return $matches[0].FullName }
    }
    return $path
}

function Test-EccTopicNameValid {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $TopicName,

        [ref] $ValidationError
    )

    if ($TopicName.Length -lt $script:TopicMinNameLength) {
        if ($null -ne $ValidationError) {
            $ValidationError.Value = "Topic name must be at least $($script:TopicMinNameLength) characters long. Provided length: $($TopicName.Length)."
        }
        return $false
    }

    if ($TopicName.Length -gt $script:TopicMaxNameLength) {
        if ($null -ne $ValidationError) {
            $ValidationError.Value = "Topic name must be no more than $($script:TopicMaxNameLength) characters long. Provided length: $($TopicName.Length)."
        }
        return $false
    }

    if ($TopicName -cne $TopicName.Trim() -or $TopicName.EndsWith('.') -or
        $TopicName -match '[<>:"/\\|?*\x00-\x1f]' -or
        $TopicName -match '^(?i:CON|PRN|AUX|NUL|COM[1-9]|LPT[1-9])(?:\.|$)') {
        if ($null -ne $ValidationError) {
            $ValidationError.Value = 'Topic name must be a folder name valid on Windows and Linux.'
        }
        return $false
    }

    return $true
}

function Test-EccTopicExists {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [string] $TopicName
    )

    $topicPath = Get-EccTopicPath -RepositoryRoot $RepositoryRoot -TopicName $TopicName
    return Test-EccDirectoryPath $topicPath
}

function Get-EccTopicAgentsFileContent {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $TopicName
    )

    "# $TopicName — Topic Workspace`r`n`r`nTODO: Describe this topic's purpose, shared conventions, and any agent instructions here.`r`n"
}

function Initialize-EccTopicDirectory {
    param(
        [Parameter(Mandatory)]
        [string] $Path
    )

    if (Test-EccDirectoryPath $Path) {
        return $false
    }

    New-EccDirectory $Path
    return $true
}

function Initialize-EccTopicFile {
    param(
        [Parameter(Mandatory)]
        [string] $Path,

        [AllowEmptyString()]
        [string] $Content = ''
    )

    if (Test-EccFilePath $Path) {
        return $false
    }

    New-EccParentDirectory $Path
    Write-EccTextFile -Path $Path -Content $Content
    return $true
}

function New-EccTopicStructure {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [string] $TopicName
    )

    $topicPath = Get-EccTopicPath -RepositoryRoot $RepositoryRoot -TopicName $TopicName

    Initialize-EccTopicDirectory -Path $topicPath | Out-Null

    foreach ($subFolder in @('shadow-vibe', 'skills', 'eccbin')) {
        $folderPath = Join-EccPath $topicPath $subFolder
        $gitIgnorePath = Join-EccPath $folderPath '.gitignore'
        Initialize-EccTopicDirectory -Path $folderPath | Out-Null
        Initialize-EccTopicFile -Path $gitIgnorePath -Content '' | Out-Null
    }

    Initialize-EccSkillsProjectionDirectory (
        Join-EccPath $topicPath '.agents' 'skills'
    )

    $agentsPath = Join-EccPath $topicPath 'AGENTS.md'
    Initialize-EccTopicFile -Path $agentsPath -Content (Get-EccTopicAgentsFileContent -TopicName $TopicName) | Out-Null
}

function Add-EccUserToTopic {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $UserProfilePath,

        [Parameter(Mandatory)]
        [string] $TopicName
    )

    $csvPath = Join-EccPath $UserProfilePath $script:TopicsCsvFileName
    $joinDate = (Get-Date -Format 'yyyy-MM-dd')

    $existing = @()

    if (Test-EccFilePath $csvPath) {
        $existing = @(Import-Csv -LiteralPath $csvPath)

        foreach ($row in $existing) {
            if ([string]::Equals($row.TopicName, $TopicName, [System.StringComparison]::OrdinalIgnoreCase)) {
                return $false
            }
        }
    }

    $newRow = [PSCustomObject]@{
        TopicName = $TopicName
        JoinDate = $joinDate
    }

    (@($existing) + @($newRow)) | Export-Csv -LiteralPath $csvPath -NoTypeInformation -Encoding utf8

    return $true
}

function Get-EccUserTopics {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,

        [Parameter(Mandatory)]
        [string] $UserProfilePath
    )

    $csvPath = Join-EccPath $UserProfilePath $script:TopicsCsvFileName

    if (-not (Test-EccFilePath $csvPath)) {
        return
    }

    # Emit one membership record per topic into the pipeline (unrolled). Callers
    # wrap the result with @(...) to guarantee an array, matching the idiom used
    # by Get-EccAvailableTopics. Each record pairs the stored membership data with
    # the resolved topic folder path and whether that folder currently exists.
    Import-Csv -LiteralPath $csvPath |
        Sort-Object -Property TopicName |
        ForEach-Object {
            $topicName = $_.TopicName
            $topicPath = Get-EccTopicPath -RepositoryRoot $RepositoryRoot -TopicName $topicName

            [PSCustomObject]@{
                TopicName = $topicName
                JoinDate = $_.JoinDate
                TopicPath = $topicPath
                Exists   = (Test-EccDirectoryPath $topicPath)
            }
        }
}

function Get-EccAvailableTopics {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot
    )

    $topicRoot = Get-EccTopicRootPath -RepositoryRoot $RepositoryRoot

    if (-not (Test-EccDirectoryPath $topicRoot)) {
        return
    }

    # Emit the names into the pipeline (unrolled). Callers wrap the result with
    # @(...) to guarantee an array, which is the robust PowerShell idiom. Do NOT
    # use Write-Output -NoEnumerate here: that emits the whole array as a single
    # object, and a caller-side @() then nests it into a one-element array.
    Get-ChildItem -LiteralPath $topicRoot -Directory |
        Sort-Object -Property Name |
        ForEach-Object { $_.Name }
}

Export-ModuleMember -Function @(
    'Get-EccTopicRootPath',
    'Get-EccTopicPath',
    'Test-EccTopicNameValid',
    'Test-EccTopicExists',
    'Get-EccTopicAgentsFileContent',
    'New-EccTopicStructure',
    'Add-EccUserToTopic',
    'Get-EccUserTopics',
    'Get-EccAvailableTopics'
)
