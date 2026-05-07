# MyTV To-Do List

This document tracks pending tasks, known issues, and future enhancements for the MyTV project. Future agents should review this file when starting new major tasks and add to it when deferring non-critical work.

## Pending Tasks

- [ ] **App Icons (Electron / PWA)**: Create and configure proper app icons for the Electron desktop builds and the PWA manifest. Currently, the default Electron icon is used during the packaging process. We need to create an `icon.png`, `icon.icns`, and `icon.ico` in a `build/` directory for `electron-builder` to automatically pick up.

- [ ] **Test framework**: There is no test setup. For an app this size — with crypto in the share bundle, a versioned migration system, and an offline replay queue — a Vitest setup with a handful of repository-level tests would catch a lot. Suggested first targets:
  - `database-migrations.ts` — especially the v5 split-account/profile path and the v6 `contacts.profileId` rename, since those touch existing rows.
  - `server/services/share.ts` — `encryptBundle` / `parseEnvelope` / `decryptBundle` round-trip including the candidate-secret iteration.
  - `src/lib/utils.ts` — `parseTmdbData` normalization and `getWatchProgress` against fixture TMDB blobs.
  - `server/updateClause.ts` — `buildUpdateClause` allow-list filtering, including the dropped-keys console.warn path.

  Outstanding from the May 2026 code-review pass; deferred while the electron branch was in flight.
