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

- [ ] **AuthContext profiles fallback narrower than before**: Pre-code-review, `AuthContext.fetchProfiles` fell back to a private `mytv_profiles_cache` localStorage entry on **any** failure (timeout, 5xx, parse error). Post-migration, `api.getProfiles()` only falls back via the shared `mytv_fallback_/api/profiles` cache, which kicks in only when `navigator.onLine === false` or the server returns a 504. On other server errors the call now throws and AuthContext sets `profiles = []`. Rare in practice — the household-LAN deployment basically never hits "server reachable but failing" — but worth knowing if it surfaces. Cleanest fix would be a `cacheOnError: true` option on `fetchWithAuth` so the broader fallback can be opted into per-call. Surfaced during item #5 of the May 2026 review; deferred as low-priority.
