#requires -Version 7.0

Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib-ecc-users.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib-ecc-topics.psm1') -Force
Import-Module (Join-Path $PSScriptRoot 'lib-ecc-skills.psm1') -Force

function ConvertTo-EccSkillDisplayText {
    <#
    .SYNOPSIS
        Removes terminal controls, flattens whitespace, and bounds display text.
    #>
    param(
        [AllowEmptyString()]
        [string] $Text,
        [int] $Limit = 1024
    )

    if ($Limit -lt 4) {
        throw 'The display limit must be at least 4 characters to allow a truncation marker.'
    }
    $text = $Text -replace '\x1b\][^\x07\x1b]*(?:\x07|\x1b\\)', ''
    $text = $text -replace '\x1b\[[0-?]*[ -/]*[@-~]', ''
    $text = ConvertTo-EccSingleLine $text
    $text = $text -replace '[\p{Cc}\p{Cf}]', ''
    if ($text.Length -le $Limit) {
        return $text
    }

    $length = $Limit - 3
    if ([char]::IsHighSurrogate($text[$length - 1])) {
        $length--
    }
    return $text.Substring(0, $length) + '...'
}

function Test-EccSkillPathWithinRoot {
    param([string] $Path, [string] $Root)

    $relative = [IO.Path]::GetRelativePath($Root, $Path)
    if ([IO.Path]::IsPathRooted($relative)) { return $false }
    if ($relative -eq '..') { return $false }
    if ($relative.StartsWith('..' + [IO.Path]::DirectorySeparatorChar)) { return $false }
    return $true
}

function Resolve-EccSkillCatalogPath {
    param([string] $Path, [string] $RepositoryRoot)

    $candidate = Get-EccFullPath $Path
    $comparison = if ($IsWindows) { [StringComparer]::OrdinalIgnoreCase } else { [StringComparer]::Ordinal }
    $visited = [Collections.Generic.HashSet[string]]::new($comparison)

    for ($hop = 0; $hop -le 40; $hop++) {
        if (-not $IsWindows -and $candidate.Contains('\')) {
            throw 'The skill path contains a literal backslash that PowerShell treats as a separator. Rename the affected folder or file to use ordinary skill-name characters.'
        }
        if (-not (Test-EccSkillPathWithinRoot $candidate $RepositoryRoot)) {
            throw 'The skill path leaves this ECC checkout. Keep skill files and link targets inside the checkout.'
        }
        if (-not $visited.Add($candidate)) {
            throw 'The skill link contains a cycle. Replace the cyclic link with a link to a tracked skill file.'
        }

        $relative = [IO.Path]::GetRelativePath($RepositoryRoot, $candidate)
        $parts = $relative -split [regex]::Escape([string][IO.Path]::DirectorySeparatorChar)
        $current = $RepositoryRoot
        $followedLink = $false
        for ($index = 0; $index -lt $parts.Count; $index++) {
            $current = Join-EccPath $current $parts[$index]
            try {
                $item = Get-Item -LiteralPath $current -Force -ErrorAction Stop
            }
            catch [System.Management.Automation.ItemNotFoundException] {
                throw 'The tracked skill file or a parent directory is missing. Restore the file or remove its stale Git index entry.'
            }
            catch {
                throw 'The skill path could not be inspected. Check read and directory-traversal permissions on the file and its parents.'
            }
            if ($item.LinkType -in 'SymbolicLink', 'Junction') {
                $candidate = Get-EccSymbolicLinkTarget $current
                if (Test-EccStringBlank $candidate) {
                    throw 'The skill link target could not be resolved. Repair or remove the broken link.'
                }
                # Check every link before following it, including links on parent directories.
                if (-not (Test-EccSkillPathWithinRoot $candidate $RepositoryRoot)) {
                    throw 'A skill link points outside this ECC checkout. Point it to a tracked file inside the checkout.'
                }
                for ($remaining = $index + 1; $remaining -lt $parts.Count; $remaining++) {
                    $candidate = Join-EccPath $candidate $parts[$remaining]
                }
                $followedLink = $true
                break
            }
            if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) {
                throw 'The skill uses an unsupported filesystem reparse point. Use a regular file, symbolic link, or directory junction.'
            }
        }
        if (-not $followedLink) {
            if ($item.PSIsContainer) {
                throw 'SKILL.md is a directory. Replace it with a regular skill document.'
            }
            return $current
        }
    }
    throw 'The skill link chain exceeds 40 hops. Simplify the links to point directly to the tracked skill file.'
}

function ConvertFrom-EccSkillScalar {
    param([string] $Value, [string[]] $Continuation = @())

    if ($Value -match '^[>|](?:[+-]?[1-9]?|[1-9][+-]?)(?:[ \t]+#.*)?$') {
        return ConvertTo-EccSingleLine ($Continuation -join ' ')
    }

    $text = ConvertTo-EccSingleLine ((@($Value) + $Continuation) -join ' ')
    if ($text.StartsWith("'")) {
        if ($text -notmatch "^'(?<value>(?:[^']|'')*)'[ \t]*(?:#.*)?$") {
            throw 'The single-quoted string is not closed correctly. Close the quote and double any embedded single quotes.'
        }
        return $Matches.value.Replace("''", "'")
    }
    if ($text.StartsWith('"')) {
        if ($text -notmatch '^"(?:[^"\\]|\\.)*"[ \t]*(?:#.*)?$') {
            throw 'The double-quoted string is not closed correctly. Use a closed string with JSON-compatible escapes.'
        }
        $quoted = [regex]::Match($text, '^"(?:[^"\\]|\\.)*"').Value
        try {
            return ConvertFrom-Json -InputObject $quoted -ErrorAction Stop
        }
        catch {
            throw 'The double-quoted string has an unsupported escape. Use JSON-compatible escapes, single quotes, or a block string.'
        }
    }
    if ($text -match '^[\[\]{}&*!>|]') {
        throw 'This YAML value is not a supported string. Use plain text, quotes, or an indented > or | block; collections, tags, and aliases are not supported.'
    }
    if ($text -match '^[-?:]\s') {
        throw 'This YAML value is a collection entry, not a string. Quote it or use an indented > or | block.'
    }
    if ($text -imatch '^(?:~|null|true|false|[-+]?(?:[0-9]+(?:\.[0-9]*)?|\.[0-9]+)(?:e[-+]?[0-9]+)?)$') {
        throw 'This YAML value is not a string. Quote numbers, booleans, and null-like values when they are intended as text.'
    }
    if ($text -match ':\s') {
        throw 'The plain string contains a colon followed by whitespace. Quote the string or use a > or | block.'
    }
    return ($text -replace '\s+#.*$', '').Trim()
}

function Get-EccSkillMetadata {
    param([string] $Path, [string] $Label, [string] $Folder)

    # Read at most 65,536 characters plus one sentinel, never the full skill body.
    try {
        $reader = [IO.File]::OpenText($Path)
    }
    catch {
        throw 'The skill file could not be opened for reading. Check its read permissions and whether another application has locked it.'
    }
    try {
        $buffer = [char[]]::new(65537)
        $count = $reader.ReadBlock($buffer, 0, $buffer.Length)
        $text = [string]::new($buffer, 0, $count)
    }
    catch {
        throw 'The skill frontmatter could not be read. Check the file and storage device, then retry the command.'
    }
    finally {
        $reader.Dispose()
    }

    $lines = $text -split "`n"
    if ($lines[0] -notmatch '^---[ \t]*\r?$') {
        throw 'The skill has no opening YAML frontmatter delimiter. Add --- on the first line, followed by name and description.'
    }
    $end = -1
    $offset = $lines[0].Length + 1
    for ($index = 1; $index -lt $lines.Count; $index++) {
        if ($lines[$index] -match '^---[ \t]*\r?$') {
            if ($offset + $lines[$index].Length -gt 65536) {
                throw 'The skill frontmatter exceeds the 65,536-character limit. Shorten it and move instructions into the Markdown body.'
            }
            $end = $index
            break
        }
        $offset += $lines[$index].Length + 1
    }
    if ($end -lt 0) {
        if ($count -gt 65536) {
            throw 'The skill frontmatter exceeds the 65,536-character limit. Shorten it and put detailed instructions after the closing --- line.'
        }
        throw 'The skill frontmatter has no closing --- line. Add it before the Markdown instructions.'
    }
    $values = @{}
    $invalid = @{}
    for ($index = 1; $index -lt $end; $index++) {
        if ($lines[$index] -cnotmatch '^(name|description):[ \t]*(.*?)\r?$') { continue }
        $key = $Matches[1]
        $value = $Matches[2]
        if ($values.ContainsKey($key)) {
            $invalid[$key] = 'The field is repeated. Keep exactly one top-level field with this name.'
            continue
        }
        $values[$key] = ''
        $continuation = [Collections.Generic.List[string]]::new()
        $literalComments = $value -match '^[>|''"]'
        while ($index + 1 -lt $end) {
            $next = $lines[$index + 1]
            if ($next -match '^[^ \t#\r\n]') { break }
            $index++
            if (-not $literalComments -and $next -match '^[ \t]*#') { continue }
            $continuation.Add($next.Trim())
        }
        try {
            $values[$key] = ConvertFrom-EccSkillScalar -Value $value -Continuation $continuation
            if (Test-EccStringBlank $values[$key]) {
                $invalid[$key] = 'The field is empty. Supply a nonempty string.'
            }
        }
        catch {
            $invalid[$key] = $_.Exception.Message
        }
    }

    foreach ($key in @('name', 'description')) {
        $limit = if ($key -eq 'name') { 64 } else { 1024 }
        if (-not $values.ContainsKey($key)) {
            $invalid[$key] = "The field is missing. Add a top-level ${key}: string to the frontmatter."
        }
        if (-not $invalid.ContainsKey($key)) {
            $values[$key] = ConvertTo-EccSkillDisplayText $values[$key] -Limit $limit
            if (Test-EccStringBlank $values[$key]) {
                $invalid[$key] = 'The field has no printable text. Supply a string containing visible characters.'
            }
        }
        if ($invalid.ContainsKey($key)) {
            Write-Warning "Skill '$Label', ${key}: $($invalid[$key]) Using the display fallback."
            $values[$key] = if ($key -eq 'name') { $Folder } else { 'No valid description is available.' }
        }
        $values[$key] = ConvertTo-EccSkillDisplayText $values[$key] -Limit $limit
    }
    return @{
        Name = $values.name
        Description = $values.description
    }
}

function Get-EccAgentSkillCatalog {
    <#
    .SYNOPSIS
        Returns a read-only catalog of Git-tracked skills in one ECC checkout.

    .DESCRIPTION
        Records contain Folder, Name, Owner, Description, Path (repository-relative),
        and Scope. Owner is user/<alias>, topic/<name>, or (ecc), based on the
        displayed file's repository location. Default scope is personal, joined
        topics, then shared skills, with the first folder name winning. All retains
        distinct files throughout the checkout. Both modes deduplicate resolved
        file paths.

        Git's index supplies candidates, including staged additions; metadata is
        read from the working tree. Untracked files, submodule contents, external
        links, and links to untracked targets are never read. Directory links do
        not cause recursive discovery. A malformed skill warns and does not hide
        valid skills. Repository and scope configuration failures terminate.

    .PARAMETER RepositoryRoot
        Root of the ECC checkout containing the command, not the caller's cwd.

    .PARAMETER All
        Includes every indexed SKILL.md, without user-scope precedence filtering.
    #>
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $RepositoryRoot,
        [switch] $All
    )

    $root = Get-EccFullPath $RepositoryRoot
    if (-not (Test-EccDirectoryPath $root)) {
        throw 'The ECC checkout directory is missing. Restore the checkout or run the command from an existing ECC installation.'
    }
    if (-not (Test-EccCommandAvailable git)) {
        throw 'Git was not found on PATH. Install Git and reopen the terminal before listing ECC skills.'
    }
    $gitRoot = Invoke-EccNativeCommand git @('-C', $root, 'rev-parse', '--show-toplevel')
    if ($gitRoot.ExitCode -ne 0) {
        throw 'The ECC installation is not an accessible Git checkout. Use a Git clone and check its ownership and permissions.'
    }
    if (-not (Test-EccPathEqual (Get-EccFirstNonBlankLine $gitRoot.Output) $root)) {
        throw 'The ECC directory is not the Git checkout root. Install ECC at the root of its own clone, not inside another repository.'
    }
    $indexed = Invoke-EccNativeCommand git @('-C', $root, 'ls-files', '--cached', '-z', '--', ':(icase,glob)**/SKILL.md')
    if ($indexed.ExitCode -ne 0) {
        throw 'Git could not read the ECC index. Run git status in the ECC checkout and resolve the reported index or permission problem.'
    }

    $comparison = if ($IsWindows) { [StringComparer]::OrdinalIgnoreCase } else { [StringComparer]::Ordinal }
    $tracked = [Collections.Generic.HashSet[string]]::new($comparison)
    foreach ($path in (($indexed.Output -join "`n") -split "`0")) {
        if ($path -ne '') {
            # Git emits forward slashes even on Windows, where resolved paths use backslashes.
            $null = $tracked.Add((Get-EccFullPath (Join-EccPath $root $path)))
        }
    }

    $candidates = @()
    if ($All) {
        foreach ($path in ($tracked | Sort-Object -CaseSensitive)) {
            $candidates += @{ Path = $path; Scope = 'Repository' }
        }
    }
    else {
        $alias = Get-EccCurrentUserAlias
        try {
            $profile = Get-EccUserProfilePath -RepositoryRoot $root -UserAlias $alias
        }
        catch {
            throw 'ECC_USER_ALIAS is invalid or reserved. Set it to a valid ECC profile folder name, or unset it to use the OS account.'
        }
        # Membership must be validated before Import-Csv follows any linked path.
        $membership = Join-EccPath $profile 'ecc-topics.csv'
        if (Test-Path -LiteralPath $membership) {
            try {
                $null = Resolve-EccSkillCatalogPath -Path $membership -RepositoryRoot $root
            }
            catch {
                throw 'The ECC topic membership path is unsafe or inaccessible. Keep ecc-topics.csv and its parent directories inside this checkout, and repair any broken links or permissions.'
            }
        }
        try {
            $topics = @(Get-EccUserTopics -RepositoryRoot $root -UserProfilePath $profile)
        }
        catch {
            throw 'ECC topic membership could not be read. Check the current profile ecc-topics.csv for valid TopicName and JoinDate columns and valid topic names.'
        }
        $scopes = @(Get-EccSkillsDirectoryScope -RepositoryRoot $root -UserProfilePath $profile -Topics $topics)
        foreach ($scope in $scopes) {
            foreach ($path in ($tracked | Sort-Object -CaseSensitive)) {
                $parent = Get-EccParentPath $path
                if (Test-EccPathEqual (Get-EccParentPath $parent) $scope.Path) {
                    $candidates += @{ Path = $path; Scope = $scope.Title }
                }
            }
        }
    }

    $seenPaths = [Collections.Generic.HashSet[string]]::new($comparison)
    $seenFolders = [Collections.Generic.HashSet[string]]::new([StringComparer]::OrdinalIgnoreCase)
    foreach ($candidate in $candidates) {
        $relative = [IO.Path]::GetRelativePath($root, $candidate.Path).Replace([IO.Path]::DirectorySeparatorChar, [char]'/')
        $label = ConvertTo-EccSkillDisplayText $relative -Limit 1024
        $folder = Split-Path (Get-EccParentPath $candidate.Path) -Leaf
        if (-not $All -and $seenFolders.Contains($folder)) { continue }
        try {
            $resolved = Resolve-EccSkillCatalogPath -Path $candidate.Path -RepositoryRoot $root
            if (-not $tracked.Contains($resolved)) {
                throw 'The skill link target is not a Git-tracked SKILL.md. Track its canonical skill document or remove the alias.'
            }
            if ($seenPaths.Contains($resolved)) { continue }
            $metadata = Get-EccSkillMetadata -Path $resolved -Label $label -Folder $folder
            $owner = '(ecc)'
            if ($relative -cmatch '^(user|topic)/([^/]+)/') {
                $owner = "$($Matches[1])/$($Matches[2])"
            }
            $null = $seenPaths.Add($resolved)
            $null = $seenFolders.Add($folder)
            @{
                Folder = ConvertTo-EccSkillDisplayText $folder -Limit 128
                Name = $metadata.Name
                Owner = ConvertTo-EccSkillDisplayText $owner -Limit 128
                Description = $metadata.Description
                Path = $label
                Scope = ConvertTo-EccSkillDisplayText $candidate.Scope -Limit 128
            }
        }
        catch {
            $reason = ConvertTo-EccSkillDisplayText $_.Exception.Message
            Write-Warning "Skipping skill '$label': $reason"
        }
    }
}

function Test-EccSkillCatalogColor {
    if ([Console]::IsOutputRedirected) { return $false }
    if (Test-Path Env:NO_COLOR) { return $false }
    if ($env:TERM -eq 'dumb') { return $false }
    try { return $Host.UI.SupportsVirtualTerminal }
    catch { return $false }
}

function Show-EccAgentSkillCatalog {
    <#
    .SYNOPSIS
        Displays the ECC skill catalog using native host colors or plain text.

    .DESCRIPTION
        No ANSI strings are constructed. Redirection, NO_COLOR, TERM=dumb, and
        hosts without virtual-terminal support disable foreground colors.
    #>
    param([string] $RepositoryRoot, [switch] $All)

    $entries = @(Get-EccAgentSkillCatalog -RepositoryRoot $RepositoryRoot -All:$All)
    $color = Test-EccSkillCatalogColor
    $title = if ($All) { 'ECC skills - all tracked skills' } else { 'ECC skills - current initialized scope' }
    $lines = @(@{ Text = $title; Color = 'Cyan' })
    foreach ($entry in $entries) {
        $lines += @(
            @{ Text = ''; Color = 'Gray' }
            @{ Text = $entry.Folder; Color = 'Yellow' }
            @{ Text = "  Name: $($entry.Name)"; Color = 'White' }
            @{ Text = "  Owner: $($entry.Owner)"; Color = 'DarkGray' }
            @{ Text = "  File: $($entry.Path) [$($entry.Scope)]"; Color = 'DarkGray' }
            @{ Text = "  $($entry.Description)"; Color = 'Gray' }
        )
    }
    $summary = if ($entries.Count -eq 0) {
        'No Git-tracked skills matched. Add SKILL.md under a canonical skills/<folder>/ directory and stage it with git add.'
    }
    else { "$($entries.Count) skill(s)." }
    $lines += @{ Text = "`n$summary"; Color = 'Cyan' }
    foreach ($line in $lines) {
        if ($color) { Write-Host $line.Text -ForegroundColor $line.Color }
        else { Write-Host $line.Text }
    }
}

Export-ModuleMember -Function @(
    'ConvertTo-EccSkillDisplayText',
    'Get-EccAgentSkillCatalog',
    'Show-EccAgentSkillCatalog'
)
