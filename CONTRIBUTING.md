# Contributing to ecc

Read [AGENTS.md](AGENTS.md) before changing the project. Keep platform-independent
behavior in PowerShell. Use thin `.cmd` and extensionless Bash launchers for
commands on PATH. Keep simple platform-specific operations in separate
PowerShell scripts and share common logic through existing modules in
`eccbin/`. Update the relevant documentation and add focused regression tests.

Use disposable checkouts and test profiles. Keep personal workspaces,
credentials, private feeds, remote browser state, and customer data out of
commits and test fixtures. Keep optional integrations out of core startup.
When adding an MCP under `mcp/<name>/`, include its install, launch, and
verification instructions with any third-party attribution.

Run the suite from the repository root in PowerShell 7.

```powershell
Install-Module Pester -RequiredVersion 5.7.1 -Scope CurrentUser -Force
Invoke-Pester -Path ./eccbin/tests -Output Detailed
```

For automation, the CI workflow enables `Run.Exit` without enabling XML
reports. Pester's `-CI` switch enables both.

Run platform-specific cases on Windows and Linux. See the
[Playwright MCP guide](mcp/playwright/README.md) for its separate verification.

## Public release

The source snapshot supplied for this rebrand has no approved project license.
Before publishing, the release owner must confirm the rights and upstream
provenance of the source, obtain the applicable Microsoft open-source release
approval, select and include the approved license and copyright terms, and
review third-party notices, trademark, and security/privacy. Verify the
published files contain only approved source and that both CI jobs pass.
Commit, push, tag, and publication require explicit authorization.
