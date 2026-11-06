import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/auth/auth_models.dart';
import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/discovery/server_discovery_service.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/session/profile_share_secret_store.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';
import 'package:mytv_flutter/src/sync/sync_reset_store.dart';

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

    test('a device-only profile can be added to the server', () async {
      await database.saveClientConfig(
        const ClientAppConfig(
          serverBaseUrl: 'http://mytv.local:3000',
          useMdnsDiscovery: false,
        ),
      );
      final serverProfiles = <Map<String, Object?>>[
        {'id': 'server-1', 'name': 'Sid', 'originKind': 'server'},
      ];
      final createBodies = <Map<String, Object?>>[];
      final service = SessionBootstrapService(
        database: database,
        authState: AuthState.localUnauthenticated,
        httpClient: MockClient((request) async {
          switch ('${request.method} ${request.url.path}') {
            case 'GET /api/config':
              return http.Response(
                '{"instanceId":"server-a","serverName":"Den"}',
                200,
              );
            case 'GET /api/account-settings':
              return http.Response('{}', 200);
            case 'GET /api/profiles':
              return http.Response(jsonEncode(serverProfiles), 200);
            case 'POST /api/profiles':
              final body = (jsonDecode(request.body) as Map)
                  .cast<String, Object?>();
              createBodies.add(body);
              serverProfiles.add(body);
              return http.Response(jsonEncode(body), 200);
          }
          return http.Response('not found', 404);
        }),
      );
      final profile = await service.createLocalProfile(name: 'Jamie');
      final secret = await ProfileShareSecretStore(database).read(profile.id);

      final before = await service.bootstrap();
      expect(before.deviceOnlyProfileIds, {profile.id});
      expect(
        await SessionBootstrapService.isDeviceOnlyProfile(database, profile.id),
        isTrue,
      );

      await service.addProfileToServer(profile);

      // Same id and the secret friends already hold, so nothing breaks.
      expect(createBodies, hasLength(1));
      expect(createBodies.single['id'], profile.id);
      expect(createBodies.single['name'], 'Jamie');
      expect(createBodies.single['originKind'], 'device');
      expect(createBodies.single['shareSecret'], secret);
      expect(
        await SessionBootstrapService.isDeviceOnlyProfile(database, profile.id),
        isFalse,
      );
      final after = await service.bootstrap();
      expect(after.deviceOnlyProfileIds, isEmpty);
      expect(after.profiles.where((p) => p.id == profile.id), hasLength(1));

      // Repeating it, as after a failed upload, does not create it twice.
      await service.addProfileToServer(profile);
      expect(createBodies, hasLength(1));
    });

    test(
      'creating a device profile while a server profile is active leaves the server profile alone',
      () async {
        // A server profile is active and no device profile exists yet, as
        // when the server stops and a new profile falls back to the device.
        await database.setSetting(
          key: 'session.serverProfilesJson',
          value: jsonEncode([
            {'id': 'cathy-id', 'name': 'Cathy', 'originKind': 'server'},
          ]),
        );
        final service = SessionBootstrapService(
          database: database,
          authState: AuthState.localUnauthenticated,
          discoveryService: const _NoServersDiscoveryService(),
          httpClient: MockClient((request) async {
            return http.Response('server unavailable', 503);
          }),
        );
        await service.setActiveProfileId('cathy-id');

        final fiona = await service.createLocalProfile(name: 'Fiona');
        final session = await service.offlineSession();

        expect(session.deviceOnlyProfileIds, {fiona.id});
        expect(
          session.profiles.singleWhere((p) => p.id == 'cathy-id').name,
          'Cathy',
        );
      },
    );

    group('a profile deleted on the server', () {
      // The phone cached Fiona (active, with a show) and Sid (never used
      // here) from server-a; the server now lists only Jamie.
      Future<void> seedCachedProfiles() async {
        await database.saveClientConfig(
          const ClientAppConfig(
            serverBaseUrl: 'http://mytv.local:3000',
            useMdnsDiscovery: false,
          ),
        );
        await database.setSetting(
          key: SessionBootstrapService.serverInstanceIdKey,
          value: 'server-a',
        );
        await database.setSetting(
          key: 'session.serverProfilesJson',
          value: jsonEncode([
            {'id': 'fiona', 'name': 'Fiona', 'originKind': 'device'},
            {'id': 'jamie', 'name': 'Jamie', 'originKind': 'server'},
            {'id': 'sid', 'name': 'Sid', 'originKind': 'server'},
          ]),
        );
        await database.setSetting(
          key: 'session.activeProfileId',
          value: 'fiona',
        );
        await database.upsertShow(
          const LocalShow(
            id: 'show-1',
            profileId: 'fiona',
            title: 'Severance',
            status: 'watching',
            updatedAt: 1782864000000,
          ),
        );
      }

      SessionBootstrapService serverAnswering(String instanceId) {
        return SessionBootstrapService(
          database: database,
          authState: AuthState.localUnauthenticated,
          discoveryService: const _NoServersDiscoveryService(),
          httpClient: MockClient((request) async {
            switch (request.url.path) {
              case '/api/config':
                return http.Response(
                  jsonEncode({'instanceId': instanceId, 'serverName': 'Den'}),
                  200,
                );
              case '/api/profiles':
                return http.Response(
                  '[{"id":"jamie","name":"Jamie","originKind":"server"}]',
                  200,
                );
              case '/api/account-settings':
                return http.Response('{}', 200);
            }
            return http.Response('not found', 404);
          }),
        );
      }

      test('is kept on the device at startup if it was used here', () async {
        await seedCachedProfiles();
        final service = serverAnswering('server-a');

        final session = await service.bootstrap();

        expect(session.profilesRemovedFromServer.map((p) => p.id), ['fiona']);
        expect(session.deviceOnlyProfileIds, {'fiona'});
        expect(session.activeProfileId, 'fiona');
        // Sid was never used here, so there is nothing to keep.
        expect(session.profiles.map((p) => p.id), ['fiona', 'jamie']);
        final queued = await database.getQueuedOperations(profileId: 'fiona');
        expect(queued.single.entityId, 'show-1');

        // Reported once, and its data is not queued twice.
        final again = await service.bootstrap();
        expect(again.profilesRemovedFromServer, isEmpty);
        expect(
          await database.getQueuedOperations(profileId: 'fiona'),
          hasLength(1),
        );
      });

      test(
        'a different server at startup stays offline and is reported',
        () async {
          await seedCachedProfiles();

          final session = await serverAnswering('server-b').bootstrap();

          expect(session.instanceId, isEmpty);
          expect(session.serverIdentityChange?.instanceId, 'server-b');
          expect(session.serverIdentityChange?.serverName, 'Den');
          expect(
            await database.getSetting(
              SessionBootstrapService.serverInstanceIdKey,
            ),
            'server-a',
          );
        },
      );

      test(
        'switching asks about a profile the new server also has, on its next sync',
        () async {
          await seedCachedProfiles();
          await database.upsertShow(
            const LocalShow(
              id: 'show-jamie',
              profileId: 'jamie',
              title: 'The Bear',
              status: 'watching',
              updatedAt: 1782864000000,
            ),
          );

          await serverAnswering(
            'server-b',
          ).connectToConfiguredServer(allowServerIdentityChange: true);

          expect(await SyncResetStore(database).profileGeneration('jamie'), -1);
        },
      );

      test(
        'switching leaves a profile already synced with the new server to its generation',
        () async {
          await seedCachedProfiles();
          await database.upsertShow(
            const LocalShow(
              id: 'show-jamie',
              profileId: 'jamie',
              title: 'The Bear',
              status: 'watching',
              updatedAt: 1782864000000,
            ),
          );
          await database.setSetting(
            key: 'sync.generation.profile.server-b.jamie',
            value: '4',
          );

          await serverAnswering(
            'server-b',
          ).connectToConfiguredServer(allowServerIdentityChange: true);

          expect(await SyncResetStore(database).profileGeneration('jamie'), 4);
        },
      );

      test(
        'is kept on the device when the device switches to another server',
        () async {
          await seedCachedProfiles();
          final service = serverAnswering('server-b');

          final session = await service.connectToConfiguredServer(
            allowServerIdentityChange: true,
          );

          expect(session.profilesRemovedFromServer.map((p) => p.id), [
            'fiona',
          ]);
          expect(session.deviceOnlyProfileIds, {'fiona'});
          expect(session.profiles.map((p) => p.id), ['fiona', 'jamie']);
        },
      );
    });

    test('the offline session does not contact the server', () async {
      await database.saveClientConfig(
        const ClientAppConfig(
          serverBaseUrl: 'http://mytv.local:3000',
          useMdnsDiscovery: false,
        ),
      );
      var requests = 0;
      final service = SessionBootstrapService(
        database: database,
        authState: AuthState.localUnauthenticated,
        httpClient: MockClient((request) async {
          requests++;
          return http.Response('unexpected', 500);
        }),
      );
      final profile = await service.createLocalProfile(name: 'Jamie');
      await service.setActiveProfileId(profile.id);

      final session = await service.offlineSession();

      expect(requests, 0);
      expect(session.instanceId, isEmpty);
      expect(session.activeProfileId, profile.id);
      expect(session.deviceOnlyProfileIds, {profile.id});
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
