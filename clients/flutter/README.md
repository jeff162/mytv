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

## Current Scope

Implemented in this scaffold:
- Minimal app entrypoint in lib/main.dart
- Typed sync DTOs in lib/src/sync/sync_types.dart
- HTTP sync client stubs in lib/src/sync/sync_client.dart
- SQLite local store in lib/src/local/local_database.dart with entity tables + sync queue
- Local queue push service in lib/src/sync/local_sync_service.dart
- Pull-side operation apply for core entity tables in lib/src/sync/local_sync_service.dart
- App-managed client config persistence (server URL + discovery preference) in local app settings
- Session bootstrap against `/api/config` + `/api/profiles` with active-profile persistence in lib/src/session/session_bootstrap.dart
- Auth service with account identity + token persistence in lib/src/auth/auth_service.dart
- Lightweight on-focus scheduler (SchedulerService) in lib/src/scheduler/scheduler_service.dart
  - Tasks persist to app_settings with interval tracking (lastRunAt)
  - Three default tasks: sync (30m), date-rollover (24h), tmdb-refresh (6h)
  - Evaluated when app gains focus via AppLifecycleListener; no background threads
- Home screen UI with manual sync button and task status
- Configuration precedence rules (env variables > app_settings > defaults) in lib/src/config/config_precedence_service.dart

**Home Screen UI includes:**
- Entity counts (shows, sources, recommendations, contacts, queued operations)
- Session info and active profile selector
- Client config form (server URL, mDNS toggle, save)
- Manual sync button (triggers push + pull immediately)
- Task execution happens automatically when app is opened

Next implementation steps:
1. Implement TMDB update fetching in _handleTmdbRefreshTask() (currently a placeholder).
2. Add conflict handling and multi-device sync precedence.
3. Expand UI with show/source/recommendation CRUD operations.

## Local Setup (WSL/Linux)

From this directory:

flutter pub get
flutter run -d linux

For mobile and Windows targets, use normal Flutter platform setup on a compatible host.
