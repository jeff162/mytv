import 'background_sync_config.dart';

/// Platform-agnostic interface for background sync scheduling
abstract interface class BackgroundSyncScheduler {
  /// Start background sync with given config
  Future<void> start(BackgroundSyncConfig config);

  /// Stop background sync
  Future<void> stop();

  /// Reschedule with new config
  Future<void> reschedule(BackgroundSyncConfig config);

  /// Check if scheduler is active
  Future<bool> isActive();
}
