# Local-device-first household sync roadmap

HTTPS/PWA caching first looked like a brittle way to get reliable phone/tablet offline behavior, especially
on iOS where local CA trust, exact hostnames, Home Screen install state, and service-worker caching all
have to line up. Served over HTTPS with one hostname, it works, and on iPhone the installed client is
the Flutter app's web build ([ADR-020](../decisions.md), [flutter-web.md](flutter-web.md)). The strategic direction is to make each installed device own a local database. A
household server can exist as a sync coordinator, backup target, profile directory, and optional browser
frontend, but it should not be required for the installed app to open or manage local state.

**Remaining work**, detailed in the implementation sequence below:

- Step 5b: splitting `lib/main.dart` into smaller units.
- Not planned: [fewer requests per sync](#fewer-requests-per-sync).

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

- Simple show, recommendation and friend fields: the newest edit of each field wins, by the edit's
  timestamp. Sources use per-concern versions for details, availability, and relationship edits so
  unrelated source changes do not fight over one row timestamp.
- Deletes: live rows are hard-deleted for normal app behavior, but sync tombstones are recorded separately
  so older devices do not resurrect removed rows. Authoritative Flutter snapshot recovery also prunes
  local rows that are missing from the server snapshot unless they still have pending local edits.
- Watched progress: current-season/current-episode updates use `progressVersion` plus
  `baseVersions.progress` so stale offline edits cannot move progress backward; a stale edit may still
  apply when it moves the watch position farther ahead.
- Episode marks: operations of their own, and the newest edit of each wins
  ([Episode marks](../architecture.md#episode-marks)).
- TMDB metadata and posters: cache/refresh data, not user-owned data. It can be replaced by the newest
  successful metadata refresh.
- Recommendations and local sharing: preserve IDs and received/sent state through operations; local
  household profiles can be discoverable contacts, while external sharing can continue using share
  codes.

## Implementation sequence

1. Define operation types. **Done** in the Flutter client, which queues sync operations. The web app's
   offline queue stays an HTTP replay queue, judged by the same rules through headers
   ([architecture.md](../architecture.md), _Offline Sync & Request Queuing_).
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

   4a. Add sync-log retention and stale-cursor recovery. **Implemented:** cursor ACK purges operations at
   or below the minimum acknowledged cursor across the profile's devices, after forgetting devices
   absent beyond `MYTV_SYNC_DEVICE_ACTIVE_DAYS`, and records the purge point; tombstones go with the log.
   A pull or push whose cursor is older than the purge point gets `snapshotRequired` (the gap rule,
   ADR-021), and Flutter refreshes from the canonical snapshot, asking first when it has queued changes.
   Apply-level rejected operations are rejected server-side instead of applied, and Flutter records a
   small local rejected-operation report before refreshing from pull/snapshot data. Collisions no rule settles are held for the user
   instead (ADR-022; `architecture.md`, "Pull, then push").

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
   active-profile persistence (`lib/src/session/session_bootstrap.dart`), persisted per-device sync identity
   (`lib/src/device/device_identity_service.dart`), lightweight on-focus scheduler for
   sync/date-rollover (`lib/src/scheduler/scheduler_service.dart`), TMDB metadata refresh on the
   device with its own key plus local show rehydration, initial timestamp-based last-write-wins
   handling for recommendations/contacts, per-concern show progress conflict handling, per-concern source
   conflict handling for details/availability/relationships, authoritative snapshot pruning for
   stale-device recovery, and first local CRUD slices for shows, sources, recommendations, and contacts
   on the Flutter home screen (including recommendation updates and richer show/source/contact editing).
   **Remaining:** the maintainability refactor of `lib/main.dart` into smaller units. Note: scheduled
   tasks run on startup and when the app gains focus; no background threads or native schedulers
   needed.

   5c. Household sources for native clients. **Complete:** Household Sources is each profile's choice,
   and the household list syncs as its own log (ADR-007,
   [architecture](../architecture.md#source-scoping-per-profile-vs-household)). Duplicate-name, stale,
   and invalid relationship source sync operations are rejected on the server and reconciled on the
   client so rejected local duplicates do not linger.

6. Build a Flutter client track (iOS, Android, Windows, Linux, and the web build for iPhone) as the
   primary installed client runtime and run parity testing there. **Done:** every page was checked
   against the web app, and the remaining differences are deliberate
   ([client-differences.md](../client-differences.md)). The household inbox stays on the server, because a send can
   only arrive through it: Flutter accepts and declines on the server (offline it shows the last list,
   to act on once connected), and what an
   accept creates reaches devices through the sync log like any other server change.

The goal is not to make the household server disappear. It remains a good simple sync hub, especially for
multiple independent household users who each have multiple devices. The important change is that the
app should not need that server to be reachable in order to load and manage local state.

## Fewer requests per sync

**Deferred:** the current steps are correct, and the only gain is fewer requests. It becomes worth doing
if syncs feel slow on a connection with a long round trip, such as Tailscale away from home.

Sending one change takes a request each for the sync generations, the pull, the push, the title index,
the snapshot and the cursor. A profile that uses the household source list repeats most of them for that
list. One request could replace most of these: the device sends its generations, cursor and queued
changes, and the server answers from one transaction with the refusals, the conflicts and everything
newer than the cursor.

The device then acknowledges its new cursor in a second request, once it has stored the answer. That can
go in the background, and is not needed when the cursor has not moved. Waiting for the next sync instead
would make the server keep log entries for a device that is not opened for a while. A lost
acknowledgement does no harm, because the next sync sends the cursor anyway.

To settle first:

- **Changes that are not logged.** Every sync reads the whole snapshot, which also carries changes the
  sync log does not, such as a movie becoming available. Those would need logging before a sync could
  skip the snapshot. It would stay for joining and recovery (ADR-005).
- **Stopping before anything is applied.** A changed generation, or a cursor past the gap rule, has to
  refuse the whole request, because the user chooses what happens before anything is sent or applied.
