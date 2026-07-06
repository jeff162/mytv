import '../auth/auth_service.dart';
import '../local/local_database.dart';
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

  Future<LocalSyncService> _buildSyncService() async {
    final activeProfileId = await profileIdProvider() ?? 'flutter-demo-profile';
    final syncClient = await _buildSyncClient();

    return LocalSyncService(
      database: database,
      syncClient: syncClient,
      profileId: activeProfileId,
    );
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
