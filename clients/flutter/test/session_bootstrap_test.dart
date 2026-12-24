import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/generated/protocol.dart';
import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/discovery/server_discovery_service.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';
import 'package:mytv_flutter/src/sync/sync_reset_store.dart';

import 'support/test_database.dart';

/// For tests about what the server answers: with the app's own budget, a busy
/// machine misses it and startup falls back to the device's stored data.
const _untilAnswered = Duration(minutes: 5);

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
        startupNetworkBudget: _untilAnswered,
        database: database,
        httpClient: MockClient((request) async {
          switch (request.url.path) {
            case '/api/config':
              return http.Response(
                '{"protocol":${ApiProtocol.version},"hasTmdb":false,"instanceId":"server-1","mdnsName":"mytv","serverName":"Living Room MyTV"}',
                200,
              );
            case '/api/profiles':
              return http.Response(
                '[{"id":"profile-1","name":"Jamie","ownerKind":"server"}]',
                200,
              );
          }
          return http.Response('not found', 404);
        }),
      );

      final session = await service.bootstrap();

      expect(session.instanceId, 'server-1');
      expect(session.serverName, 'Living Room MyTV');
      // A fresh device lists the server's profiles to add, and holds none.
      expect(session.serverProfiles.single.name, 'Jamie');
      expect(session.profiles, isEmpty);
      expect(session.activeProfileId, isNull);
    });

    test('a profile edit not yet sent stays over the server\'s list', () async {
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: 'op-1',
          profileId: 'profile-1',
          entityType: 'profile',
          entityId: 'profile-1',
          action: 'update',
          payloadJson: jsonEncode({
            'id': 'profile-1',
            'color': 'ef6c00',
            'updatedAt': 1000,
          }),
          createdAt: 1000,
        ),
      );
      final service = SessionBootstrapService(
        startupNetworkBudget: _untilAnswered,
        database: database,
        httpClient: MockClient((request) async {
          switch (request.url.path) {
            case '/api/config':
              return http.Response(
                '{"protocol":${ApiProtocol.version},"hasTmdb":false,"instanceId":"server-1","serverName":"Den"}',
                200,
              );
            case '/api/profiles':
              return http.Response(
                '[{"id":"profile-1","name":"Jamie","color":"283593","ownerKind":"server"}]',
                200,
              );
          }
          return http.Response('not found', 404);
        }),
      );

      final session = await service.bootstrap();

      final profile = session.serverProfiles.single;
      expect(profile.color, 'ef6c00');
      // Fields the edit did not touch come from the server.
      expect(profile.name, 'Jamie');
    });

    test('server bootstrap preserves active local profile in profile list', () async {
      await database.setSetting(
        key: 'session.localProfilesJson',
        value:
            '[{"id":"local-profile","name":"Device Profile","ownerKind":"device"}]',
      );
      await database.setSetting(
        key: 'session.activeProfileId',
        value: 'local-profile',
      );

      final service = SessionBootstrapService(
        database: database,
        httpClient: MockClient((request) async {
          switch (request.url.path) {
            case '/api/config':
              return http.Response(
                '{"protocol":${ApiProtocol.version},"hasTmdb":false,"instanceId":"server-1","mdnsName":"mytv","serverName":"Living Room MyTV"}',
                200,
              );
            case '/api/profiles':
              return http.Response(
                '[{"id":"server-profile","name":"Server Profile","ownerKind":"server"}]',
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
      expect(session.profiles.map((profile) => profile.id), ['local-profile']);
      expect(session.serverProfiles.map((profile) => profile.id), [
        'server-profile',
      ]);
    });

    test(
      'offline fallback keeps the selected server profile after reload',
      () async {
        final onlineService = SessionBootstrapService(
          startupNetworkBudget: _untilAnswered,
          database: database,
          httpClient: MockClient((request) async {
            switch (request.url.path) {
              case '/api/config':
                return http.Response(
                  '{"protocol":${ApiProtocol.version},"hasTmdb":false,"instanceId":"server-1","mdnsName":"mytv","serverName":"Living Room MyTV"}',
                  200,
                );
              case '/api/profiles':
                return http.Response(
                  '[{"id":"profile-1","name":"Jamie","ownerKind":"server"}]',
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
        discoveryService: const _NoServersDiscoveryService(),
        httpClient: MockClient((request) async {
          return http.Response('server unavailable', 503);
        }),
      );
      final profile = await firstService.createLocalProfile(name: 'Jamie');
      await firstService.setActiveProfileId(profile.id);

      final restartedService = SessionBootstrapService(
        database: database,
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

    test(
      'explicit server connect can use a transient resolved address',
      () async {
        await database.saveClientConfig(
          const ClientAppConfig(
            serverBaseUrl: 'http://mytv.local:3000',
            useMdnsDiscovery: true,
          ),
        );

        final requestHosts = <String>[];
        final service = SessionBootstrapService(
          database: database,
          httpClient: MockClient((request) async {
            requestHosts.add(request.url.host);
            switch (request.url.path) {
              case '/api/config':
                return http.Response(
                  '{"protocol":${ApiProtocol.version},"hasTmdb":false,"instanceId":"server-1","mdnsName":"mytv","serverName":"Living Room MyTV"}',
                  200,
                );
              case '/api/profiles':
                return http.Response('[]', 200);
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
      },
    );

    test(
      'creating a device profile while a server profile is active leaves the server profile alone',
      () async {
        // A server profile is active and no device profile exists yet, as
        // when the server stops and a new profile falls back to the device.
        await database.setSetting(
          key: 'session.serverProfilesJson',
          value: jsonEncode([
            {'id': 'cathy-id', 'name': 'Cathy', 'ownerKind': 'server'},
          ]),
        );
        final service = SessionBootstrapService(
          database: database,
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
            {'id': 'fiona', 'name': 'Fiona', 'ownerKind': 'device'},
            {'id': 'jamie', 'name': 'Jamie', 'ownerKind': 'server'},
            {'id': 'sid', 'name': 'Sid', 'ownerKind': 'server'},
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

      SessionBootstrapService serverAnswering(
        String instanceId, {
        List<String> registered = const [],
        String? takenLocalBy,
      }) {
        return SessionBootstrapService(
          startupNetworkBudget: _untilAnswered,
          database: database,
          discoveryService: const _NoServersDiscoveryService(),
          httpClient: MockClient((request) async {
            switch (request.url.path) {
              case '/api/config':
                return http.Response(
                  jsonEncode({
                    'instanceId': instanceId,
                    'serverName': 'Den',
                    'protocol': ApiProtocol.version,
                  }),
                  200,
                );
              case '/api/profiles':
                return http.Response(
                  '[{"id":"jamie","name":"Jamie","ownerKind":"server"}]',
                  200,
                );
              case '/api/share/recipients' when registered.isNotEmpty:
                return http.Response(
                  jsonEncode([
                    for (final id in registered)
                      {
                        'id': id,
                        'name': id,
                        'private': true,
                        'takenLocalBy': takenLocalBy,
                      },
                  ]),
                  200,
                );
            }
            return http.Response('not found', 404);
          }),
        );
      }

      test('is dropped from the device when another device took it local, '
          'and there is nothing to report', () async {
        await seedCachedProfiles();
        await database.setSetting(key: 'device.id', value: 'this-phone');

        final session = await serverAnswering(
          'server-a',
          registered: ['fiona'],
          takenLocalBy: 'tablet',
        ).bootstrap();

        expect(session.profilesRemovedFromServer, isEmpty);
        expect(session.profiles, isEmpty);
        expect(session.activeProfileId, isNull);
        expect(await database.getShows(profileId: 'fiona'), isEmpty);
      });

      test('is kept when it was deleted and another device kept and '
          'registered its own copy', () async {
        await seedCachedProfiles();
        await database.setSetting(key: 'device.id', value: 'this-phone');

        final session = await serverAnswering(
          'server-a',
          registered: ['fiona'],
        ).bootstrap();

        expect(session.profilesRemovedFromServer.map((p) => p.id), ['fiona']);
        expect(session.deviceOnlyProfileIds, {'fiona'});
        expect(await database.getShows(profileId: 'fiona'), hasLength(1));
      });

      test('is kept on the device at startup if it was used here', () async {
        await seedCachedProfiles();
        final service = serverAnswering('server-a');

        final session = await service.bootstrap();

        expect(session.profilesRemovedFromServer.map((p) => p.id), ['fiona']);
        expect(session.deviceOnlyProfileIds, {'fiona'});
        expect(session.activeProfileId, 'fiona');
        // Sid was never used here, so there is nothing to keep, and Jamie
        // was never added here.
        expect(session.profiles.map((p) => p.id), ['fiona']);
        expect(session.serverProfiles.map((p) => p.id), ['jamie']);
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

          expect(session.profilesRemovedFromServer.map((p) => p.id), ['fiona']);
          expect(session.deviceOnlyProfileIds, {'fiona'});
          expect(session.profiles.map((p) => p.id), ['fiona']);
        },
      );
    });

    group('a profile the web app gave away', () {
      // This phone made Fiona (active, with a show) and Jamie (never used
      // here, so never added).
      Future<void> seedOwnedProfiles() async {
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
        await database.setSetting(key: 'device.id', value: 'this-phone');
        final mine = {'ownerKind': 'device', 'ownerDeviceId': 'this-phone'};
        await database.setSetting(
          key: 'session.serverProfilesJson',
          value: jsonEncode([
            {'id': 'fiona', 'name': 'Fiona', ...mine},
            {'id': 'jamie', 'name': 'Jamie', ...mine},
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

      SessionBootstrapService serverListing(
        List<Map<String, Object?>> profiles, {
        List<Map<String, Object?>> registered = const [],
      }) {
        return SessionBootstrapService(
          startupNetworkBudget: _untilAnswered,
          database: database,
          discoveryService: const _NoServersDiscoveryService(),
          httpClient: MockClient((request) async {
            switch (request.url.path) {
              case '/api/config':
                return http.Response(
                  jsonEncode({
                    'instanceId': 'server-a',
                    'serverName': 'Den',
                    'protocol': ApiProtocol.version,
                  }),
                  200,
                );
              case '/api/profiles':
                return http.Response(jsonEncode(profiles), 200);
              case '/api/share/recipients':
                return http.Response(
                  jsonEncode([
                    for (final registration in registered)
                      {...registration, 'private': true},
                  ]),
                  200,
                );
            }
            return http.Response('not found', 404);
          }),
        );
      }

      final tablets = {
        'ownerKind': 'device',
        'ownerDeviceId': 'tablet',
        'ownerDeviceName': 'Tablet',
      };

      test('is reported once, when the server says it belongs to another '
          'device', () async {
        await seedOwnedProfiles();
        final service = serverListing([
          {'id': 'fiona', 'name': 'Fiona', ...tablets},
          {'id': 'jamie', 'name': 'Jamie', ...tablets},
        ]);

        final session = await service.bootstrap();

        // Jamie was never added here, so its user has nothing to hear.
        final given = session.profilesGivenAway.single;
        expect(given.profile.id, 'fiona');
        expect(given.profile.ownerDeviceName, 'Tablet');
        expect(given.takenLocal, isFalse);
        expect(session.activeProfileId, 'fiona');
        expect((await service.bootstrap()).profilesGivenAway, isEmpty);
      });

      test('is reported when it became unowned', () async {
        await seedOwnedProfiles();

        final session = await serverListing([
          {'id': 'fiona', 'name': 'Fiona', 'ownerKind': 'server'},
        ]).bootstrap();

        expect(session.profilesGivenAway.single.profile.ownerKind, 'server');
      });

      test('is dropped and reported when the device it went to took it '
          'local while this one was away', () async {
        await seedOwnedProfiles();

        final session = await serverListing(
          const [],
          registered: [
            {'id': 'fiona', 'name': 'Fiona', 'takenLocalBy': 'tablet'},
          ],
        ).bootstrap();

        final given = session.profilesGivenAway.single;
        expect(given.profile.id, 'fiona');
        expect(given.takenLocal, isTrue);
        expect(session.profiles, isEmpty);
        expect(session.activeProfileId, isNull);
        expect(await database.getShows(profileId: 'fiona'), isEmpty);
      });

      test('is kept as private when this device took it local and only '
          'making it private here was cut short', () async {
        await seedOwnedProfiles();

        final session = await serverListing(
          const [],
          registered: [
            {'id': 'fiona', 'name': 'Fiona', 'takenLocalBy': 'this-phone'},
          ],
        ).bootstrap();

        expect(session.profilesGivenAway, isEmpty);
        expect(session.deviceOnlyProfileIds, {'fiona'});
        expect(await database.getShows(profileId: 'fiona'), hasLength(1));
      });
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

    test('renaming the device renames the owner of its own profiles', () async {
      await SessionBootstrapService.saveDeviceName(database, 'Kitchen tablet');
      final service = SessionBootstrapService(database: database);
      final own = await service.createLocalProfile(name: 'Jamie');
      // From an earlier install of the same tablet, under another id.
      await database.setSetting(
        key: 'session.serverProfilesJson',
        value: jsonEncode([
          {
            'id': 'earlier',
            'name': 'Pat',
            'ownerKind': 'device',
            'ownerDeviceId': 'earlier-install',
            'ownerDeviceName': 'Kitchen tablet',
          },
        ]),
      );

      await SessionBootstrapService.saveDeviceName(database, ' Den tablet ');

      Future<String?> ownerName(String id) async =>
          (await SessionBootstrapService.storedProfile(
            database,
            id,
          ))?.ownerDeviceName;
      expect(await ownerName(own.id), 'Den tablet');
      expect(await ownerName('earlier'), 'Kitchen tablet');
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
        httpClient: MockClient((request) async {
          requestedUrl = request.url;
          return http.Response(
            '{"id":"profile-new","name":"New Profile","ownerKind":"device"}',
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
          httpClient: MockClient((request) async {
            switch (request.url.path) {
              case '/api/config':
                return http.Response(
                  '{"protocol":${ApiProtocol.version},"hasTmdb":false,"instanceId":"server-new","serverName":"Living Room MyTV"}',
                  200,
                );
              case '/api/profiles':
                return http.Response('[]', 200);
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
        httpClient: MockClient((request) async {
          switch (request.url.path) {
            case '/api/config':
              return http.Response(
                '{"protocol":${ApiProtocol.version},"hasTmdb":false,"instanceId":"server-new","serverName":"Living Room MyTV"}',
                200,
              );
            case '/api/profiles':
              return http.Response('[]', 200);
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

    group('the profiles a device holds', () {
      // The server lists Ana, Ben and Cal.
      SessionBootstrapService household() {
        return SessionBootstrapService(
          database: database,
          discoveryService: const _NoServersDiscoveryService(),
          httpClient: MockClient((request) async {
            switch (request.url.path) {
              case '/api/config':
                return http.Response(
                  jsonEncode({
                    'instanceId': 'server-1',
                    'serverName': 'Den',
                    'protocol': ApiProtocol.version,
                  }),
                  200,
                );
              case '/api/profiles':
                return http.Response(
                  jsonEncode([
                    {'id': 'ana', 'name': 'Ana', 'ownerKind': 'server'},
                    {'id': 'ben', 'name': 'Ben', 'ownerKind': 'server'},
                    {'id': 'cal', 'name': 'Cal', 'ownerKind': 'server'},
                  ]),
                  200,
                );
            }
            return http.Response('not found', 404);
          }),
        );
      }

      LocalShow show(String id, String profileId) => LocalShow(
        id: id,
        profileId: profileId,
        title: 'Show $id',
        status: 'watching',
        updatedAt: 1782864000000,
      );

      test(
        'a device set up before keeps the server profiles it used',
        () async {
          await database.setSetting(
            key: 'session.activeProfileId',
            value: 'ana',
          );
          await database.upsertShow(show('show-ben', 'ben'));

          final session = await household().connectToConfiguredServer();

          expect(session.profiles.map((p) => p.id), ['ana', 'ben']);
          expect(session.serverProfiles.map((p) => p.id), [
            'ana',
            'ben',
            'cal',
          ]);
        },
      );

      test('making a server profile active adds it to the device', () async {
        final service = household();
        expect((await service.connectToConfiguredServer()).profiles, isEmpty);

        await service.setActiveProfileId('cal');

        final session = await service.connectToConfiguredServer();
        expect(session.profiles.map((p) => p.id), ['cal']);
        expect(session.activeProfileId, 'cal');
      });

      test(
        'removing a server profile drops what this device holds of it',
        () async {
          final service = household();
          await service.connectToConfiguredServer();
          await service.setActiveProfileId('ben');
          await service.setActiveProfileId('ana');
          await database.upsertShow(show('show-ana', 'ana'));
          await database.upsertShow(show('show-ana-1', 'ana-1'));
          await database.enqueueOperation(
            const LocalSyncQueueItem(
              operationId: 'op-ana',
              profileId: 'ana',
              entityType: 'show',
              entityId: 'show-ana',
              action: 'update',
              createdAt: 1000,
            ),
          );
          await database.setSetting(
            key: 'sync.lastCursor.server-1.ana',
            value: '12',
          );
          await database.setSetting(key: 'pageFilter.ana', value: '{}');
          await database.setSetting(
            key: 'sync.lastRejectedOperations.ana.count',
            value: '1',
          );
          // Another profile whose id starts the same is left alone.
          await database.setSetting(key: 'pageFilter.ana-1', value: '{}');

          await service.removeProfileFromDevice('ana');

          final counts = await database.getCounts(profileId: 'ana');
          expect(counts.shows, 0);
          expect(counts.queuedOperations, 0);
          expect(
            await database.getSetting('sync.lastCursor.server-1.ana'),
            isNull,
          );
          expect(await database.getSetting('pageFilter.ana'), isNull);
          expect(
            await database.getSetting('sync.lastRejectedOperations.ana.count'),
            isNull,
          );
          expect(await database.getSetting('pageFilter.ana-1'), '{}');
          expect((await database.getCounts(profileId: 'ana-1')).shows, 1);

          final session = await service.connectToConfiguredServer();
          // The active profile went, so the device asks who is watching.
          expect(session.activeProfileId, isNull);
          expect(session.profiles.map((p) => p.id), ['ben']);
          // It is still on the server, to be added back.
          expect(session.serverProfiles.map((p) => p.id), contains('ana'));
        },
      );

      test('the last profile on a device can be removed', () async {
        final service = household();
        final profile = await service.createLocalProfile(name: 'Solo');
        await service.setActiveProfileId(profile.id);

        await service.removeProfileFromDevice(profile.id);

        final session = await service.connectToConfiguredServer();
        expect(session.profiles, isEmpty);
        expect(session.activeProfileId, isNull);
        expect(session.deviceOnlyProfileIds, isEmpty);
      });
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
