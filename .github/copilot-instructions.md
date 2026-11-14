# Copilot Instructions

Follow `AGENTS.md` at the repository root. It is the shared instruction file for every agent on this
repo, and its "Which doc to read" table says which doc to open for which task. This file only repeats
the two rules that matter most, in case `AGENTS.md` is not loaded, and the naming conventions that are
not recorded elsewhere. If anything here seems to conflict with `AGENTS.md`, follow the stricter one and
point out the conflict.

## Rules that always apply

- **A question is not a build request.** When the user asks a question, reports a bug, or thinks out
  loud, answer and propose. Change files only on an explicit go ("go ahead", "do it", "fix it"), because
  unrequested edits cost review time and can land on files the user is editing.
- **No git writes unless explicitly asked** (`add`, `commit`, `push`, `stash`, `reset`, branch changes),
  and do not offer to commit. The user handles commits and pushes.

## Naming conventions (TypeScript / web client and server)

- PascalCase for components, interfaces and type aliases.
- camelCase for variables, functions and methods.
- ALL_CAPS for constants.
- Prefix private class members with an underscore.

Dart code follows the standard Dart style enforced by `flutter analyze` and `dart format`.
