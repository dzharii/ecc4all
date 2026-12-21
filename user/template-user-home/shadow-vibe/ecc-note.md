# shadow-vibe

This folder stores AI context for **external** repositories or working folders -
the agent instructions and notes that help an agent work in another codebase, but
that cannot or should not be committed to that codebase itself.

Use one subfolder per external repository or working folder, named after it:

```
shadow-vibe/<external-repo-or-working-folder-name>/
  AGENTS.md    # example - name the files inside however you like
  notes.md
```

Typical case: a repository where you are not allowed to add an `AGENTS.md`. Create
a matching folder here and put the AI-specific context in it, without touching the
external repository. Whether a given workflow reads this context automatically is
not guaranteed - check that workflow's documentation to confirm it looks here.

This note keeps the otherwise-empty folder tracked in git and explains its
purpose. You own this folder; delete this note once you add your own content.
