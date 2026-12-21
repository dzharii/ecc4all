Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

# ===========================================================================
# ECC terminal selection module
#
# Provides Select-EccCliItem: an interactive, filterable, keyboard-navigable
# picker for the terminal. Designed to behave correctly across the standard
# Windows terminals (Windows Terminal, the VS Code integrated terminal, and the
# legacy Windows console / conhost).
#
# Rendering strategy
# ------------------
# Primary: ANSI/VT relative-cursor rendering. PowerShell 7 enables virtual
# terminal processing on its output stream, so VT sequences are the most
# portable way to update a region in place. Each frame is built as a single
# string and written with one [Console]::Out.Write call (atomic, low flicker).
# We move the cursor with RELATIVE sequences (ESC[<n>F) rather than absolute
# buffer coordinates, which keeps positioning correct even when the terminal
# scrolls.
#
# Fallback: when the console is redirected or too small for a TUI, fall back to
# a numbered list read with Read-Host. That path works in every host, over SSH,
# when piped, and in CI.
# ===========================================================================

$script:EccEsc          = [char]27
$script:MaxVisibleItems = 8

# ---------------------------------------------------------------------------
# Matching
# ---------------------------------------------------------------------------

function Find-EccCliSelectionMatches {
    param(
        [Parameter(Mandatory)]
        [string[]] $Items,

        [AllowEmptyString()]
        [string] $Search
    )

    if (Test-EccStringBlank $Search) {
        return $Items
    }

    # Partial (case-insensitive substring) match first.
    $partial = @($Items | Where-Object { $_ -like "*$Search*" })
    if ($partial.Count -gt 0) {
        return $partial
    }

    # Fuzzy fallback: every character of Search appears, in order, in the item.
    return @($Items | Where-Object {
        $item     = $_
        $pos      = 0
        $allFound = $true
        foreach ($ch in $Search.ToCharArray()) {
            $idx = $item.IndexOf($ch.ToString(), $pos, [System.StringComparison]::OrdinalIgnoreCase)
            if ($idx -lt 0) { $allFound = $false; break }
            $pos = $idx + 1
        }
        $allFound
    })
}

# ---------------------------------------------------------------------------
# Capability detection
# ---------------------------------------------------------------------------

function Test-EccCliInteractive {
    [CmdletBinding()]
    param()

    try {
        if ([Console]::IsInputRedirected -or [Console]::IsOutputRedirected) {
            return $false
        }
    }
    catch {
        return $false
    }

    try {
        $w = [Console]::WindowWidth
        $h = [Console]::WindowHeight
        if ($w -lt 10 -or $h -lt 4) {
            return $false
        }
    }
    catch {
        return $false
    }

    return $true
}

function Get-EccCliWidth {
    try {
        $w = [Console]::WindowWidth
        if ($w -lt 20) { return 20 }
        return $w
    }
    catch {
        return 80
    }
}

# ---------------------------------------------------------------------------
# Frame builder (pure: no console side effects, fully testable)
# ---------------------------------------------------------------------------

function Get-EccCliFrame {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]] $Filtered,

        [Parameter(Mandatory)]
        [int] $SelectedIndex,

        [AllowEmptyString()]
        [string] $SearchText,

        [Parameter(Mandatory)]
        [string] $Prompt,

        [Parameter(Mandatory)]
        [int] $RowsForItems,

        [Parameter(Mandatory)]
        [int] $Width
    )

    $esc      = $script:EccEsc
    $clear    = "$esc[K"          # clear from cursor to end of line
    $reverse  = "$esc[7m"         # reverse video (selected row)
    $dim      = "$esc[90m"        # bright-black / grey (prompt label)
    $reset    = "$esc[0m"
    $inner    = [Math]::Max(1, $Width - 1)   # keep one column free to avoid auto-wrap

    $sb = [System.Text.StringBuilder]::new()

    # Row 0: prompt + current filter text.
    $promptText = "  $Prompt`: $SearchText"
    if ($promptText.Length -gt $inner) {
        $promptText = $promptText.Substring(0, $inner)
    }
    [void]$sb.Append("$clear$dim$promptText$reset`r`n")

    # Determine the scroll window so the selected item stays visible.
    $start = 0
    if ($Filtered.Count -gt $RowsForItems) {
        $start = $SelectedIndex - $RowsForItems + 1
        if ($start -lt 0) { $start = 0 }
        $maxStart = $Filtered.Count - $RowsForItems
        if ($start -gt $maxStart) { $start = $maxStart }
    }

    for ($r = 0; $r -lt $RowsForItems; $r++) {
        $idx = $start + $r

        if ($Filtered.Count -eq 0) {
            $text = if ($r -eq 0) { '  (no matches)' } else { '' }
            [void]$sb.Append("$clear$text`r`n")
            continue
        }

        if ($idx -ge $Filtered.Count) {
            [void]$sb.Append("$clear`r`n")
            continue
        }

        $selected = ($idx -eq $SelectedIndex)
        $marker   = if ($selected) { '>' } else { ' ' }
        $body     = "$marker $($Filtered[$idx])"
        $body     = "  $body"

        if ($body.Length -gt $inner) {
            $body = $body.Substring(0, $inner)
        }

        if ($selected) {
            # Pad to full inner width so the highlight reads as a solid bar.
            $body = $body.PadRight($inner)
            [void]$sb.Append("$clear$reverse$body$reset`r`n")
        }
        else {
            [void]$sb.Append("$clear$body`r`n")
        }
    }

    return $sb.ToString()
}

# ---------------------------------------------------------------------------
# Key reader
# ---------------------------------------------------------------------------

function Read-EccCliSelectionKey {
    $k = $null
    try   { $k = [Console]::ReadKey($true) }
    catch { return @{ Action = 'Escape' } }

    switch ($k.Key) {
        'UpArrow'    { return @{ Action = 'Up' } }
        'DownArrow'  { return @{ Action = 'Down' } }
        'Enter'      { return @{ Action = 'Enter' } }
        'Escape'     { return @{ Action = 'Escape' } }
        'Backspace'  { return @{ Action = 'Backspace' } }
        'Home'       { return @{ Action = 'Home' } }
        'End'        { return @{ Action = 'End' } }
        default {
            # Ctrl+C arrives as ETX; treat as cancel.
            if ($k.KeyChar -eq [char]3) { return @{ Action = 'Escape' } }
            if (-not [char]::IsControl($k.KeyChar)) {
                return @{ Action = 'Char'; Char = $k.KeyChar.ToString() }
            }
            return @{ Action = 'None' }
        }
    }
}

# ---------------------------------------------------------------------------
# Numbered fallback (works in every host)
# ---------------------------------------------------------------------------

function Select-EccCliMenuFallback {
    param(
        [Parameter(Mandatory)]
        [string[]] $Items,

        [string] $Title  = '',
        [string] $Prompt = 'Select'
    )

    if ($Title) {
        Write-Host ''
        Write-Host "  $Title" -ForegroundColor Cyan
    }

    for ($i = 0; $i -lt $Items.Count; $i++) {
        Write-Host ("  [{0}] {1}" -f ($i + 1), $Items[$i])
    }
    Write-Host ''

    while ($true) {
        $answer = Read-Host "  $Prompt (1-$($Items.Count), or a name; blank to cancel)"

        if (Test-EccStringBlank $answer) {
            return $null
        }

        $answer = $answer.Trim()

        $asInt = 0
        if ([int]::TryParse($answer, [ref]$asInt)) {
            if ($asInt -ge 1 -and $asInt -le $Items.Count) {
                return $Items[$asInt - 1]
            }
            Write-Host "  Please enter a number between 1 and $($Items.Count)." -ForegroundColor Yellow
            continue
        }

        # Name match: exact first, then unique substring.
        $exact = @($Items | Where-Object { [string]::Equals($_, $answer, [System.StringComparison]::OrdinalIgnoreCase) })
        if ($exact.Count -eq 1) { return $exact[0] }

        $matches = @($Items | Where-Object { $_ -like "*$answer*" })
        if ($matches.Count -eq 1) {
            return $matches[0]
        }
        elseif ($matches.Count -gt 1) {
            Write-Host "  '$answer' matches $($matches.Count) topics: $($matches -join ', '). Be more specific." -ForegroundColor Yellow
        }
        else {
            Write-Host "  No topic matches '$answer'." -ForegroundColor Yellow
        }
    }
}

# ---------------------------------------------------------------------------
# Public API
# ---------------------------------------------------------------------------

function Select-EccCliItem {
    param(
        [Parameter(Mandatory)]
        [AllowEmptyCollection()]
        [string[]] $Items,

        [string] $Title  = '',
        [string] $Prompt = 'Select'
    )

    if ($null -eq $Items -or $Items.Count -eq 0) {
        return $null
    }

    if ($Items.Count -eq 1) {
        return $Items[0]
    }

    # Non-interactive / redirected / tiny window: use the reliable numbered list.
    if (-not (Test-EccCliInteractive)) {
        return Select-EccCliMenuFallback -Items $Items -Title $Title -Prompt $Prompt
    }

    $esc = $script:EccEsc

    # Header is printed once and is NOT part of the redraw region.
    if ($Title) {
        [Console]::Out.Write("`r`n")
        [Console]::Out.Write("$esc[36m  $Title$esc[0m`r`n")
    }
    [Console]::Out.Write("$esc[90m  Up/Down: move   type: filter   Enter: select   Esc: cancel$esc[0m`r`n")

    # Fixed-height redraw region keeps relative cursor math stable.
    $rowsForItems = [Math]::Min($script:MaxVisibleItems, $Items.Count)
    $totalRows    = 1 + $rowsForItems   # prompt line + item rows

    $searchText    = ''
    $selectedIndex = 0
    $filtered      = @($Items)
    $done          = $false
    $result        = $null
    $framePainted  = $false

    $savedCursorVisible = $true
    try   { $savedCursorVisible = [Console]::CursorVisible } catch { }
    try   { [Console]::CursorVisible = $false }              catch { }

    try {
        while (-not $done) {
            $width = Get-EccCliWidth
            $frameArguments = @{
                Filtered = $filtered
                SelectedIndex = $selectedIndex
                SearchText = $searchText
                Prompt = $Prompt
                RowsForItems = $rowsForItems
                Width = $width
            }
            $frame = Get-EccCliFrame @frameArguments

            if ($framePainted) {
                # Move the cursor back up to the first row of the region, then repaint.
                [Console]::Out.Write("$esc[${totalRows}F")
            }
            [Console]::Out.Write($frame)
            [Console]::Out.Flush()
            $framePainted = $true

            $key = Read-EccCliSelectionKey

            switch ($key.Action) {
                'Up' {
                    if ($selectedIndex -gt 0) { $selectedIndex-- }
                }
                'Down' {
                    if ($selectedIndex -lt ($filtered.Count - 1)) { $selectedIndex++ }
                }
                'Home' {
                    $selectedIndex = 0
                }
                'End' {
                    $selectedIndex = [Math]::Max(0, $filtered.Count - 1)
                }
                'Enter' {
                    if ($filtered.Count -gt 0) { $result = $filtered[$selectedIndex] }
                    $done = $true
                }
                'Escape' {
                    $result = $null
                    $done = $true
                }
                'Backspace' {
                    if ($searchText.Length -gt 0) {
                        $searchText    = $searchText.Substring(0, $searchText.Length - 1)
                        $filtered      = @(Find-EccCliSelectionMatches -Items $Items -Search $searchText)
                        $selectedIndex = 0
                    }
                }
                'Char' {
                    $searchText    += $key.Char
                    $filtered       = @(Find-EccCliSelectionMatches -Items $Items -Search $searchText)
                    $selectedIndex  = 0
                }
                default { }
            }
        }
    }
    finally {
        # Erase the redraw region and leave the cursor at its top, so the
        # caller's next line of output starts on a clean line.
        if ($framePainted) {
            $sb = [System.Text.StringBuilder]::new()
            [void]$sb.Append("$esc[${totalRows}F")          # up to region top
            for ($i = 0; $i -lt $totalRows; $i++) {
                [void]$sb.Append("$esc[K`r`n")              # clear each line
            }
            [void]$sb.Append("$esc[${totalRows}F")          # back to region top
            try { [Console]::Out.Write($sb.ToString()); [Console]::Out.Flush() } catch { }
        }
        try { [Console]::CursorVisible = $savedCursorVisible } catch { }
    }

    return $result
}

Export-ModuleMember -Function @(
    'Find-EccCliSelectionMatches',
    'Test-EccCliInteractive',
    'Get-EccCliFrame',
    'Select-EccCliMenuFallback',
    'Select-EccCliItem'
)
