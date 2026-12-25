# Agent Instructions for MyTV

This file is the entry point for AI assistants working on MyTV. It is loaded every session, so it stays
short: the few rules that always apply, then pointers to the docs that hold the detail. Read a doc when
the task calls for it rather than all of them up front, which keeps context focused on the task.

## Hard rule: only an explicit go starts changes

Edit files only on an explicit go ("go ahead", "do it", "make the change", "add it"). Everything else is
discussion: answer and, if useful, propose, but do not edit. That includes the user:

- asking a question, reporting what the app did, or asking "is this right?";
- thinking out loud about a direction, or answering a design question;
- picking among offered options;
- revising proposed wording or a proposed plan. Corrections to a draft are part of the discussion, not
  approval to apply it; show the revised version and wait.

This is deliberately firm because it is the rule most easily talked out of "just this once": if a
situation feels like an exception, that feeling is the rule firing. Unrequested edits cost the user
review time and can land on files they are editing. Check it before acting, not after.

## Other rules that always apply

- **No git writes unless explicitly asked**, except `stash` / `stash pop` and `rm`, and do not offer to
  commit. The user handles commits and pushes. Details in `docs/agent-profile.md`.
- **Propose wider scope before taking it.** Fixing the cause rather than the symptom is welcome, but
  explain what was found and propose the larger change first, so the user can decide how to sequence
  it.
- **Stricter instruction wins.** Some rules appear in more than one file so each entry point stands on
  its own. If two statements seem to conflict (between docs, comments or these instruction files),
  follow the stricter one and point out the conflict rather than silently rewriting either.

## Start Here

MyTV has two clients that follow one set of show rules: the React web app, which desktops
use in a browser, and the Flutter app, whose web build phones (iPhone and Android) install from the
server as a home-screen app. The Flutter code also compiles as a native app, which is used in
development; no native build is released. The code lives in `src/` (React) and `clients/flutter/`. The server (Node/Express) serves both
web apps; on Windows and Mac it is packaged as the Electron desktop app, with Caddy providing the HTTPS
a home-screen app needs. The Flutter app keeps its own local SQLite database, works without a server,
and syncs a profile with the server when one is connected. The React app is the behavioral
reference: Flutter is a port of its show-management rules, not a reinterpretation, and a client
differs only where its platform calls for it.

For orientation, read `docs/PROJECT_OVERVIEW.md` and follow its "Suggested Reading Order".

## Which doc to read

| Before | Read |
| --- | --- |
| Starting substantial work in a session | `docs/agent-profile.md` (working habits, environment footguns, verification) |
| Any non-trivial change | `docs/collaboration-notes.md` (decision principles, code structure, testing) |
| Writing or changing code comments | `docs/code-commenting-style.md` |
| Editing anything in `docs/` | `docs/collaboration-notes.md` → *Documentation* |
| Working on or answering questions about sync | `docs/sync.md`, and `docs/sync-scenarios.md` for end-to-end behavior |
| Working on or answering questions about hosting: HTTPS and Caddy, device setup, the desktop app, the Linux packages | `docs/hosting.md` |
| Working on or answering questions about persistence or shared systems | `docs/architecture.md` |
| Adding or changing a table, or working out what one holds | `docs/data-model.md`, and `docs/architecture.md` → *Schema evolution* |
| Changing Watch Now, Library, Recs, show dialogs or show-state rules (either client) | `docs/shows.md` and the matching web implementation, then `docs/client-differences.md` |
| Building or changing UI | `docs/ui-patterns.md` |
| Running, testing or verifying anything | `docs/DEVELOPMENT.md` |
| Re-running a failed test, or dismissing a failure as random or unrelated | `docs/transient-failures.md` |
| Reversing or adding an architectural decision | `docs/architecture.md`, or `docs/shows.md`, `docs/sync.md` or `docs/hosting.md` for one in their areas |
| Deferring work, or starting something that may already be planned | `docs/backlog/README.md` |
| Preparing a release | `docs/RELEASE.md` |

"Only investigating" or "only answering a question" is not a reason to skip the relevant doc:
rebuilding the model from source wastes time and misses the why. Use the code to verify a doc, and fix
the doc if it is stale.
