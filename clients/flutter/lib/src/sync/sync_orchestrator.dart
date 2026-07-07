import 'dart:convert';

import '../auth/auth_service.dart';
import '../local/local_database.dart';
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
  });

  final LocalDatabase database;
  final AuthService authService;
  final Future<String> Function() deviceIdProvider;
  final Future<String?> Function() profileIdProvider;

  Future<void> synchronizeNow() async {
    final syncService = await _buildSyncService();
    await syncService.pushQueuedOperations();
    final lastCursor = await database.getSetting('sync.lastCursor');
    final cursorInt = int.tryParse(lastCursor ?? '0') ?? 0;
    final result = await syncService.pullAndApply(since: cursorInt);
    await database.setSetting(
      key: 'sync.lastCursor',
      value: result.cursor.toString(),
    );
  }

  Future<HouseholdSourceMergeResult> mergeHouseholdSourcesOnOptIn() async {
    final syncService = await _buildSyncService(syncSources: true);
    return syncService.mergeHouseholdSourcesOnOptIn();
  }

  Future<LocalSyncService> _buildSyncService({bool? syncSources}) async {
    final activeProfileId = await profileIdProvider() ?? 'flutter-demo-profile';
    final syncClient = await _buildSyncClient();

    return LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: activeProfileId,
      syncSources: syncSources ?? await _shouldSyncSources(),
    );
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
    final config = await database.getClientConfig();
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
