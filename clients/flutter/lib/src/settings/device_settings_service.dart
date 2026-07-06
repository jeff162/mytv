import '../auth/auth_service.dart';
import '../config/client_config.dart';
import '../local/local_database.dart';
import '../scheduler/scheduler_service.dart';
import '../security/secure_settings_service.dart';

class DeviceSettingsService {
  DeviceSettingsService({
    required this.database,
    required this.secureSettings,
    required this.authService,
    required this.schedulerService,
  });

  final LocalDatabase database;
  final SecureSettingsService secureSettings;
  final AuthService authService;
  final SchedulerService schedulerService;

  Future<void> saveDeviceSettings({
    required String serverBaseUrl,
    required bool useMdnsDiscovery,
    required String tmdbApiKey,
    required String tmdbWatchRegion,
  }) async {
    await database.saveClientConfig(
      ClientAppConfig(
        serverBaseUrl: serverBaseUrl.isEmpty
            ? ClientAppConfig.defaults.serverBaseUrl
            : serverBaseUrl,
        useMdnsDiscovery: useMdnsDiscovery,
      ),
    );
    await secureSettings.writeTmdbApiKey(tmdbApiKey);
    await database.setSetting(
      key: 'tmdb.watchRegion',
      value: tmdbWatchRegion.isEmpty ? 'US' : tmdbWatchRegion,
    );
  }

  Future<void> clearTmdbApiKey() async {
    await secureSettings.clearTmdbApiKey();
  }

  Future<void> resetDeviceData() async {
    await secureSettings.clearTmdbApiKey();
    await database.resetAllData();
    await authService.clearAuth();
    await authService.initialize();
    await schedulerService.ensureStandardTasks();
  }
}
