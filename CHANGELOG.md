# Changelog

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
