# MyTV Flutter Client (WIP)

This directory is the Flutter-native client track for MyTV.

Status:

- Initial scaffold and sync contract types are in place.
- Runtime build is available in WSL/Linux.

## Target

Build a shared native client for:

- iOS
- Android
- Windows
- Linux

The Flutter client is the strategic installed-app path. The current React web app and Electron wrapper remain transition paths while this client is completed.

## Operating Model (Source of Truth + Server Role)

- The Flutter app is designed to be local-first and device-owned: the SQLite database on the device is the primary runtime state.
- The app must remain usable when no household server is reachable (read/write local data, queue sync operations, continue normal app flows).
- A household server is optional coordination infrastructure, mainly for:
  - backup/export and restore workflows
  - cross-device sync between household installs
  - recommendation/contact sharing across household members
- The original web app continues to exist and is served by the household server. Native Flutter clients and the web app are parallel clients of the same household ecosystem.

## Current Scope

Implemented in this scaffold:

- Minimal app entrypoint in lib/main.dart
- Typed sync DTOs in lib/src/sync/sync_types.dart
- HTTP sync client stubs in lib/src/sync/sync_client.dart
- Direct TMDB client support in lib/src/tmdb/tmdb_service.dart for standalone search/details/metadata refresh when a Flutter-side TMDB key is configured
- SQLite local store in lib/src/local/local_database.dart with entity tables + sync queue
- Local queue push service in lib/src/sync/local_sync_service.dart
- Pull-side operation apply for core entity tables in lib/src/sync/local_sync_service.dart
  - Incoming operations now use timestamp-based last-write-wins for updates and deletes
- App-managed client config persistence (server URL + discovery preference) in local app settings
- TMDB API key persistence uses platform secure storage on mobile platforms; Linux dev sessions use local app settings to avoid keyring dependency in WSL/headless environments
- Session bootstrap against `/api/config` + `/api/profiles` with active-profile persistence in lib/src/session/session_bootstrap.dart
  - Startup now includes offline fallback when server bootstrap endpoints are unavailable or time out
- Auth service with account identity + token persistence in lib/src/auth/auth_service.dart
- Stable per-installation device identity persisted in lib/src/device/device_identity_service.dart
- Lightweight on-focus scheduler (SchedulerService) in lib/src/scheduler/scheduler_service.dart
  - Tasks persist to app_settings with interval tracking (lastRunAt)
  - Three default tasks: sync (30m), date-rollover (24h), tmdb-refresh (6h)
  - Evaluated on startup and when app gains focus via AppLifecycleListener; no background threads
  - Sync requests send the active account/profile headers and stable device ID
  - TMDB refresh is handled directly in Flutter when a TMDB key is configured
  - Scheduled network tasks run without blocking initial UI render
- Home screen UI with manual sync button and task status
- Settings screen supports removing the stored TMDB API key from the device
- Add Show flow can search TMDB directly from Flutter and persist TMDB metadata into the local show payload
- First local show CRUD slice on the home screen
  - List locally stored shows for the active profile
  - Create, edit, archive/restore, and delete shows locally
  - Queue `show:create`, `show:update`, and `show:delete` sync operations
- First local source CRUD slice on the home screen
  - List locally stored sources for the active profile
  - Create, edit, enable/disable, and delete sources locally
  - Source editing includes network, alias source linkage, provider source linkage, and optional suspension timestamp metadata
  - Queue `source:create`, `source:update`, and `source:delete` sync operations
- First local recommendation CRUD slice on the home screen
  - List locally stored recommendations for the active profile
  - Create, edit, and delete recommendations locally
  - Queue `recommendation:create`, `recommendation:update`, and `recommendation:delete` sync operations
- First local contact CRUD slice on the home screen
  - List locally stored contacts for the active profile
  - Create, edit full contact details (name, friend profile ID, shared secret), and delete contacts locally
  - Queue `contact:create`, `contact:update`, and `contact:delete` sync operations
- Show editing includes status updates in addition to title/service/archive controls
- Configuration precedence rules (app_settings > env fallback > defaults) in lib/src/config/config_precedence_service.dart

**Home Screen UI includes:**

- Entity counts (shows, sources, recommendations, contacts, queued operations)
- Session info and active profile selector
- Client config form (server URL, mDNS toggle, save)
- Manual sync button (triggers push + pull immediately)
- Task execution happens automatically when app is opened

Next implementation steps:

1. Expand conflict handling beyond generic timestamp-based last-write-wins into entity-specific rules.
2. Refactor `lib/main.dart` into smaller feature-focused widgets/services for maintainability.
3. Add targeted integration tests for source/recommendation/contact edit queue payload coverage.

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

For mobile and Windows targets, use normal Flutter platform setup on a compatible host.
