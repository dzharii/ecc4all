# What is ECC?

ECC (Environment & Command Center) is a personal PowerShell workspace for Windows and Linux, kept in a Git checkout. It gives you one place to keep the commands you run and the instructions you give your agents. You can use that setup across projects, whether you work in the shell yourself or launch Copilot, Codex, or Antigravity.

Say you work on three websites. Each has its own build command. On all three, you want to see the mobile layout before accepting a change. **Where should that rule live?**

Keep each build command with its project. Put your mobile review procedure in your ECC profile once. If a particular site still has a broken menu, leave that finding in a progress report for whoever picks it up tomorrow.

## What happens when you sit down to work?

1. **Run `ecc` from a project.** PowerShell opens in your personal ECC folder. ECC remembers where you started so an agent can find that project’s instructions. Your project files stay where they are.
2. **Work directly or run `vibe`.** You can run shared commands immediately, for example to list Git worktrees or generate a short tag. If you want an agent, `vibe` starts the command-line tool you selected and installed separately. The launcher tells it how to find your instructions and skills.
3. **Delegate a result and check it.** The supplied launchers default to YOLO mode. Agents get broad permissions to work without routine approval prompts. You set the goal and review the result. Use these defaults only where you’re comfortable granting that access.

## What goes where?

| What you want to keep | Where it belongs | What it does |
| --- | --- | --- |
| A standing rule | `AGENTS.md` | Your profile can say “Show me the checks you ran.” A project can specify which checks it requires. |
| An action you can repeat | `eccbin/` | A command runs a script. You or an agent could use the same script to capture a page at phone width. |
| A procedure that needs judgment | `skills/<name>/SKILL.md` | A skill tells the agent when to take the screenshot, what to inspect and when to flag a problem. |
| A set of specialist tools | `topic/<name>/` | Joining a topic adds instructions and skills to your setup. Its commands appear in `ecc-bin-ls`. Use the listed path if the directory is outside your shell’s PATH. |
| A finding from one task | A Markdown progress report in your journal | “At 375 pixels, the menu covers Sign in.” Add the page, revision and checks so another session can reproduce it. |

## How one setup serves several agents

ECC creates `user/<alias>/` from a starter template once. Later starts reuse your edits. Your profile holds your own commands and skills. The repository holds shared ones. `ecc-topics.csv` records the topics you’ve joined. When skill folder names match, ECC gives personal skills priority, then topic skills, then shared skills.

Choose your usual agent in `vibe.ps1`. Each provider has a launcher with its own starting prompt, optional model preference and way to find skills. Copilot gets a list of folders. Codex gets links. Antigravity gets a generated index. Edit the original skill in `skills/` and ECC prepares it for the next launch. Leave the generated files under `.agents/` to ECC.

Each agent has its own conversation. With journaling enabled, you can ask Copilot to look up yesterday’s Codex report by project or issue number, verify the finding against the current files and continue. Both sessions need access to the same journal. You choose which facts to record.

## What can you change at startup?

Use `ecc.user.settings.ps1` for preferences such as the journal location or optional Playwright browser access. Use `on-after-ecc-init.ps1` for things you want the shell to do at startup, such as showing Git status or changing how PowerShell suggests commands.

## What this looks like in practice

The workspace behind this site combines 9 shared skills, 16 personal skills and 36 skills from two joined topics. Its personal command folder has no scripts. Most of the customization is in the instructions for using existing tools. These examples show what someone built with ECC.

- **Make a website.** Keep design decisions and reusable checks in the personal workspace, while the site’s source and tests remain in its project. Use browser tooling when it helps, but keep it optional.
- **Take a dictated note.** One personal skill cleans up speech while preserving the speaker’s wording. Another chooses a filename and saves the note separately from agent progress reports.
- **Prepare a reading roundup.** A topic combines several skills to remove duplicate links, capture page previews and assemble a draft article for review.

To explore an existing setup, run `ecc-sys-user-whoami` for your profile and topics, `ecc-bin-ls` for commands, and `ecc-agent-skill-ls` for the Git-tracked skills available in your profile.
