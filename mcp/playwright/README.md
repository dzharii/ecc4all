# Playwright MCP

This optional ECC integration runs Microsoft's public
[`@playwright/mcp`](https://github.com/microsoft/playwright-mcp) through a
pinned, offline-at-runtime stdio launcher. The upstream package is
Apache-2.0 licensed. Playwright is not an ECC core dependency.

## Installation

Install PowerShell 7 and either Node.js 20 or later (with npm) or Bun 1.4.0 or later.
On Linux, run:

```bash
./mcp/playwright/install -Browser chromium -Headless
```

The exact package version remains pinned at `0.0.78`; installation checks
package metadata and installed package identity metadata for the official
Microsoft package. Runtime startup resolves no package from the network. To use
an organizational package proxy, configure `ecc.javascript.npm.registry` in
`ecc.user.settings.ps1` or set the standard `npm_config_registry` environment
variable (consumed natively by both `npm` and `bun`).

On Windows the browser default is `msedge`, with optional winget installation.
On Linux the default is `chromium`. `-Browser firefox` prepares Playwright's
patched Firefox build. Ordinary system Firefox is not interchangeable with
that build. `-ExecutablePath` selects a verified existing executable instead.

## ECC configuration

Browser selection and lifecycle policy are sparse per-user overrides in
`ecc.user.settings.ps1`. Effective configuration is resolved in this order:
repository definitions, the user's sparse overrides, platform-derived browser
selection, and launch-time session identity. To inspect the executable catalog,
run `Get-EccSettingCatalog` after importing `eccbin/lib-ecc-settings.psm1`.

| Setting | Default | Meaning and interaction |
| --- | --- | --- |
| `ecc.mcp.playwright.enabled` | `$false` | Opts ECC-launched Copilot, Codex, and Antigravity sessions into the integration. |
| `ecc.mcp.playwright.browser.default` | `auto` | Overrides both platform selectors; `auto` selects `browser.windows` or `browser.linux`. |
| `ecc.mcp.playwright.browser.windows` | `msedge` | Browser used on Windows when `browser.default` is `auto`. |
| `ecc.mcp.playwright.browser.linux` | `chromium` | Browser used on Linux when `browser.default` is `auto`. |
| `ecc.mcp.playwright.profile.mode` | `isolated` | `isolated` uses disposable state and is the repository default. `persistent` is still isolated from the everyday browser but persists in one dedicated automation profile. `existing-user` is accepted as intent and fails closed. |
| `ecc.mcp.playwright.profile.directory` | `auto` | Applies to `persistent`; `auto` creates `<runtime.root>/profiles/<browser>/default`. |
| `ecc.mcp.playwright.headless` | `$false` | `false` opens a visible browser. `true` adds Playwright's `--headless` argument. |
| `ecc.mcp.playwright.private.enabled` | `$true` | Registers an additional isolated, headed `ecc-playwright-private` route when the integration is enabled. Uses the normal browser engine and shared pool, never the normal persistent profile. |
| `ecc.mcp.playwright.pool.max-instances` | `5` | Caps concurrently leased browser/MCP allocations across participating ECC sessions. |
| `ecc.mcp.playwright.pool.heartbeat-interval-seconds` | `15` | Refreshes lease liveness; must be less than `suspect-after-seconds`. |
| `ecc.mcp.playwright.pool.suspect-after-seconds` | `60` | Marks an old heartbeat suspect without taking it; must be less than `abandonment-check-after-seconds`. |
| `ecc.mcp.playwright.pool.abandonment-check-after-seconds` | `120` | Earliest point at which stronger owner/resource evidence may permit reconciliation. |
| `ecc.mcp.playwright.pool.cleanup-interval-seconds` | `30` | Interval for supervision-time reconciliation while a lease exists. |
| `ecc.mcp.playwright.pool.shutdown-timeout-seconds` | `15` | Grace period before exact verified resources receive targeted forced termination. |
| `ecc.mcp.playwright.pool.idle-timeout-seconds` | `3600` | Reclaims an allocation after one hour without a completed browser call, but never while an operation is in flight. |
| `ecc.mcp.playwright.pool.acquire-timeout-seconds` | `60` | Maximum wait for the short pool-state lock; exhausted capacity returns a retryable busy result immediately after reconciliation. |
| `ecc.mcp.playwright.runtime.root` | `auto` | Shared per-user local state root, resolved from OS-local application state; profile `auto` derives from it. |
| `ecc.javascript.runtime` | `auto` | Preferred JavaScript runtime (`auto`, `node`, `bun`). `auto` uses Node.js 20+ when runnable and falls back to Bun 1.4+ (for example when Node.js is disabled on a managed Windows workstation). Exported to ECC sessions and coding agents as `ECC_JAVASCRIPT_RUNTIME`. |
| `ecc.javascript.npm.registry` | `''` | Optional default npm registry URL (for example a corporate proxy). When set and `npm_config_registry` is unset, ECC exports `npm_config_registry` at startup for both `npm` and `bun`. |

All 17 keys are validated by type, allowed values where applicable, minimum
numeric value, and the heartbeat/suspect/abandonment ordering. The dotted prefix
`ecc.mcp.playwright` isolates the MCP integration from existing
`ecc.startup` settings and future non-MCP Playwright tooling. The lower
categories `browser`, `profile`, `pool`, and `runtime` keep future keys from
colliding with unrelated ECC behavior.

For example, `browser.default = firefox`, `headless = false`, and
`profile.mode = persistent` enable a supported dedicated automation profile.
That profile persists authentication only after signing in through the
Playwright browser; it never copies ordinary Firefox state.

`ECC_MCP_PLAYWRIGHT_*` and `ECC_AGENT_*` environment variables are internal
launch-transport identifiers, not a second user settings file. Customize
behavior through the `ecc.mcp.playwright.*` keys in `ecc.user.settings.ps1`.

#### Copyable configurations

Default automatic browser with disposable state:

```powershell
@{
    'ecc.mcp.playwright.enabled' = $true
    'ecc.mcp.playwright.browser.default' = 'auto'
    'ecc.mcp.playwright.profile.mode' = 'isolated'
    'ecc.mcp.playwright.headless' = $false
}
```

Visible dedicated Firefox with retained authentication:

```powershell
@{
    'ecc.mcp.playwright.enabled' = $true
    'ecc.mcp.playwright.browser.default' = 'firefox'
    'ecc.mcp.playwright.profile.mode' = 'persistent'
    'ecc.mcp.playwright.profile.directory' = 'auto'
    'ecc.mcp.playwright.headless' = $false
}
```

This profile is owned by Playwright automation and is not the user's ordinary
Firefox profile.

Headless disposable Chromium:

```powershell
@{
    'ecc.mcp.playwright.enabled' = $true
    'ecc.mcp.playwright.browser.default' = 'chromium'
    'ecc.mcp.playwright.profile.mode' = 'isolated'
    'ecc.mcp.playwright.headless' = $true
}
```

Platform-specific browser choices:

```powershell
@{
    'ecc.mcp.playwright.browser.default' = 'auto'
    'ecc.mcp.playwright.browser.windows' = 'msedge'
    'ecc.mcp.playwright.browser.linux' = 'firefox'
}
```

Restricted capacity with standard lifecycle timing:

```powershell
@{
    'ecc.mcp.playwright.pool.max-instances' = 2
    'ecc.mcp.playwright.pool.heartbeat-interval-seconds' = 15
    'ecc.mcp.playwright.pool.suspect-after-seconds' = 60
    'ecc.mcp.playwright.pool.abandonment-check-after-seconds' = 120
}
```

Pool capacity and persistent-profile availability are separate limits. Five
slots do not permit five instances to open the same persistent profile at once.
A stale heartbeat marks a lease suspect; inactivity alone never authorizes
takeover.

The `existing-user` profile mode is accepted as explicit configuration intent
but is refused at launch. Playwright's supported Firefox implementation uses a
patched browser build and cannot safely attach to an ordinary user's everyday
Firefox profile. ECC does not copy authentication databases, cookies, tokens,
credentials, or live profiles as a workaround. Use `persistent` when a
dedicated authenticated Playwright profile is desired.

## Provider integration

ECC provider launchers wire `ecc-playwright` without modifying global provider
MCP configuration:

- Copilot receives a session-scoped `--additional-mcp-config`.
- Codex receives launch-time `-c mcp_servers.ecc_playwright...` overrides.
  Codex filters the environment of stdio servers. ECC uses `env_vars` to pass
  managed launch settings, browser storage paths and Linux display variables.
  The private server sets its own session ID, route, profile mode, empty profile
  directory and headed mode through `env`. It excludes those keys from
  `env_vars`. Relaunch Codex through ECC to pick up launcher changes.
- Antigravity (`agy`) receives a workspace-scoped, gitignored plugin generated on
  launch under `user/<user>/.agents/plugins/ecc-playwright/` (`plugin.json` and
  `mcp_config.json`).

Unrelated global Copilot, Codex, and Antigravity (`~/.gemini/config/mcp_config.json`)
MCP configuration is preserved. A stable ECC session identifier and provider
name are passed to the stdio supervisor. The MCP server initializes without
opening a browser.

### Antigravity (`agy`) nuances

Antigravity does not accept per-invocation MCP CLI flags like Copilot or Codex,
so ECC uses Antigravity's automatic workspace plugin discovery inside the
generated `.agents/` projection:

- **No global pollution:** Global `~/.gemini/config/mcp_config.json` is never
  touched; Playwright MCP remains scoped to ECC workspaces.
- **Embedded server `env` block:** Because `agy` connects to a shared local CLI
  server by default, MCP server subprocesses are spawned by that server rather
  than directly by `vibe-antigravity-cli.ps1` and do not inherit launcher shell
  environment variables. ECC therefore embeds all `ECC_MCP_PLAYWRIGHT_*` and
  `ECC_AGENT_*` variables directly inside each server's `"env"` map in
  `mcp_config.json`.
- **Automatic cleanup on disable:** When `ecc.mcp.playwright.enabled` is
  `$false` or a profile configuration is refused, `Initialize-PlaywrightMcpEccLaunch`
  removes `.agents/plugins/ecc-playwright/` so stale `mcp_config.json` files
  never keep Playwright MCP active across launches.
- **Shared CLI server reload:** If a shared `agy` server was already running
  before the plugin was first generated or updated, run `agy server restart`
  (or check `agy plugin list` / `agy mcp list`) if the tools do not appear
  immediately on relaunch.

The recorded owner PID is intentionally the `vibe-*-cli.ps1` launcher PID.
The launcher waits synchronously for the provider command, so its lifetime
matches the agent session; it exits when the agent exits. Beneath that owner,
the stdio Node.js supervisor launches the Playwright MCP Node.js child, which
launches the verified browser descendants. Standalone `Start-PlaywrightMcp`
uses its own PowerShell PID as the owner for the same synchronous-lifetime
reason.

### Private and ephemeral browser route

When `ecc.mcp.playwright.private.enabled` is true (the default), ECC also registers
`ecc-playwright-private` for Copilot and Antigravity, or `ecc_playwright_private`
for Codex. Both
servers use the same pinned local wrapper and browser installation. The private
server receives its own session identity and process-local overrides that force
`--isolated`, a headed browser, and no persistent profile or restored authentication.
The normal route's configured mode and visibility are unchanged.

For normal persistent work with a private route available on demand:

```powershell
@{
    'ecc.mcp.playwright.enabled' = $true
    'ecc.mcp.playwright.profile.mode' = 'persistent'
    'ecc.mcp.playwright.private.enabled' = $true
}
```

Changes take effect on the next ECC provider launch. Set `private.enabled` to
`$false` to expose only the normal route. Disabling the integration disables both.
The repository default for the normal profile remains `isolated`; a user can
retain a `persistent` override without losing private-browser support.

Private requests select the private server's tools rather than reconfiguring the
normal server. Tabs and sign-ins survive while that private context remains open,
including across tasks, but no reusable browser profile is retained after close.
An isolated profile is not a guarantee that explicit downloads or diagnostic
artifacts never reach disk. No persistent authentication state is copied.

The pool is a shared capacity limit, not a set of prestarted browsers or reserved
private slots. Both routes acquire lazily and count against `pool.max-instances`.
Distinct route identities prevent cross-route reuse; a conflicting mode, profile,
or process identity is refused rather than attached to an existing lease.
Closing the private route does not close or release the normal route.

From the agent's parent shell, inspect the private allocation without opening one:

```powershell
./mcp/playwright/Manage-PlaywrightMcp.ps1 -Action status -Route private
```

`-Route private` resolves the launch's private session identity and fails closed
if the route was not registered. It also applies to `health` and explicit recovery
operations. Without it, the parent shell's default session identity normally
refers to the normal browser. Compare only the selected `ownAllocation` and its
lease/generation; pool availability alone does not prove browser responsiveness.

## Reusing installed Playwright resources

Run the discovery operation without starting MCP:

```powershell
./mcp/playwright/Manage-PlaywrightMcp.ps1 -Action resources
```

It returns package entries, exact versions, module entry paths, browser
executable paths, cache roots, and three independent reuse decisions:
`programmaticAutomation`, `browserBinaries`, and `automatedTesting`. The
pinned MCP installation currently supplies `playwright` and
`playwright-core`; that does not imply that `@playwright/test` is present.

For standalone automation, require the resolved `playwright` module entry
directly. For testing, use `@playwright/test` only when the project requires it
and discovery reports it available. Project manifests, lockfiles, browser
revisions, and test conventions always take precedence over ECC-managed
resources. Do not modify a project dependency graph merely to point it at
ECC's package copy.

## Lazy allocation and cleanup

A transparent Node.js supervisor forwards MCP protocol traffic unchanged and
observes browser tool calls. The first browser operation acquires one exclusive
lease. Repeated browser calls in the same ECC agent session reuse the same
healthy browser instance and allocation rather than opening a browser for each
navigation or interaction. A completed browser workflow releases it with
`browser_close`; a later workflow in the same agent session can acquire again.
Pool records contain only process identity, ownership, timing, profile mode,
and allocation metadata. They do not contain page content or credentials.

Headed sessions pass the local `assets/ecc-splash-init-page.js` hook and a
runtime-generated context init script to Playwright MCP. The init page renders
the self-contained `assets/ecc-splash.html` badge immediately; the generated
script renders it again for later `about:blank` or browser-new-tab documents in
the same instance, including explicit blank-tab navigation. Both routes use
slot, provider, browser, profile, PID, and ready status from the live lease.
They do nothing on navigation to a real URL and are not installed for headless
runs. The template uses no external assets or network requests and follows the
browser color scheme.

Transactions hold an exclusive cross-process file handle that the operating
system releases automatically if a locking process exits. Allocation is capped by
`ecc.mcp.playwright.pool.max-instances` and the same persistent profile cannot be
leased twice. Heartbeats are independent of LLM reasoning. Stale heartbeat
alone marks a lease suspect. When no operation is in flight, idle reclamation
uses `lastToolCallCompletedUtc` (or `acquiredUtc` before the first completed
call), independent of the refreshing heartbeat. It closes only verified
descendants captured from the recorded MCP process, removes the lease, and
leaves the supervisor available to acquire a fresh generation on the next
browser call. Reclamation for a dead owner or failed managed server also closes
the verified MCP and supervisor identities. Lease generation checks prevent an
old operation from releasing a replacement allocation.

`browser_close`, MCP disconnection, normal agent exit, and targeted crash
reconciliation release owned resources only after the recorded browser
descendants are no longer alive. If verified cleanup fails, the allocation is
moved out of the active records into the quarantine directory, so it cannot
permanently block a profile lease. Cleanup verifies both PID and a
platform-stable process-start identity. Descendant shutdown additionally
rejects command lines that identify a conflicting user profile. It never
terminates browsers, Node.js, or Playwright processes by executable name and
never removes external profile locks.

## Diagnostics

`Manage-PlaywrightMcp.ps1` provides machine-readable JSON for `status`,
`health`, `acquire`, `release`, `recover`, and `reconcile`. The supervisor uses
the same interface automatically; agents should not edit pool files. `health`
validates package ownership and the tracked owner/supervisor/MCP process
identities; a protocol-level probe remains the separate health-only smoke test.
`recover` reports `ready-for-reacquire`, `unchanged-healthy`, or `degraded`;
it never claims a replacement browser connection without actually creating one.

Runtime state defaults to `LOCALAPPDATA/ECC/playwright` on Windows,
`XDG_STATE_HOME/ecc/playwright` (or the local ECC equivalent) on Linux.
`ecc.mcp.playwright.runtime.root` can override it. Repository-local and
cloud-synchronized/sensitive roots are refused. Generated packages, profiles,
sessions, screenshots, and traces remain untracked.

## Verification

Run the offline safety tests:

```powershell
./mcp/playwright/tools/Test-PlaywrightMcpFailures.ps1
Invoke-Pester ./mcp/playwright/tests
```

The environment-sensitive splash browser-rendering case is opt-in. Set
`ECC_RUN_PLAYWRIGHT_VISUAL_TESTS=1` to run it when the generated local
Playwright package and a launchable browser are available. Static splash safety
checks remain part of every test run.

Run a health-only supervisor probe:

```powershell
./mcp/playwright/Test-PlaywrightMcp.ps1 -HealthOnly
```

Run a disposable live browser test:

```powershell
./mcp/playwright/Test-PlaywrightMcp.ps1 -RunBrowser -Headless -Url https://example.com
```

The live test uses an isolated profile, verifies lazy allocation and release,
and removes its temporary runtime state. Add `-DisconnectWithoutClose` to
verify recovery when the MCP connection disappears before `browser_close`.
Use local disposable fixtures or public credential-free URLs only. Tests
intentionally never use a real user's browser profile.

Verify both actual MCP routes without opening browsers:

```powershell
./mcp/playwright/tools/Test-PlaywrightMcpDualProfile.ps1 -SandboxRootPath /tmp/ecc-dual-health
```

The path must be fresh and nonexistent, outside the checkout and protected
storage. Use an equivalent disposable local path on Windows. Add `-RunBrowser`
and optionally `-Browser firefox` to test concurrent persistent/private browsers
against `https://example.com`. The normal test browser is headless; the private
test browser is headed and needs a working display. This verifies separate state
and leases, independent close, fresh private state after reopen, and persistent
state retained only in the disposable dedicated profile. Both connections and
their allocations are closed before removing the sandbox. If tracked resources
remain, the test preserves its disposable runtime and reports failure.
