// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../config/client_config.dart';
import '../discovery/server_discovery_service.dart';
import '../local/local_database.dart';

class ServerConnectionService {
  const ServerConnectionService({
    required this.database,
    this.discoveryService = const ServerDiscoveryService(),
  });

  final LocalDatabase database;
  final ServerDiscoveryService discoveryService;

  static const String serverInstanceIdKey = 'server.instanceId';
  static const String serverNameKey = 'server.name';
  static const String serverResolvedBaseUrlKey = 'server.resolvedBaseUrl';

  Future<ClientAppConfig> stableConfig() {
    return database.getClientConfig();
  }

  Future<ClientAppConfig> requestConfig({String? transientBaseUrl}) async {
    final config = await stableConfig();
    if (transientBaseUrl != null && transientBaseUrl.isNotEmpty) {
      return config.copyWith(serverBaseUrl: transientBaseUrl);
    }

    final resolvedBaseUrl = await database.getSetting(serverResolvedBaseUrlKey);
    if (resolvedBaseUrl != null && resolvedBaseUrl.isNotEmpty) {
      return config.copyWith(serverBaseUrl: resolvedBaseUrl);
    }

    if (config.serverBaseUrl.isEmpty) {
      return config.copyWith(
        serverBaseUrl: ClientAppConfig.defaults.serverBaseUrl,
      );
    }

    return config;
  }

  Future<void> saveStableConfig(ClientAppConfig config) async {
    final previousConfig = await stableConfig();
    await database.saveClientConfig(config);
    if (previousConfig.serverBaseUrl != config.serverBaseUrl) {
      await clearResolvedBaseUrl();
    }
  }

  Future<void> rememberResolvedBaseUrl(String baseUrl) async {
    if (baseUrl.isEmpty) return;
    await database.setSetting(key: serverResolvedBaseUrlKey, value: baseUrl);
  }

  Future<void> clearResolvedBaseUrl() async {
    await database.setSetting(key: serverResolvedBaseUrlKey, value: '');
  }

  Future<void> rememberServerIdentity({
    required String instanceId,
    required String serverName,
  }) async {
    if (instanceId.isEmpty) return;
    await database.setSetting(key: serverInstanceIdKey, value: instanceId);
    await database.setSetting(key: serverNameKey, value: serverName);
  }

  Future<String?> expectedInstanceId() {
    return database.getSetting(serverInstanceIdKey);
  }

  Future<DiscoveredServer?> rediscoverExpectedServer({
    required Duration timeout,
  }) async {
    final expectedInstanceId = await this.expectedInstanceId();
    if (expectedInstanceId == null || expectedInstanceId.isEmpty) {
      return null;
    }

    final servers = await discoveryService.discover(timeout: timeout);
    for (final server in servers) {
      if (server.instanceId == expectedInstanceId) {
        return server;
      }
    }
    return null;
  }
}
