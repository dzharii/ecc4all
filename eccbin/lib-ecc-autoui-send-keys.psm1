Set-StrictMode -Version Latest

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-std.psm1') -Force

function ConvertFrom-EccAutoUiWindowHandle {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $WindowHandle
    )

    $trimmed = $WindowHandle.Trim()
    if (Test-EccStringBlank $trimmed) {
        throw 'WindowHandle must be a non-empty decimal or 0x-prefixed hexadecimal value.'
    }

    $parsed = [uint64] 0
    $isHex = $trimmed -match '^0[xX](?<value>[0-9a-fA-F]+)$'
    $parsedOk = if ($isHex) {
        [uint64]::TryParse(
            $Matches.value,
            [Globalization.NumberStyles]::AllowHexSpecifier,
            [Globalization.CultureInfo]::InvariantCulture,
            [ref] $parsed
        )
    }
    else {
        [uint64]::TryParse(
            $trimmed,
            [Globalization.NumberStyles]::None,
            [Globalization.CultureInfo]::InvariantCulture,
            [ref] $parsed
        )
    }

    if (-not $parsedOk) {
        throw "WindowHandle '$WindowHandle' is not a valid decimal or 0x-prefixed hexadecimal value."
    }
    if ($parsed -eq 0) {
        throw 'WindowHandle must be greater than zero.'
    }

    $parsed
}

function ConvertTo-EccAutoUiX11KeyName {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Token
    )

    $specialMap = @{
        ENTER     = 'Return'
        RETURN    = 'Return'
        TAB       = 'Tab'
        ESC       = 'Escape'
        ESCAPE    = 'Escape'
        BACKSPACE = 'BackSpace'
        BS        = 'BackSpace'
        DELETE    = 'Delete'
        DEL       = 'Delete'
        UP        = 'Up'
        DOWN      = 'Down'
        LEFT      = 'Left'
        RIGHT     = 'Right'
        HOME      = 'Home'
        END       = 'End'
        PGUP      = 'Page_Up'
        PGDN      = 'Page_Down'
        SPACE     = 'space'
    }
    $upper = $Token.ToUpperInvariant()
    if ($specialMap.ContainsKey($upper)) {
        return $specialMap[$upper]
    }
    if ($upper -match '^F([1-9]|1[0-2])$') {
        return $upper
    }

    $characterMap = @{
        ' '  = 'space'
        '!'  = 'exclam'
        '"'  = 'quotedbl'
        '#'  = 'numbersign'
        '$'  = 'dollar'
        '%'  = 'percent'
        '&'  = 'ampersand'
        "'"  = 'apostrophe'
        '('  = 'parenleft'
        ')'  = 'parenright'
        '*'  = 'asterisk'
        '+'  = 'plus'
        ','  = 'comma'
        '-'  = 'minus'
        '.'  = 'period'
        '/'  = 'slash'
        ':'  = 'colon'
        ';'  = 'semicolon'
        '<'  = 'less'
        '='  = 'equal'
        '>'  = 'greater'
        '?'  = 'question'
        '@'  = 'at'
        '['  = 'bracketleft'
        '\'  = 'backslash'
        ']'  = 'bracketright'
        '^'  = 'asciicircum'
        '_'  = 'underscore'
        '`'  = 'grave'
        '{'  = 'braceleft'
        '|'  = 'bar'
        '}'  = 'braceright'
        '~'  = 'asciitilde'
    }
    if ($Token.Length -ne 1) {
        throw "Unsupported key token '{$Token}'."
    }
    if ($characterMap.ContainsKey($Token)) {
        return $characterMap[$Token]
    }
    if ($Token -match '[A-Z]') {
        return $Token.ToLowerInvariant()
    }

    $Token
}

function ConvertTo-EccAutoUiX11KeySpecs {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Expression
    )

    $specs = [Collections.Generic.List[string]]::new()
    $modifiers = [Collections.Generic.List[string]]::new()
    $index = 0

    while ($index -lt $Expression.Length) {
        $character = [string] $Expression[$index]
        if ($character -eq '^') {
            $modifiers.Add('ctrl')
            $index++
            continue
        }
        if ($character -eq '%') {
            $modifiers.Add('alt')
            $index++
            continue
        }
        if ($character -eq '+') {
            $modifiers.Add('shift')
            $index++
            continue
        }

        $keyName = if ($character -eq '~') {
            $index++
            'Return'
        }
        elseif ($character -eq '{') {
            $close = $Expression.IndexOf('}', $index + 1)
            if ($close -lt 0) {
                throw "Unclosed '{' in key expression: $Expression"
            }

            $token = $Expression.Substring($index + 1, $close - $index - 1)
            if (Test-EccStringBlank $token) {
                throw "Empty '{}' is not a valid key token."
            }
            $index = $close + 1
            ConvertTo-EccAutoUiX11KeyName -Token $token
        }
        else {
            $index++
            ConvertTo-EccAutoUiX11KeyName -Token $character
        }

        if ($modifiers.Count -gt 0) {
            $specs.Add((@($modifiers) + $keyName) -join '+')
            $modifiers.Clear()
        }
        else {
            $specs.Add($keyName)
        }
    }

    if ($modifiers.Count -gt 0) {
        throw "Key expression '$Expression' ends with a modifier that has no key."
    }

    $specs
}

function ConvertTo-EccAutoUiWindowsEscapedText {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Text
    )

    [regex]::Replace($Text, '([\{\}\+\^\%~\(\)\[\]])', '{$1}')
}

function ConvertTo-EccAutoUiLiteralActions {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Text
    )

    $normalized = $Text.Replace("`r`n", "`n").Replace("`r", "`n")
    $buffer = [Text.StringBuilder]::new()
    for ($index = 0; $index -lt $normalized.Length; $index++) {
        $character = $normalized[$index]
        if ($character -notin @("`n", "`t")) {
            [void] $buffer.Append($character)
            continue
        }

        if ($buffer.Length -gt 0) {
            [pscustomobject]@{
                Kind = 'Text'
                Text = $buffer.ToString()
            }
            [void] $buffer.Clear()
        }
        [pscustomobject]@{
            Kind = if ($character -eq "`n") { 'Enter' } else { 'Tab' }
            Text = $null
        }
    }
    if ($buffer.Length -gt 0) {
        [pscustomobject]@{
            Kind = 'Text'
            Text = $buffer.ToString()
        }
    }
}

function ConvertTo-EccAutoUiWindowsLiteralKeys {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [AllowEmptyString()]
        [string] $Text
    )

    foreach ($action in @(ConvertTo-EccAutoUiLiteralActions -Text $Text)) {
        if ($action.Kind -eq 'Enter') {
            '{ENTER}'
            continue
        }
        if ($action.Kind -eq 'Tab') {
            '{TAB}'
            continue
        }

        foreach ($character in $action.Text.ToCharArray()) {
            ConvertTo-EccAutoUiWindowsEscapedText -Text ([string] $character)
        }
    }
}

function Get-EccAutoUiLinuxBackend {
    [CmdletBinding()]
    param(
        [AllowNull()]
        [AllowEmptyString()]
        [string] $XdgSessionType = $env:XDG_SESSION_TYPE,

        [AllowNull()]
        [AllowEmptyString()]
        [string] $WaylandDisplay = $env:WAYLAND_DISPLAY,

        [switch] $WindowTargetSpecified,

        [switch] $ProcessTargetSpecified,

        [string[]] $AvailableCommands
    )

    $isWayland = (
        $XdgSessionType -ieq 'wayland' -or
        -not [string]::IsNullOrEmpty($WaylandDisplay)
    )
    $commands = if ($PSBoundParameters.ContainsKey('AvailableCommands')) {
        @($AvailableCommands)
    }
    else {
        @('xdotool', 'wtype', 'dotool', 'ydotool') |
            Where-Object { $null -ne (Get-Command $_ -ErrorAction SilentlyContinue) }
    }

    if (-not $isWayland) {
        if ($commands -cnotcontains 'xdotool') {
            throw 'Linux X11 requires xdotool. Install it before using ecc-util-autoui-send-keys.'
        }
        return 'x11-xdotool'
    }

    if ($WindowTargetSpecified -or $ProcessTargetSpecified) {
        throw 'Window targeting with -WindowHandle or -ProcessId is not supported on Wayland.'
    }
    foreach ($command in @('wtype', 'dotool', 'ydotool')) {
        if ($commands -ccontains $command) {
            return "wayland-$command"
        }
    }

    throw 'Wayland key injection requires wtype, dotool, or ydotool on PATH.'
}

function ConvertTo-EccAutoUiWtypeKeyArguments {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]] $KeySpec
    )

    $arguments = [Collections.Generic.List[string]]::new()
    foreach ($spec in $KeySpec) {
        $parts = @($spec -split '\+')
        if ($parts.Count -eq 0 -or (Test-EccStringBlank $parts[-1])) {
            throw "Invalid key specification '$spec'."
        }

        $modifiers = if ($parts.Count -gt 1) {
            @($parts[0..($parts.Count - 2)])
        }
        else {
            @()
        }
        if ($modifiers.Count -gt 0) {
            foreach ($modifier in $modifiers) {
                $arguments.Add('-M')
                $arguments.Add($modifier)
            }
        }
        $arguments.Add('-k')
        $arguments.Add($parts[-1])
        for ($index = $modifiers.Count - 1; $index -ge 0; $index--) {
            $arguments.Add('-m')
            $arguments.Add($modifiers[$index])
        }
    }

    $arguments
}

function ConvertTo-EccAutoUiYdotoolKeyArguments {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]] $KeySpec
    )

    $keyCodes = @{
        esc        = 1
        '1'        = 2
        '2'        = 3
        '3'        = 4
        '4'        = 5
        '5'        = 6
        '6'        = 7
        '7'        = 8
        '8'        = 9
        '9'        = 10
        '0'        = 11
        minus      = 12
        equal      = 13
        backspace  = 14
        tab        = 15
        q          = 16
        w          = 17
        e          = 18
        r          = 19
        t          = 20
        y          = 21
        u          = 22
        i          = 23
        o          = 24
        p          = 25
        bracketleft = 26
        bracketright = 27
        return     = 28
        ctrl       = 29
        a          = 30
        s          = 31
        d          = 32
        f          = 33
        g          = 34
        h          = 35
        j          = 36
        k          = 37
        l          = 38
        semicolon  = 39
        apostrophe = 40
        grave      = 41
        shift      = 42
        backslash  = 43
        z          = 44
        x          = 45
        c          = 46
        v          = 47
        b          = 48
        n          = 49
        m          = 50
        comma      = 51
        period     = 52
        slash      = 53
        alt        = 56
        space      = 57
        f1         = 59
        f2         = 60
        f3         = 61
        f4         = 62
        f5         = 63
        f6         = 64
        f7         = 65
        f8         = 66
        f9         = 67
        f10        = 68
        f11        = 87
        f12        = 88
        home       = 102
        up         = 103
        page_up    = 104
        left       = 105
        right      = 106
        end        = 107
        down       = 108
        page_down  = 109
        delete     = 111
    }
    $arguments = [Collections.Generic.List[string]]::new()
    foreach ($spec in $KeySpec) {
        $parts = @($spec -split '\+')
        $modifierCodes = [Collections.Generic.List[int]]::new()
        $modifiers = if ($parts.Count -gt 1) {
            @($parts[0..($parts.Count - 2)])
        }
        else {
            @()
        }
        foreach ($modifier in $modifiers) {
            if (-not $keyCodes.ContainsKey($modifier)) {
                throw "ydotool does not have a supported modifier mapping for '$modifier'."
            }
            $modifierCodes.Add([int] $keyCodes[$modifier])
        }

        $keyName = $parts[-1].ToLowerInvariant()
        if (-not $keyCodes.ContainsKey($keyName)) {
            throw "ydotool does not have a supported key mapping for '$keyName'."
        }

        foreach ($modifierCode in $modifierCodes) {
            $arguments.Add("${modifierCode}:1")
        }
        $keyCode = [int] $keyCodes[$keyName]
        $arguments.Add("${keyCode}:1")
        $arguments.Add("${keyCode}:0")
        for ($index = $modifierCodes.Count - 1; $index -ge 0; $index--) {
            $arguments.Add("$($modifierCodes[$index]):0")
        }
    }

    $arguments
}

Export-ModuleMember -Function @(
    'ConvertFrom-EccAutoUiWindowHandle',
    'ConvertTo-EccAutoUiX11KeySpecs',
    'ConvertTo-EccAutoUiWindowsEscapedText',
    'ConvertTo-EccAutoUiLiteralActions',
    'ConvertTo-EccAutoUiWindowsLiteralKeys',
    'Get-EccAutoUiLinuxBackend',
    'ConvertTo-EccAutoUiWtypeKeyArguments',
    'ConvertTo-EccAutoUiYdotoolKeyArguments'
)
