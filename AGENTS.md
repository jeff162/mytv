# Agent Instructions for MyTV

This file provides context for AI assistants working on the MyTV codebase.

## Start Here

MyTV has two clients: the original React web app served by a Node/Express household server, and a Flutter native client in `clients/flutter/` that is becoming the primary installed app. The Flutter app keeps its own local SQLite database, works without a server, and syncs a profile with the household server when one is connected. The web app is the behavioral reference: Flutter is a port of its show-management rules, not a reinterpretation.

Before starting non-trivial work, read [docs/PROJECT_OVERVIEW.md](docs/PROJECT_OVERVIEW.md) and follow its "Suggested Reading Order". It explains the product direction, the sync design, current status, and the reasoning behind settled decisions, and it points to the more detailed documents listed under [General Information](#general-information).

## Development Philosophy

### 1. Comprehensive Solutions over One-Off Fixes

When asked to implement a feature or fix a bug, identify the underlying root cause and correct the system as a whole rather than patching the immediate symptom. For example:

- If asked to handle a specific shutdown signal (like SIGINT), proactively handle all standard termination signals (SIGTERM, SIGHUP).
- If fixing a responsive CSS issue, assess the structural CSS for related or systemic layout bugs instead of just adding a mobile breakpoint.

### 2. High-Quality Production Mindset

Treat this as a high-quality production application. Anticipate edge cases, maintain strict type compliance, ensure accessibility, and always follow security best practices.

### 3. Proactive Improvement

If fulfilling a request uncovers technical debt, a duplicated pattern, or a brittle feature, address it globally.

### 4. Maintainability over Cleverness

Prefer clear behavior and readable code over clever or overly abstract solutions. Preserve existing product conventions unless there is a deliberate reason to change them. Interfaces should support natural workflows.

### 5. Decision Rigor Matches Risk

Calibrate care to blast radius. Reversible and user-visible changes can move quickly with clear reporting. Low-observability, hard-to-reverse, or high-cost changes require explicit verification and conservative choices.

### 6. Workflow Guardrails

- Do not run git write operations (`git add`, `git commit`, `git push`, `git reset`, `git revert`, branch rewrites) unless the user explicitly asks for that action.
- Default delivery flow is: implement changes, run relevant validation, report results, and stop.
- If a change introduces uncertainty about scope or behavior, surface options instead of silently choosing a risky path.

## AI Collaboration & Code Quality

### 1. Code Commenting

- Comment **systems and intent**, not individual lines.
- Place comments at **system entry points** (top of module, key function, or complex logic).
- Do not comment simple CRUD, structural UI narration (e.g., "Render Header"), or obvious logic.

### 2. Keeping Documentation Updated

- If a change introduces or alters a shared system, persistence rule, UI pattern, or invariant, **update the relevant markdown files** so future agents understand the new architecture. Typical homes: `docs/architecture.md` (detailed rules), `docs/decisions.md` (a new or reversed architectural decision), `docs/sync-scenarios.md` (sync behavior), `docs/flutter-home-library-parity.md` (parity rows), `docs/ui-patterns.md` (web UI conventions), `docs/PROJECT_OVERVIEW.md` (only when direction or status changes at a high level), or this `AGENTS.md` file.
- **Context Over Dictates**: When updating documentation, capture the *why*, the thought process, and the intended behavior rather than just writing out rules (e.g. "Do this", "Don't do that"). Provide context so future agents can make the right decisions when maintaining or extending functionality.
- When docs and implementation diverge, resolve the mismatch as part of the work or explicitly flag the discrepancy.

### 3. Component Strategy & Architecture

- Prefer reusing shared components and transient interactions over duplicating page-specific variants.
- Assume optimistic UI is acceptable when it keeps local interaction smooth and failures are low-risk.
- Review `docs/architecture.md` and `docs/ui-patterns.md` before implementing major structural changes.
- Do not modify shared components as a page-specific workaround. Either extend shared behavior with a clear contract or keep the change local.

### 4. Commenting Signal Quality

- Prefer a few high-value comments that explain system intent, constraints, and invariants.
- Avoid line-by-line narration and redundant comments that restate obvious code.

### 5. Refactor With Purpose

- Prioritize code quality and clear ownership, but do not split code into smaller pieces unless the decomposition removes real duplication, reduces risk, or makes a shared behavior easier to reason about.
- Stop refactoring when the remaining change is mostly structural churn or stylistic preference rather than a concrete maintainability gain.
- Treat smaller helpers as a tool, not an end state.

## General Information

- `docs/PROJECT_OVERVIEW.md`: orientation, product model, current status, and design rationale. Start here.
- `docs/architecture.md`: detailed architecture, backend patterns, sync rules, and notification systems.
- `docs/decisions.md`: architecture decision log and why each decision was made.
- `docs/sync-scenarios.md`: end-to-end sync scenarios for manual validation and test planning.
- `docs/flutter-home-library-parity.md`: row-by-row parity checklist between the web and Flutter Home/Library screens. Close rows here rather than relying on broad "make it match" statements.
- `docs/ui-patterns.md`: web UI rules, modal construction, and Tailwind usage.
- `docs/DEVELOPMENT.md`: setup and verification commands for the server, web app, and Flutter client.
- `docs/RELEASE.md`: release and distribution checklist.
- `docs/TODO.md`: pending tasks, known issues, and future enhancements. Agents should check and update this file when deferring non-critical work.

## Developer Notes

### Web client (`src/`)

- When adding new components, use **Tailwind CSS 4** utility classes.
- Use **Motion** (`motion/react`) for layout transitions.
- All icons must come from **lucide-react**.
- Ensure any new environment variables are added to `.env.example`.
- Build-time constants sourced from `package.json` (e.g. `__APP_VERSION__`, `__APP_REPO_URL__`) are wired through `vite.config.ts`'s `define` block and declared in `src/vite-env.d.ts`. Never hardcode the version or repo URL in components — surface a new `__APP_*__` constant from there instead so `package.json` stays the single source of truth.

### Flutter client (`clients/flutter/`)

- For any change to Watch Now, Library, show dialogs, or show-state rules, read the matching web implementation first (see `docs/flutter-home-library-parity.md` for the reference files). `ShowPayloadHelper` mirrors the web rules in `src/lib/utils.ts`; its tests should come from web behavior cases, not from the current Flutter code.
- `test/fixtures/show-parity.json` is a shared behavior contract read by both `server/tests/showParityFixtures.test.ts` and `clients/flutter/test/show_parity_fixtures_test.dart`. When show-classification behavior changes, add or update a fixture so both clients are held to the same expected result.
- Shared workflows (for example update progress, archive, add show) should use one Flutter component from both Home and Library rather than page-specific variants.
- Local mutations write to SQLite and queue a sync operation first; never make an ordinary user action depend on the server being reachable.
- Before handing off, run `dart format lib test`, `flutter analyze`, and `flutter test` from `clients/flutter/` (details in `docs/DEVELOPMENT.md`).
