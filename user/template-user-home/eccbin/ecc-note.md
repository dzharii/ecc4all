# eccbin

This folder holds your **user-owned** commands and helper scripts. ECC puts it on
the session PATH ahead of the shared ECC command locations (the repository-level
`eccbin`), so a command you place here wins over a shared command with the same
name. That lets you intentionally override shared tooling.

Any script here can be run by name alone during an ecc session - no full path
needed. On Windows, pair a `.ps1` with a matching `.cmd` shim so it is callable as
a bare command. On Linux, add an executable extensionless Bash launcher for the
same PowerShell script.

This note keeps the otherwise-empty folder tracked in git and explains its
purpose. You own this folder; delete this note once you add your own scripts.
