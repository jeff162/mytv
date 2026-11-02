// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import '../auth/auth_service.dart';
import '../local/local_database.dart';
import '../server/server_connection_service.dart';
import '../session/profile_share_secret_store.dart';
import '../session/session_bootstrap.dart';
import '../session/session_models.dart';
import 'local_sync_service.dart';
import 'sync_client.dart';

class SyncOrchestrator {
  SyncOrchestrator({
    required this.database,
    required this.authService,
    required this.deviceIdProvider,
    required this.profileIdProvider,
    ServerConnectionService? serverConnectionService,
  }) : serverConnectionService =
           serverConnectionService ??
           ServerConnectionService(database: database);

  final LocalDatabase database;
  final AuthService authService;
  final Future<String> Function() deviceIdProvider;
  final Future<String?> Function() profileIdProvider;
  final ServerConnectionService serverConnectionService;

  Future<void> synchronizeNow() async {
    final activeProfileId = await _activeProfileId();
    final syncService = await _buildSyncService(profileId: activeProfileId);
    await syncService.pushQueuedOperations();
    final cursorKey = await _cursorKey(activeProfileId);
    final lastCursor = await database.getSetting(cursorKey);
    final cursorInt = int.tryParse(lastCursor ?? '0') ?? 0;
    final result = await syncService.pullAndApply(since: cursorInt);
    await syncService.seedFromServerSnapshot(
      authoritative: result.snapshotRequired || result.deviceInactive,
    );
    await database.setSetting(key: cursorKey, value: result.cursor.toString());
    await syncService.acknowledgePulledCursor(cursor: result.cursor);
    await _fetchShareSecretIfMissing(activeProfileId);
  }

  Future<ProfileSnapshotSeedResult> bootstrapActiveProfileFromServer() async {
    final activeProfileId = await _activeProfileId();
    final syncService = await _buildSyncService(profileId: activeProfileId);
    await syncService.pushQueuedOperations();
    final cursorKey = await _cursorKey(activeProfileId);
    final lastCursor = await database.getSetting(cursorKey);
    final cursorInt = int.tryParse(lastCursor ?? '0') ?? 0;
    final pullResult = await syncService.pullAndApply(since: cursorInt);
    final seedResult = await syncService.seedFromServerSnapshot(
      authoritative: pullResult.snapshotRequired || pullResult.deviceInactive,
    );
    await database.setSetting(
      key: cursorKey,
      value: pullResult.cursor.toString(),
    );
    await syncService.acknowledgePulledCursor(cursor: pullResult.cursor);
    await _fetchShareSecretIfMissing(activeProfileId);

    return seedResult;
  }

  Future<HouseholdSourceMergeResult> mergeHouseholdSourcesOnOptIn() async {
    final syncService = await _buildSyncService(syncSources: true);
    return syncService.mergeHouseholdSourcesOnOptIn();
  }

  Future<LocalSyncService> _buildSyncService({
    String? profileId,
    bool? syncSources,
  }) async {
    final activeProfileId = profileId ?? await _activeProfileId();
    final syncClient = await _buildSyncClient();

    return LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: activeProfileId,
      syncSources: syncSources ?? await _shouldSyncSources(),
    );
  }

  /// Fetches the profile's share secret once and keeps it, so share
  /// codes can be built offline. A failure leaves it missing for the
  /// next sync to retry, rather than failing a sync that has already
  /// succeeded.
  Future<void> _fetchShareSecretIfMissing(String profileId) async {
    final store = ProfileShareSecretStore(database);
    if (await store.read(profileId) != null) return;
    try {
      final syncClient = await _buildSyncClient();
      await store.save(
        profileId,
        await syncClient.getShareSecret(profileId: profileId),
      );
    } on Exception {
      return;
    }
  }

  Future<String> _activeProfileId() async {
    return await profileIdProvider() ?? 'flutter-demo-profile';
  }

  Future<String> _cursorKey(String profileId) async {
    final serverInstanceId =
        await database.getSetting(
          SessionBootstrapService.serverInstanceIdKey,
        ) ??
        'local';
    return 'sync.lastCursor.$serverInstanceId.$profileId';
  }

  Future<bool> _shouldSyncSources() async {
    final settingsRaw = await database.getSetting(
      SessionBootstrapService.serverAccountSettingsKey,
    );
    final accountSettings = _parseAccountSettings(settingsRaw);
    if (!accountSettings.householdSources) return true;

    final rawOptIn = await database.getSetting('sources.useHouseholdSources');
    return rawOptIn == 'true' || rawOptIn == '1';
  }

  AccountSettingsSnapshot _parseAccountSettings(String? raw) {
    if (raw == null || raw.isEmpty) return AccountSettingsSnapshot.defaults;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return AccountSettingsSnapshot.fromJson(
          decoded.cast<String, Object?>(),
        );
      }
    } catch (_) {
      return AccountSettingsSnapshot.defaults;
    }
    return AccountSettingsSnapshot.defaults;
  }

  Future<SyncClient> _buildSyncClient() async {
    final config = await serverConnectionService.requestConfig();
    final deviceId = await deviceIdProvider();
    return SyncClient(
      baseUrl: config.serverBaseUrl,
      deviceId: deviceId,
      authTokenProvider: () async => authService.currentState.token,
      accountIdProvider: () async => authService.currentState.accountId,
      profileIdProvider: profileIdProvider,
    );
  }
}
