# Local-device-first household sync roadmap

HTTPS/PWA caching first looked like a brittle way to get reliable phone/tablet offline behavior, especially
on iOS where local CA trust, exact hostnames, Home Screen install state, and service-worker caching all
have to line up. Served over HTTPS with one hostname, it works, and on iPhone the installed client is
the Flutter app's web build ([ADR-020](../decisions.md), [flutter-web.md](flutter-web.md)). The strategic direction is to make each installed device own a local database. A
household server can exist as a sync coordinator, backup target, profile directory, and optional browser
frontend, but it should not be required for the installed app to open or manage local state.

**Remaining work**, detailed in the implementation sequence below:

- [Devices, the sync cursor and conflicts](#devices-the-sync-cursor-and-conflicts-designed-not-built):
  joining and adding a profile that finish or fail whole, pull-compare-push with collisions shown to the
  user, the gap rule, and removing absent devices' records and old tombstones. It also settles step 4a's
  remaining question about old queued edits.
- Step 5b: broader entity-specific conflict rules outside shows/sources, and splitting `lib/main.dart`
  into smaller units.
- Step 6: the Flutter client track (the Remaining Work list in `docs/flutter-parity.md`).
- Explicit watched/unwatched episode operations, once [watched-episodes.md](watched-episodes.md) lands.

## Intended product shape

- A device can open and manage an already-synced library without a network connection.
- The household server remains useful, but as an optional rendezvous point: profile/device registry, sync
  operation store, local profile directory, backup target, and optional hosted browser UI.
- Refresh-on-open is sufficient. Background refresh and push notifications are not required for this
  app's current behavior.
- No-auth household mode remains intentionally simple: a new device discovers the server, lists local
  profiles, joins an existing profile or creates one, then receives/sends that profile's sync operations.
- A profile may have multiple devices. Devices get stable IDs so sync can identify duplicate replays,
  self-originated operations, and per-device cursors.
- Household source sharing is part of sync, but joining a server is not automatic consent to merge a
  device's local sources into the shared household list. When the server has household sources enabled,
  each native device should explicitly opt in before it participates in the household source pool.
- Local sharing/recommendations can be preserved by treating the household server's profile list as the
  local directory of available users. Contacts can be bootstrapped from local profiles instead of
  requiring out-of-band invite bundles for people already in the house.

## Initial sync model

- Add a durable operation shape: `operationId`, `deviceId`, `profileId`, `entityType`, `entityId`,
  `action`, `payload`, `createdAt`, `appliedAt`.
- Promote the current `mytv_sync_queue` from raw HTTP request replay to first-class domain operations.
  That keeps the migration incremental: the browser client can keep using the existing API while the
  operation model is introduced.
- Add server sync endpoints, `POST /api/sync/push` and `GET /api/sync/pull?since=...`, backed by a SQLite
  `sync_operations` table.
- Make operation application idempotent by enforcing unique `operationId`s on both client and server.
- Track device cursors so each device can ask "what changed since I last synced?" without diffing entire
  tables.
- Treat the server's canonical rows as the source of truth for new-client onboarding and too-stale-client
  recovery. The operation log is recent incremental history for already-connected devices, not permanent
  history for future clients.
- Record web/server-originated mutations into the same sync log as device-originated mutations so offline
  native clients can pull changes made from the server version.

## Conflict rules to start with

- Simple show/profile fields: last-write-wins by operation timestamp, with server receipt time as a
  tiebreaker. Sources started there, but now use per-concern versions for details, availability, and
  relationship edits so unrelated source changes do not fight over one row timestamp.
- Deletes: live rows are hard-deleted for normal app behavior, but sync tombstones are recorded separately
  so older devices do not resurrect removed rows. Authoritative Flutter snapshot recovery also prunes
  local rows that are missing from the server snapshot unless they still have pending local edits.
- Watched progress: current-season/current-episode updates use `progressVersion` plus
  `baseVersions.progress` so stale offline edits cannot move progress backward; a stale edit may still
  apply when it moves the watch position farther ahead. Explicit watched/unwatched episode operations
  remain a future improvement once the watched-set work lands.
- TMDB metadata and posters: cache/refresh data, not user-owned data. It can be replaced by the newest
  successful metadata refresh.
- Recommendations and local sharing: preserve IDs and received/sent state through operations; local
  household profiles can be discoverable contacts, while external sharing can continue using encrypted
  bundles.

## Devices, the sync cursor and conflicts (designed, not built)

### What the user experiences

- **Joining a server profile either finishes or did not happen.** When it finishes, the device holds
  the profile's data and the server knows the device. If it fails partway, the device says joining did
  not work and to try again. A half-joined profile cannot be used, so nothing is ever queued against
  one.
- **Adding a device's profile to the server is one step.** The profile and all its data arrive together,
  and the server knows the device afterwards. Nobody else in the household sees a half-built profile. If
  it fails, the profile stays on the device only and the user is told to try again. A profile the server
  deleted and a device kept is added back the same way, as a new upload.
- **A device sees what changed elsewhere before it sends its own changes.** When one of its pending
  changes collides with a change from elsewhere, the collision is resolved where a rule settles it
  (watched progress moving forward, for example) and shown to the user where it does not, with both
  versions in view. A change never disappears silently into a report.
- **A device that comes back after a long time just syncs, if nothing it needs was lost.** Collisions
  are handled as above. Only when the server no longer holds the changes the device missed is the user
  asked to choose: reload from the server, dropping this device's pending changes, or keep this
  device's copy and stop syncing it.
- **A device the server has forgotten gets the same choice.** The server forgets devices that stay
  away, so it can remove their records.

### How it works

- **The cursor is shared ground.** Each device keeps, per server and profile, the position in the
  profile's sync log up to which it has applied changes. It sends that cursor with every pull and every
  push, so both sides know what the device has seen.
- **Pull, compare, then push.** A sync pulls the changes after the cursor, applies them, and compares
  them with the device's pending changes. Collisions are resolved by rule or by the user before
  anything is sent. The push then carries the cursor, saying "made knowing the log up to here".
- **The server keeps the final check.** If changes after the push's cursor from another device collide
  with the pushed ones (one pushed between this device's pull and push), the server refuses the push
  and the device pulls and compares again. The device's comparison is for the user; the server's
  refusal is what keeps the data right, because every client and the web reach the same data.
- **Collision detail comes from the per-concern versions.** The cursor decides which changes to
  compare; the versions (progress, details, availability, relationships) decide whether two changes
  actually collide. A rating change on one device and a progress change on another touch the same show
  without colliding.
- **The gap rule replaces the time window.** If a device's cursor is older than the oldest change the
  server still holds, the device missed changes that are gone, so comparing would miss collisions and
  the device must reload or keep its copy. How long a device has been away no longer decides this; the
  active-device window (`MYTV_SYNC_DEVICE_ACTIVE_DAYS`) only decides how long an absent device holds
  back purging of the log.
- **Device records can be removed.** Because joining and adding a profile both finish by registering
  the device, the only device that can sync an existing profile without a record is one the server
  forgot. The server treats it like a device with a gap. So a device's record can be removed once it
  has been away longer than the active-device window, and the record list no longer only grows.
- **Tombstones can be pruned with the log.** A tombstone older than the log's purge point protects
  nothing: any device that could still send a stale change to that row has a cursor before the purge
  point and is caught by the gap rule.
- **Restores and wipes stay with generations.** They change rows without going through the log, so the
  cursor cannot see them; [ADR-016](../decisions.md) still covers them.

### Where today's code differs

Found while designing; the implementation plan starts from these.

- **Adding a device's profile is two steps.** `addProfileToServer` (Flutter `session_bootstrap.dart`)
  creates an empty profile with `POST /api/profiles`, then `SyncOrchestrator.uploadAddedProfile` pushes
  the profile's rows as queued creates through `/api/sync/push`. If the push fails, an empty profile is
  left on the server for everyone to see, and the device is unknown until its push lands.
- **Joining does not wait for the first sync.** Picking a server profile (`_activateProfile` in
  `lib/main.dart`) makes it active, then syncs; if the sync fails it shows "Profile selected, but server
  data could not be loaded" and leaves the profile usable, so changes can be queued against a profile
  that never finished joining.
- **Push comes before pull, and conflicts are found only on the server.** A refused change is discarded
  into the rejected-changes report; the device never compares what it pulls with what it has pending.
- **The cursor is sent only on pull.** Push carries no cursor, and an inactive device is recognized only
  by its `sync_devices` row being older than `MYTV_SYNC_DEVICE_ACTIVE_DAYS`, so removing the row today
  would let a returning device's queue through.

### Open questions

- How a collision is shown to the user, and which collisions a rule settles without asking.
- What the user sees when the server refuses a push because of a change that landed mid-sync. Ideally
  nothing, because the device pulls, compares and retries on its own unless a collision needs the user.

## Implementation sequence

1. Define operation types and capture them beside today's offline HTTP replay queue. **Started:**
   `src/lib/syncOperations.ts` now generates stable device IDs and sync operation envelopes.
2. Add server-side operation storage and push/pull endpoints. **Started:** `sync_operations`,
   `POST /api/sync/push`, and `GET /api/sync/pull?since=...` exist as an optional companion-server
   transport.
3. Add a small in-process operation applier for core entities. **Started:** the server applier handles
   stable-ID operations for shows, sources, recommendations, and contacts, records delete tombstones to
   prevent stale resurrection, and retains unsupported operations for future clients.
4. Add explicit device registration and per-profile device cursors. **Started:** `sync_devices` stores
   registered devices and `lastPulledSequence`; clients acknowledge the cursor through
   `PATCH /api/sync/devices/:deviceId/cursor` after they have applied pulled operations and persisted
   their local cursor. Pulling alone does not advance the durable device cursor, so a crash between
   response receipt and local apply can replay safely.

   4a. Add sync-log retention and stale-cursor recovery. **Partly implemented:** pull responses include
   `firstRetainedSequence`, `snapshotRequired`, and `deviceInactive`, so a client whose cursor is older
   than retained history or whose device was absent beyond the active-device window can reconcile from
   the canonical snapshot. Cursor ACK now purges operations at or below the minimum acknowledged cursor
   across active devices; `MYTV_SYNC_DEVICE_ACTIVE_DAYS` controls which devices hold the floor, defaulting
   to 30 days. Inactive-device pushes and apply-level rejected operations are rejected server-side instead
   of applied, and Flutter records a small local rejected-operation report before refreshing from
   pull/snapshot data. **Remaining:** what the user sees of old queued edits, absent devices' records that are
   never removed, and tombstones (`sync_tombstones`) that are never pruned; all three are covered by
   [the cursor design](#devices-the-sync-cursor-and-conflicts-designed-not-built).

5. Client work.

   5a. ~~Temporary web transition harness~~ **Removed:** `src/lib/localLibrarySync.ts` (gated by
   `mytv_local_first_library=1`) let the React client exercise `/api/sync/*` before Flutter could. Flutter
   now covers sync with fuller conflict and rejected-operation handling, and the harness had drifted
   behind the server's rules (no progress versions, refused edits ignored), so it and the web's unused
   sync API wrappers were deleted.

   5b. Build the **real local database adapter in Flutter** (SQLite-backed, app-owned storage), then route
   native client reads/writes through it plus sync operations instead of direct server reads. **Complete
   foundation:** `clients/flutter/` includes native scaffold with all core infrastructure: typed sync API
   client stubs (`/api/sync/*`), SQLite local-store tables + queue (`lib/src/local/local_database.dart`),
   pull/apply + push queue sync service (`lib/src/sync/local_sync_service.dart`), app-managed client
   config persistence with defaults, session bootstrap against `/api/config` + `/api/profiles` with
   active-profile persistence (`lib/src/session/session_bootstrap.dart`), auth service with account
   identity + token persistence (`lib/src/auth/auth_service.dart`), persisted per-device sync identity
   (`lib/src/device/device_identity_service.dart`), lightweight on-focus scheduler for
   sync/date-rollover/TMDB-refresh (`lib/src/scheduler/scheduler_service.dart`), TMDB metadata refresh on the
   device with its own key plus local show rehydration, initial timestamp-based last-write-wins
   handling for recommendations/contacts, per-concern show progress conflict handling, per-concern source
   conflict handling for details/availability/relationships, authoritative snapshot pruning for
   stale-device recovery, and first local CRUD slices for shows, sources, recommendations, and contacts
   on the Flutter home screen (including recommendation updates and richer show/source/contact editing).
   **Remaining:** broader entity-specific conflict rules outside shows/sources and maintainability
   refactor of `lib/main.dart` into smaller units. Note: scheduled tasks run on startup and when the app
   gains focus; no background threads or native schedulers needed.

   5c. Add explicit household-source participation for native clients. **Complete for the current sync
   slice:** Flutter caches the server account settings and exposes a device-local
   `sources.useHouseholdSources` opt-in when the connected server has household sources enabled. First
   opt-in performs an explicit merge: same-name household rows become the local canonical copy, missing
   household rows are pulled into the active local profile, and local-only source names are pushed to the
   server household list through `/api/sync/push`. Regular sync leaves queued source operations local
   while the connected server has household sources enabled and the device opt-in is off; non-source sync
   continues. Duplicate-name, stale, and invalid relationship source sync operations are rejected on the
   server and reconciled on the client so rejected local duplicates do not linger.

6. Build a Flutter client track (iOS, Android, Windows, Linux, and the web build for iPhone) as the
   primary installed client runtime and run parity testing there. The household inbox stays on the server, because a send can
   only arrive through it: Flutter accepts and declines on the server (offline it shows the last list,
   to act on once connected), and what an
   accept creates reaches devices through the sync log like any other server change.

The goal is not to make the household server disappear. It remains a good simple sync hub, especially for
multiple independent household users who each have multiple devices. The important change is that the
app should not need that server to be reachable in order to load and manage local state.
