import 'package:flutter_dotenv/flutter_dotenv.dart';

import '../config/client_config.dart';
import '../local/local_database.dart';

/// Manages configuration precedence during app startup.
/// Order: Persisted app_settings > Environment variables (dev fallback) > Hardcoded defaults
class ConfigPrecedenceService {
  ConfigPrecedenceService({required this.database});

  final LocalDatabase database;

  String? _readEnv(String key) {
    if (!dotenv.isInitialized) {
      return null;
    }

    final value = dotenv.env[key];
    if (value == null || value.isEmpty) {
      return null;
    }

    return value;
  }

  /// Resolve final client config with precedence rules
  Future<ClientAppConfig> resolveConfig() async {
    // 1. Start with hardcoded defaults
    var config = ClientAppConfig.defaults;

    // 2. Apply environment values as development fallback.
    final envServerUrl = _readEnv('MYTV_SERVER_BASE_URL');
    if (envServerUrl != null) {
      config = config.copyWith(serverBaseUrl: envServerUrl);
    }

    final envMdns = _readEnv('MYTV_USE_MDNS_DISCOVERY');
    if (envMdns != null) {
      final mdnsEnabled = envMdns.toLowerCase() == 'true' || envMdns == '1';
      config = config.copyWith(useMdnsDiscovery: mdnsEnabled);
    }

    // 3. Apply persisted settings last so runtime/device values always win.
    final persistedServerUrl = await database.getSetting('server.baseUrl');
    if (persistedServerUrl != null && persistedServerUrl.isNotEmpty) {
      config = config.copyWith(serverBaseUrl: persistedServerUrl);
    }

    final persistedMdnsRaw = await database.getSetting('discovery.useMdns');
    if (persistedMdnsRaw != null) {
      final mdnsEnabled =
          persistedMdnsRaw.toLowerCase() == 'true' || persistedMdnsRaw == '1';
      config = config.copyWith(useMdnsDiscovery: mdnsEnabled);
    }

    return config;
  }

  /// Bootstrap: Load env, apply precedence, and persist resolved config
  Future<ClientAppConfig> bootstrapConfig() async {
    // Load .env if available (non-blocking)
    try {
      await dotenv.load(isOptional: true);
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
