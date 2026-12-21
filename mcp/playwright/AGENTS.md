# Playwright MCP instructions

## Scope

This is an optional integration for launching the public
`@playwright/mcp` package through a local stdio launcher. It must not become a
ECC core dependency.

## Safety

- Pin an exact package version and validate its public source.
- Default to an isolated browser profile.
- Refuse live browser profiles, drive roots, user-profile roots, and
  configured sensitive storage roots.
- Keep generated packages, wrappers, screenshots, traces, and sessions out of
  source control.
- Close task-owned browser resources on every exit path.
- Never kill browser processes by name.
- Terminate orphan candidates only after both recorded process identity and
  start identity match.
- Keep pool locking and state updates in the deterministic PowerShell module;
  agents must not edit pool records manually.
- Do not download or install an agent runtime or private MCP.
- Keep public smoke-test URLs free of credentials and private data.

## Integration

The installer returns the generated wrapper path. ECC provider launchers may
register that same wrapper for one invocation without modifying global MCP
configuration.

An `existing-user` profile setting may document user intent but must fail
closed. Direct attachment to ordinary Firefox and other live personal browser
profiles is unsupported until executable verification proves a safe mechanism.

## Tests

Run the static/failure-injection suite and health-only stdio probe. Live
browser tests are optional and use a public URL plus a disposable profile.

