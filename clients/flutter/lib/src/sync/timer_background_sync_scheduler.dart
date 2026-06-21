import 'dart:async';

import 'background_sync_config.dart';
import 'background_sync_scheduler.dart';
import 'background_sync_service.dart';
import 'local_sync_service.dart';

/// Timer-based background sync scheduler for desktop/web platforms.
/// Falls back when platform-specific schedulers (WorkManager) are unavailable.
class TimerBackgroundSyncScheduler implements BackgroundSyncScheduler {
  TimerBackgroundSyncScheduler({
    required this.backgroundSyncService,
    required this.syncServiceProvider,
  });

  final BackgroundSyncService backgroundSyncService;
  final Future<LocalSyncService> Function() syncServiceProvider;
  Timer? _timer;

  @override
  Future<void> start(BackgroundSyncConfig config) async {
    if (!config.isEnabled) return;
    await stop(); // Cancel any existing timer
    _scheduleSync(config);
  }

  @override
  Future<void> stop() async {
    _timer?.cancel();
    _timer = null;
  }

  @override
  Future<void> reschedule(BackgroundSyncConfig config) async {
    await stop();
    await start(config);
  }

  @override
  Future<bool> isActive() async => _timer != null;

  void _scheduleSync(BackgroundSyncConfig config) {
    _timer = Timer.periodic(
      Duration(minutes: config.interval.minutes),
      (_) async {
        try {
          final syncService = await syncServiceProvider();
          await backgroundSyncService.performSync(syncService);
          await backgroundSyncService.recordSyncComplete();
        } catch (e) {
          // Errors logged in background sync service
        }
      },
    );
  }
}
