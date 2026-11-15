import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/auth/auth_models.dart';
import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/security/secure_settings_service.dart';
import 'package:mytv_flutter/src/server/server_connection_service.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_key_provisioning_service.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('TmdbKeyProvisioningService', () {
    late LocalDatabase database;
    late SecureSettingsService secureSettings;
    late ServerConnectionService serverConnectionService;

    ServerConnectionService connectionWith(
      Future<http.Response> Function(http.Request request) server,
    ) => ServerConnectionService(
      database: database,
      httpClient: MockClient(server),
    );

    setUpAll(() async {
      database = await initializeTestDatabase();
    });

    setUp(() async {
      await database.resetAllData();
      secureSettings = SecureSettingsService(database: database);
      serverConnectionService = ServerConnectionService(database: database);
      await serverConnectionService.saveStableConfig(
        const ClientAppConfig(
          serverBaseUrl: 'http://mytv.local:3000',
          useMdnsDiscovery: true,
        ),
      );
    });

    test('stores provided key from server', () async {
      final service = TmdbKeyProvisioningService(
        authState: AuthState.localUnauthenticated,
        secureSettings: secureSettings,
        serverConnectionService: connectionWith((request) async {
          expect(request.url.path, '/api/tmdb/client-key');
          expect(request.headers['x-account-id'], 'local');
          return http.Response('{"tmdbApiKey":"server-key"}', 200);
        }),
      );

      final result = await service.fetchAndStore();

      expect(result, TmdbKeyProvisioningResult.stored);
      expect(await secureSettings.readTmdbApiKey(), 'server-key');
    });

    test(
      'does not overwrite an existing key during automatic provisioning',
      () async {
        await secureSettings.writeTmdbApiKey('device-key');
        var requested = false;
        final service = TmdbKeyProvisioningService(
          authState: AuthState.localUnauthenticated,
          secureSettings: secureSettings,
          serverConnectionService: connectionWith((request) async {
            requested = true;
            return http.Response('{"tmdbApiKey":"server-key"}', 200);
          }),
        );

        final result = await service.provisionIfEmpty();

        expect(result, TmdbKeyProvisioningResult.alreadyConfigured);
        expect(requested, isFalse);
        expect(await secureSettings.readTmdbApiKey(), 'device-key');
      },
    );

    test('reports unavailable when server provisioning is disabled', () async {
      final service = TmdbKeyProvisioningService(
        authState: AuthState.localUnauthenticated,
        secureSettings: secureSettings,
        serverConnectionService: connectionWith((request) async {
          return http.Response(
            '{"error":"TMDB key provisioning is disabled"}',
            403,
          );
        }),
      );

      final result = await service.fetchAndStore();

      expect(result, TmdbKeyProvisioningResult.unavailable);
      expect(await secureSettings.readTmdbApiKey(), isNull);
    });
  });
}
