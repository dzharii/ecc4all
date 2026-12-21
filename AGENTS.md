# ECC agent instructions

## Git operations

Do not commit, push, create or switch branches, merge, rebase, reset,
cherry-pick, stash, tag, or otherwise change repository history unless the
user explicitly requests that exact operation. Read-only Git inspection is
allowed. An explicit request from the user authorizes all Git operations necessary to
fulfill it without requiring additional authorization.

## Source and target safety

- Treat personal folders and real user data as private.
- Never add credentials, tokens, cookies, private URLs, customer/tenant
  data, incident data, private package feeds, or employee identities.
- Never auto-download or execute arbitrary remote scripts.
- Treat cloud-synced and user-data locations as read-only during development
  unless a narrowly scoped, explicitly approved test is configured.

## Changes and tests

- Search relevant documentation before changing a component.
- Reuse `eccbin` modules instead of duplicating reusable logic.
- Keep scripts and tests outside generated runtime folders.
- Run data/schema/migration experiments only against a fresh disposable
  directory outside real user data and cloud-synced roots.
- Add focused tests for changed behavior and safe failure cases.
- Do not claim success when tests or release gates have not passed.

## Public repository rules

- Record third-party provenance, licensing, and notices.

## Skill roles

- New skills use a dated folder and a matching `name`; declare direct skill
  dependencies immediately after the title.
- Workflow: orchestrates an end-to-end process.
- Task: performs one focused operation.
- Trait: contributes reusable behavior to another skill.

## When in doubt

Stop on ambiguity that could expose private content, alter Git history,
weaken a safety boundary, choose a license, or publish the repository.
