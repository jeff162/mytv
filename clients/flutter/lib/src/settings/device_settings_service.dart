// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../auth/auth_service.dart';
import '../config/client_config.dart';
import '../device/device_identity_service.dart';
import '../local/local_database.dart';
import '../scheduler/scheduler_service.dart';
import '../security/secure_settings_service.dart';
import '../server/server_connection_service.dart';

class DeviceSettingsService {
  DeviceSettingsService({
    required this.database,
    required this.secureSettings,
    required this.authService,
    required this.schedulerService,
    ServerConnectionService? serverConnectionService,
  }) : serverConnectionService =
           serverConnectionService ??
           ServerConnectionService(database: database);

  final LocalDatabase database;
  final SecureSettingsService secureSettings;
  final AuthService authService;
  final SchedulerService schedulerService;
  final ServerConnectionService serverConnectionService;

  Future<void> saveDeviceSettings({
    required String serverBaseUrl,
    required bool useMdnsDiscovery,
    required String deviceName,
    required String tmdbApiKey,
    required String tmdbWatchRegion,
  }) async {
    await serverConnectionService.saveStableConfig(
      ClientAppConfig(
        serverBaseUrl: serverBaseUrl,
        useMdnsDiscovery: useMdnsDiscovery,
      ),
    );
    await secureSettings.writeTmdbApiKey(tmdbApiKey);
    await DeviceIdentityService(database: database).setDeviceName(deviceName);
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
