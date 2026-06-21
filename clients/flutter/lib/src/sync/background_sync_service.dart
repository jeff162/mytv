import '../local/local_database.dart';
import 'background_sync_config.dart';
import 'local_sync_service.dart';

/// Orchestrates background sync scheduling (push queued ops + pull new ones).
/// Uses platform-specific schedulers (WorkManager on Android, Timer elsewhere).
/// Falls back to Timer-based for desktop/web.
class BackgroundSyncService {
  BackgroundSyncService({
    required this.database,
  });

  final LocalDatabase database;

  /// Load persisted sync config or return defaults
  Future<BackgroundSyncConfig> getConfig() async {
    final persisted = await database.getSetting('sync.backgroundConfig');
    if (persisted == null || persisted.isEmpty) {
      return BackgroundSyncConfig.fromJson({});
    }

    try {
      final json = (await database.getSetting('sync.backgroundConfig') ?? '{}')
          .split('|') // Simple serialization
          .fold<Map<String, Object?>>({}, (acc, kv) {
            final parts = kv.split(':');
            if (parts.length == 2) {
              acc[parts[0]] = parts[1];
            }
            return acc;
          });
      return BackgroundSyncConfig.fromJson(json);
    } catch (_) {
      return BackgroundSyncConfig.fromJson({});
    }
  }

  /// Persist sync config
  Future<void> setConfig(BackgroundSyncConfig config) async {
    final serialized = [
      'isEnabled:${config.isEnabled}',
      'interval:${config.interval.minutes}',
      'requireCharging:${config.requireCharging}',
      'requireNetwork:${config.requireNetwork}',
    ].join('|');
    await database.setSetting(key: 'sync.backgroundConfig', value: serialized);
  }

  /// Perform sync (push queued ops + pull new ones) with given service
  /// Used by background schedulers or manual sync triggers
  Future<void> performSync(LocalSyncService syncService) async {
    try {
      // Push any queued operations
      await syncService.pushQueuedOperations();

      // Pull new operations since last cursor
      final lastCursor = await database.getSetting('sync.lastCursor');
      final cursorInt = int.tryParse(lastCursor ?? '0') ?? 0;
      await syncService.pullAndApply(since: cursorInt);
    } catch (e) {
      // Log but don't throw; background syncs should be resilient
      // TODO: Use a proper logger instead of print
    }
  }

  /// Get timestamp of last successful sync
  Future<DateTime?> getLastSyncTime() async {
    final timestampStr = await database.getSetting('sync.lastSyncTime');
    if (timestampStr == null || timestampStr.isEmpty) return null;
    try {
      return DateTime.parse(timestampStr);
    } catch (_) {
      return null;
    }
  }

  /// Record successful sync completion
  Future<void> recordSyncComplete() async {
    await database.setSetting(
      key: 'sync.lastSyncTime',
      value: DateTime.now().toIso8601String(),
    );
  }
}
