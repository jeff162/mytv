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
- Background sync scheduling with timer-based orchestration in lib/src/sync/background_sync_* (ready for WorkManager on mobile)

Next implementation steps:
1. Add background sync UI controls (enable/disable, interval configuration).
2. Add startup precedence between app settings and server-provided defaults/overrides.
3. Add background sync for iOS with native Background Tasks.

## Local Setup (WSL/Linux)

From this directory:

flutter pub get
flutter run -d linux

For mobile and Windows targets, use normal Flutter platform setup on a compatible host.
