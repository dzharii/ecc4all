# skills

This folder holds your **user-owned** agent skills. Each skill lives in its own
dated subfolder and contains at least a `SKILL.md`:

```
skills/<YYYY-MM-DD>-<slug>/
  SKILL.md
```

By convention, skills that call MCP servers or external APIs also include a
sibling `learnings.md` in their folder.

Your skills here take priority over topic and shared skills. Copilot receives
these roots directly, Codex receives the winning skills through the managed
`.agents/skills/` projection, and Antigravity receives them through the
generated `.agents/skills.json` manifest. A skill placed here can override a
shared skill with the same name.

This note keeps the canonical skill folder tracked in git and explains its
purpose. You own this folder; delete this note once you add your first skill.
