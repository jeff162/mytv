# MyTV Project Overview

This document is an orientation to the MyTV project: what it is for, how its
parts fit together, how sync works, and where to start in the code.

- [architecture.md](architecture.md) contains implementation rules
- [data-model.md](data-model.md) describes what the databases hold
- [shows.md](shows.md) contains the rules for shows, movies and recommendations
- [sync.md](sync.md) contains the sync rules
- [hosting.md](hosting.md) covers running and packaging the server
- [client-differences.md](client-differences.md) details intentional differences between the Flutter and web versions of the app
- [backlog/](backlog/README.md) contains the possible future projects

Companion documents serve different maintenance needs:

- [DEVELOPMENT.md](DEVELOPMENT.md) is the setup, verification, local-data, and
  discovery runbook.
- [sync-scenarios.md](sync-scenarios.md) defines end-to-end sync behavior for
  manual validation and test planning.
- [RELEASE.md](RELEASE.md) says how to cut and check a release.

## Product Goal

MyTV is a personal and household TV-show tracker. It helps people maintain a
library of shows across streaming services, see what is available to watch,
track episode progress, identify new releases, and share recommendations.
TMDB supplies show metadata, posters, air dates, and provider information.

It has a Node/Express server and two clients:

- **Phones** (iPhone and Android) install the Flutter app's web build from the
  server and add it to the Home Screen. Adding a web app from the
  browser is easier than sideloading, and on iPhone it is the only practical
  way.
- **Desktops** use the React web app in a browser, served by the
  server.

The Flutter app also compiles as a native app, which is used in development. No
native build is released.

Both clients follow one set of show rules. The React web app is the reference for
them: watch progress, what counts as caught up, archiving, sorting and the
dialogs work the same way in Flutter unless the platform calls for a
difference, and each difference is listed in
[client-differences.md](client-differences.md).

The Flutter app is useful without a server: it has a local SQLite
database, works offline, and queues changes until a server is available. A
household still needs a server to install the phone app from, and it is
optionally the devices' sync and backup partner. On Windows and Mac the server
is the Electron desktop app; Linux servers and Raspberry Pis have a headless
package. Because a home-screen app opens offline only from an HTTPS address,
Caddy is part of a household's setup.

## Product Model

### Profiles and devices

A **profile** represents a viewer. Shows, recommendations, friends and sources
belong to a profile. A profile's stable ID is its identity; its name is only a
label. Duplicate names are valid, because devices can create profiles
independently while offline.

A profile can be on the server, on one device, or on several devices. Where the
copies are does not make it a different kind of profile: someone may begin on
one device, later join a server, then use the same profile on a second device
or in the web app. A profile can also be kept on one device, off the server.

Each profile records which device it belongs to, or none. That lets the profile
chooser tell equal names apart, and decides which device can take the profile
off the server. It starts as the device that made the profile, or none for one
made in the web app, and the web app can change it.

A **device** is an installed client with a stable ID and a friendly name. The
server records each device that syncs a profile, when it was last seen, and how
far it has synced.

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

A server advertises itself on the home network with mDNS, under a hostname such
as `mytv.local`, and with Bonjour, along with a friendly name and a stable
instance ID. The Flutter app on a phone uses the server it was installed from.
Listing the servers found on the network needs a native build, which can also
take a typed address.

The instance ID is what identifies a server. An IP address can change and a
friendly name can be reused, so a device that finds a different server at its
saved address asks before switching to it.

Any device on the household network can join: there is no login or
enrollment step, and the network is the trust boundary.

### TMDB configuration

The Flutter app needs a TMDB key on the device so it can search and refresh
metadata without the server. When a server shares its key
(`PROVIDE_TMDB_KEY_TO_CLIENTS=true`), a device with none copies it. A key
already on the device is never overwritten automatically, and one its user
removed is not copied again.

## Architecture

- **Server:** Node.js, Express, TypeScript, and SQLite through `better-sqlite3`.
  It serves both web apps and the API, and caches posters locally.
- **Web client:** React, Vite, Tailwind CSS, Motion, and Lucide icons. It keeps
  no copy of the library and works through the server's API.
- **Desktop app:** Electron packages the server, the web app and the Flutter
  web build as the server for Windows and Mac.
- **Flutter app** (`clients/flutter/`): a local-first application with a SQLite
  database on the device. Changes are saved there first and synced afterward.
  It searches and refreshes from TMDB directly.

## Sync Design

Sync is **profile sync**. The server coordinates the copies of a profile, but
each device's copy is a real database that can be changed offline. The full
rules are in [sync.md](sync.md).

### Normal flow

1. A local action updates SQLite immediately and queues an operation that
   describes the change.
2. The app requests a sync shortly afterward, grouping changes made close
   together.
3. The sync pulls the changes the device has missed, pushes the queued ones,
   and refreshes from the server's current data.
4. The device tells the server how far it has synced.

When the server can't be reached, the change stays queued. Later requests (a
change, a tab switch, the app coming back) wait out a fixed gap before trying
again, and a manual sync ignores the gap.

There is no WebSocket or other permanent connection. Syncing after each action
keeps devices on household Wi-Fi close to current without one, and without
asking for network or location permissions.

### Snapshot and operation log

The server has two sources for sync, which answer different questions:

- The **snapshot** is the profile's current state. It fills a newly joined
  device and repairs one that has fallen too far behind.
- The **operation log** is what changed recently, for devices that already have
  a copy. Changes made in the web app are logged too, so devices learn of them.

The server removes log entries once every device has them. A device that has
been away for a long time stops counting (`MYTV_SYNC_DEVICE_ACTIVE_DAYS`), so it
does not hold the log back forever. If entries a returning device needs are
gone, it refreshes from the snapshot instead. When it also has unsent changes,
it asks its user whether to reload from the server or keep this device's copy.

### Conflicts

One timestamp for a whole row is too blunt for MyTV, so the rules follow what
the data means:

- **Show, recommendation and friend details:** the newest edit of each field
  wins, so edits to different fields on different devices are both kept.
- **Watch progress:** the farther position wins over an out-of-date edit. A user
  can still move a show back on purpose.
- **Sources:** details, availability and links to other sources are versioned
  separately, so an old rename can't undo a newer suspension.
- **Deletes:** a late offline edit can't bring back a deleted row.

A change that loses by these rules is dropped, and the device tells its user.
Some collisions have no right answer, such as a source changed on two devices,
or an edit on one against a delete on the other. The device holds those and
shows a banner, and the user picks which version to keep. Everything else keeps
syncing meanwhile.

## Practical Entry Points

| Area | Starting points |
| --- | --- |
| Web product behavior | `src/components/WatchNow.tsx`, `src/components/ShowList.tsx`, `src/components/UpdateProgressModal.tsx`, `src/components/ArchiveModal.tsx`, `src/components/ServicePicker.tsx`, `src/lib/utils.ts`, `src/lib/LibraryContext.tsx`; Recs: `src/components/RecList.tsx`, `src/components/ContactSheet.tsx`, `src/lib/RecsContext.tsx`; Sources: `src/components/SourceManager.tsx`, `src/lib/sourceGraph.ts` |
| Server and API | `server.ts` (entry), `server/main.ts`, `server/routes/`, `server/services/syncApplier.ts`, `server/mdns.ts` |
| Server schema | `database-migrations.ts`, described in `docs/data-model.md` |
| Flutter app shell | `clients/flutter/lib/main.dart` |
| Flutter Home/Library | `clients/flutter/lib/src/home/`, `clients/flutter/lib/src/shows/` (`show_dialogs.dart`, `show_payload_helper.dart`, `show_mutation_service.dart`) |
| Flutter Recs and Sources | `clients/flutter/lib/src/home/recs_tab_content.dart`, `clients/flutter/lib/src/recommendations/`, `clients/flutter/lib/src/sources/` |
| Flutter local storage | `clients/flutter/lib/src/local/local_database.dart` |
| Flutter session/discovery | `clients/flutter/lib/src/session/`, `clients/flutter/lib/src/discovery/`, `clients/flutter/lib/src/device/` |
| Flutter sync | `clients/flutter/lib/src/sync/` |
| Detailed architecture | `docs/architecture.md`, `docs/data-model.md`, `docs/shows.md`, `docs/sync.md`, `docs/hosting.md` |
| Deliberate client differences | `docs/client-differences.md` |
| Deferred and future work | `docs/backlog/` |

## Suggested Reading Order for New Work

1. Read this overview and the relevant sections of `docs/architecture.md`,
   `docs/shows.md`, `docs/sync.md` or `docs/hosting.md`.
2. For changes affecting Watch Now, Library, Recs, show dialogs, or show-state rules,
   read `docs/shows.md`, inspect the corresponding web implementation first, and check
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
