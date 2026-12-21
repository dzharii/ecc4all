#requires -Version 7.0

Set-StrictMode -Version Latest

function Get-EccObjectPropertyValue {
    param(
        [AllowNull()]
        [object] $InputObject,

        [Parameter(Mandatory)]
        [string] $Name
    )

    if ($null -eq $InputObject) {
        return $null
    }

    if ($InputObject -is [Collections.IDictionary]) {
        foreach ($key in $InputObject.Keys) {
            if ($key -ieq $Name) {
                return $InputObject[$key]
            }
        }

        return $null
    }

    $property = $InputObject.PSObject.Properties |
        Where-Object Name -ieq $Name |
        Select-Object -First 1

    if ($null -eq $property) {
        return $null
    }

    return $property.Value
}

# Turn the user's model choice into launch arguments and record when the choice should be reviewed.
function Get-EccAgentModelLaunchPlan {
    param(
        [Parameter(Mandatory)]
        [ValidateSet('Copilot', 'Codex', 'Antigravity')]
        [string] $Provider,

        [AllowNull()]
        [object] $Preference,

        [DateTimeOffset] $AsOf = [DateTimeOffset]::Now
    )

    $modelName = [string](Get-EccObjectPropertyValue -InputObject $Preference -Name 'modelName')
    if ([string]::IsNullOrWhiteSpace($modelName)) {
        return @{
            IsConfigured = $false
            ModelName = $null
            Updated = $null
            ReviewDate = $null
            NeedsReview = $false
            WarningMessage = $null
            Arguments = @()
        }
    }

    $modelName = $modelName.Trim()
    $updatedText = [string](Get-EccObjectPropertyValue -InputObject $Preference -Name 'updated')
    $updated = [DateTimeOffset]::MinValue
    # The updated value records when the model choice was reviewed, using yyyy-MM-dd for the same result on every machine.
    $updatedIsValid = -not [string]::IsNullOrWhiteSpace($updatedText) -and
        [DateTimeOffset]::TryParseExact(
            $updatedText.Trim(),
            'yyyy-MM-dd',
            [Globalization.CultureInfo]::InvariantCulture,
            [Globalization.DateTimeStyles]::AssumeLocal,
            [ref]$updated
        )

    $reviewDate = $null
    $warningMessage = $null
    $needsReview = $false

    # Keep using the selected model and show a warning when its review date is old or invalid.
    if (-not $updatedIsValid) {
        $needsReview = $true
        $warningMessage = "Preferred $Provider model '$modelName' has no valid yyyy-MM-dd 'updated' value. Review the model and set PreferredAgentModel.updated."
    }
    elseif ($updated.Date -gt $AsOf.Date) {
        $needsReview = $true
        $warningMessage = "Preferred $Provider model '$modelName' has a future 'updated' date ($($updated.ToString('yyyy-MM-dd'))). Review PreferredAgentModel.updated."
    }
    else {
        $reviewDate = $updated.AddMonths(6)
        if ($AsOf.Date -ge $reviewDate.Date) {
            $needsReview = $true
            $warningMessage = "Preferred $Provider model '$modelName' was last reviewed on $($updated.ToString('yyyy-MM-dd')) and is six months old. Review the model and update PreferredAgentModel.updated."
        }
    }

    return @{
        IsConfigured = $true
        ModelName = $modelName
        Updated = if ($updatedIsValid) { $updated } else { $null }
        ReviewDate = $reviewDate
        NeedsReview = $needsReview
        WarningMessage = $warningMessage
        Arguments = @('--model', $modelName)
    }
}

Export-ModuleMember -Function @(
    'Get-EccAgentModelLaunchPlan'
)
