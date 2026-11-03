# Architecture

This document provides a compact technical overview of MyTV.
For UI interaction patterns, see `docs/ui-patterns.md`.

## High-level shape

MyTV is a full-stack web application designed for flexibility:

- **Express Backend** (`server.ts`) serving API routes and handling database interactions. Runs via TSX.
- **Frontend App** (`src/`) built with React + Vite.
- **Desktop Wrapper (Electron)** (`electron/main.ts`) an optional deployment target that bundles the server and frontend into a standalone application.
- **Database**: Always SQLite (`mytv.db`); there is no cloud-database mode.

**Strategic direction: local-device-first sync.** The current application treats the household server as the live source of truth, with browser offline support layered on top. The long-term direction is to invert that dependency: each installed device should own a local SQLite database and remain usable without network access. A household server is optional in that model. When present, it can coordinate synchronization, backups, a local profile directory, and maybe a browser UI; when absent, the installed app should still be self-contained and fully usable with its local data.

Native-client direction: Flutter is the chosen path for the new installed clients (iOS, Android, Windows, Linux). The goal is one native runtime across those platforms so local database + sync behavior is tested in parallel rather than split between mobile-native and desktop web-wrapper implementations.

## Trust Model

There is no login. Anyone reachable on the network is treated as the single `local` account and picks from SQLite-backed profiles; the household network is the trust boundary. This is the right setup for household self-hosting; pair it with Tailscale or similar for remote access without exposing the LAN. It is not suitable for untrusted or internet-facing hosting (ADR-013). If `MYTV_DEVICE_JOIN_PASSWORD` is set, new native/device clients must present that shared household password before the server records them as sync devices or accepts device-origin profile creation; leaving it unset keeps open-join LAN behavior.

The server refuses to start if the removed `AUTHORIZATION_REQUIRED=true` setting is present, because an operator who set it expects per-user protection that no longer exists.

## Major Subsystems

### Authentication & Identity Model

MyTV uses a two-tier identity system:

- **Account ID (`accountId`)**: Top-level scope. Always the literal `'local'`: one household server has one account. The column remains so the schema and backup format keep their shape, and account-scoped data (account settings, household sources) hangs off it.
- **Profile ID (`id`)**: The internal application identifier used to differentiate specific users navigating within the same "account". Resources (Shows, Recommendations, Sources) are strictly mapped to this Profile ID using the `x-profile-id` header.

### Database Schema

Core entities:

- **Profiles**: Represents an end user. Includes `accountId`, `name`, and an `avatar` URL.
- **Shows**: The primary object. Contains TMDB metadata (ID, poster, total seasons/episodes, last or next air date), user watch state (`currentSeason`, `currentEpisode`, `status`), rating, and comments. The cached TMDB blob also carries a server-injected `service` suggestion that prefers the show's current TMDB watch providers for `TMDB_WATCH_REGION` and only falls back to the original network when TMDB has no current availability for that region.
- **Sources**: Represents the streaming services (e.g., Netflix, Hulu) the user has access to. Sources can now also point at one another in two ways: `aliasForSourceId` for true synonyms like `HBO Max` and `Max`, and `providedBySourceId` for channels that ride on top of a base provider like DirecTV, Fubo, or YouTube TV. Availability flows through that chain, so suspending a base provider also suspends the channels mapped to it, while deleting the base provider clears the relationship and leaves the child source standing on its own again. Sources can be scoped per-profile or shared across the whole account — see _Source scoping (per-profile vs household)_ below.
- **Recommendations**: Hand-curated or received recommendations for new shows, storing title, recommender name, and TMDB context: the TMDB id, poster, and the stored TMDB details (`tmdbData`) its card shows as year, seasons and rating.
- **Contacts**: Stores links to other user profiles to enable sharing or recommending. Profile-scoped (since v12) — each profile keeps its own friends list, including its own per-friend shared secret used to decrypt incoming bundles. Bob's friends and his decryption keys aren't visible from Alice's profile, even within the same account. The v12 migration backfilled the existing per-account contacts by duplicating each row across every profile in its account, so no friend access was lost during the move.
- **Account Settings**: A generic account-scoped key/value table (`accountId`, `key`, JSON-encoded `value`) for preferences that aren't tied to a single profile. Today it holds `householdSources`, `enableAI`, and `showRecommendations`. Lives here rather than in `localStorage` so the values survive a wipe-and-restore on a new device — they ride along in the backup payload.
- **Instance**: A server-wide singleton row carrying a per-database GUID. Populated lazily by `server/instance.ts:getInstanceId()` on first read. Embedded in every backup payload so the import flow can warn when a backup looks like it came from a different MyTV install — see _Cross-system backup warnings_ below.

### Schema evolution

Two goals shape this subsystem:

1. **Schema changes don't require users to reinstall.** The database is the user's library — a schema change is a refactor, not a reset.
2. **Backups restore without losing or mangling data.** A backup is either read correctly or refused with a clear message, never imported half-understood.

The moving pieces in service of those goals:

- **`buildBaseSchema(db)`** in [database-migrations.ts](../database-migrations.ts) constructs the latest schema in an empty database. A fresh install and an upgraded install must end with the same schema (checked in `server/tests/timestampMigration.test.ts`).
- **`applyMigrations(db, targetVersion?)`** is the ladder of forward-only evolutions. Each rung takes a database from v\_(N-1) to v_N. The optional `targetVersion` stops the ladder early, so a test can check one migration against a database built at the version before it.
- **`backupFormat`** on every export, set from `BACKUP_FORMAT_VERSION` in [server/backupFormat.ts](../server/backupFormat.ts), is the backup's own version, separate from the schema version (ADR-015).

At startup, [server/db.ts](../server/db.ts) detects whether the database is empty and picks one of two paths: fresh installs call `buildBaseSchema` and stamp `user_version = LATEST_SCHEMA_VERSION` directly; existing installs run `applyMigrations` to climb whatever ladder rungs they're missing.

**Backup format versions.** A backup is a JSON document that import reads field by field and merges into the live tables, not a copy of the database, so most schema changes leave it alone. The format version goes up only when an export changes in a way import can't read as-is: a field renamed or removed, a value whose meaning or units change, or data restructured. Adding an optional field doesn't bump it, because import treats missing fields as absent. On import, `upgradeBackupFormat` runs before anything else. The web app also learns the newest format from `/api/config` (`backupFormat`) and refuses a missing or newer one before asking how to import it; the server's check is the one that counts.

- A backup with no `backupFormat` predates format versioning and is refused as too old. So is one below the oldest supported format.
- A backup with a newer format than this copy of MyTV knows is refused, because older code could silently drop or misread what it doesn't understand.
- An older but supported backup is brought up to the current format by one upgrade step per bump (`BACKUP_FORMAT_UPGRADES`), each a plain function on the JSON. A step that meets data it can't convert stops the import before anything is written.

The format number means the same thing to every client, while each client's database has its own schema numbering (the server and Flutter count separately). `schemaVersion` is still written for diagnosis; import does not read it. The reminder to bump the format sits next to `LATEST_SCHEMA_VERSION`, so the question comes up whenever a migration is added.

**Migration-authoring convention**: each rung evolves a v\_(N-1) database to v_N and may assume that pre-state already exists. Migrations should not construct missing tables from scratch — that's `buildBaseSchema`'s job, and a migration that quietly creates what it expected to find hides a broken upgrade. Use `CREATE TABLE IF NOT EXISTS` only for _new_ tables a migration is itself introducing.

### Source scoping (per-profile vs household)

Each source row's `profileId` column is either an actual profile id (per-profile mode, the original behavior) or the literal sentinel `'__household__'` (household mode, all profiles in the account share one list). The shape of every `WHERE profileId = ?` source query is unchanged — only the value differs.

`server/sourceScope.ts` is the single place that resolves which value to use: `getSourceScopeId(accountId, profileId)` returns the sentinel when `account_settings.householdSources === true` for the account, otherwise the request's `profileId`. Routes call this instead of reading `req.profileId` directly.

Toggling the mode runs inside a transaction (see `server/routes/accountSettings.ts`) and is intentionally non-destructive to per-profile data:

- _off → on_: the active profile's sources are **copied** (new UUIDs, intra-set alias / provider links remapped) into the household scope. Every per-profile row stays in place — the household list is an additional view, not a replacement. Any prior household-scope rows from an earlier toggle cycle are cleared first so the new snapshot is the source of truth.
- _on → off_: the household-scope rows are deleted and each profile's preserved per-profile list resurfaces unchanged. Edits made to the shared household list during household mode are intentionally **not** pushed back to per-profile rows; folding them in would silently overwrite per-profile edits made before household mode was turned on. A user who wants that fan-out can run it as an explicit action.

Trade-off: while household mode is on, the per-profile lists can go stale (the user isn't editing them). The upside is that toggling the switch can never erase user-curated data — the only thing the on→off→on cycle drops is the prior household snapshot, which is itself derived state.

In household mode, suspending a source suspends it for everyone — that's the whole point of the shared list.

Native clients treat that server flag as "household sources are available," not as automatic consent to merge local device sources. A joined device has its own `sources.useHouseholdSources` preference, shown in Flutter settings when the connected server has household sources enabled. Until the user opts in on that device, the app keeps presenting its sources as local/per-profile data and regular sync leaves queued source operations local while still syncing non-source work. On first opt-in, Flutter fetches the server's scoped source list, adopts same-name household rows as canonical, downloads missing household rows into the active local profile, and pushes local-only source names up through `/api/sync/push`. That makes the merge an explicit sync transition instead of a surprise side effect of joining a server.

### TMDB data is stored, not looked up

What MyTV gets from TMDB is kept with the row it describes and refreshed on a schedule, instead of being fetched each time a screen shows it. Screens read the stored copy, so they work offline and don't wait on TMDB. Only search asks TMDB live, because its answers can't be known ahead of time.

- **Shows** keep the details in `shows.tmdbData`. **Recommendations** keep TMDB's `/tv/:id` details in `recommendations.tmdbData` (server schema 23) and in the `tmdbData` field of the Flutter row's data (no local schema change).
- A recommendation with a TMDB id and no details yet (just added, imported, or from before schema 23) gets them the first time its card is shown: the web calls `POST /api/recommendations/:id/details`, and Flutter fetches them on the device (`RecommendationDetailsFiller`).
- Refreshing: the server's `POST /api/shows/refresh` covers shows and recommendations, and the web runs it once a day when the app first opens, plus on manual and pull-to-refresh. Flutter refreshes its own copy once a day (the `tmdb-refresh` task).
- TMDB details are cache data, not user edits. Writing them leaves `updatedAt` alone and logs no sync operation, so a refresh never beats a user's edit. Every device keeps its own copy, and a snapshot gives a device the server's details for any row with no pending local change. An incoming row without details keeps the ones the device has.
- Accept prefers fresh details from TMDB, which include episode dates and providers, and falls back to the stored ones when TMDB can't be reached.

The Update Progress dialog still asks TMDB for the season list each time it opens; see the [backlog](backlog/misc.md#update-progress-asks-tmdb-each-time-it-opens).

### TMDB key provisioning for native clients

Installed clients need direct TMDB access even when the household server is unreachable, so server-side proxying is not enough. The intended setup flow is key provisioning: a trusted household server may provide its `TMDB_API_KEY` to native/device clients so the client can store it in its own local secure settings and continue using TMDB independently.

This is deliberately opt-in. `PROVIDE_TMDB_KEY_TO_CLIENTS=true` in the server `.env` allows provisioning; unset, empty, or any other value means the server must not return the key. `.env.example` keeps the variable commented so operators see the option without enabling it by accident.

Client behavior should be conservative:

- On first successful server connection, if the local TMDB key is empty and the server allows provisioning, Flutter may fetch the server key and store it locally.
- Flutter must not automatically overwrite an existing local TMDB key. A device that already has a key keeps it.
- Local Configuration can provide a "Fetch from Server" recovery action for users who cleared their local key or need to adopt a changed server key; replacing a non-empty local key should require confirmation.
- Provisioning copies the secret to the device. After that point, the device is using its own local TMDB key, not dynamically borrowing server access.

### Local App Hosting (Household Instance)

MyTV is designed to run 24/7 on a home network as a multi-user tracker:

- **PM2 Ecosystem Configuration**: Use `ecosystem.config.cjs` to run the server as a resilient background service.
- **mDNS Auto-Discovery**: Uses `multicast-dns`/`bonjour-service` to expose the app as `mytv.local` on the network (or whatever mDNS name is choosed in `.env`).
- **Shared Profiles**: Allows quick account switching per device without complex authentication. Avatars are generated locally using initials.

### Planned Local-First Sync Model

The intended local-first model keeps the household UX simple when a server exists: a new phone, tablet, desktop app, or browser client discovers the household server, sees the available local profile names, and either joins one of them or creates a new profile. That flow is a convenience, not a requirement. A single-device install can create local profiles and run without any server at all. Security remains deliberately lightweight for household-LAN use; the server is trusted as a local coordination point, not as an internet-facing multi-tenant service. `MYTV_DEVICE_JOIN_PASSWORD` adds a simple shared-password enrollment gate for new devices when a household wants one; it is not a full per-device authentication or approval system.

Servers expose two separate names for device setup and discovery: `MDNS_NAME` is the network hostname portion used for `.local` resolution, while `MYTV_SERVER_NAME` is a human display label surfaced through `/api/config` and Bonjour TXT metadata. The server always advertises both a hostname responder for `MDNS_NAME.local` and a MyTV DNS-SD service (`_mytv._tcp.local`) carrying `app=mytv`, `instanceId`, `serverName`, and `mdnsName`. `MDNS_NAME` must be unique on the network, since two hosts answering for one hostname is a real conflict. `MYTV_SERVER_NAME` need not be: DNS-SD instance names must be unique and bonjour-service gives up silently on a clash, so the server browses first and announces as `Name (2)` when needed while TXT `serverName` keeps the configured label (`server/mdns.ts`). The hostname responder is separate from the Bonjour announcement so a service-name problem can't stop `.local` resolution. Bonjour's own address records are dropped, because it would add every interface (Docker bridges, VPNs); the hostname responder answers with the LAN address only. Devices use the friendly name in pickers and connection confirmations, but use the server `instanceId` as the durable identity check. If a stored server URL stops working, the device may use discovery to find a server with the same `instanceId` and update its cached URL; it should not silently switch to a different `instanceId`.

Key concepts:

- **Profile**: A person or viewer in the household. Profiles remain the primary ownership boundary for shows, recommendations, contacts, and per-profile settings.
- **Device**: A specific client installation belonging to a profile. A profile may have many devices, and each device has a stable `deviceId` so sync can distinguish "my phone" from "my tablet" without creating extra profiles.
- **Operation log**: User actions should become durable, idempotent sync operations (`operationId`, `deviceId`, `profileId`, entity, action, payload, timestamp), rather than raw HTTP requests replayed from `localStorage`.
- **Household sync server**: Optional companion service that stores profile/device registrations and applied operations, answers "what changed since my last sync?", accepts new operations from devices, and can support backups or a browser-hosted frontend. It does not need background refresh to be useful; refresh-on-open plus explicit sync is acceptable for this product.
- **Local profile directory**: The server can expose local profile names so devices can join the right profile and so the recommendation/sharing UI can discover nearby household users.

Conceptually, sync is profile sync. A profile may start life on the server/web UI or on a device, and a device may later connect to an existing server-visible profile instead of creating a new one. The server coordinates the copies of that profile when it is reachable, but devices remain real local stores that can change offline and reconcile later. Shows, recommendations, contacts, and normal sources all sync against the selected profile identity. Sources have one extra household rule: if the server has household sources enabled and the device has opted into household sources, source sync targets the server's single shared household source list (`profileId='__household__'`) rather than the profile's private source list. If either side of that opt-in is off, sources remain device/profile-scoped like the other profile data.

Profile names are labels, not identity. The stable profile `id` is the system identity, and duplicate names are allowed because multiple devices can independently create "Jamie", "Guest", or another household name while offline. Profiles carry origin metadata (`originKind`, `originDeviceId`, `originDeviceName`) so choosers can identify device-created profiles without rewriting the display name itself; device-origin profiles should show the friendly device/client name even when the profile name is otherwise unique. Existing server/web-created profiles migrate as `originKind='server'`; device-created profiles can be registered into the same server profile pool as `originKind='device'`. Future linking/merge UI should operate on ids and links, not on display-name uniqueness.

In the native client, adding a profile is connection-state aware. Without a reachable server, it creates a device-local profile. With a server-backed session, the user can either create a new server-visible profile from the device or connect the device to an existing server profile. Both paths select a stable profile id; the display name remains a label and duplicate names are disambiguated in chooser text only. Choosing an existing server profile never merges it with a device-local one: the device keeps both, each under its own id.

A device-local profile stays on the device until the user explicitly adds it to a server ("Add to [server]" in its edit dialog), because connecting to a server is not consent to publish a profile kept on one device. Until then Flutter does not sync it, and the server refuses `/api/sync/*` for any profile it has no row for, so a client that skips the check still cannot store data under an id no profile list shows. Adding the profile registers it under the same id with its device-origin metadata and share secret, then pushes everything queued while it was device-only through the ordinary sync path. The reverse also holds: if a profile this device has used (the active one, or one with data here) disappears from the server's profile list when Flutter refreshes it, or the server refuses sync because it no longer has the profile, Flutter makes the profile device-only again and keeps its data rather than deleting it, because the deletion may have been a mistake on another device. The list check only runs against the same server the cached list came from, so switching servers does not turn the old server's profiles into device ones. It queues the profile's current shows, recommendations and contacts again, because their earlier changes were already sent and cleared, so adding the profile back restores them on the server.

Conflict handling should be pragmatic and domain-specific. MyTV data is personal entertainment state, so a rare imperfect merge is acceptable if the rules are understandable and easy to recover from. The current Flutter/server sync path uses timestamp-based last-write-wins for editable show, recommendation, and contact fields; per-concern source versions for details, availability, and relationships; tombstones for deletes; idempotent "watched" operations; and server-refreshable replacement for TMDB metadata.

Every stored or transmitted instant is an integer of UTC epoch milliseconds: database columns on the server and in Flutter, API responses, sync operations and their payloads, backups, and browser storage (ADR-014). Calendar dates such as `lastAiredDate`, `nextEpisodeReleaseDate` and TMDB air dates stay `YYYY-MM-DD` text, because they name a day rather than a moment, and both clients read them as that day in local time. The server enforces the format at its entry points: sync push rejects an operation whose `createdAt`, `appliedAt` or payload timestamp fields are not epoch milliseconds (`server/timestamps.ts`), and the show and source edit routes reject the same. Server timestamp columns default to the current time in milliseconds, so an insert that omits one still stores a number. Text timestamps from before server schema 20 and Flutter schema 5 are converted once: by the database migrations, and by `src/lib/storageUpgrade.ts` for browser storage. The browser conversion is marked for removal at 1.0. Backups old enough to hold text timestamps predate `backupFormat` and are refused.

Because `updatedAt` is the last-write-wins clock for user-editable show fields, the TMDB metadata refresh (`/api/shows/refresh`) does not bump it, for shows or for recommendations. Bumping it let a background refresh beat a device edit made before the refresh but pushed after. Devices receive refreshed metadata through the canonical show snapshot, which replaces a show row whenever the device has no pending local change for it.

The sync model is moving toward per-concern optimistic concurrency rather than one whole-row freshness value. A device records the server-owned version it last knew for the concern it is editing, queues the intended change with that `baseVersions` value, and lets the server decide whether the edit can still apply. Shows currently version watched progress with `progressVersion`, bumped when `currentSeason` or `currentEpisode` changes. A stale progress edit is skipped unless it moves the watch position farther ahead than the server copy, which preserves the expected "higher watched progress wins" behavior for offline devices. The web page's `PATCH /api/shows/:id` applies the same rule (shared in `server/showProgress.ts`): a progress edit carries the `baseVersions.progress` the page last saw, a refused edit gets a 409 with the server's copy of the show, and the page refetches and says the change was not saved. An edit with no base version, from an older client, is not checked. The server alone sets `progressVersion`. Both clients save show edits one at a time, and each edit starts from the latest copy of the show rather than the copy on screen. Otherwise a second Watched tap that lands before the screen redraws repeats the first tap's edit, and the server refuses it as stale. Undo for a refused Watched click does nothing, because the pre-click position would wind back the other device's change. Sources have three concern buckets: details (`name`, `type`, `networkName`), availability (`isActive`, `suspendedAt`), and relationships (`aliasForSourceId`, `providedBySourceId`). Current edits apply and bump only the matching concern version; stale edits are skipped when their `baseVersions` value no longer matches the server's version for that concern, so an old offline suspend, rename, or provider-link edit cannot overwrite a newer change from another client. Whole-row `updatedAt` freshness remains the fallback for older/unversioned operations, but versioned concerns are not blocked merely because a different concern changed the row more recently.

Source edits use the same name and relationship invariants whether they arrive through `/api/sources` or `/api/sync/push`: source names are unique within the active source scope; a source cannot alias/provide itself; relationship links must target a source in that same scope; and alias/provider chains cannot form loops. Duplicate-name and invalid-relationship sync operations are rejected and removed from the sync log rather than stored for broadcast. When a native client later pulls the canonical same-name source, it removes its rejected local duplicate and queued source operations for that duplicate so the local list also returns to one source per name. If a skipped source push is followed by an empty pull because the canonical source predates the device cursor, Flutter fetches `/api/sources` and runs the same same-name reconciliation against the scoped server list.

The existing offline queue in `src/lib/api.ts` is a useful bridge toward this model: it already captures writes while the server is unreachable and replays them later. Queue entries now include both the legacy HTTP replay data and a first-class sync operation generated by `src/lib/syncOperations.ts`. That lets the app keep today's behavior while gradually teaching the system to apply domain operations directly through a local database adapter and the household sync server.

The web client does not keep its own local copy of the library; it reads and writes through the server's REST routes. (An earlier browser-storage harness, `src/lib/localLibrarySync.ts`, routed the web client through `/api/sync/*` behind a `mytv_local_first_library` flag. It was removed once the Flutter client took over exercising sync.) The local-first implementation is a Flutter-native adapter backed by app-owned storage (SQLite) on iOS/Android/Windows/Linux, with the same operation model. The initial Flutter scaffold lives in `clients/flutter/` and includes typed sync DTOs plus API client stubs mapped to `/api/sync/*`.

The native client may differ internally where local-first storage, device registration, and sync transport require it, but show-management semantics should be a faithful port of the server/web version. The reference behavior lives in the web helpers and consumers (`src/lib/utils.ts`, `src/lib/LibraryContext.tsx`, and `src/components/WatchNow.tsx`): watched progression, caught-up detection, next-episode labels, new-release acknowledgement, available-now filtering, and sort order should match there unless a deliberate difference is documented. Flutter's `ShowPayloadHelper` is the native-side mirror for those rules; tests for that helper should be written from web behavior cases rather than from the current Flutter implementation.

The optional household sync server uses two complementary data paths:

- **Canonical snapshot:** the current server rows are the durable truth for onboarding, recovery, and clients whose cursors are too old to replay safely. A newly connected device should download the active profile's current snapshot, then set its sync cursor to the server's current sequence before listening for future changes.
- **Recent operation log:** `sync_operations` is the incremental catch-up stream for devices that already hold a copy of the profile and were offline for a while. It is not the long-term source of truth and does not need to retain history for future first-time clients.

The server stores pushed operations in `sync_operations` before applying them. Web/server-originated mutations for syncable data must also write server-originated operations (currently using the `__server__` device id) so native devices can learn about changes made through the web UI. Server-side show/source/recommendation/contact CRUD now records those operations directly; higher-level workflows should do the same for every row they create, update, or delete. `server/services/syncApplier.ts` is deliberately partial and idempotent: it currently handles stable-ID create/update/delete operations for shows, sources, recommendations, and contacts, while unsupported operations are still retained as transport records for future clients. This keeps sync durable without pretending every product workflow has a conflict rule yet.

Device registration lives in `sync_devices`. Clients can register a stable `deviceId`, list other devices on the active profile, and acknowledge durable progress with `PATCH /api/sync/devices/:deviceId/cursor` after they have applied pulled operations and persisted their local cursor. `GET /api/sync/pull?deviceId=...` updates device liveness but does not advance `lastPulledSequence`; returning operations to a device is not the same as knowing the device applied them. A caller can still provide an explicit `since` value; the server uses the newer of the explicit value and the stored acknowledged cursor so older clients do not accidentally rewind a registered device. Pull order is the server-assigned monotonic `sequence`; operation timestamps (`createdAt`, row `updatedAt`, and concern base versions) are inputs to merge/conflict decisions, not the transport ordering mechanism.

The retention rule is cursor-first: the server can purge sync operations at or below the minimum acknowledged cursor across active devices for that account/profile. A device acknowledges durable progress with the cursor PATCH endpoint only after it has applied the pulled operations and stored its local cursor. "Active" is a product policy, not a schema fact: `MYTV_SYNC_DEVICE_ACTIVE_DAYS` controls how long a device's `lastSeenAt` keeps it in the purge-floor calculation, defaulting to 30 days. A device absent beyond that window no longer holds old operations. If it returns, pull responses set `deviceInactive` and `snapshotRequired` so the client refreshes from the canonical server snapshot instead of trusting incremental replay.

Inactive devices are also rejected on push. This keeps correctness server-owned: a stale client may still try to upload its old queue before it pulls, but `/api/sync/push` returns `deviceInactive`/`snapshotRequired` and does not store or apply those operations. Apply-level rejections such as stale concern versions, invalid source relationships, duplicate source names, or stale updates against tombstones are returned in the push response's `errors` array with their `operationId`. Flutter treats both classes as discarded-queue recovery cases: it marks those queued operations applied, purges them, records a small `sync.lastRejectedOperations.<profileId>.*` report in local settings, and then reconciles from pull/snapshot data when requested. That report should preserve the raw server reason for diagnostics but present a payload-aware explanation when possible, such as naming the show whose local watched-progress update was skipped because the server already had newer progress. A fuller review/reconcile UI can build on that report later; until then, rejected edits are intentionally not replayed over newer server state.

When a native client connects to an existing server-visible profile, it should not rely solely on the sync operation log to populate its first local view. Server/web-created data may predate the device's sync registration or may not have originated as native sync operations. Flutter therefore seeds the selected local profile from the current server rows (`/api/shows`, `/api/sources`, `/api/recommendations`, and `/api/contacts`) before applying operation-log deltas. Normal seed passes are additive/upsert-only so unsynced local edits are not deleted. Authoritative recovery passes, used when the server reports `snapshotRequired` or `deviceInactive`, also prune local rows that are absent from the server snapshot unless that row still has a pending local operation. Flutter also reconciles against the canonical snapshot during normal manual/scheduled sync so historical gaps in the operation log can repair. For shows, that canonical snapshot repair is authoritative once there is no pending local queued operation for the show row; this lets server/web archive or progress changes repair a stale device row even if the stale local timestamp is newer. Flutter stores sync cursors per server instance and profile id; sharing a single cursor across profiles can skip valid changes after switching profiles.

Flutter sync is opportunistic rather than persistent. Local mutations still write to SQLite and queue durable operations first, then request a short debounced sync. Watched progress uses a 500 ms first-action delay so the common single-episode action syncs promptly; another local mutation while a timer or sync run is already pending falls back to the normal debounce and is retained for a follow-up run after an in-flight exchange completes. If the server is reachable, the device pushes queued operations and pulls missed server operations in the same exchange. Sync is requested by local changes, by switching tabs while offline, by the app coming back to the foreground, and by the scheduled sync task (checked at startup and on resume). If an attempt fails with a likely offline/server-unreachable error, requests wait out a fixed gap (`OpportunisticSyncService.offlineRetryGap`): any made during it make one attempt when it ends, so a device in use reconnects within the gap of the server coming back. Manual "sync now" ignores the gap. The gap is fixed rather than growing because every attempt comes from something the user did; a growing gap ignored the user for many minutes after the server came back. Nothing retries on a timer, and nothing runs while the app is closed. Anything that finds the server unreachable (a sync, a household send, an inbox action) reloads the screen in offline mode, and the screen's online state is the one the banner and the household inbox both follow, so they switch together. This keeps household Wi-Fi usage close to real time without maintaining a WebSocket or requiring location/Wi-Fi permissions; future network-change hooks or a "sync over cellular" setting can feed the same `OpportunisticSyncService`.

Deletes are represented in two places. Live product rows are still hard-deleted so normal app queries stay simple, but the server also writes `sync_tombstones` for show/source/recommendation/contact deletes. A stale create/update whose operation timestamp is older than or equal to the tombstone is skipped, preventing an older offline device from resurrecting a row that another device already removed. A future create with a newer timestamp may intentionally reuse the id and clears the tombstone.

### Desktop App (Electron)

MyTV implements an optional Electron wrapper to create a standalone desktop executable (acting as a background server):

- **Port Discovery**: Unlike the fixed `PORT=3000` rule for the Node.js dev server/container, when run via Electron, the wrapper dynamically allocates an open port using `net.createServer` to avoid conflicts on desktop systems.
- **Path Resolution**: The wrapper always sets `APP_ROOT_PATH` to the app bundle root (`app.asar` in packaged builds, repo root in dev builds) before importing `server.ts`. The backend uses that explicit contract plus `MYTV_ELECTRON_RUNTIME` to decide whether to boot Vite middleware or serve the built `dist/` files. This avoids a class of packaging bugs where `NODE_ENV` is missing and the packaged app accidentally tries to import dev-only tooling such as `vite`.
- **Desktop Config Loading**: Before importing the server, Electron now loads `.env` from the desktop data directory and, for Windows portable builds, also checks the executable directory for compatibility with older setups. It stores `mytv.db` / `cache/` under the user-data directory unless the env file explicitly overrides those paths. This keeps mDNS, SQLite, and portable data behavior aligned even when the packaged process starts with a sparse environment.
- **Config-Aware Instance Ownership**: Electron no longer uses a blanket app-wide single-instance lock. Instead it claims three independent localhost coordinators: one for the resolved database path, one for the preferred port, and one for the mDNS hostname. That separation matters: two instances must never share a database even if their network addresses differ, and they must never share a port or mDNS name even if their databases differ. On conflict, the running copy is asked to focus its window and the newcomer shows a visible "already running" dialog naming the conflicting resource.
- **Server Hub**: The Electron instance does not present the full user interface inside a `nodeIntegration` isolated window. Instead, it creates a small "Control Window" containing instructions and a link, while launching the user's default browser or serving network clients identically to the standard Node instance.

`src/lib/LibraryContext.tsx` is the single owner of the active profile's shows and sources state on the client. It sits as a peer of `AuthContext` (mounted in `App.tsx`) and exposes `useLibrary()` for any component that needs to read or mutate shows/sources.

**Why this exists:** The library data (shows + sources, plus the cross-referenced "is this show on a suspended source?" flag) is read by half a dozen components — WatchNow, ShowList, RecList, AddShowModal, ShareModal, ServicePicker, SourceManager, UpdateProgressModal, ArchiveModal. Before the context, each component fetched these arrays itself, computed `isSuspended` independently, listened for `mytv-force-refresh-data`, and re-fetched the entire list after every PATCH. WatchNow and ShowList in particular were two parallel applications coupled only by a string event name. The context centralises the fetch, the join, the listener, and the mutation pipeline so each consumer is a pure renderer over shared state.

**What it provides:**

- `shows: AnnotatedShow[]` — `Show` rows with a derived `isSuspended` boolean computed from whether the show's `service` matches a source whose `isActive === 0`. Re-derived via `useMemo` whenever shows or sources change, so toggling a source instantly re-flags every affected show without any per-mutator work.
- `sources: Source[]`, `loading`, `error`, `refetch()`, `refresh()` (TMDB resync + refetch).
- Optimistic mutators: `addShow`, `updateShow`, `deleteShow`, `markWatched`, `restore`, `dismissNotification`, `addSource`, `updateSource`, `deleteSource`. Updates and deletes apply locally first, hit the API, and on failure restore the previous state and re-fetch from the server. Adds skip the optimism (the server assigns the id) and just refetch on success — temp-id replacement complicated the pipeline more than it helped.
- A single subscription to `mytv-force-refresh-data`. After the offline write queue flushes via `api.processSyncQueue()`, the context refetches and every consumer re-renders against the reconciled server state.

**Other component listeners:** `RecList` still subscribes to `mytv-force-refresh-data` for its own concern (recommendations + contacts), which are a separate domain not owned by `LibraryContext`. The intent is _shows + sources state only flows through `LibraryContext`_; components that own other tables (recs, contacts) may run their own subscription against the same event. Building parallel `RecsContext` / `ContactsContext` containers is a reasonable future step if those domains grow more consumers, but it isn't load-bearing today.

### Progressive Web App (PWA) & Offline Availability

- **Vite PWA Plugin & Workbox**: Implements caching strategies so the app UI installs and loads instantly.
- **Local Image Proxy**: To avoid CORS issues and allow offline display, routes starting with `/api/image-proxy` fetch TMDB/JustWatch images and store them locally in a `/cache` directory.
- **Offline Sync & Request Queuing**:
  - **The Context & Problem**: Mobile devices frequently encounter "lie-fi" (where the device thinks it is online via `navigator.onLine`, but the actual server is unreachable or the connection is stalled). We want to ensure a snappy UX where the user can rapid-fire update their watch states, even if they are in a dead zone or a subway with intermittent connectivity.
  - **The Approach (Read)**: Read (`GET`) requests fall back to localStorage (the system caches prior responses) so the interface remains viewable.
  - **The Approach (Write)**: Write (`POST`, `PUT`, `DELETE`, `PATCH`) requests are queued in `localStorage` (`mytv_sync_queue`).
    - If `navigator.onLine` is explicitly false, we queue immediately.
    - If `navigator.onLine` is true but the server might be unreachable, we apply a short timeout (e.g., 2 seconds) to the request. If the request stalls and hits the timeout, we gracefully catch it, queue the operation, and flip an internal "server unreachable" flag. This prevents future interactions from getting stuck on that same 2-5 second delay.
    - Each queued item carries an idempotent sync-operation envelope (`operationId`, stable browser `deviceId`, active `profileId`, entity/action classification, payload, and creation time) alongside the HTTP request it still replays today.
  - **Background Recovery**: Once in the "server unreachable" state, a lightweight background ping runs periodically (using `HEAD` requests to bypass service worker caches) to check if the server is back. We use a short timeout for this ping too. When it succeeds, we replay the synchronization queue.
  - **Graceful UI Updates**: When the sync queue is successfully flushed, we dispatch a custom `mytv-force-refresh-data` event rather than performing a hard `window.location.reload()`. A hard reload interrupts UX (especially if the user is in the middle of typing a recommendation or scrolling). Instead, our lists listen for this event and perform Cache-Busting API calls (`?t=DATETIME`) to fetch the true synced state smoothly.

### Notification System (New Content)

Shows in the "Archived", "Caught Up", or "Watching" state (including those on Suspended services) can automatically surface on the Home page or Library tabs if TMDB signals a newer episode is available. This is evaluated against the `lastAcknowledgedEpisode` string (e.g., `S2E5`) to prevent re-prompting.

**Early Archive/Suspend Notification Rule**:
We apply a shared logic (`hasNewContent` in `src/lib/utils.ts`) across all tabs (Active, Suspended, Archived) to prevent notification fatigue.

1. If a show is manually archived before completion (`status === 'archived'`), we assume the user lost interest and **never** notify them of new episodes.
2. For all shows (including suspended and caught-up archived shows), if the `unwatchedCount` is greater than 1, we quietly drop the "New Releases" badge.
   - _Side effect/Feature_: This ensures that when a completed show gets a new season, the user is notified exactly once (when episode 1 drops). Once episode 2 drops, `unwatchedCount > 1`, so the notification goes quiet until they start watching again.
3. A season that TMDB has only announced (`episode_count` is `0`) is upcoming context, not watchable content. A caught-up show in that state should still read as caught up and show the last watched episode; once TMDB has aired episode data for the new season, the show can surface as new content with the next episode in that season.
4. When cached TMDB season details include per-episode `air_date` values, aired counts use those episode dates rather than the season-level `episode_count`. Future-dated episodes are known schedule, not available content. A show should move to caught-up after the last currently aired episode is marked watched, then re-enter New Releases only when the next episode's air date arrives.
   - For suspended shows, if the user was already behind when the service was suspended, they won't get bothered by new episode notifications.

### Sharing & Import Bundles

Anything the user can export becomes a "bundle" — a JSON payload tagged with a `type` discriminator at the top level. The same bundle format is used everywhere export/import is offered, and every drop-zone in the UI accepts every bundle type. The user never has to find the "right" import control: paste a friend invite into the data manager or a shows backup into the contacts sheet, and it routes itself.

The known bundle types are:

- `mytv-friend-invite` — a contact's `name` / `profileId` / `secret`, used to add someone to the friend network.
- `mytv-recommendations-file` — an encrypted share of one or more shows from a friend, generated by `/api/share/bundle`, or on the device by Flutter (`share_bundle.dart`, held to the same format by `test/fixtures/share-bundle.json`). The envelope carries `senderId`, `iv`, `data`, `tag`, and `v: 1`. Legacy bundles predate the `type` field and are inferred from `v === 1` plus the envelope shape — see `parseImportBundle` in `src/lib/bundleUtils.ts`.
- `mytv-backup-shows` — output of `/api/export?type=shows`. Just the active profile's shows.
- `mytv-backup-all` — output of `/api/export?type=all`. The active profile's view of the database: shows, sources, recommendations, contacts, network preferences, profile row, account settings. Sources are exported under whichever scope is active for the account at export time — per-profile rows in normal mode, the shared `__household__` list in household mode. Despite the historic "all" name, this is _not_ the entire SQLite database — it's a per-profile snapshot. The `mytv-backup-full` type is the actual server-wide backup.
- `mytv-backup-full` — output of `/api/export?type=full`. Every profile's data plus every account-scoped table: profiles, shows, sources (both per-profile and `__household__`), recommendations, contacts (per-profile since v12), network preferences, account settings, and the share cross-references (show_recommenders, recommendation_recommenders, received/sent/pending recommendations). The in-app equivalent of copying the SQLite database file. The export runs inside a single read transaction so the snapshot is point-in-time consistent.

Bundles may be transmitted as raw JSON or wrapped in an ASCII-armored envelope (`-----BEGIN MYTV BUNDLE-----` / `-----END MYTV BUNDLE-----`) for easy copy-paste. `parseImportBundle` is the shared helper that unwraps either form, runs the legacy-type backfill, and hands the caller a tagged object. UI components (notably `DataManager` and `ContactSheet`) call it on every paste/drop and switch on `data.type` to route to the right handler — opening the contact-add modal for invites, calling `api.importShareBundle` for recommendation files, or `api.importData` for backups.

**Share secrets.** Each profile has a share secret (`profiles.shareSecret`) that encrypts the share codes it sends. A friend invite hands the secret to the friend, whose contact row keeps it, and an incoming code is decrypted by trying the secrets of the importing profile's contacts: by the server for the web app, and on the device for Flutter, so a Flutter import works offline. The encryption is there to show that text pasted from a message arrived intact and came from a known friend, not to protect the shows inside. That is why the secret is short and kept in ordinary storage without special handling. Making it stronger would not make it safe as long as it is handled this way.

- The secret belongs to the profile, so every client of a profile encrypts with the same key. The server creates it with the profile (and for every existing profile in migration 21), and the share and export routes read it from the profile row, never from the request.
- The profile list feeds the profile picker before anyone has chosen a profile, so `GET /api/profiles` names its columns and leaves the secret out. `GET /api/profiles/:id/share-secret` serves it only when `x-profile-id` names that profile. With no login this keeps each secret inside its own profile rather than truly private (see _Trust Model_).
- Flutter keeps the secret in local settings (`ProfileShareSecretStore`) so it can build codes offline. It fetches a server profile's secret once, after a sync, and creates a new one for a profile made on the device. A device profile created before migration 21 has none and cannot send codes until it is recreated.
- A full backup carries the secret and a restore keeps it, because friends hold it.

**Importing a share code.** The server's `POST /api/share/import` and Flutter's `ShareImportService` follow the same rules, so the two clients preview and import a code the same way. Accepting a household send (`POST /api/share/inbox/:id/accept`) imports with the same rules too (`server/services/shareImport.ts`), because a household send is a share code the server delivers: the sender's profile id plays the friend's part, and the recommender is the friend's name when the sender is a friend and the sender's profile name otherwise. The accept and its status change are one transaction, and only a waiting send can be accepted or declined, so a page still listing a send handled elsewhere cannot overwrite the outcome. The inbox list marks each show the accept would skip, from the same rule (`findExistingMatch`), so both clients can show it before the user accepts. Accept and decline need the server, because the outcome is decided there and matters now (what was skipped, or that the send was handled elsewhere), so neither client queues them offline: both keep listing the sends last loaded, with the actions disabled, and refuse one sent as the connection drops. What an accept creates reaches devices through sync.

- Each show in the code is one of three kinds. A _duplicate_ is already a recommendation (same TMDB id or title, ignoring case) or a library show (same TMDB id); it is skipped. A show _received before_ from this friend is imported again, because sending the same show again is a deliberate nudge, and the preview says so. Anything else is _new_ and imported. The preview and the import use the same rules, so the counts the user confirms are what happens.
- Every show in the code, duplicates included, is recorded in the received record (`received_recommendations`): "this friend sent me this show on this date." It is matched by the friend's profile id from the code, not the contact row, because re-adding a friend with a new secret replaces the contact row. Rows are only ever created; nothing edits or removes them except deleting the profile.
- Receipts sync as the `received` entity, create only, applied with insert-or-ignore by id so replays change nothing. The server logs receipts and the recommendations it creates for device sync; Flutter queues its own and also seeds from `GET /api/share/received`, adding rows and never pruning them. The server's two recommender link tables (`recommendation_recommenders`, `show_recommenders`) are still written by the server only and are not synced; see [backlog/share-records.md](backlog/share-records.md).

**Backup import — settings and source merge rules.** `mytv-backup-all` carries an account-settings block (the `householdSources` / `enableAI` / `showRecommendations` flags). The two import strategies treat it differently because the user's mental model of each is different:

- _Replace_ means "use the backup as source of truth." Settings are written from the backup first, then _every_ source row in the account is wiped (regardless of scope) before the backup's sources are inserted under whichever scope the new `householdSources` value selects. The "wipe all scopes" step is what prevents orphan `__household__` rows from lingering when a replace flips the toggle from on to off (or vice versa).
- _Merge_ means "fill in what's missing without disturbing what's there." Settings are not restored — the target's `householdSources` flag wins, so the source scope is whatever the target is currently using. For each source in the backup: if a same-(lowercased)-name row already exists in the target's scope, the target wins entirely (including `suspendedAt` — the live system has the more current information); if it doesn't, the backup's row is inserted with its `suspendedAt` preserved.

Both strategies treat a missing `settings` block as "leave the target's settings alone."

**Full backup import — multi-profile semantics.** `mytv-backup-full` carries every profile's rows plus every account-scoped table. Both strategies preserve the backup's id columns verbatim so FK references between rows (`shows.profileId`, `show_recommenders.showId`, etc.) stay valid after restore. The per-profile importer mints fresh UUIDs because it only ever writes into the active profile, where there's no graph to preserve; the full importer cannot do that without breaking the cross-references.

- _Replace_ (full) wipes every account-scoped table — `profiles`, `shows`, `sources`, `recommendations`, `contacts`, `network_preferences`, `account_settings`, and all share cross-reference tables — then bulk-inserts from the backup. A single `db.transaction()` wraps the whole thing so a partway failure leaves the database untouched.
- _Merge_ (full) walks each profile in the backup and matches by id against the target. If found, the per-profile additive rules fire for that profile's rows (newer-wins for shows, target-wins for sources / recommendations on conflict). If not found, the profile row is inserted with its original id and every row that references it is inserted verbatim. Account-scoped tables follow target-wins-on-conflict (`INSERT OR IGNORE`); share cross-reference tables also use `INSERT OR IGNORE` since their primary keys already enforce uniqueness. A renamed-then-recreated profile (same name, new id on the target) will appear twice after merge — that's an accepted trade-off for keeping the matching rule simple.

### Cross-system backup warnings

Every backup payload carries an `instanceId` — the per-database GUID stored in the `instance` table. The DataManager compares it to the running server's instanceId before opening the import-strategy modal: if they differ, a warning modal shows both ids and lets the user back out. Proceeding past the warning means the import goes ahead _and_ the backup's instanceId is written into the target's `instance` table, so subsequent backups stay tagged with the source-of-truth identity. That can leave two systems holding the same GUID if you cross-import in both directions — an accepted trade-off, since the alternative (forcing GUID preservation on the target) would defeat the "this backup is authoritative" semantics of replace mode. A missing `instanceId` skips the warning.

Backups also carry the exporting server's `serverName` and `mdnsName` (`server/instance.ts`), so the mismatch warning can say where a backup came from. They are labels for people, not identity.

Every export carries an `integrityHash`: SHA-256 of the backup's canonical JSON (keys sorted at every level, array order kept), so any reader that parses and re-serializes the file computes the same value regardless of field order. `POST /api/import` takes `{ backup, strategy, recommenderName }` with the file untouched under `backup`; import options must never be merged into the backup, because the hash covers every field in it. The format check runs first, then the hash check. A backup whose hash is missing or doesn't match is refused before any data changes (tests in `server/tests/backupImport.test.ts`).

The DataManager also adds a two-tap confirm to the most destructive combo (Full backup + Replace strategy) — the first tap turns the Import button red and changes its label; the second tap commits. The existing single-profile and merge flows use the regular one-tap import.

The reason for generalizing the dispatch this way: the original need was distinguishing friend invites from recommendation files (both short enough to paste), and once `parseImportBundle` existed it was trivial to extend to backups too. The cost of accepting any bundle in any drop-zone is one `switch` per import surface; the benefit is the user doesn't have to remember which screen accepts which file.

### Library Integrity

When users search for new shows, the system always queries the user's library first, checking `tmdbId` matches to filter out duplicates before they can be added.

### Build-time constants

`vite.config.ts` injects a small set of `__APP_*__` constants from `package.json` so the bundle ships with the right version and repo URL without hand-edits in components. Currently:

- `__APP_VERSION__` ← `pkg.version` — used by the About modal in Settings.
- `__APP_REPO_URL__` ← `pkg.homepage` — used by the "View on GitHub" link in the same modal.

Type declarations live in `src/vite-env.d.ts`. Adding another constant means three coordinated edits: the `define` block, the `.d.ts`, and the `package.json` field. Don't hardcode versions or repo URLs in JSX — extend this list instead so `package.json` stays the single source of truth.

The Flutter client uses the same product metadata through a checked-in generated file at `clients/flutter/lib/src/generated/app_metadata.dart`. Run `npm run gen:flutter-metadata` after changing `package.json` version or homepage values; the generator rewrites that Dart file from the root package metadata. The file is committed so direct `flutter run` from `clients/flutter` continues to work without an npm step, while release/build scripts still have a simple way to refresh it before packaging.

**Release pipeline coupling**: `.github/workflows/build-electron.yml` fires on tags matching `v*`, so the conventional cut-a-release ritual is:

1. Bump `pkg.version` in `package.json`.
2. Run `npm run gen:flutter-metadata` so Flutter's checked-in product metadata matches the package version.
3. Commit and tag (`git tag v0.X.Y`).
4. Push the tag — CI builds Electron installers for macOS / Windows / Linux and attaches them to a GitHub Release.

Because Vite reads `pkg.version` at build time, every installer in that release reports the matching `__APP_VERSION__` in the About modal. Skipping the `package.json` bump but pushing a tag works mechanically (the workflow only checks the tag) but produces installers that disagree with their release name, so don't.

### Pull-to-refresh and portal'd modals

`PullToRefresh` (the wrapper that lives in `App.tsx`) listens for touches on the scroll container and increments `refreshKey` on a successful pull, which re-mounts the active tab. React synthetic events bubble up the **React** tree even when a child is rendered through `ReactDOM.createPortal`, so a touch inside a portal'd modal (`AddShowModal`, `SourceManager`, `DataManager`, the About dialog, ...) would otherwise reach the wrapper and trigger a refresh — which would then unmount the modal as a side-effect of remounting Settings.

`handleTouchStart` in `src/components/PullToRefresh.tsx` filters this out by rejecting any touch whose `target` isn't a DOM descendant of `containerRef.current`. Portal'd content lives in `document.body`, so the `contains()` check naturally excludes it. New modals don't need any per-component opt-out; they just need to use the existing `Portal` helper. Keep the `containerRef.contains(...)` guard in place when modifying that file.
