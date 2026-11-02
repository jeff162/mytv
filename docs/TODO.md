# MyTV To-Do List

This document tracks pending tasks, known issues, and future enhancements for the MyTV project. Future agents should review this file when starting new major tasks and add to it when deferring non-critical work.

## Pending Tasks

- [ ] **Remove pre-epoch-millisecond converters at 1.0** (ADR-014): `upgradeBackupTimestamps` in `server/routes/dataIO.ts` (backups older than schema 20) and `src/lib/storageUpgrade.ts` (browser storage written before schema 20) exist only to read text timestamps from before the switch. Drop them, and `convertLegacyTimestampFields` if nothing else uses it, once pre-1.0 backups and browsers are no longer supported.
- [ ] **Server test coverage gaps**: Server tests now exist under `server/tests/` using Node's built-in runner (`npm test`, also run in CI), covering route edits, the sync applier, show utilities (including `getWatchProgress`), and the shared show-parity fixture. The Flutter client has its own suite under `clients/flutter/test/`. Still untested from the May 2026 code-review list:
  - `database-migrations.ts` — especially the v5 split-account/profile path and the v6 `contacts.profileId` rename, since those touch existing rows. Only migration 20 has an upgrade test (`server/tests/timestampMigration.test.ts`, from a schema-19 database); older upgrade paths are not exercised.
  - `server/services/share.ts` — `encryptBundle` / `parseEnvelope` / `decryptBundle` round-trip including the candidate-secret iteration.
  - `src/lib/utils.ts` — `parseTmdbData` normalization against fixture TMDB blobs.
  - `server/updateClause.ts` — `buildUpdateClause` allow-list filtering, including the dropped-keys console.warn path.

- [ ] **Remaining `npm audit` findings (build tooling only)**: After the October 2026 dependency refresh, `npm audit` reports only moderate and low findings, all in tools that run at build time: electron-builder's dependency tree (`@electron/asar`, `glob`, `minimatch`, `ejs`, `rimraf`, `temp` and others) and `workbox-build` through `vite-plugin-pwa` (`@rollup/plugin-node-resolve`, `deepmerge`). None of them ships in the app or runs on the server. `npm audit fix --force` "fixes" them by downgrading to very old electron-builder and vite-plugin-pwa releases, which would break packaging, so don't run it. Recheck when electron-builder or vite-plugin-pwa release updates, and upgrade normally then.

- [ ] **AuthContext profiles fallback narrower than before**: Pre-code-review, `AuthContext.fetchProfiles` fell back to a private `mytv_profiles_cache` localStorage entry on **any** failure (timeout, 5xx, parse error). Post-migration, `api.getProfiles()` only falls back via the shared `mytv_fallback_/api/profiles` cache, which kicks in only when `navigator.onLine === false` or the server returns a 504. On other server errors the call now throws and AuthContext sets `profiles = []`. Rare in practice — the household-LAN deployment basically never hits "server reachable but failing" — but worth knowing if it surfaces. Cleanest fix would be a `cacheOnError: true` option on `fetchWithAuth` so the broader fallback can be opted into per-call. Surfaced during item #5 of the May 2026 review; deferred as low-priority.

- [ ] **Local-device-first household sync roadmap**: HTTPS/PWA caching turned out to be a brittle way to get reliable phone/tablet offline behavior, especially on iOS where local CA trust, exact hostnames, Home Screen install state, and service-worker caching all have to line up. The strategic direction is to make each installed device own a local database. A household server can exist as a sync coordinator, backup target, profile directory, and optional browser frontend, but it should not be required for the installed app to open or manage local state.

  **Intended product shape**

  - A device can open and manage an already-synced library without a network connection.
  - The household server remains useful, but as an optional rendezvous point: profile/device registry, sync operation store, local profile directory, backup target, and optional hosted browser UI.
  - Refresh-on-open is sufficient. Background refresh and push notifications are not required for this app's current behavior.
  - No-auth household mode remains intentionally simple: a new device discovers the server, lists local profiles, joins an existing profile or creates one, then receives/sends that profile's sync operations.
  - A profile may have multiple devices. Devices get stable IDs so sync can identify duplicate replays, self-originated operations, and per-device cursors.
  - Household source sharing is part of sync, but joining a server is not automatic consent to merge a device's local sources into the shared household list. When the server has household sources enabled, each native device should explicitly opt in before it participates in the household source pool.
  - Local sharing/recommendations can be preserved by treating the household server's profile list as the local directory of available users. Contacts can be bootstrapped from local profiles instead of requiring out-of-band invite bundles for people already in the house.

  **Initial sync model**

  - Add a durable operation shape: `operationId`, `deviceId`, `profileId`, `entityType`, `entityId`, `action`, `payload`, `createdAt`, `appliedAt`.
  - Promote the current `mytv_sync_queue` from raw HTTP request replay to first-class domain operations. That keeps the migration incremental: the browser client can keep using the existing API while the operation model is introduced.
  - Add server sync endpoints, `POST /api/sync/push` and `GET /api/sync/pull?since=...`, backed by a SQLite `sync_operations` table.
  - Make operation application idempotent by enforcing unique `operationId`s on both client and server.
  - Track device cursors so each device can ask "what changed since I last synced?" without diffing entire tables.
  - Treat the server's canonical rows as the source of truth for new-client onboarding and too-stale-client recovery. The operation log is recent incremental history for already-connected devices, not permanent history for future clients.
  - Record web/server-originated mutations into the same sync log as device-originated mutations so offline native clients can pull changes made from the server version.

  **Conflict rules to start with**

  - Simple show/profile fields: last-write-wins by operation timestamp, with server receipt time as a tiebreaker. Sources started there, but now use per-concern versions for details, availability, and relationship edits so unrelated source changes do not fight over one row timestamp.
  - Deletes: live rows are hard-deleted for normal app behavior, but sync tombstones are recorded separately so older devices do not resurrect removed rows. Authoritative Flutter snapshot recovery also prunes local rows that are missing from the server snapshot unless they still have pending local edits.
  - Watched progress: current-season/current-episode updates use `progressVersion` plus `baseVersions.progress` so stale offline edits cannot move progress backward; a stale edit may still apply when it moves the watch position farther ahead. Explicit watched/unwatched episode operations remain a future improvement once the watched-set work lands.
  - TMDB metadata and posters: cache/refresh data, not user-owned data. It can be replaced by the newest successful metadata refresh.
  - Recommendations and local sharing: preserve IDs and received/sent state through operations; local household profiles can be discoverable contacts, while external sharing can continue using encrypted bundles.

  **Implementation sequence**

  1. Define operation types and capture them beside today's offline HTTP replay queue. **Started:** `src/lib/syncOperations.ts` now generates stable device IDs and sync operation envelopes.
  2. Add server-side operation storage and push/pull endpoints. **Started:** `sync_operations`, `POST /api/sync/push`, and `GET /api/sync/pull?since=...` exist as an optional companion-server transport.
  3. Add a small in-process operation applier for core entities. **Started:** the server applier handles stable-ID operations for shows, sources, recommendations, and contacts, records delete tombstones to prevent stale resurrection, and retains unsupported operations for future clients.
  4. Add explicit device registration and per-profile device cursors. **Started:** `sync_devices` stores registered devices and `lastPulledSequence`; clients acknowledge the cursor through `PATCH /api/sync/devices/:deviceId/cursor` after they have applied pulled operations and persisted their local cursor. Pulling alone does not advance the durable device cursor, so a crash between response receipt and local apply can replay safely.
  4a. Add sync-log retention and stale-cursor recovery. **Partly implemented:** pull responses include `firstRetainedSequence`, `snapshotRequired`, and `deviceInactive`, so a client whose cursor is older than retained history or whose device was absent beyond the active-device window can reconcile from the canonical snapshot. Cursor ACK now purges operations at or below the minimum acknowledged cursor across active devices; `MYTV_SYNC_DEVICE_ACTIVE_DAYS` controls which devices hold the floor, defaulting to 30 days. Inactive-device pushes and apply-level rejected operations are rejected server-side instead of applied, and Flutter records a small local rejected-operation report before refreshing from pull/snapshot data. **Remaining:** client UX for explaining that a device was refreshed from the server and deciding whether old local queued edits should be surfaced for user review instead of discarded.
  5a. ~~Temporary web transition harness~~ **Removed:** `src/lib/localLibrarySync.ts` (gated by `mytv_local_first_library=1`) let the React client exercise `/api/sync/*` before Flutter could. Flutter now covers sync with fuller conflict and rejected-operation handling, and the harness had drifted behind the server's rules (no progress versions, refused edits ignored), so it and the web's unused sync API wrappers were deleted.
  5b. Build the **real local database adapter in Flutter** (SQLite-backed, app-owned storage), then route native client reads/writes through it plus sync operations instead of direct server reads. **Complete foundation:** `clients/flutter/` includes native scaffold with all core infrastructure: typed sync API client stubs (`/api/sync/*`), SQLite local-store tables + queue (`lib/src/local/local_database.dart`), pull/apply + push queue sync service (`lib/src/sync/local_sync_service.dart`), app-managed client config persistence with defaults, session bootstrap against `/api/config` + `/api/profiles` with active-profile persistence (`lib/src/session/session_bootstrap.dart`), auth service with account identity + token persistence (`lib/src/auth/auth_service.dart`), persisted per-device sync identity (`lib/src/device/device_identity_service.dart`), lightweight on-focus scheduler for sync/date-rollover/TMDB-refresh (`lib/src/scheduler/scheduler_service.dart`), TMDB metadata refresh via server-side `/api/shows/refresh` plus local show rehydration, initial timestamp-based last-write-wins handling for recommendations/contacts, per-concern show progress conflict handling, per-concern source conflict handling for details/availability/relationships, authoritative snapshot pruning for stale-device recovery, and first local CRUD slices for shows, sources, recommendations, and contacts on the Flutter home screen (including recommendation updates and richer show/source/contact editing). **Remaining:** broader entity-specific conflict rules outside shows/sources and maintainability refactor of `lib/main.dart` into smaller units. Note: scheduled tasks run on startup and when the app gains focus; no background threads or native schedulers needed.
  5c. Add explicit household-source participation for native clients. **Complete for the current sync slice:** Flutter caches the server account settings and exposes a device-local `sources.useHouseholdSources` opt-in when the connected server has household sources enabled. First opt-in performs an explicit merge: same-name household rows become the local canonical copy, missing household rows are pulled into the active local profile, and local-only source names are pushed to the server household list through `/api/sync/push`. Regular sync leaves queued source operations local while the connected server has household sources enabled and the device opt-in is off; non-source sync continues. Duplicate-name, stale, and invalid relationship source sync operations are rejected on the server and reconciled on the client so rejected local duplicates do not linger.
  6. Build a Flutter native client track (iOS, Android, Windows, Linux) as the primary installed client runtime and run parity testing there. Pending share inbox rows should move off server-only transport assumptions as Flutter data ownership hardens.

  The goal is not to make the household server disappear. It remains a good simple sync hub, especially for multiple independent household users who each have multiple devices. The important change is that the app should not need that server to be reachable in order to load and manage local state.

- [x] **Removed HTTPS compatibility path**: The optional LAN HTTPS/certificate workflow was retired. The server now runs HTTP-only and local-first progress focuses on native client data ownership plus sync, not PWA certificate setup.

- [ ] **Optional source duplicate review UI**: Native household-source opt-in currently treats same-name household rows as canonical. That keeps the first sync deterministic and prevents duplicate provider rows from spreading through the household list. If this feels too blunt in real use, add a later review/merge UI that lets the user compare local-vs-household source details before adopting the household row. This is a product recovery/clarity enhancement, not a blocker for the current sync correctness slice.

- [ ] **Flutter Settings utility parity**: The Flutter Settings tab now has the same top-level shape as the server version — app settings plus utility entry points — and the prior device/server diagnostic controls live under **Local Configuration**. The remaining parity work is to replace the temporary **Manage Sources** and **Manage Data** utility pages with full native equivalents of the server-side source manager and import/export manager. Source CRUD already exists in the Library tab, and device reset exists in Manage Data, but the dedicated manager workflows still need to be ported intentionally instead of duplicated casually.

- [ ] **Flutter Home/Library parity audit**: The Home and Library conversion should be tracked against the explicit matrix in `docs/flutter-home-library-parity.md`. The server/web version remains the reference for show-management behavior and interaction shape; Flutter differences are acceptable only when they are documented as intentional platform/local-first differences. Watch Now now uses the shared update-progress dialog, and the Flutter update-progress dialog has metadata-backed season, episode, and service pickers. Library membership and ordering are now held to the shared fixture. Watch Now and Library have had their visual passes. The immediate next targets are the Recs and Settings visual passes (see the parity doc's "Next Implementation Order"), sync investigation for profile placement drift, the external share project below, and Library source-manager parity.
- [ ] **Flutter external share and native share sheet**: Flutter's Library card Share only sends to profiles on the household server. The web's share screen also builds an encrypted share code ("External", its default) that you send by any messaging app and a friend pastes into Import. Flutter should get the same, plus the phone's native share sheet, which is an intentional difference from the web.

  Flutter keeps a local copy of the profile's share secret (`architecture.md`, "Share secrets"), which is the key for these codes. A profile created on a device before migration 21 has no secret; recreate it (it is test data).

  **Steps**, in this order:
  1. ~~Port `encryptBundle` / `parseEnvelope` to Dart with a shared test vector.~~ Done: `lib/src/recommendations/share_bundle.dart`, held with the server to `test/fixtures/share-bundle.json`. Decrypting stays with import, in the Recs pass.
  2. ~~Port the web `ShareModal` flow.~~ Done: Library share mode and `lib/src/recommendations/share_sheet.dart` (Friends, the default, and Household). Bundle Ready lists the code's readable contents in both clients rather than the code itself; the web draws it from the `bundle` that `/api/share/bundle` returns with the code.
  3. ~~Add `share_plus`.~~ Done: `lib/src/device/native_share.dart`. Bundle Ready gains Share Message above Copy, and the review dialog's share button opens the share sheet instead of copying. Android, iOS, macOS and Windows get the sheet; Linux (where `share_plus` only offers a mailto link) and a sheet that fails to open fall back to Copy.

  **Left for the Recs pass**: importing share codes in Flutter, and sending friend invites from Flutter (secrets are exchanged on the web only today). The web's optional "Tag Friends" step is left out of Flutter until "Sent history" below is designed, because it exists to feed that.
- [ ] **Sent history ("already sent to whom")**: Sharing is meant to remember which shows went to which person, so the same recommendation is not sent to someone twice. Neither share path does this today.
  - Household sends create an inbox entry for each recipient (`pending_recommendations`: sender, recipient, show ids, date, status), so the server knows who got what, but nothing on the sender's side reads it, and sending again creates a second entry.
  - Friends shares (encrypted codes) record "Tag Friends" choices in `sent_recommendations`. The web picker once hid shows already sent to the selected friends; that filter was removed when friend picking moved after show picking, so the tags are now written and never read. `GET /api/share/sent` could not find them anyway: it looks rows up by recommendation id, while the share route stores show ids.

  Direction so far: no sent history on the Library page. It belongs in the Share flow, which opens from both Library and Recs, possibly as an extra screen after recipients are chosen that appears only when some of them already received some of the selected shows. Still to decide: that screen's shape, one record shared by both paths, and how Flutter stores and syncs it (the Friends path works offline).
- [ ] **Flutter visual leftovers from the Watch Now pass**: (1) bottom navigation labels are title case; the web shows them uppercase (HOME, LIBRARY, RECS, SETTINGS). (2) The web supports dark mode; Flutter has only the light theme. `buildMyTvTheme` and `MyTvColors` are the place to add a dark variant, and the hard-coded colors in ported widgets would need to move to theme lookups first.
- [ ] **Linking or merging two copies of the same person**: a device-local profile and a server profile for the same person (a phone's "Jamie" and the server's "Jamie") stay separate today; `architecture.md` leaves linking/merging as future work on ids. A merge has to keep one of the two share secrets, and friends invited with the other one need a new invite, so the merge UI should make that choice visible rather than pick silently.
- [ ] **Flutter cannot send the device join password**: a server with `MYTV_DEVICE_JOIN_PASSWORD` set refuses device-origin profile creation and new sync devices without the password (`server/deviceJoinAuth.ts`), and Flutter has no way to enter or send it. So creating a server profile from Flutter, adding a device profile to the server, or syncing a new device all fail on such a server.
- [ ] **Flutter server banner can say "online" after the server stops**: the banner's online/offline comes from the last session load (`session.instanceId`, read when the home snapshot reloads at startup and after most actions), not from a live check, and a failed sync does not update it. After the server stops it keeps saying "online" until something reloads the snapshot. Decide whether a failed sync or request should mark the session offline, or the banner should check on its own. Profile creation no longer depends on it: an unreachable server falls back to a device-only profile.
- [ ] **Deleting a profile on the server leaves pieces behind**: `DELETE /api/profiles/:id` removes the profile's shows, recommendations and contacts, but records nothing for sync, and leaves its sources, sync log entries and device records (`sync_devices`). A device that has the profile finds out only when its next sync is refused; Flutter then keeps the profile on the device with its data (`SyncOrchestrator._keepOnDeviceOnly`). Decide whether the delete should also clear those tables, and whether devices should learn of it directly rather than through a refused sync.
- [ ] **No duplicate check for manually entered shows**: Add Show marks and blocks search results already in the library (by TMDB id) in both clients, but a show entered by hand, skipping search, is never checked against existing titles. Decide whether to warn on a title match, since manual titles may legitimately repeat.
- [ ] **Library archive edge cases**: two small gaps in both clients, left as-is for now. (1) Ties in last-watched time within "Finished Early" have no defined order: the web falls back to server `updatedAt DESC` order, Flutter to title order (and Dart's sort is not stable for longer lists). A title tie-break in both helpers would settle it. (2) An archived show whose status is neither `archived` nor `completed` (for example after sync drift) is counted in the Archive tab but appears in neither group, so it is invisible. Decide whether it should show under one of the groups.

- [ ] **Device/profile/server settings ownership cleanup**: The intended long-term model is that profiles are stable identities, not "local" or "server" types. A profile can exist on one device, multiple devices, the server, or all of those places; device/server labels describe where copies currently live. Device-owned settings should stay local to the installed app copy, while server/account settings should describe shared household behavior. Current examples: Flutter's **Search for Matches When Adding Shows** is a device-local preference, **Household Sources** is a device-local opt-in gated by the connected server's household-source capability, and **Local Configuration** owns device name/server connection/TMDB/debug controls. Future server settings should add a **Manage Devices** utility so the household server can show connected devices, last-seen/sync information, and which profiles each device has joined.

- [ ] **Flutter sync transport policy controls**: Flutter now runs opportunistic debounced sync after local mutations and on app resume, with automatic offline backoff and manual sync bypass. The remaining transport-policy layer is product/platform work: decide whether to expose a "Sync over cellular" setting, add network-change hooks where the platform allows them without heavy permissions, and surface clearer user feedback when automatic sync is backing off.

- [ ] **Watched-set model + TVmaze fallback + cross-provider reconciliation**: Three changes that share a root cause — TMDB's `currentSeason`/`currentEpisode` position counter is brittle in three real-world cases the app currently handles badly:
  1. A surprise special drops between seasons (The Bear 2026: TVmaze lists as S5E1, IMDb lists as S4E11, TMDB hasn't surfaced it yet at the time of writing).
  2. A user wants to watch a special mid-season without redirecting their "Up Next" pointer.
  3. TMDB eventually catches up and re-numbers, silently shifting what "S5E1" refers to.

  The position model can't represent (1)–(3) cleanly. A watched-set model can.

  **Watched-set data model**

  New table `watched_episodes`:

  ```sql
  CREATE TABLE watched_episodes (
    id TEXT PRIMARY KEY,
    userId TEXT NOT NULL,
    profileId TEXT NOT NULL,
    showId TEXT NOT NULL,
    seasonNumber INTEGER NOT NULL,
    episodeNumber INTEGER NOT NULL,
    -- Stable cross-provider key when available. IMDb episode IDs are
    -- the closest thing to a universal episode identifier; TMDB
    -- exposes them via /tv/{id}/season/{n}/episode/{m}/external_ids,
    -- TVmaze via the episode's externals.imdb. Brand-new episodes
    -- often lack one until IMDb's editors process the show.
    imdbEpisodeId TEXT,
    -- Provider that surfaced this episode at watch-time. Used during
    -- reconciliation to decide which numbering to trust.
    sourceProvider TEXT NOT NULL,   -- 'tmdb' | 'tvmaze'
    airDate TEXT,
    title TEXT,
    watchedAt INTEGER NOT NULL,     -- epoch milliseconds (ADR-014)
    UNIQUE (showId, seasonNumber, episodeNumber)
  );
  CREATE INDEX idx_watched_episodes_show ON watched_episodes (showId);
  CREATE INDEX idx_watched_episodes_imdb ON watched_episodes (imdbEpisodeId) WHERE imdbEpisodeId IS NOT NULL;
  ```

  `currentSeason`/`currentEpisode` on `shows` become **derived** state, computed from the watched-set and the show's regular-season episode list:

  ```text
  Up Next = min(season+episode) of regular-season episodes (season > 0) NOT in watched-set
  ```

  Specials (season 0) and named-but-non-regular seasons are excluded from "Up Next" by default. A future per-user toggle can change that.

  **Migration**

  Migration v9 seeds `watched_episodes` from existing `currentSeason`/`currentEpisode`: for each show row, every regular-season episode `(season, episode)` where `season < currentSeason OR (season === currentSeason AND episode <= currentEpisode)` is inserted. `sourceProvider = 'tmdb'`; `imdbEpisodeId` left NULL (a background backfill job can hydrate it later).

  Existing `currentSeason`/`currentEpisode` columns stay on `shows` for backward compatibility with the optimistic-update path and as a fast-path cache, but the server recomputes them from `watched_episodes` on every read so they can't drift. Server-side helpers in `server/services/watched.ts`:

  - `getNextEpisode(profileId, showId)` → `{ season, episode }` or `null` if caught up
  - `getWatchedProgress(profileId, showId)` → `{ aired, watched, unwatched }`
  - `markEpisodeWatched(profileId, showId, { season, episode, sourceProvider, imdbEpisodeId? })` — idempotent INSERT OR IGNORE
  - `markWatchedThrough(profileId, showId, { season, episode })` — bulk insert every regular episode at or before this position

  **Client helper rewrites in `src/lib/utils.ts`**

  - `getNextEpisodeString` — read from `show.watched` (a new field on the API response) instead of incrementing `currentEpisode`
  - `getWatchProgress` — `aired - watched.length` instead of position arithmetic
  - `isFullyWatched` — `unwatched === 0 && status !== 'Returning Series'`
  - `hasNewContent` — true when `aired > watched.length` (modulo the existing notification-fatigue caveats)
  - `markWatched` in `LibraryContext` — adds one episode rather than mutating position

  **Update-progress modal: two-action picker**

  Today: pick a `(season, episode)` and Save sets `currentSeason`/`currentEpisode`.

  After: same picker, two buttons:

  - **Watched up to here** (preserves today's semantic — every regular-season episode at or before this becomes watched)
  - **Just this one** (additive — marks only the picked episode watched, doesn't touch the rest)

  Default highlighted button stays "Watched up to here" so the 95% case is one decision-point.

  The main "Watched" button on WatchNow rows keeps doing exactly what it does today (mark next-in-sequence), so the muscle-memory flow doesn't change.

  **TVmaze advance scout**

  Once watched-set lands, TVmaze becomes a useful tipster for the "TMDB hasn't caught up" case. Background job (weekly is enough — caught-up users aren't impatient):

  - For each show where `status === 'caught-up' AND lastAiredDate within 24 months`:
    - Resolve the show's IMDb ID (from `tmdbData.external_ids.imdb_id`; backfill via `/tv/{id}/external_ids` if missing).
    - Query TVmaze `GET /lookup/shows?imdb=tt...` → `_embed=episodes` or follow-up `/shows/{id}/episodes`.
    - For each TVmaze episode whose air date is in the past and whose `(seasonNumber, episodeNumber)` is not already in `watched_episodes` AND not already known to TMDB's seasons array: insert a row into a new `tvmaze_known_episodes` table (or just bump `lastAiredDate` to trigger the existing "new content" badge with a flag indicating provider).
  - Surface in the new-content badge as `New ep available (TVmaze)` so the user knows it's not yet TMDB-confirmed.

  TVmaze API requires no key and has no published rate limit, but the README's "do not abuse" line warrants weekly rather than daily.

  **Cross-provider reconciliation**

  When TMDB eventually lists an episode that TVmaze already surfaced, reconciliation runs (during the daily TMDB refresh):

  1. For each TVmaze-sourced episode in `watched_episodes` for this show, look up its IMDb ID in TMDB's season-episode list (TMDB exposes IMDb IDs per episode via `external_ids`).
  2. If a match is found at a **different** `(seasonNumber, episodeNumber)` than the TVmaze record stored — i.e. numbering shifted (The Bear special: TVmaze S5E1 → TMDB S4E11 or S0E5) — **do not silently re-map**. Surface a per-show prompt: "TMDB has reorganized episodes for *The Bear*. You marked S5E1 (TVmaze: *Gary*) watched — TMDB now lists this as S4E11. Apply TMDB's numbering? [Apply / Keep TVmaze numbering]". On Apply, update the row's `seasonNumber`/`episodeNumber` and flip `sourceProvider` to `'tmdb'`.
  3. If no IMDb ID is available on either side, fuzzy match on air-date (±2 days) + title similarity. If multiple candidates, surface the prompt.
  4. If no match found at all, leave the TVmaze row in place — TMDB still hasn't caught up.

  Treat TMDB as source of truth when it agrees; treat TVmaze as advance rumor when it doesn't. The prompt is the only thing that resolves an ambiguity, and it's small and infrequent enough to be acceptable UX rather than silent breakage.

  **Rollout sequencing**

  Do this in three PRs so each is reviewable:

  1. **Schema + helpers**: Migration v9, `server/services/watched.ts`, helper rewrites in `utils.ts`, derived `currentSeason`/`currentEpisode` on read. Tests for the helpers (the test-framework TODO above is a prerequisite to land cleanly). UI keeps using `currentSeason`/`currentEpisode` as before.
  2. **Update-progress modal**: two-action picker, plus the optional "include specials in chronological order" toggle if you want it.
  3. **TVmaze fallback + reconciliation**: the new background job, the per-provider badge styling, the reorganization prompt.

  Each PR is independently shippable. Splitting like this also lets PR #1 prove out the watched-set model with no UX change before any user-visible behavior shifts.

- [ ] **Move .env runtime controls into app-managed config surfaces**: As native clients become primary, environment-only toggles are no longer sufficient for day-to-day setup. We need a migration path where server and client runtime settings are represented as versioned app config models (with sane defaults), editable in-app, and persisted in app-owned storage. `.env` should remain available as an operator override/bootstrap mechanism, but not the only configuration surface.

  Initial split to implement:

  1. **Server-owned config** (host-level): port/mDNS/authorization mode/logging and other process knobs remain server-scoped, with API exposure for read/update where safe.
  2. **Client-owned config** (device-level): server base URL/discovery preference/profile bootstrap/feature flags live in the native app database/preferences.
  3. **Compatibility layer**: startup reads `.env` + stored config and applies deterministic precedence so upgrades are predictable.

- [ ] **(Under consideration) Push household sources out to all profiles**: When household-sources mode is on, there's currently no in-app way to write the shared list back to each profile's per-profile list. Disabling household mode restores each profile's pre-household list (which may be stale) rather than seeding from the household snapshot — that's the intentional non-destructive behavior. An optional explicit action — a button in Settings near the household toggle, visible only when household mode is on — would copy the current household source list into every profile (new UUIDs, intra-set alias / provider links remapped), replacing each profile's existing per-profile list after a confirmation step. Skipped during the May 2026 household-toggle rework because "either way is fine" per the design discussion; revisit if a real use case surfaces — e.g. a user curates the household list for a while, then wants to keep that list as everyone's per-profile baseline before turning household mode off.

- [ ] **Backup migration via scratch database**: At present, every database in the wild is at the same schema version (v12), so importing a backup is always a same-version restore and nothing needs migrating. The first schema change that isn't backwards-compatible with verbatim restore (a column rename, a row fan-out, anything where the bytes-on-disk for v_N data wouldn't sit cleanly in a v_(N+1) schema) is the trigger point for this work.

  **The plan.** Pre-built infrastructure is already in place:

  - Backups carry `schemaVersion` and `exportedAt` fields ([server/routes/dataIO.ts](../server/routes/dataIO.ts)).
  - `buildBaseSchema(db)` in [database-migrations.ts](../database-migrations.ts) constructs the current baseline schema from an empty database. Today that baseline is v12; it'll move forward as old migrations get retired. It's the lineage anchor: any later schema version is reached by calling this function and then applying migrations forward to that version.
  - `applyMigrations(db, targetVersion?)` accepts an optional target so a caller can run a partial slice of the ladder — `applyMigrations(scratchDb, BASE)` is a no-op when the scratch DB is already at the base, and `applyMigrations(scratchDb, BASE + k)` runs the next k migrations.

  **Orchestration to write.** A new function, probably `restoreBackupViaScratch(backup)` in dataIO.ts:

  1. Open a scratch SQLite database (`new Database(':memory:')` or a temp file).
  2. Call `buildBaseSchema(scratchDb)`. The scratch DB is now at the current baseline.
  3. If `backup.schemaVersion > baseline` (future case): `applyMigrations(scratchDb, backup.schemaVersion)`. Now the scratch DB matches the backup's schema.
  4. Bulk-insert the backup's rows verbatim into the scratch DB — schemas match, no transforms needed.
  5. `applyMigrations(scratchDb)` to bring the scratch DB to LATEST. Each migration's data-transformation logic runs against real rows (the v_N → v_(N+1) transforms are exactly what the SQL ladder was designed for).
  6. Read every row out of the scratch DB and apply to the live DB via the existing replace / merge helpers.
  7. Close and delete the scratch DB.

  **Why this rather than a JS-side row transformer.** The SQL migrations become the single source of truth for data-shape evolution. No parallel codebase to keep in sync; every future migration automatically powers backup migration too.

  **Until this lands.** When the first backwards-incompatible migration ships, the importer should refuse to restore backups with `schemaVersion < <breaking version>` and surface a clear error rather than silently inserting mis-shaped rows. The hint comment near `LATEST_SCHEMA_VERSION` in [database-migrations.ts](../database-migrations.ts) is the reminder to add that check at the moment it's needed.

- [ ] **Surface "already sent to whom" in the share flow**: We already record who each show has been sent to — `sent_recommendations` (for friend shares) and the implicit equivalent via `received_recommendations` / `pending_recommendations` on the other side for household members. None of that information is surfaced anywhere in the UI today, so the user has to remember (or risks re-sending the same show to the same person).

  **Proposed flow inversion**: pick recipients first, *then* pick shows. Today the user picks shows then optionally picks recipients; flipping that order makes the recipient set available at the moment we're filtering the show list, so we can hide shows already sent to everyone in the chosen group.

  - For **household shares**, the recipient set is the other profiles in the account. The picker step is a real choice. After it's confirmed, the show-picker filters out anything already in `pending_recommendations` / `received_recommendations` for *every* selected recipient. If a show has been sent to *some but not all* of the selected recipients, its tile shows a small indicator (e.g., "sent to Alice, Bob") so the user knows they're filling in gaps rather than starting fresh.
  - For **friend (external) shares**, the recipient list is optional — a friend share is "copy this bundle, send it through any channel." When the user skips the recipient-select step, we have no filter target, so the show list is unfiltered (current behavior). When they do tag recipients, we filter the same way as the household case using `sent_recommendations`.

  **Optional flourish — count badge on tiles**: each show tile in the picker (or even in the library view?) could show "shared with N people" as a small badge. Not sure it's actually useful — it's the kind of thing that sounds nice in principle but might just be visual noise. Defer until the recipient-first flow lands; if the data feels relevant once it's actually surfaced in context, the badge is a one-line addition.

  **Open questions worth thinking through before implementing**:

  - Do we surface "already sent" at the *tile* level (each show carries its own indicator) or at the *summary* level (a single line above the show list — "12 shows already sent to all selected recipients; 47 candidates remaining")? The summary is cheaper and less cluttered; the per-tile indicator is more transparent. Could do both.
  - Acceptance vs. send: a friend may have *received* a share bundle but not yet imported it. From our side it's "sent." Is that the right granularity, or do we want to wait for an acceptance signal? For household recommendations we already have a `status` column on `pending_recommendations` (pending / accepted / declined); we could surface that. For friend shares we don't get an acknowledgement signal at all, so "sent" is the only granularity available.
  - Re-sharing intentionally: sometimes you *want* to re-recommend something to nudge a friend. A toggle to "show shares I've already sent" lets the user override the filter when needed.
