# ECC command reference

Use the bare command name in an ecc session or invoke the PowerShell script
explicitly. The Linux launcher has no extension. The Windows launcher uses
`.cmd`.

## Bootstrap and discovery

| Command/module | Purpose |
|---|---|
| `ecc.ps1` | Initializes a session, resolves launch context, creates a user home, prepares PATH, and runs the user hook |
| `ecc-sys-user-init-welcome.ps1` | Creates a first-use workspace from the reviewed template |
| `ecc-sys-user-path-add-{windows,linux}.ps1` | Installs and verifies the current-user PATH entry |
| `ecc-sys-topic-new.ps1` and `ecc-sys-topic-join.ps1` | Create and join topics |
| `ecc-sys-user-whoami.ps1` | Reports identity, paths, topics, and skill directories |
| `ecc-sys-run-regression-tests.ps1` | Runs all CI regression suites for the current operating system without leaving repository artifacts |
| `ecc-bin-ls.ps1` | Lists available user/topic/shared commands |
| `ecc-agent-skill-ls.ps1` | Lists Git-tracked skills in the current user's initialized ECC scope |
| `ecc-agent-skill-ls-all.ps1` | Lists every Git-tracked skill in this ECC checkout |
| `lib-ecc-agent-skill-ls.psm1` | Discovers, validates, parses, deduplicates, and displays the skill catalog |
| `lib-ecc-users.psm1` | Resolves users, profiles, and process PATH |
| `lib-ecc-topics.psm1` | Creates and joins topics |
| `lib-ecc-skills.psm1` | Resolves user/topic/system skill precedence |
| `lib-ecc-codex-skills.psm1` | Reconciles Codex `.agents/skills` links and Antigravity `.agents/skills.json` manifests |
| `lib-ecc-agent-model.psm1` | Builds optional provider model arguments and six-month review warnings |

### Agent skill catalogs

```powershell
ecc-agent-skill-ls
ecc-agent-skill-ls-all
Get-Help ecc-agent-skill-ls.ps1 -Full
Get-Help ecc-agent-skill-ls-all.ps1 -Full
```

These are two separate commands, with no arguments or mode switches. Both have
extensionless Bash and `.cmd` launchers beside their PowerShell scripts in
`eccbin/`. They inspect the ECC checkout containing the command, independently
of the current working directory.

`ecc-agent-skill-ls` lists the current user's canonical skills: immediate
`skills/<folder>/SKILL.md` children under the user profile, joined topics
(in configured topic-name order), and the shared repository root. The first
folder name wins, in user > topic > shared order. Generated `.agents/skills/`
projections, other users, unjoined topics, environment-supplied external roots,
and provider-bundled skills are not part of this initialized scope.

`ecc-agent-skill-ls-all` lists `SKILL.md` files throughout the checkout,
including other profiles, unjoined topics, and nested example directories.
Distinct files with identical names remain visible. Neither command activates
skills or changes files, links, membership, or the Git index.

**Tracking and links:** discovery uses `git ls-files --cached -z`, including
staged additions but excluding untracked and staged-for-deletion files.
Metadata comes from the working tree, so unstaged edits are visible.
Submodules and directory links are not recursively scanned. Symbolic links
and junctions are checked component by component before metadata is read;
external targets, broken links, cycles, and chains exceeding 40 hops are
rejected. Resolved targets must themselves be Git-tracked `SKILL.md` files.
Aliases of the same resolved file appear once. Hard-link inode identity is
not inspected. On Linux, paths containing literal backslashes are rejected
with a rename instruction because PowerShell interprets them as separators.

**Display and frontmatter:** each entry shows its folder, declared name,
owner, repository-relative file, scope, and description. The `Owner:` line
immediately follows `Name:` and reflects the displayed file's location:
`user/<username>` under `user/<username>/`, `topic/<topicname>` under
`topic/<topicname>/`, and `(ecc)` elsewhere in the checkout (including root
`skills/`). These owner labels also apply in all mode, independently of
the current user or topic membership.

Only top-level `name` and `description` fields between opening and closing
`---` lines are read, within a 65,536-character frontmatter limit. This is a restricted string reader,
not a general YAML parser: plain, single-quoted, JSON-compatible double-quoted,
multiline, folded (`>`), and literal (`|`) strings are supported. Whitespace
is flattened for display; YAML collections, tags, and aliases are unsupported.
Single quotes escape as `''`; double quotes use JSON-compatible escapes.
Quote plain strings containing `: ` or use a block scalar. Numbers, booleans,
and null-like values must be quoted when they are intended as text.

Terminal control and direction-formatting characters are removed. Displayed
names are limited to 64 characters, descriptions to 1,024, folders, owners,
and scopes to 128, and paths to 1,024, including any `...` truncation marker. The source
files are unchanged. Native PowerShell foreground colors are used only when
supported; redirected output, `NO_COLOR`, and `TERM=dumb` use plain text.
The utility does not construct ANSI escape strings.

**Problems and recovery:** each bad skill produces a path-specific warning
with a reason and remedy, without hiding valid skills. Missing, empty,
duplicate, or unsupported metadata fields produce separate warnings and
display fallbacks (folder name or an unavailable-description message).
Missing or oversized frontmatter and unreadable/missing files are skipped.
Missing Git, a non-checkout installation, index failures, invalid
`ECC_USER_ALIAS`, and unreadable/invalid topic membership stop the command with
an actionable error and exit code 1. Successful listings, including empty
listings and listings with per-skill warnings, exit successfully.

## Generic utilities

| Command/module | Purpose |
|---|---|
| `ecc-util-agent-id.ps1` | Produces a process/date identity for local journals |
| `ecc-util-git-check-repository-status.ps1` | Reports read-only repository state |
| `ecc-util-git-create-local-branch.ps1` | Creates a safely named local branch when explicitly requested |
| `ecc-util-git-worktree-*` | Creates, lists, locates, and explains additive Git worktrees |
| `ecc-util-notify-say.ps1` | Prints and optionally speaks a short notification |
| `ecc-util-pwsh-constrained-mode.ps1` | Runs a script/module in a constrained PowerShell child |
| `ecc-util-random-get-guid.ps1` | Emits a GUID |
| `ecc-util-random-get-tag.ps1` | Emits a short lowercase tag |
| `ecc-util-wait-with-interval.ps1` | Waits with a visible start/end time |
| `ecc-util-autoui-send-keys` | Sends hotkeys or literal text on Windows, Linux X11, or supported Wayland backends |
| `ecc-util-autoui-screenshot-*` | Captures desktop, window, active-window, or region output on Windows |

## Journals

`lib-ecc-journal-core.psm1`, `lib-ecc-progress-reports.psm1`, and
`ecc-util-progress-report-write.ps1` provide append-only, mutex-protected
progress-report storage. Configure `ECC_JOURNAL_ROOT` or pass `-RootPath`.
Tests and development use `-SandboxRootPath`.

The journal layer has no OneDrive dependency. Cloud-sync or network stores are
optional adapters selected by the user.

Progress reports may include a `Failed-Approaches` section containing concise
flat-bullet records of non-obvious attempts that did not work. Parsed entries
expose these records as a string array, defaulting to an empty array for older
reports, and deterministic recall scoring searches them with the report text.

## Windows integrations

Desktop capture returns an error on Linux. The terminal border addon is only
loaded on Windows. ECC marks launches kept in the caller's terminal, including
`--here` and compatible no-window flags, and leaves the border addon off for
that shell.

When `HC_TERMINAL_ID` is present, `ecc-sys-user-whoami` reports Herdr as the
terminal host and points agents to `herdr-app --skill` or `hc --skill`.
The shared `2026-12-07--herdr-task` skill applies only to explicit Herdr work
and requires live runtime guidance before an operation.

## Agent launcher

The starter `vibe.ps1` is an editable provider selector that defaults to
Copilot. ECC does not install a CLI, download a remote installer, choose an
MCP, or persist an agent selection.

Each provider launcher owns an empty `$PreferredAgentModel` object with
`modelName` and `updated` fields. Set `modelName` to a provider-supported model
ID and `updated` to `yyyy-MM-dd` after reviewing the choice. ECC appends
`--model <modelName>` only for a non-empty preference and emits a non-blocking
review warning for invalid dates, future dates, or preferences six months old.

## Testing

Run the same current-platform regression suites used by CI:

```powershell
ecc-sys-run-regression-tests
```

The command requires Pester 5.7.1, runs the ECC Pester suite, the Playwright MCP
safety cases, and the Playwright Pester suite. It redirects temporary paths
outside the checkout, removes its temporary root, and verifies that tracked,
untracked, and ignored repository state did not change. It fails without
installing or downloading dependencies.

Use disposable paths for every test that writes files. Never point a test at a
real user profile, cloud-synced journal, browser profile, mailbox, or production
data.

