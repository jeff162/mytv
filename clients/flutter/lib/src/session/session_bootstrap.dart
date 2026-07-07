import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../auth/auth_models.dart';
import '../config/client_config.dart';
import '../discovery/server_discovery_service.dart';
import '../local/local_database.dart';
import 'session_models.dart';

class SessionBootstrapService {
  SessionBootstrapService({
    required this.database,
    required this.authState,
    this.discoveryService = const ServerDiscoveryService(),
    http.Client? httpClient,
  }) : _httpClient = httpClient ?? http.Client();

  final LocalDatabase database;
  final AuthState authState;
  final ServerDiscoveryService discoveryService;
  final http.Client _httpClient;
  static const String _localProfilesKey = 'session.localProfilesJson';
  static const String serverAccountSettingsKey =
      'session.serverAccountSettingsJson';
  static const String serverInstanceIdKey = 'server.instanceId';
  static const String serverNameKey = 'server.name';
  static const String serverResolvedBaseUrlKey = 'server.resolvedBaseUrl';
  static const String _deviceIdKey = 'device.id';
  static const Duration _startupNetworkBudget = Duration(milliseconds: 750);
  static const Duration explicitConnectBudget = Duration(seconds: 8);
  static const Duration _requestTimeout = Duration(seconds: 5);
  static const Duration _rediscoveryBudget = Duration(seconds: 2);

  Future<SessionBootstrapResult> bootstrap() async {
    final clientConfig = await database.getClientConfig();
    final accountId = await _resolveAccountId();
    final fallback = await _fallbackSession(accountId: accountId);

    try {
      return await _bootstrapFromServer(
        clientConfig: clientConfig,
        accountId: accountId,
      ).timeout(_startupNetworkBudget);
    } on Object {
      final rediscovered = await _bootstrapFromRediscoveredServer(
        clientConfig: clientConfig,
        accountId: accountId,
      );
      return rediscovered ?? fallback;
    }
  }

  Future<SessionBootstrapResult> connectToConfiguredServer({
    String? transientBaseUrl,
    bool allowServerIdentityChange = false,
    Duration timeout = explicitConnectBudget,
  }) async {
    final clientConfig = await database.getClientConfig();
    final connectConfig = transientBaseUrl == null || transientBaseUrl.isEmpty
        ? clientConfig
        : clientConfig.copyWith(serverBaseUrl: transientBaseUrl);
    final accountId = await _resolveAccountId();
    final result = await _bootstrapFromServer(
      clientConfig: connectConfig,
      accountId: accountId,
      allowServerIdentityChange: allowServerIdentityChange,
    ).timeout(timeout);
    if (transientBaseUrl != null && transientBaseUrl.isNotEmpty) {
      await database.setSetting(
        key: serverResolvedBaseUrlKey,
        value: transientBaseUrl,
      );
    }
    return result;
  }

  Future<SessionBootstrapResult?> _bootstrapFromRediscoveredServer({
    required ClientAppConfig clientConfig,
    required String accountId,
  }) async {
    final expectedInstanceId = await database.getSetting(serverInstanceIdKey);
    if (expectedInstanceId == null || expectedInstanceId.isEmpty) {
      return null;
    }

    try {
      final servers = await discoveryService.discover(
        timeout: _rediscoveryBudget,
      );
      for (final server in servers) {
        if (server.instanceId != expectedInstanceId) continue;
        final stableConfig = clientConfig.copyWith(
          serverBaseUrl: server.baseUrl,
        );
        final connectConfig = clientConfig.copyWith(
          serverBaseUrl: server.resolvedBaseUrl,
        );
        final result = await _bootstrapFromServer(
          clientConfig: connectConfig,
          accountId: accountId,
        ).timeout(_startupNetworkBudget);
        await database.saveClientConfig(stableConfig);
        await database.setSetting(
          key: serverResolvedBaseUrlKey,
          value: server.resolvedBaseUrl,
        );
        return result;
      }
    } on Object {
      return null;
    }

    return null;
  }

  Future<SessionBootstrapResult> _bootstrapFromServer({
    required ClientAppConfig clientConfig,
    required String accountId,
    bool allowServerIdentityChange = false,
  }) async {
    final configJson = await _getJson(
      clientConfig: clientConfig,
      path: '/api/config',
      accountId: accountId,
    );

    final profilesJson = await _getJsonList(
      clientConfig: clientConfig,
      path: '/api/profiles',
      accountId: accountId,
    );
    final accountSettingsJson = await _getJson(
      clientConfig: clientConfig,
      path: '/api/account-settings',
      accountId: accountId,
    );
    final accountSettings = AccountSettingsSnapshot.fromJson(
      accountSettingsJson,
    );
    await database.setSetting(
      key: serverAccountSettingsKey,
      value: jsonEncode(accountSettings.toJson()),
    );

    final profiles = profilesJson.map(AppProfile.fromJson).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    var activeProfileId = await database.getSetting('session.activeProfileId');
    if (activeProfileId == null ||
        profiles.every((profile) => profile.id != activeProfileId)) {
      activeProfileId = null;
    }

    final instanceId = (configJson['instanceId'] as String?) ?? '';
    final serverName = _stringOrDefault(configJson['serverName'], 'MyTV');
    final expectedInstanceId = await database.getSetting(serverInstanceIdKey);
    if (expectedInstanceId != null &&
        expectedInstanceId.isNotEmpty &&
        instanceId.isNotEmpty &&
        instanceId != expectedInstanceId &&
        !allowServerIdentityChange) {
      throw ServerIdentityMismatchException(
        expectedInstanceId: expectedInstanceId,
        actualInstanceId: instanceId,
        serverName: serverName,
      );
    }

    if (instanceId.isNotEmpty) {
      await database.setSetting(key: serverInstanceIdKey, value: instanceId);
      await database.setSetting(key: serverNameKey, value: serverName);
    }

    return SessionBootstrapResult(
      authorizationRequired:
          (configJson['authorizationRequired'] as bool?) ?? false,
      accountId: accountId,
      instanceId: instanceId,
      mdnsName: configJson['mdnsName'] as String?,
      serverName: serverName,
      profiles: profiles,
      activeProfileId: activeProfileId,
      accountSettings: accountSettings,
    );
  }

  Future<SessionBootstrapResult> _fallbackSession({
    required String accountId,
  }) async {
    var activeProfileId = await database.getSetting('session.activeProfileId');
    final storedProfilesRaw = await database.getSetting(_localProfilesKey);
    final localProfiles = _parseLocalProfiles(storedProfilesRaw);

    final hasActiveProfile = localProfiles.any(
      (profile) => profile.id == activeProfileId,
    );
    if (!hasActiveProfile) {
      activeProfileId = null;
    }

    await database.setSetting(
      key: _localProfilesKey,
      value: jsonEncode(
        localProfiles.map((profile) => profile.toJson()).toList(),
      ),
    );

    return SessionBootstrapResult(
      authorizationRequired: false,
      accountId: accountId,
      instanceId: '',
      mdnsName: null,
      serverName: 'MyTV',
      profiles: localProfiles,
      activeProfileId: activeProfileId,
    );
  }

  List<AppProfile> _parseLocalProfiles(String? raw) {
    if (raw == null || raw.isEmpty) {
      return <AppProfile>[];
    }

    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List<dynamic>) {
        return <AppProfile>[];
      }

      return decoded
          .whereType<Map<String, dynamic>>()
          .map((row) {
            final json = row.cast<String, Object?>();
            final profile = AppProfile.fromJson(json);
            if (json.containsKey('originKind')) {
              return profile;
            }
            return AppProfile(
              id: profile.id,
              name: profile.name,
              avatar: profile.avatar,
              originKind: 'device',
              originDeviceId: profile.originDeviceId,
              originDeviceName: profile.originDeviceName ?? 'This device',
            );
          })
          .where((profile) => profile.id.isNotEmpty && profile.name.isNotEmpty)
          .toList();
    } catch (_) {
      return <AppProfile>[];
    }
  }

  Future<void> setActiveProfileId(String profileId) async {
    await database.setSetting(key: 'session.activeProfileId', value: profileId);
  }

  Future<AppProfile> createServerProfile({required String name}) async {
    final clientConfig = await database.getClientConfig();
    final accountId = await _resolveAccountId();
    final deviceId = await database.getSetting(_deviceIdKey);
    final profileJson = await _postJson(
      clientConfig: clientConfig,
      path: '/api/profiles',
      accountId: accountId,
      body: {
        'name': name,
        'originKind': 'device',
        'originDeviceId': deviceId,
        'originDeviceName': _originDeviceName(),
      },
    );
    return AppProfile.fromJson(profileJson);
  }

  Future<AppProfile> createLocalProfile({required String name}) async {
    final profiles = await _loadLocalProfilesForEditing();
    final profile = AppProfile(
      id: 'local-${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      originKind: 'device',
      originDeviceId: await database.getSetting(_deviceIdKey),
      originDeviceName: 'This device',
    );
    profiles.add(profile);
    await _saveLocalProfiles(profiles);
    return profile;
  }

  Future<void> renameLocalProfile({
    required String profileId,
    required String name,
  }) async {
    final profiles = await _loadLocalProfilesForEditing();
    final index = profiles.indexWhere((profile) => profile.id == profileId);
    if (index < 0) {
      return;
    }

    profiles[index] = AppProfile(
      id: profiles[index].id,
      name: name,
      avatar: profiles[index].avatar,
      originKind: profiles[index].originKind,
      originDeviceId: profiles[index].originDeviceId,
      originDeviceName: profiles[index].originDeviceName,
    );
    await _saveLocalProfiles(profiles);
  }

  Future<bool> deleteLocalProfile(String profileId) async {
    final profiles = await _loadLocalProfilesForEditing();
    if (profiles.length <= 1) {
      return false;
    }

    profiles.removeWhere((profile) => profile.id == profileId);
    await _saveLocalProfiles(profiles);

    final activeProfileId = await database.getSetting(
      'session.activeProfileId',
    );
    if (activeProfileId == profileId && profiles.isNotEmpty) {
      await database.setSetting(
        key: 'session.activeProfileId',
        value: profiles.first.id,
      );
    }

    return true;
  }

  Future<List<AppProfile>> _loadLocalProfilesForEditing() async {
    final storedProfilesRaw = await database.getSetting(_localProfilesKey);
    final profiles = _parseLocalProfiles(storedProfilesRaw);
    if (profiles.isNotEmpty) {
      return profiles;
    }

    final activeProfileId = await database.getSetting(
      'session.activeProfileId',
    );
    if (activeProfileId != null && activeProfileId.isNotEmpty) {
      return [
        AppProfile(
          id: activeProfileId,
          name: 'Local Device Profile',
          originKind: 'device',
          originDeviceId: await database.getSetting(_deviceIdKey),
          originDeviceName: 'This device',
        ),
      ];
    }

    return <AppProfile>[];
  }

  Future<void> _saveLocalProfiles(List<AppProfile> profiles) async {
    await database.setSetting(
      key: _localProfilesKey,
      value: jsonEncode(profiles.map((profile) => profile.toJson()).toList()),
    );
  }

  Future<String> _resolveAccountId() async {
    return authState.accountId;
  }

  Future<Map<String, Object?>> _getJson({
    required ClientAppConfig clientConfig,
    required String path,
    required String accountId,
  }) async {
    final headers = _headers(accountId);
    final response = await _httpClient
        .get(_uri(clientConfig.serverBaseUrl, path), headers: headers)
        .timeout(_requestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SessionBootstrapException(
        'Request failed for $path: ${response.statusCode} ${response.reasonPhrase}',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw SessionBootstrapException('Invalid JSON shape from $path');
    }
    return decoded.cast<String, Object?>();
  }

  Future<Map<String, Object?>> _postJson({
    required ClientAppConfig clientConfig,
    required String path,
    required String accountId,
    required Map<String, Object?> body,
  }) async {
    final headers = _headers(accountId);
    headers['content-type'] = 'application/json';
    final response = await _httpClient
        .post(
          _uri(clientConfig.serverBaseUrl, path),
          headers: headers,
          body: jsonEncode(body),
        )
        .timeout(_requestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SessionBootstrapException(
        'Request failed for $path: ${response.statusCode} ${response.reasonPhrase}',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! Map<String, dynamic>) {
      throw SessionBootstrapException('Invalid JSON shape from $path');
    }
    return decoded.cast<String, Object?>();
  }

  Future<List<Map<String, Object?>>> _getJsonList({
    required ClientAppConfig clientConfig,
    required String path,
    required String accountId,
  }) async {
    final headers = _headers(accountId);
    final response = await _httpClient
        .get(_uri(clientConfig.serverBaseUrl, path), headers: headers)
        .timeout(_requestTimeout);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SessionBootstrapException(
        'Request failed for $path: ${response.statusCode} ${response.reasonPhrase}',
      );
    }
    final decoded = jsonDecode(response.body);
    if (decoded is! List<dynamic>) {
      throw SessionBootstrapException('Invalid JSON list shape from $path');
    }
    return decoded
        .whereType<Map<String, dynamic>>()
        .map((row) => row.cast<String, Object?>())
        .toList();
  }

  Map<String, String> _headers(String accountId) {
    final headers = <String, String>{'x-account-id': accountId};
    if (authState.isAuthenticated &&
        authState.token != null &&
        authState.token!.isNotEmpty) {
      headers['authorization'] = 'Bearer ${authState.token}';
    }
    return headers;
  }

  String _originDeviceName() {
    try {
      if (Platform.localHostname.isNotEmpty) {
        return Platform.localHostname;
      }
    } catch (_) {
      // Platform.localHostname is best-effort metadata for display only.
    }
    return 'This device';
  }

  String _stringOrDefault(Object? value, String fallback) {
    if (value is! String) return fallback;
    final trimmed = value.trim();
    return trimmed.isEmpty ? fallback : trimmed;
  }

  Uri _uri(String baseUrl, String path) {
    final normalizedBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$normalizedBase$path');
  }

  void dispose() {
    _httpClient.close();
  }
}

class SessionBootstrapException implements Exception {
  SessionBootstrapException(this.message);

  final String message;

  @override
  String toString() => 'SessionBootstrapException: $message';
}

class ServerIdentityMismatchException extends SessionBootstrapException {
  ServerIdentityMismatchException({
    required this.expectedInstanceId,
    required this.actualInstanceId,
    required this.serverName,
  }) : super(
         'Expected server $expectedInstanceId but reached $actualInstanceId ($serverName).',
       );

  final String expectedInstanceId;
  final String actualInstanceId;
  final String serverName;
}
