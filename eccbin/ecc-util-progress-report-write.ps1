#!/usr/bin/env pwsh
#requires -Version 7.0

<#
.SYNOPSIS
Appends one structured recovery report to an ECC journal.

.DESCRIPTION
Writes a concise, append-only progress report containing the request, completed
work, and enough recovery context for another agent or developer to continue.
Existing reports are never rewritten. A repeated EntryId is treated as an
idempotent retry.

At mandatory interactive prompts, enter `!?` to display the parameter's concise
help message. Use -RootPath for an explicitly selected journal root or
-SandboxRootPath for a disposable development or test journal. If neither is
provided, the journal module resolves the configured ECC_JOURNAL_ROOT.

.PARAMETER Title
Short outcome-oriented summary that is useful when searching journal entries.

.PARAMETER Request
Original problem or request, written so a future reader can recover the intent.

.PARAMETER WorkPerformed
Factual completed work, outputs, and verification rather than process narration.

.PARAMETER Identifier
Exact recovery identifiers such as a repository, issue or build ID, file path,
artifact name, GUID, or strongly desired optional session pointers
(`session-log:<absolute-path>` and non-generic `session-name:<name>`). May be
supplied more than once.

.PARAMETER Decision
Durable choice and its rationale. Omit routine implementation mechanics.

.PARAMETER FailedApproaches
Notable non-obvious attempt that did not work, stating what was tried and the
observed result. A plain one-line summary is sufficient. Status tags and
Reconsider-If text are optional. May be supplied more than once.

.PARAMETER LimitationsAndRisks
Unresolved caveat, constraint, or risk that matters when work resumes.

.PARAMETER RecoveryNextStep
Exact next action for unfinished work. Omit when no action remains.

.PARAMETER ReferenceResource
Materially useful HTTP or HTTPS source. Each item must provide one-line Title
and Description strings plus an absolute Url, as PSCustomObject or IDictionary.

.PARAMETER EntryId
GUID used for idempotent retry detection. Normally generate one GUID and reuse
it only when retrying the same append.

.PARAMETER RootPath
Explicit journal root to use. The path is resolved and normalized by the
journal module before writing.

.PARAMETER SandboxRootPath
Disposable journal root for development and tests. Never point this at a real
user, cloud-synced, or production journal.

.PARAMETER LockTimeoutSeconds
Maximum seconds to wait for the same-shard journal mutex. Defaults to 5 and
must be between 1 and 300.

.EXAMPLE
$report = @{
    Title = 'Added deterministic recall'
    Request = 'Make matching reports easier to recover.'
    WorkPerformed = 'Added identifier-first scoring and verified 39 focused tests.'
}
.\ecc-util-progress-report-write.ps1 @report

.EXAMPLE
$report = @{
    Title = 'Investigated duplicate delivery'
    Request = 'Find why one ticket sends duplicate emails.'
    WorkPerformed = 'Reproduced delivery and traced the backend request path.'
    FailedApproaches = 'Sent one direct POST; two emails still arrived 11 seconds apart.'
    RecoveryNextStep = 'Inspect queue consumer retry handling.'
}
.\ecc-util-progress-report-write.ps1 @report
#>
param(
    [Parameter(
        Mandatory,
        HelpMessage = 'Short outcome-oriented summary that is useful when searching journal entries.'
    )]
    [string] $Title,

    [Parameter(
        Mandatory,
        HelpMessage = 'Original problem or request, with enough context to recover its intent.'
    )]
    [string] $Request,

    [Parameter(
        Mandatory,
        HelpMessage = 'Factual completed work, outputs, and verification; omit process narration.'
    )]
    [string] $WorkPerformed,

    [Alias('Identifiers')]
    [Parameter(
        HelpMessage = 'Exact recovery identifier (repo, issue, path, GUID, or optional session-log:<path> / session-name:<name>).'
    )]
    [string[]] $Identifier,

    [Alias('Decisions')]
    [Parameter(
        HelpMessage = 'Durable choice and rationale; omit routine implementation mechanics.'
    )]
    [string[]] $Decision,

    [Parameter(
        HelpMessage = 'Notable dead end: state what was tried and what actually happened.'
    )]
    [string[]] $FailedApproaches,

    [Parameter(
        HelpMessage = 'Unresolved caveat, constraint, or risk that matters when work resumes.'
    )]
    [string] $LimitationsAndRisks,

    [Parameter(
        HelpMessage = 'Exact next action for unfinished work; omit when nothing remains.'
    )]
    [string] $RecoveryNextStep,

    # Array items may be PSCustomObject or IDictionary values. Each item requires
    # one-line Title and Description strings plus an absolute HTTP/HTTPS Url.
    # Expected shape:
    # @(
    #     [pscustomobject]@{
    #         Title       = 'Useful title'
    #         Url         = 'https://example.com'
    #         Description = 'How this resource contributed.'
    #     }
    # )
    [Alias('ReferenceResources')]
    [Parameter(
        HelpMessage = 'Useful HTTP/HTTPS source with one-line Title, Url, and Description fields.'
    )]
    [object[]] $ReferenceResource,

    [Parameter(
        HelpMessage = 'Idempotency GUID; reuse only when retrying this same append.'
    )]
    [Guid] $EntryId = [Guid]::Empty,

    [Parameter(
        HelpMessage = 'Explicit journal root; omit to resolve the configured ECC_JOURNAL_ROOT.'
    )]
    [string] $RootPath,

    [Parameter(
        HelpMessage = 'Disposable development/test journal root; never use a real user journal.'
    )]
    [string] $SandboxRootPath,

    [Parameter(
        HelpMessage = 'Maximum same-shard mutex wait in seconds, from 1 to 300.'
    )]
    [ValidateRange(1, 300)]
    [int] $LockTimeoutSeconds = 5
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

Import-Module (Join-Path $PSScriptRoot 'lib-ecc-progress-reports.psm1') -Force

$arguments = @{
    Title = $Title
    Request = $Request
    WorkPerformed = $WorkPerformed
    Identifiers = $Identifier
    Decisions = $Decision
    FailedApproaches = $FailedApproaches
    LimitationsAndRisks = $LimitationsAndRisks
    RecoveryNextStep = $RecoveryNextStep
    ReferenceResources = $ReferenceResource
    EntryId = $EntryId
    RootPath = $RootPath
    SandboxRootPath = $SandboxRootPath
    LockTimeoutSeconds = $LockTimeoutSeconds
}
$result = Add-EccProgressReportEntry @arguments

if (-not $result.Succeeded) {
    Write-Warning "Progress report was not written. Path: '$($result.Path)'. $($result.Warning)"
}

$result
