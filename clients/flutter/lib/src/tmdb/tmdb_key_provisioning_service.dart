// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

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
  });

  final AuthState authState;
  final SecureSettingsService secureSettings;
  final ServerConnectionService serverConnectionService;

  Future<TmdbKeyProvisioningResult> provisionIfEmpty() async {
    if (await secureSettings.readTmdbApiKey() != null) {
      return TmdbKeyProvisioningResult.alreadyConfigured;
    }
    return fetchAndStore();
  }

  Future<TmdbKeyProvisioningResult> fetchAndStore() async {
    try {
      final server = await serverConnectionService.settledClient();
      final response = await server.httpClient
          .get(
            server.uri('/api/tmdb/client-key'),
            headers: authState.requestHeaders,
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
}
