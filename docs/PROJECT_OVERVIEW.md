# MyTV Project Overview

This document is an orientation to the MyTV project: why it exists, the
product and technical direction, what is implemented today, and the remaining
work. It is intended to make the project understandable without relying on a
particular development conversation.

- [architecture.md](architecture.md) contains implementation rules
- [client-differences.md](client-differences.md) details intentional differences between the Flutter and web versions of the app
- [backlog/](backlog/README.md) contains the possible future projects

Companion documents serve different maintenance needs:

- [DEVELOPMENT.md](DEVELOPMENT.md) is the setup, verification, local-data, and
  discovery runbook.
- [sync-scenarios.md](sync-scenarios.md) defines end-to-end sync behavior for
  manual validation and test planning.
- [decisions.md](decisions.md) is a record of the architecture decisions and the reasoning behind them. References such as ADR-023 (architecture decision record) refer to entries in this document.
- [RELEASE.md](RELEASE.md) says how to cut and check a release.

## Product Goal

MyTV is a personal and household TV-show tracker. It helps people maintain a
library of shows across streaming services, see what is available to watch,
track episode progress, identify new releases, and share recommendations.
TMDB supplies show metadata, posters, air dates, and provider information.

The original product is a React web application served by a Node/Express
server. It now has three clients that follow one set of show rules
(ADR-023):

- **Phones** (iPhone and Android) install the Flutter app's web build from the
  server and add it to the Home Screen. Adding a web app from the
  browser is easier than sideloading, and on iPhone it is the only practical
  way (ADR-020).
- **Desktops** use the React web app in a browser, served by the
  server.
- **Native Flutter builds** stay an option where they can be installed
  (Android, Windows, Linux).

The Flutter app must be useful without a server: it owns a local SQLite
database, continues to work offline, and queues changes until a
server is available. A household still needs a server to install the phone app
from, and it is optionally the devices' sync and backup partner. On Windows and
Mac the server is the Electron desktop app; Linux servers and Raspberry Pis are
meant to get a headless package. Because a home-screen app opens offline only
from an HTTPS address, Caddy is part of a household's setup.

The React web app is not being discarded: it is the desktop client and the
product reference for core show-management behavior. Flutter is a port, not a
second interpretation of the product: it should match the web version's rules
and interaction intent unless a platform difference is explicitly documented,
and the same holds the other way when a rule changes.

## Product Model

### Profiles and devices

A **profile** represents a viewer. It is the ownership boundary for shows,
recommendations, contacts, and normal per-profile sources. A profile's stable
ID is its identity; its name is only a label. Duplicate profile names are
valid, including names created independently while devices are offline.

A profile can be created on the server, on one device, or be used by several
devices. It is therefore misleading to treat profiles as inherently "local"
or "server" profiles. Those labels describe where copies happen to exist, not
what the profile is. Each profile does record who it belongs to, one device
or none (`ownerKind`, `ownerDeviceId`, and `ownerDeviceName`). That lets a
chooser distinguish equal display names without changing the profile name, and
decides which device can take the profile local. It starts as the device that
made the profile, or unowned for one made in the web app, and the web app can
change it.

A **device** is an installed client with a stable `deviceId` and a friendly
name. The server records a device against the profile it synchronizes, along
with its last-seen time and acknowledged sync cursor. The intended server-side
settings direction includes a Manage Devices view for this information.

On first use, a native installation can:

- create a profile and operate without any server; or
- discover or enter a server, then select an existing profile.

The Flutter app stores its selected profile and resumes it on later launches;
the profile chooser is the normal place to switch profiles or create another
one.

### Household sources

Each profile uses its own source list or the household's, a setting in
Options that is the same in the web app and on every device. A new profile
starts on the household list when another profile uses it. Joining switches
the profile to the household list without adding its own sources. Leaving
restores the profile's own list, kept while it shared, or adds the household's
sources to it. The last profile to leave deletes the household list. The Flutter app can
join or leave offline while it holds the household list. A profile kept only
on a device can join a list another profile uses.

### Server discovery and connection

In unauthenticated household mode, a server advertises:

- an mDNS hostname from `MDNS_NAME`, such as `mytv.local`;
- a DNS-SD/Bonjour service of type `_mytv._tcp.local`; and
- Bonjour TXT metadata containing the application identifier, stable server
  `instanceId`, friendly `MYTV_SERVER_NAME`, and mDNS name.

Flutter uses discovery to populate server choices and may also accept a
manually entered address. The friendly name is for display; the server
`instanceId` protects against silently reconnecting a saved configuration to a
different server. An IP address learned through discovery is useful for the
current connection but should not replace a stable hostname in saved
configuration.

Any device on the household network can join: there is no login or
enrollment step, and the network is the trust boundary (ADR-011, ADR-013).

### TMDB configuration

The native app needs its own TMDB access so it can search and refresh metadata
while disconnected from the server. A local TMDB key is stored on the
device, using secure storage where appropriate. A server can opt in to
supplying its key to a newly connected client with
`PROVIDE_TMDB_KEY_TO_CLIENTS=true`; an existing client key is never overwritten
automatically. This is key provisioning for trusted household deployments, not
per-request use of the server key.

## Architecture

### Server and web application

- **Server:** Node.js, Express, TypeScript, SQLite through `better-sqlite3`.
- **Web client:** React 19, Vite, Tailwind CSS, Motion, and Lucide icons.
- **Desktop app:** Electron packages the server, the web app and the Flutter
  web build as the server for Windows and Mac (ADR-023).
- **Data:** `mytv.db` is the server's SQLite database; posters are cached
  locally.
- **Network discovery:** `server/mdns.ts` publishes the household service and
  `server/routes/config.ts` exposes connection metadata to clients.

### Flutter application

The Flutter client is under `clients/flutter/`. It is a local-first application
with an app-owned SQLite database. Its main subsystems include:

- profile setup, device identity, and server bootstrap;
- Bonjour/mDNS server discovery and server identity validation;
- local configuration and secure TMDB-key persistence;
- SQLite tables for shows, sources, recommendations, contacts, app settings,
  sync cursors, and the durable operation queue;
- direct TMDB search and metadata retrieval;
- local CRUD services and shared dialogs for show, source, recommendation,
  and contact workflows;
- a Home/Watch Now tab, Library tab, Recommendations tab, Settings, and
  Local Configuration;
- scheduled on-focus tasks for sync, day rollover, and TMDB refresh; and
- a sync orchestrator with push, pull, snapshot seed/recovery, and cursor ACK.

Flutter configuration follows stored device settings first, then optional
development `.env` values, then defaults. The `.env` file is optional and must
not be required by deployed clients.

## Sync Design

Sync is **profile sync**. The server coordinates replicas of a selected
profile, but each device remains a real, editable local database.

### Normal flow

1. A local action updates SQLite immediately and creates a durable,
   idempotent operation with an operation ID, device ID, profile ID, payload,
   and timestamp.
2. Flutter requests an opportunistic sync. The first watched-progress action
   uses a short 500 ms debounce for responsiveness; subsequent nearby actions
   are batched with the normal debounce interval.
3. A successful exchange pulls operations missed since the local cursor,
   pushes the queued operations, holds any the server refuses because they
   collide with a change from elsewhere, reconciles against the canonical server snapshot, persists the cursor, and acknowledges the
   durable cursor to the server.
4. When unreachable, the local action remains usable and the queued operation
   remains durable. Later requests (a change, a tab switch, the app coming
   back) wait out a fixed retry gap before trying again. Manual sync ignores
   the gap.

The current approach intentionally does not maintain a WebSocket or permanent
server connection. It gives near-real-time household Wi-Fi behavior after
local actions without requiring network or location permissions. Network-change
hooks and an optional cellular-sync policy are future work.

### Canonical data and operation history

The server has two complementary sync sources:

- The **canonical snapshot** is the current server state. It populates a newly
  joined device and repairs devices that cannot safely replay history.
- The **operation log** is a recent incremental stream for devices that already
  have a copy. It is not the source of truth and need not be retained forever
  for future first-time devices.

Server and web-originated changes also write sync operations, using the server
device identity, so native clients learn about edits made through the browser.
The sync API covers shows, sources, recommendations, and contacts.

### Conflicts and recovery

The model is deliberately domain-specific rather than one coarse row version:

- Editable show, recommendation, and contact fields use newest-edit-wins per
  field, so edits to different fields on different devices both keep.
- Show watched progress has a server-owned `progressVersion`. A stale update
  can still advance progress if it is farther ahead than the server's current
  position; an older update cannot move progress backward over newer state.
- Sources use separate detail, availability, and relationship concern
  versions. An old availability edit, for example, cannot undo a later
  suspend/reactivate change merely because a different field changed.
- Deletes create tombstones so stale offline updates cannot resurrect a removed
  row.

Where a rule settles a collision, the server rejects the losing operation
rather than quietly applying it, along with invalid ones. Flutter drops them,
says so in a toast, stores a concise local report, then reconciles from the
server snapshot. The report preserves the technical reason for diagnostics and
adds a useful description when the payload permits, such as identifying the
show whose watch progress was already newer on the server.

Collisions no rule settles (a source changed on two devices, an edit on one
against a delete on the other) are refused with the server's row, and held on
the device with that other version.
A banner counts them and opens a dialog for each, where the user keeps this
device's version or uses the other; everything else keeps syncing meanwhile
(ADR-022).

### Cursors, retention, and inactive devices

Each device acknowledges an operation sequence only after applying it locally.
The server may purge operations at or below the lowest acknowledged cursor
among active devices for that profile. `MYTV_SYNC_DEVICE_ACTIVE_DAYS`
defines when an absent device is forgotten and stops holding that retention
floor.

A device sends its cursor with every pull and push. If the cursor is older
than the point the server purged to, the device missed changes the server no
longer holds, so it must refresh from the canonical server snapshot rather
than trust incomplete history (the gap rule, ADR-021), and the server refuses
its push. Without queued changes it refreshes; with some, it asks its user to
reload from the server or keep this device's copy. How long the device was
away does not decide this: one away a long time whose cursor the log still
covers syncs normally.

## Current Implementation Status

### Implemented and actively usable

- The React/server product: profiles, show tracking, Watch Now, Library,
  recommendations, sources, settings, TMDB integration, and backup/export.
- Server-side native-client support: profile/device registration, device join
  password, server config/bootstrap, DNS-SD/mDNS advertisement, sync push and
  pull, cursor acknowledgment, operation retention, gap-rule recovery,
  canonical snapshot endpoints, and TMDB key provisioning.
- Flutter local-first foundation: SQLite storage, device identity, optional
  development config, local profiles, connected-server profile selection,
  discovery/manual connection, direct TMDB use, offline CRUD, and queued
  operations for core entities.
- Flutter sync: pull, then push, with collisions held for the user
  to decide; per-server/per-profile cursors, whole joins and profile uploads,
  canonical seeding, authoritative stale-device recovery, the household
  source list synced as its own log,
  rejected-operation reporting, manual sync, and automatic opportunistic sync
  after local actions, app resume, and scheduled checks.
- Flutter parity with the web app: Watch Now, Library, Recs, Settings,
  Sources and Manage Data were checked against the web app row by row, and
  each remaining difference is deliberate and listed in
  [client-differences.md](client-differences.md). Shared fixtures in
  `test/fixtures/` hold both clients to the same results for the rules most
  likely to drift.
- Flutter settings structure: primary settings plus Local Configuration for
  device/server/TMDB/debug controls, a server-connected dot on the profile
  button, and app licensing/about information.
- Important Home/Library functional convergence: shared update-progress dialog,
  metadata-backed season and episode selection, service selection, watched undo
  notifications, library alphabetical ordering, archive/restore behavior,
  future-air-date awareness, and household recommendation sharing.

### In progress or not yet complete

- **Settings utilities:** Flutter's Manage Data exports backups, restores
  them with Replace, Merge & Update or as recommendations, and offers Delete
  All My Data and Clear Device Data.
- **Profile/device management:** Profile identity and client registration are
  implemented, but the server-side Manage Devices UI and profile merge/recovery
  tools have not been built.
- **Sync transport:** Policy work remains: cellular preference,
  network-change triggers, and clearer offline feedback.
- **Conflict coverage:** The core show and source rules are in place. Broader
  entity-specific behavior should continue to be defined from real user
  scenarios rather than relying only on generic timestamps.
- **Recommendation sharing:** Household sharing, sending and importing friend
  share codes, friend invites and the household inbox work in both clients
  (accepting and declining need the server). Both clients warn before
  sending someone a share that holds nothing new for them.
- **Episode representation:** The current season/episode position model has
  known limitations for specials, differing provider numbering, and reordered
  metadata. Marks on single episodes are its exceptions
  ([architecture](architecture.md#episode-marks)): episodes watched out of
  order or skipped, and specials, which a caught-up show sets aside until
  something newer airs. TVmaze as an early source is planned in
  [backlog/tvmaze.md](backlog/tvmaze.md).

## Design Rationale and Lessons

The present design is the result of working through concrete device, server,
and parity problems. These points capture the reasoning that is easy to lose
when only the final code remains.

### This is a native port, not a parallel product

Flutter exists to make MyTV a standalone, local-first application on phones
and native platforms. It is not permission to re-invent the product rules. Watch
progression, caught-up behavior, future episode handling, archive placement,
sorting, dialogs, and the overall interaction tone should be derived from the
web/server application. Platform constraints can justify a difference, but the
difference should be conscious, documented, and narrow.

Early broad statements that Flutter should "match" the web app were not enough:
important workflows still drifted in details such as watched progression,
available-now membership, archive placement, and two distinct edit dialogs.
That is why the port was checked row by row against the web app, why every
remaining difference is listed in `docs/client-differences.md`, why shared workflows should use shared Flutter components, and why new tests
should start from web-derived user scenarios rather than the Flutter code that
happens to exist today.

### Profile location is not profile identity

The project considered separate local, device, and remote profile categories.
That framing created more problems than it solved: a person may begin on one
device, later join a server, then use the same profile on a second
device or in the web app. The settled model is one pool of profiles identified
by stable IDs. A profile name can be duplicated and location is simply a fact
about which copies are currently present.

Origin/device metadata exists to disambiguate names in a chooser, not to make a
device-created profile a different kind of person. This also leaves room for
future recovery tools such as profile merge without baking display-name rules
into identity.

### Household sources are each profile's choice

Sharing a source list is a choice about the person, not the device or the
whole household: one person's switch should not change everyone's sources,
and a profile's sources should be the same wherever it is open. The household
list is kept as an internal profile that the server and devices sync like any
other, so other profiles' changes to it arrive by pulling (ADR-007).

### Discovery must be convenient without being ambiguous

An IP address is a route, not durable server identity. mDNS/DNS-SD discovery
should make a server easy to find, while a manually entered address
must remain available for networks where discovery is unavailable. The friendly
server name is for people; the stable server instance ID is for correctness.

This separation matters when DHCP changes an address, an mDNS name resolves
differently, or a machine is rebuilt. A client can use discovery to repair a
saved route only after verifying the discovered service has the expected server
instance ID. It must not silently move a household profile to a different
server merely because a service has a familiar name.

### The server has two sync roles

The operation log and canonical snapshot answer different questions. The log
efficiently tells an established device what changed while it was away. The
snapshot tells a new, stale, or recovered device what the profile is now. A
newly connected device should not depend on retained historical operations to
construct its initial data, and a device beyond the retention window should
not pretend incremental replay is complete.

This explains cursor acknowledgment, retention only after active devices have
acknowledged durable application, inactive-device recovery, and the choice to
refresh a rejected stale edit from the canonical server state. The server is
optional for ordinary local use, but it becomes the arbiter when a connected
profile has conflicting copies that cannot both apply safely.

### Conflict rules must reflect the domain

A single row timestamp or a universal version counter is too blunt for this
application. Watch progress, for example, has meaningful ordering: a later
episode is ahead of an earlier episode, while a user can also intentionally
restart a completed show. Source availability should not be overwritten by an
old rename, and a deletion must not be undone by a late offline update.

The current per-concern version and timestamp approach was chosen to preserve
those distinctions without requiring a central counter while devices are
offline. It is deliberately conservative: an unapplyable local operation is
reported and reconciled rather than quietly replayed over newer server state.
The remaining recovery UI should make that outcome more understandable, not
weaken the correctness rule.

### Local-first needs both responsiveness and durable repair

User actions should feel immediate because SQLite updates locally before any
network request. Sync follows soon afterward, rather than holding a permanent
connection open. The short first watched-action debounce exists so ordinary
single episode updates reach a reachable server promptly; additional
nearby actions can be batched. A fixed retry gap spaces out failed attempts
while offline, while a manual sync stays available when the user wants an explicit
attempt.

When sync fixes local data, the UI must refresh from the repaired local
snapshot as well. A correct database with stale visible state is still a
product failure; the sync path therefore needs to be assessed end to end, not
only by inspecting request responses or database rows.

## Product Decisions to Preserve

- The server version is the behavioral reference for core show management.
  Flutter should not introduce parallel rules casually.
- Profile IDs, server instance IDs, device IDs, and operation IDs are stable
  identities. Display names and IP addresses are not identities.
- The native app is independently useful offline. A connected server improves
  coordination; it must not become a requirement for ordinary show management.
- Device-local preferences belong to the installation. Server settings
  describe shared household behavior. Household Sources and Search for Matches
  are the profile's.
- Sync is optimistic and local-first, but the server is canonical when a
  conflict cannot be applied safely. Recover to a consistent snapshot instead
  of silently retaining an unapplyable queue forever.
- Tests should express product behavior and scenarios, especially parity and
  sync conflict cases, rather than merely mirror the current implementation.
- The project is source-available under PolyForm Noncommercial 1.0.0. The root
  README and `LICENSE` are the authoritative licensing materials.

## Practical Entry Points

| Area | Starting points |
| --- | --- |
| Web product behavior | `src/components/WatchNow.tsx`, `src/components/ShowList.tsx`, `src/components/UpdateProgressModal.tsx`, `src/components/ArchiveModal.tsx`, `src/components/ServicePicker.tsx`, `src/lib/utils.ts`, `src/lib/LibraryContext.tsx`; Recs: `src/components/RecList.tsx`, `src/components/ContactSheet.tsx`, `src/lib/RecsContext.tsx`; Sources: `src/components/SourceManager.tsx`, `src/lib/sourceGraph.ts` |
| Server and API | `server.ts` (entry), `server/main.ts`, `server/routes/`, `server/services/syncApplier.ts`, `server/mdns.ts` |
| Server schema | `database-migrations.ts` |
| Flutter app shell | `clients/flutter/lib/main.dart` |
| Flutter Home/Library | `clients/flutter/lib/src/home/`, `clients/flutter/lib/src/shows/` (`show_dialogs.dart`, `show_payload_helper.dart`, `show_mutation_service.dart`) |
| Flutter Recs and Sources | `clients/flutter/lib/src/home/recs_tab_content.dart`, `clients/flutter/lib/src/recommendations/`, `clients/flutter/lib/src/sources/` |
| Flutter local storage | `clients/flutter/lib/src/local/local_database.dart` |
| Flutter session/discovery | `clients/flutter/lib/src/session/`, `clients/flutter/lib/src/discovery/`, `clients/flutter/lib/src/device/` |
| Flutter sync | `clients/flutter/lib/src/sync/` |
| Detailed architecture | `docs/architecture.md` |
| Deliberate client differences | `docs/client-differences.md` |
| Deferred and future work | `docs/backlog/` |

## Suggested Reading Order for New Work

1. Read this overview and the relevant sections of `docs/architecture.md`.
2. For changes affecting Watch Now, Library, Recs, show dialogs, or show-state rules,
   inspect the corresponding web implementation first, and check
   `docs/client-differences.md` for where Flutter deliberately differs.
3. For sync work, trace the full path: Flutter local mutation and queue,
   `LocalSyncService`/`SyncOrchestrator`, server sync route and applier,
   canonical snapshot, then cursor ACK/retention behavior.
4. Check `docs/backlog/README.md` before deferring work or introducing a new variant of an
   existing planned system.
5. Update the relevant document when a shared system, invariant, or
   difference between the clients changes. This overview should stay
   high-level; detailed rules belong in the architecture, client differences,
   or backlog documentation.
