import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/auth/auth_models.dart';
import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/discovery/server_discovery_service.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/session/profile_share_secret_store.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('SessionBootstrapService', () {
    late LocalDatabase database;

    setUpAll(() async {
      database = await initializeTestDatabase();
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
                '{"hasTmdb":false,"instanceId":"server-1","mdnsName":"mytv","serverName":"Living Room MyTV"}',
                200,
              );
            case '/api/profiles':
              return http.Response(
                '[{"id":"profile-1","name":"Jamie","originKind":"server"}]',
                200,
              );
            case '/api/account-settings':
              return http.Response(
                '{"householdSources":false,"enableAI":true,"showRecommendations":true}',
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

    test('server bootstrap preserves active local profile in profile list', () async {
      await database.setSetting(
        key: 'session.localProfilesJson',
        value:
            '[{"id":"local-profile","name":"Device Profile","originKind":"device"}]',
      );
      await database.setSetting(
        key: 'session.activeProfileId',
        value: 'local-profile',
      );

      final service = SessionBootstrapService(
        database: database,
        authState: AuthState.localUnauthenticated,
        httpClient: MockClient((request) async {
          switch (request.url.path) {
            case '/api/config':
              return http.Response(
                '{"hasTmdb":false,"instanceId":"server-1","mdnsName":"mytv","serverName":"Living Room MyTV"}',
                200,
              );
            case '/api/profiles':
              return http.Response(
                '[{"id":"server-profile","name":"Server Profile","originKind":"server"}]',
                200,
              );
            case '/api/account-settings':
              return http.Response(
                '{"householdSources":false,"enableAI":true,"showRecommendations":true}',
                200,
              );
          }
          return http.Response('not found', 404);
        }),
      );

      final session = await service.connectToConfiguredServer(
        transientBaseUrl: 'http://172.31.142.92:3000',
      );

      expect(session.activeProfileId, 'local-profile');
      expect(
        session.profiles.map((profile) => profile.id),
        containsAll(['local-profile', 'server-profile']),
      );
    });

    test(
      'offline fallback keeps the selected server profile after reload',
      () async {
        final onlineService = SessionBootstrapService(
          database: database,
          authState: AuthState.localUnauthenticated,
          httpClient: MockClient((request) async {
            switch (request.url.path) {
              case '/api/config':
                return http.Response(
                  '{"hasTmdb":false,"instanceId":"server-1","mdnsName":"mytv","serverName":"Living Room MyTV"}',
                  200,
                );
              case '/api/profiles':
                return http.Response(
                  '[{"id":"profile-1","name":"Jamie","originKind":"server"}]',
                  200,
                );
              case '/api/account-settings':
                return http.Response(
                  '{"householdSources":false,"enableAI":true,"showRecommendations":true}',
                  200,
                );
            }
            return http.Response('not found', 404);
          }),
        );
        await onlineService.bootstrap();
        await onlineService.setActiveProfileId('profile-1');

        final offlineService = SessionBootstrapService(
          database: database,
          authState: AuthState.localUnauthenticated,
          discoveryService: const _NoServersDiscoveryService(),
          httpClient: MockClient((request) async {
            return http.Response('server unavailable', 503);
          }),
        );

        final session = await offlineService.bootstrap();

        expect(session.activeProfileId, 'profile-1');
        expect(session.profiles.single.id, 'profile-1');
        expect(session.profiles.single.name, 'Jamie');
      },
    );

    test('offline restart preserves an active local profile', () async {
      final firstService = SessionBootstrapService(
        database: database,
        authState: AuthState.localUnauthenticated,
        discoveryService: const _NoServersDiscoveryService(),
        httpClient: MockClient((request) async {
          return http.Response('server unavailable', 503);
        }),
      );
      final profile = await firstService.createLocalProfile(name: 'Jamie');
      await firstService.setActiveProfileId(profile.id);

      final restartedService = SessionBootstrapService(
        database: database,
        authState: AuthState.localUnauthenticated,
        discoveryService: const _NoServersDiscoveryService(),
        httpClient: MockClient((request) async {
          return http.Response('server unavailable', 503);
        }),
      );

      final session = await restartedService.bootstrap();

      expect(session.activeProfileId, profile.id);
      expect(session.profiles, hasLength(1));
      expect(session.profiles.single.name, 'Jamie');
      expect(await database.getSetting('session.activeProfileId'), profile.id);
    });

    test('a profile created on the device gets its own share secret', () async {
      // Share codes are built offline, so a device profile needs a
      // secret before it ever reaches a server.
      final service = SessionBootstrapService(
        database: database,
        authState: AuthState.localUnauthenticated,
        discoveryService: const _NoServersDiscoveryService(),
      );
      final first = await service.createLocalProfile(name: 'Jamie');
      final second = await service.createLocalProfile(name: 'Sid');

      final store = ProfileShareSecretStore(database);
      final firstSecret = await store.read(first.id);
      expect(firstSecret, matches(RegExp(r'^[A-Z0-9]{8}$')));
      expect(await store.read(second.id), isNot(firstSecret));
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
                '{"hasTmdb":false,"instanceId":"server-1","mdnsName":"mytv","serverName":"Living Room MyTV"}',
                200,
              );
            case '/api/profiles':
              return http.Response('[]', 200);
            case '/api/account-settings':
              return http.Response(
                '{"householdSources":false,"enableAI":true,"showRecommendations":true}',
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

    test('server profile creation uses cached resolved address', () async {
      await database.saveClientConfig(
        const ClientAppConfig(
          serverBaseUrl: 'http://mytv.local:3000',
          useMdnsDiscovery: true,
        ),
      );
      await database.setSetting(
        key: SessionBootstrapService.serverResolvedBaseUrlKey,
        value: 'http://172.31.142.92:3000',
      );

      Uri? requestedUrl;
      final service = SessionBootstrapService(
        database: database,
        authState: AuthState.localUnauthenticated,
        httpClient: MockClient((request) async {
          requestedUrl = request.url;
          return http.Response(
            '{"id":"profile-new","name":"New Profile","originKind":"device"}',
            200,
          );
        }),
      );

      final profile = await service.createServerProfile(name: 'New Profile');
      final savedConfig = await database.getClientConfig();

      expect(profile.id, 'profile-new');
      expect(requestedUrl?.host, '172.31.142.92');
      expect(requestedUrl?.path, '/api/profiles');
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
                  '{"hasTmdb":false,"instanceId":"server-new","serverName":"Living Room MyTV"}',
                  200,
                );
              case '/api/profiles':
                return http.Response('[]', 200);
              case '/api/account-settings':
                return http.Response(
                  '{"householdSources":false,"enableAI":true,"showRecommendations":true}',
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
                '{"hasTmdb":false,"instanceId":"server-new","serverName":"Living Room MyTV"}',
                200,
              );
            case '/api/profiles':
              return http.Response('[]', 200);
            case '/api/account-settings':
              return http.Response(
                '{"householdSources":false,"enableAI":true,"showRecommendations":true}',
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

class _NoServersDiscoveryService extends ServerDiscoveryService {
  const _NoServersDiscoveryService();

  @override
  Future<List<DiscoveredServer>> discover({
    Duration timeout = const Duration(seconds: 3),
  }) async {
    return const <DiscoveredServer>[];
  }
}
