# Contributing to MyTV

Thanks for your interest. MyTV is a hobbyist-scale project, so the contribution process is intentionally lightweight.

## Before you start

- Read [docs/PROJECT_OVERVIEW.md](./docs/PROJECT_OVERVIEW.md) first. It explains how MyTV is put together, how sync works, and why the major design decisions were made, and it ends with a suggested reading order for the rest of the docs.
- Open an issue (or comment on an existing one) before sinking time into anything more than a small fix. This protects you from working on a change that won't land — e.g., something already in progress, or a direction the project isn't taking.
- For a quick fix (typo, small bug, missing null check, etc.) feel free to skip straight to a PR.
- Look at [docs/backlog](./docs/backlog/README.md) before proposing a new feature — it captures both planned work and explicitly-deferred ideas with reasoning attached.

## Development setup

Full setup instructions live in [docs/DEVELOPMENT.md](./docs/DEVELOPMENT.md). Quick version:

```bash
git clone <your fork>
cd mytv
npm install
cp .env.example .env   # then add your TMDB key
npm run dev
```

The app comes up at `http://localhost:3000`. Hot reload is on for both the React frontend and the Express server.

Before your first commit, create `notes/personal-data-terms.txt` with your own names, email addresses and other details to keep out of the repository, one per line. Git ignores the file, and the pre-commit hook checks your changes against it. It can be empty, but commits fail without it.

## Conventions

- **TypeScript everywhere**, including server code (executed via `tsx`). No JavaScript except in `.cjs` config files.
- **`npm run lint`** runs `tsc --noEmit` — the typecheck *is* the lint. PRs must pass it.
- **Tests**: `npm test` runs the server tests (Node's built-in runner); the Flutter client has its own suite. Known coverage gaps are listed in [docs/backlog/misc.md](./docs/backlog/misc.md#server-test-coverage-gaps), and PRs that fill one are welcome.
- **Database schema changes** must go through the migration ladder in [database-migrations.ts](./database-migrations.ts). See [docs/architecture.md](./docs/architecture.md) ("Schema evolution") for the conventions — particularly the rule that migrations evolve a v_(N-1) DB and don't construct tables from empty (that's `buildBaseSchema`'s job).
- **Comments**: explain *why*, not *what*. Identifiers should already convey what; comments should capture intent, constraints, and non-obvious tradeoffs that would otherwise be lost.

## Pull requests

- Keep PRs small and focused. One change per PR makes review tractable and lets unrelated work proceed independently.
- The PR description should explain *why* the change is needed and call out any user-visible behavior shift, schema change, or new dependency.
- If your change touches the data model (schema, backup format, share-bundle envelope), update the relevant section of [docs/architecture.md](./docs/architecture.md) in the same PR.
- For UI changes, include a screenshot or short clip in the PR description — describing visual changes in prose is hard.

## AI-assisted contributions

Contributions made with the help of AI tools are welcome. [AGENTS.md](./AGENTS.md) and [CLAUDE.md](./CLAUDE.md) carry project-specific context for those tools — if you're using one, point it at those files. The usual contribution requirements still apply: you understand the change, you've verified it works, and the typecheck passes. Don't open PRs for code you haven't read.

## Code of Conduct

This project follows the [Contributor Covenant](./CODE_OF_CONDUCT.md). Be respectful, assume good faith, focus on the work.

## Questions?

Open a discussion or an issue. For longer-form questions about architecture or where something should live, an issue is fine — the response will become part of the project's record.
