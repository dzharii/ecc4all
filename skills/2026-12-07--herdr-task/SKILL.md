---
name: 2026-12-07--herdr-task
description: >-
  Use for explicit Herdr window, space, tab, pane, agent, terminal, or running
  program operations. Loads Herdr runtime guidance before acting, verifies the
  target, and limits work to the requested operation.
---

# Use Herdr safely

## Skill dependencies

None.

## Activation

Activate this task only when the user asks to inspect, change, start, message,
wait for, or clean up a Herdr window, space, tab, pane, agent, terminal, or
running program.

Do not activate this task during ordinary ECC startup.

## Hard rules

1. Require a non-empty `HC_TERMINAL_ID`. If it is empty, report that the current
   session is not running inside Herdr and stop.
2. Treat `HC_TERMINAL_ID` as a terminal address, not as a pane identifier.
3. Load current Herdr command guidance instead of reproducing command details
   from memory.
4. Inspect live Herdr state before choosing a target identifier.
5. Never stop, signal, restart, update, or otherwise manage Herdr itself.

## Phase 1 - Load runtime guidance

1. For visible spaces, windows, tabs, panes, layout, focus, or overlays, run
   `herdr-app --skill`.
2. For agent or terminal lifecycle, messages, waiting, or cleanup, run
   `hc --skill`.
3. Run both commands when the request spans both areas.

**Gate 1:** The relevant current guidance was loaded successfully.

## Phase 2 - Inspect and execute

1. Inspect the relevant live state and resolve the exact target.
2. Follow the loaded guidance and perform only the user-requested operation.
3. Verify the resulting state when the documented command supports verification.

**Gate 2:** The requested operation and available verification are complete, or
an unresolved target caused a safe stop.

## When in doubt

Stop and ask one focused question instead of guessing a terminal, pane, window,
agent, or program identifier.
