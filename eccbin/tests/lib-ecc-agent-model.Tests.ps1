#requires -Version 7.0

BeforeAll {
    Import-Module -Name (Join-Path $PSScriptRoot '../lib-ecc-std.psm1') -Force -Global
    $modulePath = Join-Path $PSScriptRoot '../lib-ecc-agent-model.psm1'
    Import-Module -Name $modulePath -Force
}

Describe 'ECC agent model launch plan' {
    It 'does not add model arguments for an absent or empty preference' {
        foreach ($preference in @(
            $null
            @{ modelName = ''; updated = '2026-12-01' }
        )) {
            $plan = Get-EccAgentModelLaunchPlan -Provider Copilot -Preference $preference

            $plan.IsConfigured | Should -BeFalse
            @($plan.Arguments).Count | Should -Be 0
        }
    }

    It 'normalizes a configured model and builds provider arguments' {
        $plan = Get-EccAgentModelLaunchPlan -Provider Codex -Preference @{
            modelName = ' example-model '
            updated = '2026-12-01'
        } -AsOf ([DateTimeOffset]'2026-12-01')

        $plan.IsConfigured | Should -BeTrue
        $plan.ModelName | Should -BeExactly 'example-model'
        $plan.NeedsReview | Should -BeFalse
        @($plan.Arguments) | Should -Be @('--model', 'example-model')
    }

    It 'requests review at the six-month boundary' {
        $plan = Get-EccAgentModelLaunchPlan -Provider Copilot -Preference @{
            modelName = 'example-model'
            updated = '2026-06-01'
        } -AsOf ([DateTimeOffset]'2026-12-01')

        $plan.NeedsReview | Should -BeTrue
        $plan.WarningMessage | Should -Match 'six months old'
        $plan.ReviewDate.ToString('yyyy-MM-dd') | Should -BeExactly '2026-12-01'
    }

    It 'warns without blocking for malformed or future review dates' {
        $malformed = Get-EccAgentModelLaunchPlan -Provider Copilot -Preference @{
            modelName = 'example-model'
            updated = 'not-a-date'
        } -AsOf ([DateTimeOffset]'2026-12-01')
        $future = Get-EccAgentModelLaunchPlan -Provider Codex -Preference @{
            modelName = 'example-model'
            updated = '2027-01-01'
        } -AsOf ([DateTimeOffset]'2026-12-01')

        $malformed.IsConfigured | Should -BeTrue
        $malformed.NeedsReview | Should -BeTrue
        $malformed.WarningMessage | Should -Match 'no valid yyyy-MM-dd'
        @($malformed.Arguments) | Should -Be @('--model', 'example-model')
        $future.NeedsReview | Should -BeTrue
        $future.WarningMessage | Should -Match 'future.*updated'
    }
}

Describe 'ECC provider model integration' {
    It 'keeps template provider model preferences empty by default' {
        $repositoryRoot = Get-EccParentPath $PSScriptRoot -Levels 2

        $launchers = @(
            'user/template-user-home/vibe-copilot-cli.ps1'
            'user/template-user-home/vibe-codex-cli.ps1'
            'user/template-user-home/vibe-antigravity-cli.ps1'
        )
        foreach ($launcher in $launchers) {
            $content = Get-Content -LiteralPath (Join-Path $repositoryRoot $launcher) -Raw

            $content | Should -Match "\`$PreferredAgentModel\s*=\s*@\{"
            $content | Should -Match "modelName\s*=\s*''"
            $content | Should -Match "updated\s*=\s*''"
            $content | Should -Match 'Get-EccAgentModelLaunchPlan'
            $content | Should -Match '\$modelPlan\.Arguments'
        }
    }
}
