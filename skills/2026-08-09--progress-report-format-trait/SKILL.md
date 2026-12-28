---
name: 2026-08-09--progress-report-format-trait
description: >-
  Provides a provider-neutral format and storage contract for append-only ECC
  progress reports. Composed by report writers and recall tasks to enforce
  explicit roots, privacy, idempotence, and concise recovery fields.
---

# Progress Report Format Trait

## Skill dependencies

None.

## Eligible hosts

Tasks and workflows that write or recall local ECC progress reports.

## Storage contract

- Resolve storage explicitly from `-RootPath`, `ECC_JOURNAL_ROOT`, or a
  documented platform default.
- Use `-SandboxRootPath` for development and tests.
- Append entries through `ecc-util-progress-report-write.ps1`.
- Never overwrite, truncate, compact, move, rename, or repair a journal.
- Keep private data, secrets, raw conversations, and customer content out.
- Progress reports may be shared across multiple machines; a recorded local
  session log path from another machine may not exist or be accessible on the
  current machine, and its absence is never a blocker.

## Entry fields

Use:

- `Title`
- `Request`
- `Work-Performed`
- optional `Decisions`
- optional `Failed-Approaches`
- optional `Limitations-And-Risks`
- optional `Recovery-Next-Step`
- optional exact `Identifiers`
- optional materially useful `Reference-Resources`

Write facts sufficient to resume the work without repeating the conversation.

In `Identifiers`, strongly prefer including the current agent session log or
transcript file path (e.g., JSONL) as `session-log:<absolute-path>` whenever it
is discoverable, and `session-name:<name>` only when the session has a
meaningful, non-generic name (omit generic labels such as `New chat` or
`Untitled`). Recording the local file path as a recovery pointer is allowed and
does not violate the no-raw-conversations rule. Both session identifiers are
optional: if the session log path cannot be discovered, omit it and write the
report normally.

When a non-obvious attempted fix or investigation is worth preserving, record
it in the optional `Failed-Approaches` section after `Decisions` and before
`Limitations-And-Risks`. A single concise line stating what was tried and what
actually happened is sufficient:

```markdown
## Failed-Approaches
- Raised HTTP timeout from 30s to 120s; staging still failed with 401 in under 2s during token validation.
```

Status tags and an expiry condition may be useful but are never required:

```markdown
## Failed-Approaches
- [Disproved] UI double-click hypothesis: sent a single direct POST to /api/tickets and still got 2 emails 11s apart. Reconsider-If: deduplication moves to frontend.
```

Use `[Abandoned]` for a path stopped early because of time or scope and
`Reconsider-If` only when a concrete condition could make the approach worth
retrying. Omit `Failed-Approaches` completely when no notable dead ends
occurred; do not record syntax errors, typos, or minor missteps.

## Composition

Hosts retain ownership of activation and the primary task. This trait owns
format, storage, and privacy constraints only.

