---
name: 2026-08-09--recall-progress-reports-task
description: >-
  Search bounded local ECC progress-report shards to recover recent work and
  report a factual resume point without mutating journals.
---

# Recall Progress Reports Task

## Skill dependencies

| Skill | Relationship | Purpose |
|---|---|---|
| `2026-08-09--progress-report-format-trait` | Required | Supplies storage and schema expectations for recall. |

## Procedure

1. Resolve the configured journal root explicitly.
2. Search the latest seven local days first.
3. Expand to thirty days only when the first search is inconclusive.
4. Rank exact identifiers, title terms, changed paths, and recent timestamps.
5. Before proposing a fix or investigation plan for a recurring issue or known
   repository, check `Failed-Approaches` in all matching reports. If retrying a
   previously failed approach, briefly state what changed since the earlier
   attempt and why the new conditions justify reconsideration.
6. Read the smallest useful report and verify any mutable current state.
7. Return the recovered request, result, decisions, failed approaches, risks, source files, and
   exact next step. Surface any recorded `session-log:` identifier (and inspect
   it only if deeper detail is needed), keeping in mind that journals are
   shared across machines so a recorded session log path may not exist or be
   accessible locally; treat a missing or inaccessible session log as normal
   and continue without error.
8. State when no matching report was found.

This task is read-only. It never edits, repairs, renames, or deletes report
files.

