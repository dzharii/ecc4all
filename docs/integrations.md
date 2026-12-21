# Optional integrations

## Agent CLI

The starter `vibe` launcher selects the Copilot provider by default. Switch
the provider assignment in the profile's `vibe.ps1` to use Codex or
Antigravity. Install the selected CLI separately and put it on PATH. If `agy`
is unavailable, the Antigravity launcher points to the
[official download page](https://antigravity.google/download/#antigravity-cli)
instead of embedding installer commands that can become stale.

Each provider launcher has an editable `$initialPrompt` here-string near the
top, marked `INITIAL AGENT PROMPT`. Copilot receives it through `--interactive`;
Codex receives it as the positional prompt. Antigravity receives it through
`--prompt-interactive`. It asks the agent to reply only
`ACK` at startup, then run `ecc-sys-user-whoami.ps1`, review the output, and read
the applicable `AGENTS.md` instruction chain before acting on the next user
request. This is an agent instruction, not a launcher-side command execution.

Canonical skills live in `skills/` under the user profile, each joined topic,
and the repository root. Copilot receives those roots directly through
`COPILOT_SKILLS_DIRS` in user, topic, system priority order. Codex receives a
managed projection of links under the user's `.agents/skills/`, which is not an
authoring location. Antigravity receives a generated `.agents/skills.json`
manifest with the winning user, topic, and system skill names. The manifest is
gitignored runtime state. Use `/skills` to inspect the Antigravity session's
available skills and `/skills reload` to rescan after changes.

The Codex projection and Antigravity manifest are published by
`lib-ecc-codex-skills.psm1`. Both traverse the canonical roots in this order:

1. The user's `skills/`.
2. Joined topics in their resolved order (`Get-EccUserTopics` sorts topic names).
3. Repository `skills/`.

The first folder with a given skill name wins, so this behaves like an
inheritance chain: the user overrides topic skills, and a topic overrides the
system default. Lower-priority duplicates are not linked or listed in the
Antigravity manifest.

The projection uses one link named after the skill folder. Unix-like systems
use relative symbolic links so moving the ECC checkout does not invalidate
them. Windows first attempts a symbolic link and falls back to an absolute
directory junction when symbolic-link privileges are unavailable. If a
required link cannot be created, startup fails rather than copying skill
content.

Reconciliation is stateless and declarative. On every Codex launch, ECC builds
the desired link map in memory and compares it with the links currently in
`.agents/skills/`. A manually deleted link is recreated. Broken, stale, and
wrong-target links are unlinked, then recreated when their name remains in the
desired map. Antigravity regenerates its declarative skills manifest on every
launch.

`.agents/skills/` and the generated `.agents/skills.json` are ECC-owned
discovery state, not authoring locations. The projection root and manifest
parent must remain real directories. This contract allows ECC to reconcile
every symlink or junction there without a persistent ownership record. A
manually added link may be unlinked, but its source is never modified. Regular
files and directories are not in the link ownership contract: they are warned
about and left unchanged, even if they block one desired skill. Link removal
never uses recursive deletion, so it cannot remove a source skill directory.

This design was informed by read-only review of
[`vercel-labs/skills`](https://github.com/vercel-labs/skills),
[`getsentry/dotagents`](https://github.com/getsentry/dotagents), and
[Codex skill discovery](https://developers.openai.com/codex/skills). No code
was copied; ECC adds its own explicit user/topic/system resolution and stricter
non-replacement safeguards.

Antigravity integration uses the CLI's documented `.agents/skills.json`
manifest, `--prompt-interactive` startup prompt, and `/skills` inspection
commands. This avoids relying on symlinked skill directories, which Antigravity
1.6.1 did not discover reliably in a live ECC session. The official Antigravity
CLI customizations documentation is shipped with the installed CLI and was used
as a reference; no third-party code was copied.

## Progress reports

Pass `-RootPath` or set `ECC_JOURNAL_ROOT` to choose a journal storage root.
Without an override, resolution checks `LOCALAPPDATA/ECC/journals`,
`XDG_DATA_HOME/ecc/journals`, then `$HOME/.ecc/journals`. The progress-report
writer uses the `progress-reports/` subdirectory. Run tests with
`-SandboxRootPath` and a disposable location. Agent identity can be supplied
explicitly with `-CopilotProcessId` when process ancestry is unavailable.

## Playwright MCP

[Playwright setup](../mcp/playwright/README.md) installs a pinned package and
provides an optional ECC-managed stdio supervisor. It remains outside core
startup, starts browsers lazily, enforces local per-user pool ownership, and
adds session-scoped MCP configuration to Copilot or Codex only when enabled in
the user's ECC settings. The Antigravity launcher does not yet register this
optional integration.

## Windows desktop integrations

Desktop screenshots and the terminal border addon require Windows.

## Voice notifications

`ecc-util-notify-say` always prints its cleaned, bounded message. It also uses
Windows `System.Speech` or, on Linux, an installed `spd-say` with
`-w -p 30 -r 30`. Missing tools, unavailable speech services, and speech failures
fall back to printing only without failing the command. It installs nothing.

```bash
ecc-util-notify-say The task has been completed. No errors
```
