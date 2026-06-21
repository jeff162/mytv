import 'dart:convert';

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

  Future<SessionBootstrapResult> bootstrap() async {
    final clientConfig = await database.getClientConfig();
    final accountId = await _resolveAccountId();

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
    if (activeProfileId == null || profiles.every((profile) => profile.id != activeProfileId)) {
      activeProfileId = profiles.isNotEmpty ? profiles.first.id : null;
      if (activeProfileId != null) {
        await database.setSetting(key: 'session.activeProfileId', value: activeProfileId);
      }
    }

    return SessionBootstrapResult(
      authorizationRequired: (configJson['authorizationRequired'] as bool?) ?? false,
      accountId: accountId,
      instanceId: (configJson['instanceId'] as String?) ?? '',
      mdnsName: configJson['mdnsName'] as String?,
      profiles: profiles,
      activeProfileId: activeProfileId,
    );
  }

  Future<void> setActiveProfileId(String profileId) async {
    await database.setSetting(key: 'session.activeProfileId', value: profileId);
  }

  Future<String> _resolveAccountId() async {
    return authState.accountId;
  }

  Future<Map<String, Object?>> _getJson({
    required ClientAppConfig clientConfig,
    required String path,
    required String accountId,
  }) async {
    final headers = <String, String>{
      'x-account-id': accountId,
    };
    if (authState.isAuthenticated && authState.token != null && authState.token!.isNotEmpty) {
      headers['authorization'] = 'Bearer ${authState.token}';
    }
    final response = await _httpClient.get(
      _uri(clientConfig.serverBaseUrl, path),
      headers: headers,
    );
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
    final headers = <String, String>{
      'x-account-id': accountId,
    };
    if (authState.isAuthenticated && authState.token != null && authState.token!.isNotEmpty) {
      headers['authorization'] = 'Bearer ${authState.token}';
    }
    final response = await _httpClient.get(
      _uri(clientConfig.serverBaseUrl, path),
      headers: headers,
    );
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
