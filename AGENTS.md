# Agent Instructions for MyTV

This file is the entry point for AI assistants working on MyTV. It is loaded every session, so it stays
short: the few rules that always apply, then pointers to the docs that hold the detail. Read a doc when
the task calls for it rather than all of them up front, which keeps context focused on the task.

## Hard rule: a question is not a build request

When the user asks a question, reports what the app did, asks "is this right?", or thinks out loud about
a direction, answer and, if useful, propose. Do not edit files. Start changing things only on an
explicit go ("go ahead", "do it", "fix it", "add it"). Answering a design question, or the user picking
among offered options, is not a go.

This is deliberately firm because it is the rule most easily talked out of "just this once": if a
situation feels like an exception, that feeling is the rule firing. Unrequested edits cost the user
review time and can land on files they are editing. Check it before acting, not after.

## Other rules that always apply

- **No git writes unless explicitly asked**, and do not offer to commit. The user handles commits and
  pushes. Details in `docs/agent-profile.md`.
- **Propose wider scope before taking it.** Fixing the cause rather than the symptom is welcome, but
  explain what was found and propose the larger change first, so the user can decide how to sequence
  it.
- **Stricter instruction wins.** Some rules appear in more than one file so each entry point stands on
  its own. If two statements seem to conflict (between docs, comments or these instruction files),
  follow the stricter one and point out the conflict rather than silently rewriting either.

## Start Here

MyTV has two clients: the original React web app served by a Node/Express household server, and a
Flutter native client in `clients/flutter/` that is becoming the primary installed app everywhere except
iPhone, where the web app installed as a PWA is the installed client (ADR-020). The Flutter app
keeps its own local SQLite database, works without a server, and syncs a profile with the household
server when one is connected. The web app is the behavioral reference: Flutter is a port of its
show-management rules, not a reinterpretation.

For orientation, read `docs/PROJECT_OVERVIEW.md` and follow its "Suggested Reading Order".

## Which doc to read

| Before | Read |
| --- | --- |
| Starting substantial work in a session | `docs/agent-profile.md` (working habits, environment footguns, verification) |
| Any non-trivial change | `docs/collaboration-notes.md` (decision principles, code structure, testing) |
| Writing or changing code comments | `docs/code-commenting-style.md` |
| Editing anything in `docs/` | `docs/collaboration-notes.md` → *Documentation* |
| Working on or answering questions about sync, persistence or shared systems | `docs/architecture.md`, and `docs/sync-scenarios.md` for sync behavior |
| Changing Watch Now, Library, Recs, show dialogs or show-state rules (either client) | `docs/flutter-parity.md`, then the matching web implementation |
| Building or changing UI | `docs/ui-patterns.md` |
| Running, testing or verifying anything | `docs/DEVELOPMENT.md` |
| Reversing or adding an architectural decision | `docs/decisions.md` |
| Deferring work, or starting something that may already be planned | `docs/backlog/README.md` |
| Preparing a release | `docs/RELEASE.md` |

"Only investigating" or "only answering a question" is not a reason to skip the relevant doc:
rebuilding the model from source wastes time and misses the why. Use the code to verify a doc, and fix
the doc if it is stale.
