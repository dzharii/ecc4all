---
name: 2026-11-29--recover-playwright
description: >-
  Recover an unavailable ECC-managed Playwright MCP allocation with scoped
  diagnostics and deterministic cleanup while protecting unrelated processes.
---

# Playwright Recovery Task

## Skill dependencies

None.

DIRECTIVE recover Playwright MCP failures:
- Use `Manage-PlaywrightMcp.ps1` with the applicable `health`, `status`,
  `recover`, or `reconcile` action rather than manually editing runtime records.
- Before recovery, distinguish a browser tool error from loss of the MCP
  connection. Preserve a healthy allocation for transient tool errors.
- After an uncertain connection loss, inspect the task's page state before
  repeating navigation, form submission, payment, publishing, or another
  consequential browser action.
- Recovery may close only the exact process identities recorded by ECC. Never
  kill Firefox, Chromium, Edge, Node.js, or Playwright processes by executable
  name and never remove external profile locks.
- If recovery cannot establish ownership, report a quarantined or uncertain
  state. Do not force takeover.
- Restart the provider's `ecc-playwright` MCP connection only when deterministic
  cleanup or recovery reports that replacement is required.
