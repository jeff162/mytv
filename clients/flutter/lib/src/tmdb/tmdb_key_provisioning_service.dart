// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:http/http.dart' as http;

import '../auth/auth_models.dart';
import '../security/secure_settings_service.dart';
import '../server/server_connection_service.dart';

enum TmdbKeyProvisioningResult {
  stored,
  alreadyConfigured,
  unavailable,
  failed,
}

class TmdbKeyProvisioningService {
  TmdbKeyProvisioningService({
    required this.authState,
    required this.secureSettings,
    required this.serverConnectionService,
    http.Client? httpClient,
  }) : _httpClient = httpClient ?? http.Client();

  final AuthState authState;
  final SecureSettingsService secureSettings;
  final ServerConnectionService serverConnectionService;
  final http.Client _httpClient;

  Future<TmdbKeyProvisioningResult> provisionIfEmpty() async {
    if (await secureSettings.readTmdbApiKey() != null) {
      return TmdbKeyProvisioningResult.alreadyConfigured;
    }
    return fetchAndStore();
  }

  Future<TmdbKeyProvisioningResult> fetchAndStore() async {
    try {
      final config = await serverConnectionService.requestConfig();
      if (config.serverBaseUrl.isEmpty) {
        return TmdbKeyProvisioningResult.unavailable;
      }

      final response = await _httpClient
          .get(
            _uri(config.serverBaseUrl, '/api/tmdb/client-key'),
            headers: _headers(),
          )
          .timeout(const Duration(seconds: 5));

      if (response.statusCode == 403 || response.statusCode == 404) {
        return TmdbKeyProvisioningResult.unavailable;
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return TmdbKeyProvisioningResult.failed;
      }

      final decoded = jsonDecode(response.body);
      if (decoded is! Map<String, dynamic>) {
        return TmdbKeyProvisioningResult.failed;
      }

      final key = decoded['tmdbApiKey']?.toString().trim();
      if (key == null || key.isEmpty) {
        return TmdbKeyProvisioningResult.unavailable;
      }

      await secureSettings.writeTmdbApiKey(key);
      return TmdbKeyProvisioningResult.stored;
    } on Object {
      return TmdbKeyProvisioningResult.failed;
    }
  }

  Map<String, String> _headers() {
    final headers = <String, String>{'x-account-id': authState.accountId};
    if (authState.isAuthenticated &&
        authState.token != null &&
        authState.token!.isNotEmpty) {
      headers['authorization'] = 'Bearer ${authState.token}';
    }
    return headers;
  }

  Uri _uri(String baseUrl, String path) {
    final normalizedBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;
    return Uri.parse('$normalizedBase$path');
  }
}
