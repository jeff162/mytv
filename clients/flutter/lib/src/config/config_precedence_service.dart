// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter/foundation.dart';

import '../config/client_config.dart';
import '../local/local_database.dart';
import '../server/server_connection_service.dart';
import 'dev_env.dart';

/// Manages configuration precedence during app startup.
/// Order: Persisted app_settings > Environment variables (dev fallback) > Hardcoded defaults
class ConfigPrecedenceService {
  ConfigPrecedenceService({
    required this.database,
    DevEnv? devEnv,
    ServerConnectionService? serverConnectionService,
  }) : devEnv = devEnv ?? DevEnv(),
       serverConnectionService =
           serverConnectionService ??
           ServerConnectionService(database: database);

  final LocalDatabase database;
  final DevEnv devEnv;
  final ServerConnectionService serverConnectionService;

  /// Resolve stored client config with precedence rules.
  ///
  /// Defaults are request-time fallbacks, not saved device configuration.
  Future<ClientAppConfig> resolveConfig() async {
    // 1. Start with no configured server address, except in the web build,
    // which is served by its household server: the page's own address is
    // that server, and saving it makes the build count as configured.
    var config = ClientAppConfig(
      serverBaseUrl: kIsWeb ? Uri.base.origin : '',
      useMdnsDiscovery: ClientAppConfig.defaults.useMdnsDiscovery,
    );

    // 2. Apply environment values as development fallback.
    final envServerUrl = await devEnv.read('MYTV_SERVER_BASE_URL');
    if (envServerUrl != null) {
      config = config.copyWith(serverBaseUrl: envServerUrl);
    }

    final envMdns = await devEnv.read('MYTV_USE_MDNS_DISCOVERY');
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
    // Resolve config with precedence
    final resolved = await resolveConfig();

    // Persist resolved config for next startup without converting defaults into
    // user/device configuration.
    await serverConnectionService.saveStableConfig(resolved);

    return resolved;
  }
}
