---
name: 2026-08-09--write-progress-report-task
description: >-
  Write one concise, idempotent ECC recovery entry after a meaningful completed,
  blocked, or paused work unit when progress reporting is enabled.
---

# Write Progress Report Task

## Skill dependencies

| Skill | Relationship | Purpose |
|---|---|---|
| `2026-08-09--progress-report-format-trait` | Required | Supplies report format, storage, privacy, and append rules. |

## Activation

Activate on an explicit progress-report request or when the active root/user
instructions opt in to write-after-task behavior.

## Procedure

1. Identify one bounded completed, blocked, or paused work unit.
2. Compose a factual summary with request, result, decisions, risks, and next
   step when work remains.
3. Collect exact identifiers that aid recovery. Never invent them. Strongly
   prefer including `session-log:<absolute-path>` for the current session's
   log/transcript file when discoverable, and `session-name:<name>` only when
   the session has a meaningful non-generic name. Both are optional—never block
   or delay a progress report if the session log path cannot be found.
4. Add a `Failed-Approaches` entry only when an attempted fix or investigation
   failed in a non-obvious way and remembering it will prevent future sessions
   from repeating the work. A plain one-line summary of what was tried and the
   observed result is always sufficient. Add `[Disproved]`, `[Abandoned]`, or
   `Reconsider-If` only when genuinely useful; omit the section when no notable
   dead ends occurred.
5. Retain only URLs that materially contributed to the result.
6. Generate one entry GUID.
7. Invoke `ecc-util-progress-report-write.ps1` with the selected `-RootPath`
   or configured `ECC_JOURNAL_ROOT`.
8. Use `-SandboxRootPath` for tests.
9. Inspect `Succeeded`, `WasDuplicate`, `Path`, `EntryId`, and `Warning`.
10. Treat a failed journal append as a visible warning, not failure of the
   completed primary task.

## Boundaries

Do not call external APIs, retry indefinitely, or expand a configured write
path. Do not store hidden reasoning, credentials, raw conversations, or user
data that the repository does not already authorize.

