# Architecture

The root platform launcher captures the invocation directory. The PowerShell
entry point resolves launch context, initializes the current user's workspace,
and runs its after-init hook. The directory is context for discovering relevant
agent instructions. It grants no additional permissions.

Profile creation assembles the allowlisted template in a temporary sibling
directory and moves the completed workspace into place. Subsequent launches
reuse the user's files. Launchers and scripts share the same profile resolver,
which uses the OS login name or the explicit `ECC_USER_ALIAS` override.

Session PATH order is the user's profile, the user's `eccbin/`, the checkout
root, the shared `eccbin/`, and existing PATH entries. Command discovery also
lists commands from joined topics. Canonical skill roots are `skills/` at the
user, joined-topic, and repository levels. Skill precedence is user, joined
topics, and repository. Copilot receives these roots directly. Codex projects
one winning link per name into the user's protected `.agents/skills/`.
Antigravity receives an equivalent generated `.agents/skills.json` manifest.
See [integrations](integrations.md) for
reconciliation and platform details and the
[topic specification](../topic-spec.md) for membership and picker behavior.

## Upgrade from the previous release

Back up private workspaces before switching checkouts. Copy your own
`user/<alias>/` folder into the new checkout and review any commands or hooks
that reference the previous names. Update the personal bin folder to `eccbin/`,
the membership CSV to `ecc-topics.csv`, the optional hook to
`on-after-ecc-init.ps1`, and environment variables to the `ECC_` prefix.
For a clean starter launcher, copy `vibe`, `vibe.cmd`, and `vibe.ps1` from
`user/template-user-home/` after preserving local customizations.

If you have an existing journal, point `ECC_JOURNAL_ROOT` to its current
directory. Journal data and private profiles stay under your control. Remove
obsolete launcher entries from your own PATH after installing ecc.
