import 'dart:convert';
import 'dart:async';
import 'dart:io';

import 'package:http/http.dart' as http;

import '../auth/auth_models.dart';
import '../config/client_config.dart';
import '../local/local_database.dart';
import 'session_models.dart';

class SessionBootstrapService {
  SessionBootstrapService({
    required this.database,
    required this.authState,
    http.Client? httpClient,
  }) : _httpClient = httpClient ?? http.Client();

  final LocalDatabase database;
  final AuthState authState;
  final http.Client _httpClient;
  static const String _localProfilesKey = 'session.localProfilesJson';
  static const Duration _startupNetworkBudget = Duration(milliseconds: 750);
  static const Duration _requestTimeout = Duration(seconds: 5);

  Future<SessionBootstrapResult> bootstrap() async {
    final clientConfig = await database.getClientConfig();
    final accountId = await _resolveAccountId();
    final fallback = await _fallbackSession(accountId: accountId);

    try {
      return await _bootstrapFromServer(
        clientConfig: clientConfig,
        accountId: accountId,
      ).timeout(_startupNetworkBudget);
    } on SessionBootstrapException {
      return fallback;
    } on TimeoutException {
      return fallback;
    } on SocketException {
      return fallback;
    } on http.ClientException {
      return fallback;
    }
  }

  Future<SessionBootstrapResult> _bootstrapFromServer({
    required ClientAppConfig clientConfig,
    required String accountId,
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

    final profiles = profilesJson.map(AppProfile.fromJson).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    var activeProfileId = await database.getSetting('session.activeProfileId');
    if (activeProfileId == null ||
        profiles.every((profile) => profile.id != activeProfileId)) {
      activeProfileId = profiles.isNotEmpty ? profiles.first.id : null;
      if (activeProfileId != null) {
        await database.setSetting(
          key: 'session.activeProfileId',
          value: activeProfileId,
        );
      }
    }

    return SessionBootstrapResult(
      authorizationRequired:
          (configJson['authorizationRequired'] as bool?) ?? false,
      accountId: accountId,
      instanceId: (configJson['instanceId'] as String?) ?? '',
      mdnsName: configJson['mdnsName'] as String?,
      profiles: profiles,
      activeProfileId: activeProfileId,
    );
  }

  Future<SessionBootstrapResult> _fallbackSession({
    required String accountId,
  }) async {
    var activeProfileId = await database.getSetting('session.activeProfileId');
    if (activeProfileId == null || activeProfileId.isEmpty) {
      activeProfileId = 'local-device-profile';
      await database.setSetting(
        key: 'session.activeProfileId',
        value: activeProfileId,
      );
    }

    final storedProfilesRaw = await database.getSetting(_localProfilesKey);
    final localProfiles = _parseLocalProfiles(storedProfilesRaw);

    if (localProfiles.isEmpty) {
      localProfiles.add(
        AppProfile(id: activeProfileId, name: 'Local Device Profile'),
      );
    }

    final hasActiveProfile = localProfiles.any(
      (profile) => profile.id == activeProfileId,
    );
    if (!hasActiveProfile) {
      activeProfileId = localProfiles.first.id;
      await database.setSetting(
        key: 'session.activeProfileId',
        value: activeProfileId,
      );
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
          .map((row) => AppProfile.fromJson(row.cast<String, Object?>()))
          .where((profile) => profile.id.isNotEmpty && profile.name.isNotEmpty)
          .toList();
    } catch (_) {
      return <AppProfile>[];
    }
  }

  Future<void> setActiveProfileId(String profileId) async {
    await database.setSetting(key: 'session.activeProfileId', value: profileId);
  }

  Future<AppProfile> createLocalProfile({required String name}) async {
    final profiles = await _loadLocalProfilesForEditing();
    final profile = AppProfile(
      id: 'local-${DateTime.now().microsecondsSinceEpoch}',
      name: name,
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

    final activeProfileId =
        await database.getSetting('session.activeProfileId') ??
        'local-device-profile';
    return [AppProfile(id: activeProfileId, name: 'Local Device Profile')];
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
    final headers = <String, String>{'x-account-id': accountId};
    if (authState.isAuthenticated &&
        authState.token != null &&
        authState.token!.isNotEmpty) {
      headers['authorization'] = 'Bearer ${authState.token}';
    }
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

  Future<List<Map<String, Object?>>> _getJsonList({
    required ClientAppConfig clientConfig,
    required String path,
    required String accountId,
  }) async {
    final headers = <String, String>{'x-account-id': accountId};
    if (authState.isAuthenticated &&
        authState.token != null &&
        authState.token!.isNotEmpty) {
      headers['authorization'] = 'Bearer ${authState.token}';
    }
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
