# MyTV Flutter Client

The Flutter client is MyTV's PWA app which can be "added to home screen" or "installed" on the various platforms: Android, Windows, iOS. It can also be accessed by a web browser on a computer instead of the web page version if disconnected access is desired (eg. the React web app). The flutter app is designed to run either connected or disconnected from the server; it has its own sqlite database for on-device storage.

When connected to a household server the server can be used for sharing recommendations with household members, the server acts as a backup for the device and the web interface can be used from a browser to manage the profile.

For current status, the sync design, and the reasoning behind it, see
[docs/PROJECT_OVERVIEW.md](../../docs/PROJECT_OVERVIEW.md). Detailed sync rules
live in [docs/architecture.md](../../docs/architecture.md).

## Code Layout

`lib/main.dart` is the app shell (startup, session wiring, tab navigation).
Feature code lives under `lib/src/`:

| Folder | Responsibility |
| --- | --- |
| `local/` | SQLite schema, local models, and the durable sync-operation queue |
| `sync/` | Sync API client, push/pull and conflict apply (`local_sync_service.dart`), orchestration, and opportunistic debounced sync |
| `session/` | Startup bootstrap, profile setup and selection, local profile dialogs |
| `server/`, `discovery/` | Server connection, mDNS/DNS-SD discovery, the sync banner, and the sync collision, sync reset and server-switch dialogs |
| `device/`, `auth/`, `security/` | Stable device identity, the device's share sheet, account/token persistence, secure storage |
| `config/` | Client config and precedence (stored settings, then optional dev `.env`, then defaults) |
| `home/` | Watch Now, Library, and Recommendations tab content |
| `shows/` | Show dialogs, mutation service, and `ShowPayloadHelper` (the Flutter mirror of the web app's show rules in `src/lib/utils.ts`) |
| `sources/` | Sources page, source editing, and the source mutation service |
| `recommendations/` | Add recommendation form, Share sheet, share-code import, household inbox, and the recommendation mutation service |
| `contacts/` | Friend Network sheet and the contact mutation service |
| `backup/` | Backup export and import |
| `settings/` | Settings tab, Local Configuration and Manage Data pages, and device-local settings |
| `theme/` | Palette, light/dark themes, and shared widgets ported from the web app (toasts, dialog cards, tap-twice delete) |
| `update/` | Web build only: notices a new version on the server and offers to update |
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
compatible host. The web build is made from the repository root with
`npm run build:flutter-web`. See [docs/DEVELOPMENT.md](../../docs/DEVELOPMENT.md) for
prerequisites, the web build, connecting to a local household server,
verification commands, and how to reset local data.
