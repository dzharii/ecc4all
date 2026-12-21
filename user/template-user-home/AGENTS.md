# Your ECC workspace

This directory belongs to the current user. ECC copies these starter files
once when the workspace is first created and never synchronizes or overwrites
them afterward.

## Scope and precedence

Read the repository `AGENTS.md` and the `AGENTS.md` for each topic joined by
this user. More-specific instructions apply inside their folders. Personal
instructions may add stricter safety or style rules but do not override
repository release requirements.

Run `ecc-sys-user-whoami.ps1` to inspect user, topic, and skill paths.

## Startup

The ecc launcher records the directory from which ECC was launched in
`ECC_LAUNCH_DIRECTORY`. A following agent may use that path only for narrow
instruction-file discovery. It does not authorize broader reads, execution,
or modification.

`vibe.ps1` is an editable provider selector and defaults to Copilot. Change its
provider launcher assignment to select Codex or Antigravity. No agent or MCP is
auto-installed.
Each provider launcher can pin an optional model through
`$PreferredAgentModel`; leave `modelName` empty for the provider default and
update the `yyyy-MM-dd` review date whenever a model pin is reviewed.

Current-terminal starts with `--here`, `-nw`, `--no-window`, or `--no-terminal`
set `ECC_LAUNCHED_IN_CURRENT_TERMINAL` and skip the optional Windows terminal
border animation. Inside Herdr, `ecc-sys-user-whoami` identifies the terminal
host and points agents to the current Herdr runtime guidance.

## Skills and commands

- Personal skills live in `skills/`; `.agents/skills/` is a generated discovery
  projection and must not be edited manually.
- Personal commands live in `eccbin/`.
- Topic skills load after the user's skills.
- Repository skills load last.
- `on-after-ecc-init.ps1` runs after the session path is prepared.

## Journals

Progress reports are opt-in. When enabled, select a storage root explicitly
through `ECC_JOURNAL_ROOT` or a command parameter. Development and tests must
use disposable sandbox paths and never target real user data.

## Customization

Edit this file to describe your own workflow. Keep credentials, private
data, private links, and customer information outside committed content.
