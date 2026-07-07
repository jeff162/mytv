import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/auth/auth_models.dart';
import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SessionBootstrapService', () {
    late LocalDatabase database;

    setUpAll(() async {
      database = LocalDatabase.instance;
      await database.initialize();
    });

    setUp(() async {
      await database.resetAllData();
    });

    test('fresh offline device starts without a synthetic profile', () async {
      final service = SessionBootstrapService(
        database: database,
        authState: AuthState.localUnauthenticated,
        httpClient: MockClient((request) async {
          return http.Response('server unavailable', 503);
        }),
      );

      final session = await service.bootstrap();

      expect(session.instanceId, isEmpty);
      expect(session.profiles, isEmpty);
      expect(session.activeProfileId, isNull);
      expect(await database.getSetting('session.activeProfileId'), isNull);
    });

    test('server bootstrap reads friendly server name from config', () async {
      final service = SessionBootstrapService(
        database: database,
        authState: AuthState.localUnauthenticated,
        httpClient: MockClient((request) async {
          switch (request.url.path) {
            case '/api/config':
              return http.Response(
                '{"authorizationRequired":false,"hasTmdb":false,"instanceId":"server-1","mdnsName":"mytv","serverName":"Living Room MyTV"}',
                200,
              );
            case '/api/profiles':
              return http.Response(
                '[{"id":"profile-1","name":"Jamie","originKind":"server"}]',
                200,
              );
            case '/api/account-settings':
              return http.Response(
                '{"householdSources":false,"enableAI":true,"showRecommendations":true,"householdAvailable":true}',
                200,
              );
          }
          return http.Response('not found', 404);
        }),
      );

      final session = await service.bootstrap();

      expect(session.instanceId, 'server-1');
      expect(session.serverName, 'Living Room MyTV');
      expect(session.profiles.single.name, 'Jamie');
      expect(session.activeProfileId, isNull);
    });

    test('explicit server connect can use a transient resolved address', () async {
      await database.saveClientConfig(
        const ClientAppConfig(
          serverBaseUrl: 'http://mytv.local:3000',
          useMdnsDiscovery: true,
        ),
      );

      final requestHosts = <String>[];
      final service = SessionBootstrapService(
        database: database,
        authState: AuthState.localUnauthenticated,
        httpClient: MockClient((request) async {
          requestHosts.add(request.url.host);
          switch (request.url.path) {
            case '/api/config':
              return http.Response(
                '{"authorizationRequired":false,"hasTmdb":false,"instanceId":"server-1","mdnsName":"mytv","serverName":"Living Room MyTV"}',
                200,
              );
            case '/api/profiles':
              return http.Response('[]', 200);
            case '/api/account-settings':
              return http.Response(
                '{"householdSources":false,"enableAI":true,"showRecommendations":true,"householdAvailable":true}',
                200,
              );
          }
          return http.Response('not found', 404);
        }),
      );

      final session = await service.connectToConfiguredServer(
        transientBaseUrl: 'http://172.31.142.92:3000',
      );
      final savedConfig = await database.getClientConfig();

      expect(session.instanceId, 'server-1');
      expect(requestHosts, everyElement('172.31.142.92'));
      expect(savedConfig.serverBaseUrl, 'http://mytv.local:3000');
    });

    test(
      'server connect rejects an unexpected remembered server identity',
      () async {
        await database.setSetting(
          key: SessionBootstrapService.serverInstanceIdKey,
          value: 'server-old',
        );

        final service = SessionBootstrapService(
          database: database,
          authState: AuthState.localUnauthenticated,
          httpClient: MockClient((request) async {
            switch (request.url.path) {
              case '/api/config':
                return http.Response(
                  '{"authorizationRequired":false,"hasTmdb":false,"instanceId":"server-new","serverName":"Living Room MyTV"}',
                  200,
                );
              case '/api/profiles':
                return http.Response('[]', 200);
              case '/api/account-settings':
                return http.Response(
                  '{"householdSources":false,"enableAI":true,"showRecommendations":true,"householdAvailable":true}',
                  200,
                );
            }
            return http.Response('not found', 404);
          }),
        );

        expect(
          service.connectToConfiguredServer(),
          throwsA(isA<ServerIdentityMismatchException>()),
        );
        expect(
          await database.getSetting(
            SessionBootstrapService.serverInstanceIdKey,
          ),
          'server-old',
        );
      },
    );

    test('setup server connect can adopt the selected server identity', () async {
      await database.setSetting(
        key: SessionBootstrapService.serverInstanceIdKey,
        value: 'server-old',
      );

      final service = SessionBootstrapService(
        database: database,
        authState: AuthState.localUnauthenticated,
        httpClient: MockClient((request) async {
          switch (request.url.path) {
            case '/api/config':
              return http.Response(
                '{"authorizationRequired":false,"hasTmdb":false,"instanceId":"server-new","serverName":"Living Room MyTV"}',
                200,
              );
            case '/api/profiles':
              return http.Response('[]', 200);
            case '/api/account-settings':
              return http.Response(
                '{"householdSources":false,"enableAI":true,"showRecommendations":true,"householdAvailable":true}',
                200,
              );
          }
          return http.Response('not found', 404);
        }),
      );

      final session = await service.connectToConfiguredServer(
        allowServerIdentityChange: true,
      );

      expect(session.instanceId, 'server-new');
      expect(
        await database.getSetting(SessionBootstrapService.serverInstanceIdKey),
        'server-new',
      );
    });
  });
}
