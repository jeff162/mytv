# Agent Instructions for MyTV

This file provides context for AI assistants working on the MyTV codebase.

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

## AI Collaboration & Code Quality

### 1. Code Commenting

- Comment **systems and intent**, not individual lines.
- Place comments at **system entry points** (top of module, key function, or complex logic).
- Do not comment simple CRUD, structural UI narration (e.g., "Render Header"), or obvious logic.

### 2. Keeping Documentation Updated

- If a change introduces or alters a shared system, persistence rule, UI pattern, or invariant, **update the relevant markdown files** (`docs/architecture.md`, `docs/ui-patterns.md`, or this `AGENTS.md` file) so future agents understand the new architecture.
- **Context Over Dictates**: When updating documentation, capture the *why*, the thought process, and the intended behavior rather than just writing out rules (e.g. "Do this", "Don't do that"). Provide context so future agents can make the right decisions when maintaining or extending functionality.

### 3. Component Strategy & Architecture

- Prefer reusing shared components and transient interactions over duplicating page-specific variants.
- Assume optimistic UI is acceptable when it keeps local interaction smooth and failures are low-risk.
- Review `docs/architecture.md` and `docs/ui-patterns.md` before implementing major structural changes.

## General Information

For details on the architecture, backend patterns, and notification systems, see `docs/architecture.md`.
For details on UI rules, modal construction, and Tailwind usage, see `docs/ui-patterns.md`.
For pending tasks, known issues, and future enhancements, see `docs/TODO.md`. Agents should check and update this file when deferring non-critical work.

## Developer Notes

- When adding new components, use **Tailwind CSS 4** utility classes.
- Use **Motion** (`motion/react`) for layout transitions.
- All icons must come from **lucide-react**.
- Ensure any new environment variables are added to `.env.example`.
- Build-time constants sourced from `package.json` (e.g. `__APP_VERSION__`, `__APP_REPO_URL__`) are wired through `vite.config.ts`'s `define` block and declared in `src/vite-env.d.ts`. Never hardcode the version or repo URL in components — surface a new `__APP_*__` constant from there instead so `package.json` stays the single source of truth.
