import 'package:flutter_dotenv/flutter_dotenv.dart';

import '../config/client_config.dart';
import '../local/local_database.dart';

/// Manages configuration precedence during app startup.
/// Order: Environment variables > Persisted app_settings > Server defaults > Hardcoded defaults
class ConfigPrecedenceService {
  ConfigPrecedenceService({
    required this.database,
  });

  final LocalDatabase database;

  /// Resolve final client config with precedence rules
  Future<ClientAppConfig> resolveConfig() async {
    // 1. Start with hardcoded defaults
    var config = ClientAppConfig.defaults;

    // 2. Apply persisted app_settings (user-set values)
    final persistedConfig = await database.getClientConfig();
    if (persistedConfig.serverBaseUrl.isNotEmpty &&
        persistedConfig.serverBaseUrl != ClientAppConfig.defaults.serverBaseUrl) {
      config = config.copyWith(serverBaseUrl: persistedConfig.serverBaseUrl);
    }
    config = config.copyWith(useMdnsDiscovery: persistedConfig.useMdnsDiscovery);

    // 3. Apply environment variable overrides (operator/bootstrap level)
    final envServerUrl = dotenv.env['MYTV_SERVER_BASE_URL'];
    if (envServerUrl != null && envServerUrl.isNotEmpty) {
      config = config.copyWith(serverBaseUrl: envServerUrl);
    }

    final envMdns = dotenv.env['MYTV_USE_MDNS_DISCOVERY'];
    if (envMdns != null && envMdns.isNotEmpty) {
      final mdnsEnabled = envMdns.toLowerCase() == 'true' || envMdns == '1';
      config = config.copyWith(useMdnsDiscovery: mdnsEnabled);
    }

    return config;
  }

  /// Bootstrap: Load env, apply precedence, and persist resolved config
  Future<ClientAppConfig> bootstrapConfig() async {
    // Load .env if available (non-blocking)
    try {
      await dotenv.load();
    } catch (_) {
      // .env file not found or load failed; continue with empty env
    }

    // Resolve config with precedence
    final resolved = await resolveConfig();

    // Persist resolved config for next startup
    await database.saveClientConfig(resolved);

    return resolved;
  }
}
