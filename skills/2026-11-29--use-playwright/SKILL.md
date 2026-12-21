---
name: 2026-11-29--use-playwright
description: >-
  Select MCP, programmatic Playwright, or Playwright testing for browser work
  and reuse compatible ECC resources without replacing project dependencies.
---

# Playwright Browser Use Trait

## Skill dependencies

None.

ABOUT THIS LANGUAGE:
- Markdown defines context; `DIRECTIVE` introduces rules that apply throughout their section.
- `HIGH PRIORITY` marks a rule that takes precedence over ordinary guidance.

DIRECTIVE select the Playwright usage mode from the task:
- Use MCP-based automation for ad hoc agent navigation, inspection, research,
  and user-directed interaction through the optional ECC Playwright servers.
- Use conventional Playwright libraries for reusable scripts, deterministic
  browser workflows, and data collection.
- Use the target project's declared Playwright test framework for repeatable
  end-to-end, integration, and regression verification.
- HIGH PRIORITY do not use MCP merely because it is available when a script or
  test is the requested deliverable.

DIRECTIVE reuse installed resources only when compatible:
- Run `Manage-PlaywrightMcp.ps1 -Action resources` before downloading Playwright
  modules or browser binaries. The report independently identifies package
  modules, installed browser executables, and `@playwright/test` availability.
- The ECC Playwright MCP installation may provide `playwright` and
  `playwright-core`; this does not imply that `@playwright/test` is installed.
- Respect project-declared versions, frameworks, lockfiles, manifests, browser
  revisions, and package-management conventions. Never substitute an ECC copy
  for a project dependency without explicit project authorization.
- For standalone work with no project dependency contract, resolve the
  discovered compatible module path and browser binary. Do not start MCP when
  the conventional Playwright API can perform the work independently.
- Verify exact package versions and browser executability before reuse. ECC
  package upgrades may change installed browser revisions.

DIRECTIVE apply while using MCP:
- HIGH PRIORITY treat Playwright MCP as optional; if it is unavailable, report the
  limitation instead of claiming browser access.
- Respect the configured browser and profile mode. Never bypass a refusal of
  `existing-user` profile mode or replace it silently with another profile.
- Use isolated mode for anonymous or disposable work. Use persistent mode only
  for an explicitly dedicated automation profile that is allowed to retain state.
- Use `ecc-playwright` for normal work and `ecc-playwright-private` for explicit
  private or ephemeral work when that route is registered. Codex uses the server
  identifiers `ecc_playwright` and `ecc_playwright_private`. Do not switch a running
  persistent connection into private mode or substitute the normal tools.
- The private route is isolated and headed regardless of the normal route's mode
  or visibility. Both share the pool limit and use different ownership identities.
  Inspect private ownership with `Manage-PlaywrightMcp.ps1 -Action status -Route private`;
  a default status check from the parent shell usually inspects the normal route.
- Browser resources are allocated lazily on the first browser operation and
  reused for the related workflow. Do not open a new browser for each tool call.
- Never edit pool records, inspect profile contents, or run timestamp and process
  accounting manually. ECC automation owns synchronization and lifecycle state.
- Do not interfere with allocations owned by other agent sessions.
- Keep the browser open while related navigation, inspection, and interaction
  continue, but call `browser_close` on its own route when the browser workflow is
  complete. A requested interactive private session remains one workflow across
  tasks until the user ends it; completing a task is not permission to close it.
- A connection or operation failure does not prove that an externally visible
  action failed. Inspect page state before repeating consequential actions.
