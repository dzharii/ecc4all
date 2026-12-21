#!/usr/bin/env pwsh
#requires -Version 7.0

$ErrorActionPreference = 'Stop'

$script:Esc = [char]27
$script:Now = Get-Date
$script:TimeText = $script:Now.ToString('HH:mm')
$script:Hour = [int]$script:Now.ToString('HH')

if ($script:Hour -ge 5 -and $script:Hour -lt 12) {
    $script:Scene = 'Morning'
    $script:Greeting = 'Good morning'
}
elseif ($script:Hour -ge 12 -and $script:Hour -lt 18) {
    $script:Scene = 'Day'
    $script:Greeting = 'Good day'
}
else {
    $script:Scene = 'Evening'
    $script:Greeting = 'Good evening'
}

function Get-ConsoleWidthSafe {
    $width = 0

    try {
        $width = [Console]::WindowWidth
    }
    catch {
        $width = 0
    }

    if ($width -le 0) {
        try {
            $width = $Host.UI.RawUI.WindowSize.Width
        }
        catch {
            $width = 0
        }
    }

    if ($width -le 0) {
        return 80
    }

    return [Math]::Max(1, $width - 1)
}

function Get-ConsoleHeightSafe {
    $height = 0

    try {
        $height = [Console]::WindowHeight
    }
    catch {
        $height = 0
    }

    if ($height -le 0) {
        try {
            $height = $Host.UI.RawUI.WindowSize.Height
        }
        catch {
            $height = 0
        }
    }

    if ($height -le 0) {
        return 24
    }

    return $height
}

function Test-ColorArtAvailable {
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

function Clamp-Byte {
    $value = [int]$args[0]

    if ($value -lt 0) {
        return 0
    }

    if ($value -gt 255) {
        return 255
    }

    return $value
}

function Mix-Byte {
    $a = [double]$args[0]
    $b = [double]$args[1]
    $t = [double]$args[2]

    return [int][Math]::Round($a + (($b - $a) * $t))
}

function Ansi-Fg {
    $r = [int]$args[0]
    $g = [int]$args[1]
    $b = [int]$args[2]

    return "$script:Esc[38;2;$r;$g;$b`m"
}

function Ansi-Bg {
    $r = [int]$args[0]
    $g = [int]$args[1]
    $b = [int]$args[2]

    return "$script:Esc[48;2;$r;$g;$b`m"
}

function Ansi-Reset {
    return "$script:Esc[0m"
}

function Ansi-FgReset {
    return "$script:Esc[39m"
}

$script:Font = @{
    '0' = @(
        ' XXX ',
        'X   X',
        'X  XX',
        'X X X',
        'XX  X',
        'X   X',
        ' XXX '
    )
    '1' = @(
        '  X  ',
        ' XX  ',
        '  X  ',
        '  X  ',
        '  X  ',
        '  X  ',
        'XXXXX'
    )
    '2' = @(
        ' XXX ',
        'X   X',
        '    X',
        '   X ',
        '  X  ',
        ' X   ',
        'XXXXX'
    )
    '3' = @(
        ' XXX ',
        'X   X',
        '    X',
        '  XX ',
        '    X',
        'X   X',
        ' XXX '
    )
    '4' = @(
        '   X ',
        '  XX ',
        ' X X ',
        'X  X ',
        'XXXXX',
        '   X ',
        '   X '
    )
    '5' = @(
        'XXXXX',
        'X    ',
        'XXXX ',
        '    X',
        '    X',
        'X   X',
        ' XXX '
    )
    '6' = @(
        ' XXX ',
        'X   X',
        'X    ',
        'XXXX ',
        'X   X',
        'X   X',
        ' XXX '
    )
    '7' = @(
        'XXXXX',
        '    X',
        '   X ',
        '  X  ',
        ' X   ',
        ' X   ',
        ' X   '
    )
    '8' = @(
        ' XXX ',
        'X   X',
        'X   X',
        ' XXX ',
        'X   X',
        'X   X',
        ' XXX '
    )
    '9' = @(
        ' XXX ',
        'X   X',
        'X   X',
        ' XXXX',
        '    X',
        'X   X',
        ' XXX '
    )
    ':' = @(
        '   ',
        ' X ',
        ' X ',
        '   ',
        ' X ',
        ' X ',
        '   '
    )
}

function Build-TimeRows {
    $rows = @('', '', '', '', '', '', '')

    foreach ($timeChar in $script:TimeText.ToCharArray()) {
        $key = [string]$timeChar
        $pattern = $script:Font[$key]

        for ($rowIndex = 0; $rowIndex -lt 7; $rowIndex++) {
            $raw = $pattern[$rowIndex]
            $part = ''

            for ($charIndex = 0; $charIndex -lt $raw.Length; $charIndex++) {
                $cell = $raw.Substring($charIndex, 1)

                if ($cell -eq 'X') {
                    $draw = $key
                }
                else {
                    $draw = ' '
                }

                for ($scaleIndex = 0; $scaleIndex -lt $script:ScaleX; $scaleIndex++) {
                    $part += $draw
                }
            }

            for ($gapIndex = 0; $gapIndex -lt $script:ScaleX; $gapIndex++) {
                $part += ' '
            }

            $rows[$rowIndex] += $part
        }
    }

    for ($rowIndex = 0; $rowIndex -lt 7; $rowIndex++) {
        $rows[$rowIndex] = $rows[$rowIndex].TrimEnd()
    }

    return $rows
}

function Set-BaseCell {
    $x = [int]$args[0]
    $y = [int]$args[1]

    if ($script:Scene -eq 'Morning') {
        $top = @(24, 42, 86)
        $mid = @(250, 153, 91)
        $bottom = @(35, 79, 111)
    }
    elseif ($script:Scene -eq 'Day') {
        $top = @(42, 139, 214)
        $mid = @(128, 203, 247)
        $bottom = @(68, 164, 219)
    }
    else {
        $top = @(29, 23, 68)
        $mid = @(213, 80, 91)
        $bottom = @(50, 35, 82)
    }

    $heightDenominator = [Math]::Max(1, $script:ArtHeight - 1)
    $t = [double]$y / [double]$heightDenominator

    if ($t -lt 0.68) {
        $localT = $t / 0.68
        $r = Mix-Byte $top[0] $mid[0] $localT
        $g = Mix-Byte $top[1] $mid[1] $localT
        $b = Mix-Byte $top[2] $mid[2] $localT
    }
    else {
        $localT = ($t - 0.68) / 0.32
        $r = Mix-Byte $mid[0] $bottom[0] $localT
        $g = Mix-Byte $mid[1] $bottom[1] $localT
        $b = Mix-Byte $mid[2] $bottom[2] $localT
    }

    $shift = [int]([Math]::Sin(($x + ($y * 3)) / 13.0) * 4)

    $script:CellBgR = Clamp-Byte ($r + $shift)
    $script:CellBgG = Clamp-Byte ($g + $shift)
    $script:CellBgB = Clamp-Byte ($b + $shift)

    $script:CellChar = ' '
    $script:CellFgR = $null
    $script:CellFgG = $null
    $script:CellFgB = $null
}

function Apply-SceneDetails {
    $x = [int]$args[0]
    $y = [int]$args[1]

    $horizonY = [int][Math]::Floor($script:ArtHeight * 0.68)

    if ($script:Scene -eq 'Morning') {
        $sunX = [double]$script:Width * 0.23
        $sunY = [double]$script:ArtHeight * 0.66
        $sunR = [Math]::Max(2.0, [double]$script:ArtHeight * 0.22)

        $dx = ([double]$x - $sunX) / 2.2
        $dy = [double]$y - $sunY
        $dist = [Math]::Sqrt(($dx * $dx) + ($dy * $dy))

        if ($dist -le $sunR) {
            $script:CellBgR = 255
            $script:CellBgG = 190
            $script:CellBgB = 92
        }

        if ($y -eq $horizonY) {
            $script:CellChar = '-'
            $script:CellFgR = 255
            $script:CellFgG = 210
            $script:CellFgB = 135
        }

        if ($y -gt $horizonY -and (($x + ($y * 5)) % 11 -eq 0)) {
            $script:CellChar = '~'
            $script:CellFgR = 168
            $script:CellFgG = 215
            $script:CellFgB = 229
        }
    }
    elseif ($script:Scene -eq 'Day') {
        $sunX = [double]$script:Width * 0.80
        $sunY = [double]$script:ArtHeight * 0.22
        $sunR = [Math]::Max(2.0, [double]$script:ArtHeight * 0.17)

        $dx = ([double]$x - $sunX) / 2.2
        $dy = [double]$y - $sunY
        $dist = [Math]::Sqrt(($dx * $dx) + ($dy * $dy))

        if ($dist -le $sunR) {
            $script:CellBgR = 255
            $script:CellBgG = 221
            $script:CellBgB = 91
        }
        elseif ($dist -gt ($sunR + 1.5) -and $dist -lt ($sunR + 4.0) -and (($x + $y) % 7 -eq 0)) {
            $script:CellChar = '.'
            $script:CellFgR = 255
            $script:CellFgG = 239
            $script:CellFgB = 151
        }

        $cloudA = ' .--.  .-. '
        $cloudB = '(___)(___)'
        $cloudAX = [int]([double]$script:Width * 0.13)
        $cloudAY = [int]([double]$script:ArtHeight * 0.35)

        if ($y -eq $cloudAY -and $x -ge $cloudAX -and $x -lt ($cloudAX + $cloudA.Length)) {
            $cloudChar = $cloudA.Substring($x - $cloudAX, 1)

            if ($cloudChar -ne ' ') {
                $script:CellChar = $cloudChar
                $script:CellFgR = 235
                $script:CellFgG = 247
                $script:CellFgB = 255
            }
        }

        if ($y -eq ($cloudAY + 1) -and $x -ge ($cloudAX + 1) -and $x -lt ($cloudAX + 1 + $cloudB.Length)) {
            $cloudChar = $cloudB.Substring($x - $cloudAX - 1, 1)

            if ($cloudChar -ne ' ') {
                $script:CellChar = $cloudChar
                $script:CellFgR = 235
                $script:CellFgG = 247
                $script:CellFgB = 255
            }
        }
    }
    else {
        $sunX = [double]$script:Width * 0.74
        $sunY = [double]$script:ArtHeight * 0.63
        $sunR = [Math]::Max(2.0, [double]$script:ArtHeight * 0.24)

        $dx = ([double]$x - $sunX) / 2.2
        $dy = [double]$y - $sunY
        $dist = [Math]::Sqrt(($dx * $dx) + ($dy * $dy))

        if ($dist -le $sunR) {
            $script:CellBgR = 255
            $script:CellBgG = 132
            $script:CellBgB = 67
        }

        if ($y -eq $horizonY) {
            $script:CellChar = '-'
            $script:CellFgR = 255
            $script:CellFgG = 180
            $script:CellFgB = 119
        }

        if ($y -gt $horizonY -and (($x + ($y * 4)) % 10 -eq 0)) {
            $script:CellChar = '~'
            $script:CellFgR = 174
            $script:CellFgG = 124
            $script:CellFgB = 163
        }

        if ($y -lt $horizonY -and (($x * 3 + $y * 7) % 53 -eq 0)) {
            $script:CellChar = '.'
            $script:CellFgR = 240
            $script:CellFgG = 220
            $script:CellFgB = 198
        }
    }
}

function Apply-TimeOverlay {
    $x = [int]$args[0]
    $y = [int]$args[1]

    $timeY = $y - $script:TimeTop
    $timeX = $x - $script:TimeLeft

    if ($timeY -lt 0 -or $timeY -ge $script:TimeRows.Count) {
        return
    }

    if ($timeX -lt 0 -or $timeX -ge $script:TimeRows[$timeY].Length) {
        return
    }

    $timeChar = $script:TimeRows[$timeY].Substring($timeX, 1)

    if ($timeChar -eq ' ') {
        return
    }

    $script:CellChar = $timeChar

    if ($script:Scene -eq 'Day') {
        $script:CellFgR = 8
        $script:CellFgG = 38
        $script:CellFgB = 72
    }
    else {
        $script:CellFgR = 255
        $script:CellFgG = 244
        $script:CellFgB = 214
    }
}

function Write-CenteredHeaderLine {
    $text = [string]$args[0]
    $fgR = [int]$args[1]
    $fgG = [int]$args[2]
    $fgB = [int]$args[3]
    $bold = [bool]$args[4]

    if ($text.Length -gt $script:Width) {
        $text = $text.Substring(0, $script:Width)
    }

    $left = [Math]::Max(0, [int][Math]::Floor(($script:Width - $text.Length) / 2))
    $style = ''

    if ($bold) {
        $style = "$script:Esc[1m"
    }

    [Console]::WriteLine(
        (' ' * $left) +
        "$script:Esc[40m" +
        $style +
        (Ansi-Fg $fgR $fgG $fgB) +
        $text +
        (Ansi-Reset)
    )
}

function Write-Header {
    $headerDateTime = $script:Now.ToString('yyyy-MM-dd HH:mm')
    $headerDay = $script:Now.ToString('dddd')

    Write-CenteredHeaderLine $script:Greeting 210 220 230 $false
    Write-CenteredHeaderLine $headerDateTime 245 248 255 $true
    Write-CenteredHeaderLine $headerDay 180 190 205 $false
    [Console]::WriteLine()
}

function Write-PlainFallback {
    $headerDateTime = $script:Now.ToString('yyyy-MM-dd HH:mm')
    $headerDay = $script:Now.ToString('dddd')

    Write-Output $script:Greeting
    Write-Output $headerDateTime
    Write-Output $headerDay
}

function Write-ArtStrip {
    for ($y = 0; $y -lt $script:ArtHeight; $y++) {
        $builder = [System.Text.StringBuilder]::new()
        $lastBg = ''
        $lastFg = ''

        for ($x = 0; $x -lt $script:Width; $x++) {
            Set-BaseCell $x $y
            Apply-SceneDetails $x $y
            Apply-TimeOverlay $x $y

            $bg = Ansi-Bg $script:CellBgR $script:CellBgG $script:CellBgB

            if ($null -ne $script:CellFgR) {
                $fg = Ansi-Fg $script:CellFgR $script:CellFgG $script:CellFgB
            }
            else {
                $fg = ''
            }

            if ($bg -ne $lastBg) {
                [void]$builder.Append($bg)
                $lastBg = $bg
            }

            if ($fg -ne $lastFg) {
                if ($fg) {
                    [void]$builder.Append($fg)
                }
                else {
                    [void]$builder.Append((Ansi-FgReset))
                }

                $lastFg = $fg
            }

            [void]$builder.Append($script:CellChar)
        }

        [void]$builder.Append((Ansi-Reset))
        [Console]::WriteLine($builder.ToString())
    }
}

$script:Width = Get-ConsoleWidthSafe
$script:ConsoleHeight = Get-ConsoleHeightSafe

if (-not (Test-ColorArtAvailable)) {
    Write-PlainFallback
    return
}

if ($script:Width -lt 34 -or $script:ConsoleHeight -lt 12) {
    Write-PlainFallback
    return
}

if ($script:Width -ge 88 -and $script:ConsoleHeight -ge 16) {
    $script:ScaleX = 2
    $script:ArtHeight = 11
}
else {
    $script:ScaleX = 1
    $script:ArtHeight = 9
}

$script:TimeRows = Build-TimeRows
$script:TimeWidth = $script:TimeRows[0].Length

if ($script:TimeWidth + 4 -gt $script:Width) {
    $script:ScaleX = 1
    $script:TimeRows = Build-TimeRows
    $script:TimeWidth = $script:TimeRows[0].Length
}

if ($script:TimeWidth + 4 -gt $script:Width) {
    Write-PlainFallback
    return
}

$script:TimeTop = [int][Math]::Floor(($script:ArtHeight - $script:TimeRows.Count) / 2)
$script:TimeLeft = [int][Math]::Floor(($script:Width - $script:TimeWidth) / 2)

Write-Header
Write-ArtStrip
