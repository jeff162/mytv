# MyTV Flutter Client (WIP)

The Flutter native client for MyTV, targeting iOS, Android, Windows, and Linux.
It is the strategic installed-app path; the React web app and Electron wrapper
remain supported while this client reaches parity.

The app is local-first: each installation owns a SQLite database, works fully
without a server, and queues changes as sync operations. When connected to a
household server it syncs the selected profile with the server and any other
devices using that profile.

For current status, the sync design, and the reasoning behind it, see
[docs/PROJECT_OVERVIEW.md](../../docs/PROJECT_OVERVIEW.md). Detailed sync rules
live in [docs/architecture.md](../../docs/architecture.md), and Home/Library
parity with the web app is tracked in
[docs/flutter-home-library-parity.md](../../docs/flutter-home-library-parity.md).

## Code Layout

`lib/main.dart` is the app shell (startup, session wiring, tab navigation).
Feature code lives under `lib/src/`:

| Folder | Responsibility |
| --- | --- |
| `local/` | SQLite schema, local models, and the durable sync-operation queue |
| `sync/` | Sync API client, push/pull and conflict apply (`local_sync_service.dart`), orchestration, and opportunistic debounced sync |
| `session/` | Startup bootstrap, profile setup and selection, local profile dialogs |
| `server/`, `discovery/` | Server connection, mDNS/DNS-SD discovery, online/offline banner |
| `device/`, `auth/`, `security/` | Stable device identity, account/token persistence, secure storage |
| `config/` | Client config and precedence (stored settings, then optional dev `.env`, then defaults) |
| `home/` | Watch Now, Library, and Recommendations tab content |
| `shows/` | Show dialogs, mutation service, and `ShowPayloadHelper` (the Flutter mirror of the web app's show rules in `src/lib/utils.ts`) |
| `sources/`, `recommendations/`, `contacts/` | Dialogs and mutation services for each entity |
| `settings/` | Settings tab and device-local settings |
| `tmdb/` | Direct TMDB client and server key provisioning |
| `scheduler/` | On-focus scheduled tasks (sync, day rollover, TMDB refresh); no background threads |
| `legal/`, `generated/` | License/about content and build metadata |

Tests are in `test/`. `test/show_parity_fixtures_test.dart` reads the shared
fixture at the repository root (`test/fixtures/show-parity.json`), which the
web side also tests against.

## Local Setup (WSL/Linux)

From this directory:

```bash
flutter pub get
flutter run -d linux
```

To build a Linux binary bundle:

```bash
flutter build linux --debug
# or
flutter build linux --release
```

If a Linux build fails with a missing path under `/snap/flutter/...` after the
Flutter SDK changed, run `flutter clean` and build again.

For Android, iOS, and Windows targets, use normal Flutter platform setup on a
compatible host. See [docs/DEVELOPMENT.md](../../docs/DEVELOPMENT.md) for
prerequisites, connecting to a local household server, verification commands,
and how to reset local data.
