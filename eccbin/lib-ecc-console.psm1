Set-StrictMode -Version Latest

function Write-EccBlankLine {
    [CmdletBinding()]
    param()

    Write-Host ''
}

function Write-EccLine {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Message,

        [ValidateSet('Info', 'Success', 'Warning', 'Error', 'Step', 'Muted', 'Header', 'Action')]
        [string] $Kind = 'Info'
    )

    $prefix = switch ($Kind) {
        'Info'    { '[info] ' }
        'Success' { '[ ok ] ' }
        'Warning' { '[warn] ' }
        'Error'   { '[fail] ' }
        'Step'    { '[step] ' }
        'Muted'   { '       ' }
        'Header'  { '' }
        'Action'  { '[ action ] ' }
    }

    $color = switch ($Kind) {
        'Info'    { 'Gray' }
        'Success' { 'Green' }
        'Warning' { 'Yellow' }
        'Error'   { 'Red' }
        'Step'    { 'Cyan' }
        'Muted'   { 'DarkGray' }
        'Header'  { 'Cyan' }
        'Action'  { 'Yellow' }
    }

    Write-Host ($prefix + $Message) -ForegroundColor $color
}

function Write-EccHeader {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string] $Title
    )

    Write-EccBlankLine
    Write-EccLine -Kind Header -Message $Title
    Write-EccLine -Kind Muted -Message ('=' * $Title.Length)
}

function Write-EccStep {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [int] $Number,

        [Parameter(Mandatory)]
        [string] $Message
    )

    Write-EccLine -Kind Step -Message ("{0}. {1}" -f $Number, $Message)
}

Export-ModuleMember -Function @(
    'Write-EccBlankLine',
    'Write-EccLine',
    'Write-EccHeader',
    'Write-EccStep'
)