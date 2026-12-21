# ecc | Environment & Command Center

ecc starts a PowerShell session with a personal workspace, shared commands,
optional topics, and agent skills. It supports Windows and Linux. macOS support
is outside the current scope.

## Requirements

Install [PowerShell 7](https://learn.microsoft.com/powershell/scripting/install/installing-powershell)
and [Git](https://git-scm.com/downloads), then ensure `pwsh` and `git` are on
PATH. Linux also uses Bash and coreutils. The optional
[Playwright MCP](mcp/playwright/README.md) has its own prerequisites.

## Start ecc

| Task | Windows | Linux |
| --- | --- | --- |
| Check requirements | `.\check-software-requirements.cmd` | `./check-software-requirements` |
| Start from the checkout | `.\ecc.cmd` | `./ecc` |
| Add ecc to user PATH | `.\add-ecc-to-user-path.cmd` | `./add-ecc-to-user-path` |
| Find the installed command in PowerShell | `Get-Command ecc.cmd` | `Get-Command ecc` |

On Linux, the PATH installer links the launcher in `~/.local/bin` and configures
Bash login and interactive startup. Open a new terminal afterward. For another
shell, add `~/.local/bin` to that shell's PATH. Leave the checkout in place or
remove the old link before reinstalling from a new location. If extraction
strips executable modes, restore them from the checkout root.

```bash
chmod +x ecc add-ecc-to-user-path check-software-requirements user/template-user-home/vibe
chmod +x mcp/playwright/{install,test,ecc-playwright-mcp-run}
find eccbin -maxdepth 1 -type f -name 'ecc-*' ! -name '*.*' -exec chmod +x {} +
```

For a noninteractive Linux bootstrap, run `./ecc --no-interactive`.

By default, ecc opens a new terminal. To stay in the current terminal, run
`ecc --here` (Windows: `ecc.cmd --here`). The flags `-nw` and `--no-window`
are synonyms; the existing `--no-terminal` flag also remains supported.
These flags keep the session interactive, unlike `--no-interactive`.
On Windows, current-terminal launches skip ECC's optional animated terminal
border because that shell is already owned by the caller.

Inside ecc, run `ecc-sys-user-whoami` to inspect the profile and launch context,
`ecc-bin-ls` to discover commands, or `vibe` to start the provider selected in
your profile (Copilot by default).
List initialized ECC skills with `ecc-agent-skill-ls`, or every Git-tracked
skill in this ECC checkout with `ecc-agent-skill-ls-all`. Both show the skill
folder, name, owner, location, and description; see the
[skill catalog reference](eccbin.md#agent-skill-catalogs) for scope and limits.
When ECC is running inside Herdr, `whoami` reports the terminal host and the
commands for loading current Herdr guidance.
Each OS user gets a workspace under `user/<alias>/`. On an interactive
first launch, ecc shows the relative workspace path and asks before creating
it; choose No to leave the checkout unchanged and switch to a branch that
already contains the workspace. Set `ECC_USER_ALIAS` before starting ecc to
use a separate profile under the same OS account. ecc creates a profile once
and leaves its files in place on subsequent launches.
Use separate OS accounts and appropriately permissioned checkouts when users
need an OS-enforced trust boundary.

## Repository guide

| Location | Contents |
| --- | --- |
| [eccbin/](eccbin/) | Shared commands, PowerShell modules, and tests |
| [user/template-user-home/](user/template-user-home/) | First-run workspace template |
| [topic/](topic/) and [skills/](skills/) | Topic-specific and shared skills |
| [mcp/](mcp/) | Optional MCP packages and setup helpers |

[Command reference](eccbin.md) · [Architecture and upgrades](docs/architecture.md) ·
[Integrations](docs/integrations.md) · [Contributing](CONTRIBUTING.md)

The [contributing guide](CONTRIBUTING.md#public-release) records the outstanding
license, approval, and publication work for an open-source release.
