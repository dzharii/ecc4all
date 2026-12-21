#requires -Version 7.0

# on-after-ecc-init.ps1 - your personal post-initialization hook.
#
# WHEN THIS RUNS
#   ECC dot-sources this file at the very end of startup: after base
#   initialization, after the session PATH has been rebuilt (so shared and
#   user-level `eccbin` commands resolve by bare name), and after the shell has
#   changed into your `user/<alias>/` workspace. That ordering is what lets the
#   commands below be called without a path and see this folder as the current
#   directory.
#
# WHY IT IS DOT-SOURCED
#   The hook runs *in* the current session rather than a child process, so
#   anything you define here that must outlive startup - a custom prompt,
#   functions, aliases, or variables - has to be declared with explicit global
#   scope (for example `function global:prompt { ... }`). A plain `function foo`
#   defined here disappears as soon as this script returns.
#
# HOW TO USE IT
#   Put personal, session-only tweaks here (extra PATH entries, environment
#   variables, greetings, personal helpers). Keep anything shared across users
#   in the repository-level scripts and modules instead of this file.
#
# The two commands below are a harmless starter example. They live in the shared
# repository `eccbin/` (already on the session PATH), so they are called by bare
# name. Each is wrapped so a failure only skips that line and never breaks
# session startup.

try {
    ecc-util-greeting-banner.ps1
}
catch {
}

try {
    ecc-util-git-check-repository-status.ps1
}
catch {
}
