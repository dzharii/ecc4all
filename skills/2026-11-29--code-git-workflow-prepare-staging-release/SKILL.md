---
name: 2026-11-29--code-git-workflow-prepare-staging-release
description: Apply when preparing an ECC staging release branch for main.
---

# Prepare Staging Release

## Skill dependencies

None.

## ABOUT THIS LANGUAGE

- This skill combines Markdown with semantic pseudocode interpreted by an AI agent.
- Markdown holds definitions, named lists, tables, and examples. Pseudocode holds execution flow, conditions, and rules.
- UPPERCASE keywords define structure; conditions and instructions use natural language.
- Indentation defines scope: four spaces for a top-level block and two more per nested level. Never use tabs.
- Statements in the same scope apply top to bottom unless a keyword says otherwise.
- Named lists use `name (sentiment):` followed by list items. Sentiment is optional and explains how to use the items.
- `{name}` refers to a term, named list, or table defined earlier in this skill. Defining occurrences stay unwrapped,
  ordinary words stay unwrapped, and curly braces never denote variables or text substitution.
- Other skills are referenced by logical name in backticks; full folder names appear in the dependency table.
- A semicolon separates a concept from an illustrative example. `->` shows a transformation or progression.

Keywords:
- DIRECTIVE; rules the agent follows throughout the skill
- WHEN; follow the nested instructions whenever the trigger matches
- IF, ELSE IF, ELSE; follow the first matching branch of a conditional chain
- FOR EACH; follow the nested instructions for each applicable item
- REPEAT UNTIL; repeat the nested instructions until the condition is true
- ASSESS; evaluate the stated condition, question, or criteria
- STOP; stop the stated procedure
- REMARK; context or rationale that is not an instruction

Decorators:
- HIGH PRIORITY; precedes a statement that wins over competing rules in this skill; higher-level instructions still win

## Purpose

Prepare the current development branch for integration into `main` in a separate staging worktree. Exclude personal
user resources and confidential information, and leave the development branch untouched. Publication stays under
explicit user control.

A request to run this workflow authorizes fetching `main`, creating the staging branch and worktree, applying
changes there, and staging them in that worktree's index. It does not authorize anything in {publication actions}.

## Definitions

publication actions (require explicit user authorization):
- commit
- push
- create a pull request
- modify `main`

staging branch name:

    ecc-staging-release-YYYY-MM-DD

- if the name exists locally or on `origin`, append `-2`, `-3`, and so on; never reuse or overwrite a branch

eligible user paths (the only paths under `user/` that may be released):
- `user/.gitignore`
- `user/template-user-home/**`

topic publication exclusions file:
- path: `topic/ecc-do-not-publish.md`
- the file must never be published to `main` or retained in the staging branch
- each bullet entry names a file or directory relative to `topic/`
- each named path and all of its descendants must be excluded from the release

confidentiality concerns:
- credentials, access tokens, API keys, and private keys
- personal information; names, emails, home paths, account identifiers
- confidential agent resources; personal skills, journals, session state, private instructions
- machine-specific configuration
- generated artifacts, runtime state, caches, and unrelated local files

secret patterns (contextual scan; file names only, never values):
- `-----BEGIN [A-Z ]*PRIVATE KEY-----`
- `gh[pousr]_[A-Za-z0-9]{20,}` and `github_pat_`
- `AKIA[0-9A-Z]{16}`
- `xox[abprs]-`
- `AIza[0-9A-Za-z_-]{30,}`
- `(password|passwd|secret|token|api[_-]?key)\s*[:=]`
- `/home/[a-z][^/ ]+/` and `[A-Za-z]:\\Users\\`

## Transfer mechanism

This mechanism was verified on Linux with disposable repositories. It uses only Git and PowerShell 7 features that
behave the same on Windows. The patch is written by Git (`--output`) rather than through PowerShell strings, so
non-ASCII and binary content survive on any console encoding.

```powershell
# Run from the development worktree.
$sourceRoot = git rev-parse --show-toplevel
$sourceBranch = git branch --show-current
git fetch origin main
$mainRef = 'main'
git show-ref --verify --quiet refs/remotes/origin/main
if ($LASTEXITCODE -eq 0) { $mainRef = 'origin/main' }
$mainSha = git rev-parse $mainRef
$baseSha = git merge-base $mainSha HEAD

# Unique staging branch name, checked locally and on origin.
$branchBase = 'ecc-staging-release-' + (Get-Date -Format 'yyyy-MM-dd')
$stagingBranch = $branchBase
$suffix = 1
while ($true) {
    git show-ref --verify --quiet "refs/heads/$stagingBranch"
    $localExists = ($LASTEXITCODE -eq 0)
    git show-ref --verify --quiet "refs/remotes/origin/$stagingBranch"
    $remoteExists = ($LASTEXITCODE -eq 0)
    if (-not $localExists -and -not $remoteExists) { break }
    $suffix++
    $stagingBranch = "$branchBase-$suffix"
}

# Snapshot committed, staged, unstaged, and untracked work through a temporary index.
# The real index, HEAD, and working tree of the development branch stay unchanged; .gitignore is respected.
$tempIndex = Join-Path ([IO.Path]::GetTempPath()) ('ecc-release-index-' + [guid]::NewGuid())
$env:GIT_INDEX_FILE = $tempIndex
try {
    git read-tree HEAD
    git add -A
    $snapshotTree = git write-tree
}
finally {
    Remove-Item Env:GIT_INDEX_FILE
    Remove-Item -LiteralPath $tempIndex -Force -ErrorAction SilentlyContinue
}

# Eligible changes only. Exclude pathspecs override includes, so user paths need a separate diff.
$patchRoot = Join-Path ([IO.Path]::GetTempPath()) ('ecc-release-' + [guid]::NewGuid())
New-Item -ItemType Directory -Path $patchRoot | Out-Null
$projectPatch = Join-Path $patchRoot 'project.patch'
$userPatch = Join-Path $patchRoot 'user.patch'
git diff --binary --find-renames "--output=$projectPatch" $baseSha $snapshotTree -- . ':(exclude)user'
git diff --binary --find-renames "--output=$userPatch" $baseSha $snapshotTree -- user/.gitignore user/template-user-home
$patchFiles = @($projectPatch, $userPatch) | Where-Object { (Get-Item -LiteralPath $_).Length -gt 0 }

# Staging worktree from main using ECC tooling; the last output line is the absolute path.
$stagingPath = ecc-util-git-worktree-new $stagingBranch -StartPoint $mainSha | Select-Object -Last 1

# Apply onto main without development history; changes land in the staging index.
if ($patchFiles) { git -C $stagingPath apply --3way --index --whitespace=nowarn @patchFiles }
Remove-Item -LiteralPath $patchRoot -Recurse -Force
```

Diffing from the merge base carries only development changes, so independent changes already in `main` are kept.
`--3way` merges overlapping edits and leaves standard conflict markers with unmerged (`UU`) entries where it cannot.

## Process

    HIGH PRIORITY DIRECTIVE protect publication and development work
      never perform {publication actions} without explicit user authorization
      never modify the development branch, its index, or its working tree
      never import development commit history into the staging branch
      never print secret values; report only file paths, line numbers, and the kind of finding

    WHEN preparing a staging release
      record the source branch, the `main` baseline commit, and the development status for later comparison
      IF the source branch is `main` or HEAD is detached
        STOP and ask which development branch to release
      read {topic publication exclusions file} from the source snapshot
      treat the file itself and every listed relative path under `topic/` as release exclusions
      run {Transfer mechanism}, using the commands as written
      FOR EACH path named in {topic publication exclusions file}
        IF the path is tracked in the staging worktree
          remove it through Git and stage the deletion so the merged release also removes it from `main`
      IF {topic publication exclusions file} is tracked in the staging worktree
        remove it through Git and stage the deletion
      confirm the development branch status, index, and HEAD match the recorded state

    WHEN the patch application reports conflicts
      FOR EACH conflicted file
        IF the correct resolution is clear from both sides
          resolve it in the staging worktree and stage the result
        ELSE
          leave it unresolved and report it as blocking

    WHEN reviewing the proposed release
      inspect the full staged change set; `git -C <staging> diff --cached --stat` and the complete diff
      verify that every path under `user/` is one of the {eligible user paths}
      verify that {topic publication exclusions file} and every path it lists are absent from the staged index
      verify that additions, modifications, renames, and deletions are intended and complete
      ASSESS every change for {confidentiality concerns}
      run every local scanner that is installed; `gitleaks`, `trufflehog`, `detect-secrets`, `git-secrets`;
        do not install scanners without approval
      search the staged content for {secret patterns} with file-name output only;
        `git -C <staging> grep --cached -I -l -E '<pattern>'`
      inspect each hit in context and classify it as a real concern or a false positive
      list tracked personal resources already in `main`:
        `git ls-tree -r --name-only <main> -- user` filtered against {eligible user paths}
      IF personal resources already exist in `main`
        report them; do not modify them

    WHEN a clearly understood problem appears in the staged release
      correct it in the staging worktree, restage it, and note the correction;
        unstage an accidentally included artifact
      leave the development worktree unchanged

    WHEN verifying the staging worktree
      run the existing ECC tests from the staging worktree root:
        `Invoke-Pester -Path ./eccbin/tests -CI -Output Detailed`
      run other existing validation procedures that cover the changed areas
      report failures; correct only clearly understood problems

    ASSESS release readiness
      the release is not ready while consequential security concerns, unresolved conflicts, or failing tests remain

    WHEN constructing the pull request URL
      read `git remote get-url origin` and derive the owner and repository from SSH or HTTPS form
      IF the host is GitHub
        use `https://github.com/<owner>/<repository>/compare/main...<staging-branch>?expand=1`
      ELSE
        construct the host's equivalent comparison URL or report that it is unknown
      explain that the URL works only after the staging branch is committed and pushed

    WHEN the user later authorizes publication
      revalidate the staged changes, conflict state, tests, and security findings against the current `main`
      perform only the authorized {publication actions}

## Output

Leave the staging worktree in place, with all reviewed changes staged in its index. Report concisely:

- release readiness and any blocking issues
- source branch, `main` baseline commit, and staging branch
- absolute staging worktree path
- summary of included and excluded changes, including excluded `user/` paths
- topic publication exclusions applied, including deletions of paths already present in `main`
- security and confidentiality findings, without secret values
- verification results and limitations
- suggested commit message: `ECC release bundle YYYY-MM-DD`
- pull request creation URL, with the note that it works after commit and push
- copyable commands:

```powershell
git -C "<staging-path>" status
git -C "<staging-path>" diff --cached --stat
git -C "<staging-path>" diff --cached
git -C "<staging-path>" commit -m "ECC release bundle YYYY-MM-DD"
git -C "<staging-path>" push -u origin <staging-branch>
```

State explicitly that no commit or push has occurred. Ask the user to review the prepared release and either publish
it manually or explicitly authorize the agent to proceed.
