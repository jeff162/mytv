# Project Instructions

Read `AGENTS.md` first. It is the shared instruction file for every agent on this repo, and it carries
the hard rule (only an explicit go starts changes), the always-on rules, and the "Which doc to read" table
that says which doc to open for which task. This file adds only what is specific to Claude Code.

- **The git status injected at session start can be stale.** The user commits between and during
  sessions, so run `git status` / `git log` before describing branch or working-tree state.
- **Memory is for preferences and context that are not in the repo.** Durable working guidance belongs
  in `docs/agent-profile.md` or `docs/collaboration-notes.md`, where every agent can see it. Do not
  record commit, test or verification status in memory, because the user changes it between sessions
  and the note goes stale immediately.
