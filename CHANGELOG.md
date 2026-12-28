# Changelog

## December 27, 2026

### Highlights

- **Agent launchers can resume without starting a new session.** The template `vibe` launchers now accept
  `-Resume` and open the provider's session picker: `--resume` for Copilot, `resume` for Codex, and
  `agentview` for Antigravity. Resume mode preserves the selected provider configuration while omitting
  the new-session startup prompt.

- **Playwright MCP can run with either Node.js or Bun.** ECC now exposes `ecc.javascript.runtime` and
  `ECC_JAVASCRIPT_RUNTIME` with `auto`, `node`, and `bun` modes. `auto` prefers Node.js 20 or newer and
  falls back to Bun 1.4 or newer when Node.js is missing, blocked, or too old. Existing local Playwright
  installations can be launched through the selected runtime without reinstalling the JavaScript
  package.

- **JavaScript registry configuration is shared and standards-based.** The new optional
  `ecc.javascript.npm.registry` setting exports `npm_config_registry` during ECC startup and preserves
  an existing environment override. Playwright installation and package validation now let npm and Bun
  consume the standard registry setting instead of maintaining Playwright-specific registry plumbing.

- **ECC now includes a self-contained website.** The static `website/` directory introduces a five-page
  product walkthrough, a keyboard-accessible illustrated office tour, reusable examples, responsive
  styling, local assets, font licenses, provenance notes, and offline Chromium and Firefox acceptance
  tests. The release withholds local editorial/session notes and RSS until a permanent public origin is
  available.

### Added

- `-Resume` support for the Copilot, Codex, and Antigravity template launchers.
- `ecc.javascript.runtime` with validated `auto`, `node`, and `bun` values and the corresponding
  `ECC_JAVASCRIPT_RUNTIME` startup/provider propagation.
- `ecc.javascript.npm.registry` with HTTP/HTTPS validation and standard `npm_config_registry` export.
- Approved implementation specifications for configurable JavaScript runtimes and shared npm registry
  configuration under `.specs/`.
- Strongly recommended optional `session-log:<absolute-path>` and `session-name:<name>` identifiers in
  progress-report skills and the initial provider prompts.
- Public ECC website pages, the animated office tour, original/static artwork, bundled WOFF2 font notices,
  explanatory reference material, and browser acceptance coverage.
- The MIT License.

### Changed

- Playwright install, launch, health-check, browser-install, and diagnostics paths now resolve a
  configured JavaScript runtime instead of assuming `node`.
- Bun-backed package metadata and installation are supported alongside npm, while existing local
  Playwright JavaScript can be reused across runtime switches.
- Codex receives only managed Playwright environment variable names through stdio `env_vars`; private
  route, profile, session, and headed-mode overrides remain isolated in the server-specific
  environment.

### Fixed

- Codex Playwright launches losing required managed environment and desktop/display variables after
  the provider applied stdio environment filtering.
- Private Playwright settings leaking into normal sessions, or normal identity/profile settings
  overriding private-session isolation.
- Playwright operations failing when Node.js is unavailable or blocked on restricted workstations even
  when a supported Bun runtime is already installed.
- Stale generated `.npmrc` files and Playwright-specific registry variables overriding standard registry
  selection.
- Launcher regressions around interactive session resume, prompt reuse, provider-specific arguments,
  and excluded personal-profile fixtures.
- Website navigation, responsive layout, keyboard operation, reduced-motion behavior, JavaScript-off
  fallbacks, and release-time publication boundaries.

### Other

The release keeps third-party font notices and generated-art provenance beside the website assets.
Platform-specific release verification remains documented in the existing PowerShell and Playwright
test suites.

## December 18, 2026

### Highlights

- **`crew` is now `topic`.** The repository-wide terminology has been changed across directory names, topic membership, commands, 
PowerShell APIs, skill scope, documentation, configuration, and tests. 
The shared container for agentic resources is now `topic/<topic-name>/`, membership is stored in `ecc-topics.csv`,
and topic lifecycle commands are available as `ecc-sys-topic-new` and `ecc-sys-topic-join`.

  This is a breaking rename: legacy `crew` paths, commands, function names, and the old membership file are not retained as compatibility aliases.

- **Regression testing now has one platform-aware entry point.** `ecc-sys-run-regression-tests` runs the ECC PowerShell suite, 
Playwright safety checks, and Playwright Pester tests for the current operating system. GitHub CI uses the same command, 
while the runner keeps temporary data outside the checkout and verifies that repository state is unchanged.

- **Agent initialization and provider launchers are more consistent.** The template user home now includes maintained Copilot, Codex, 
and Antigravity launchers with optional model preferences, safer current-terminal behavior (`ecc --here`) , 
prompt preservation, managed skill discovery, and isolated Playwright configuration.

- **Playwright MCP integration is safer and more reusable.** Browser profiles are isolated by default. 
Private and normal sessions use distinct identities. 
Pool ownership and cleanup are validated, and dual-profile diagnostics and an offline startup splash are available for managed sessions.

### Added

- `ecc-agent-skill-ls` and `ecc-agent-skill-ls-all` for inspecting initialized and repository-wide skill catalogs.
- `ecc-sys-topic-*` commands and `lib-ecc-topics.psm1` for creating, joining, validating, and discovering topics.
- `ecc-util-autoui-send-keys` for supported Linux and Windows desktop automation.
- Shared agent-model, skill-catalog, regression, notification, terminal, and journal utilities.
- An ECC Herdr task skill and maintained progress-report recall, formatting, and failed-approach support.
- Playwright dual-profile tooling, splash assets, private-session diagnostics, and focused safety tests.

### Changed

- Moved tracked shared topic resources from `crew/` to `topic/` and renamed the domain specification, membership file, modules, commands, tests, and documentation.
- Centralized current-platform regression execution in CI while keeping platform and dependency selection inside the regression runner.
- Reworked Codex and Antigravity skill reconciliation to distinguish managed entries from custom entries and remove stale owned links without disturbing user resources.
- Updated user bootstrap and template behavior to support a clearer first-run flow, Git worktree contexts, provider selection, topic precedence, and generated skill projections.
- Improved progress reports to preserve failed approaches and provide better read-only recall of prior decisions.

### Fixed

- Stale skill ownership records after directory moves.
- Provider launchers copying personal assumptions instead of relying on the tracked template.
- Regression tests that depended on an excluded personal profile or a generated local Playwright installation.
- PowerShell test isolation, strict-mode contamination, temporary-path leakage, and CLIXML output noise.
- Playwright pool lifecycle races, lease cleanup, profile safety, and missing-runtime failure paths.
- Terminal, Git worktree, launch-context, and current-directory edge cases across Linux and Windows entry points.

### Other

Documentation, examples, command references, AGENTS guidance, fixtures, and focused regression coverage were updated throughout. Minor additions were consolidated around skill authoring, Linux usage, external repositories, journaling, browser use, and desktop interaction.
