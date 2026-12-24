import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/generated/protocol.dart';
import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/server/server_connection_service.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';
import 'package:mytv_flutter/src/session/session_models.dart';
import 'package:mytv_flutter/src/sync/sync_orchestrator.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase database;

  setUpAll(() async {
    database = await initializeTestDatabase();
  });

  setUp(() async {
    await database.resetAllData();
    // flutter_test answers every real HTTP request with an error, so any
    // sync attempt fails.
    await database.saveClientConfig(
      const ClientAppConfig(
        serverBaseUrl: 'http://mytv.local:3000',
        useMdnsDiscovery: false,
      ),
    );
  });

  SyncOrchestrator orchestratorFor(String profileId) => SyncOrchestrator(
    database: database,
    deviceIdProvider: () async => 'device-1',
    profileIdProvider: () async => profileId,
  );

  Future<void> saveProfiles({
    required List<String> local,
    required List<String> server,
  }) async {
    String encode(List<String> ids) => jsonEncode([
      for (final id in ids) {'id': id, 'name': id, 'ownerKind': 'device'},
    ]);
    await database.setSetting(
      key: 'session.localProfilesJson',
      value: encode(local),
    );
    await database.setSetting(
      key: 'session.serverProfilesJson',
      value: encode(server),
    );
  }

  test('a device-only profile is not synced', () async {
    await saveProfiles(local: ['local-1'], server: ['server-1']);

    // Completes without syncing, which would fail. Registering the private
    // profile by identity is refused here too, and only logged.
    await orchestratorFor('local-1').synchronizeNow();
    final seeded = await orchestratorFor(
      'local-1',
    ).bootstrapActiveProfileFromServer();
    expect(seeded.shows, 0);
  });

  test('a profile on the server is synced', () async {
    await saveProfiles(local: [], server: ['local-1']);

    await expectLater(
      orchestratorFor('local-1').synchronizeNow(),
      throwsA(anything),
    );
  });

  test('a profile deleted on the server goes back to this device', () async {
    // Fiona was added to the server, her show was sent and cleared from
    // the queue, and then she was deleted on the web.
    await saveProfiles(local: [], server: ['fiona']);
    await database.upsertShow(
      LocalShow(
        id: 'show-1',
        profileId: 'fiona',
        title: 'Severance',
        status: 'watching',
        updatedAt: 1782864000000,
        rawJson: jsonEncode({
          'id': 'show-1',
          'title': 'Severance',
          'currentSeason': 2,
          'currentEpisode': 3,
          'baseVersions': {'progress': 4},
        }),
      ),
    );
    final requests = <String>[];
    AppProfile? removed;
    final orchestrator = SyncOrchestrator(
      database: database,
      deviceIdProvider: () async => 'device-1',
      profileIdProvider: () async => 'fiona',
      onProfileRemovedFromServer: (profile) => removed = profile,
      httpClient: MockClient((request) async {
        requests.add('${request.method} ${request.url.path}');
        return http.Response(
          jsonEncode({
            'error': "This profile isn't on this server.",
            'profileNotFound': true,
          }),
          404,
        );
      }),
    );

    await orchestrator.synchronizeNow();

    expect(removed?.id, 'fiona');
    expect(
      await SessionBootstrapService.isDeviceOnlyProfile(database, 'fiona'),
      isTrue,
    );
    // Her show is queued again, so adding her back sends it.
    final queued = await database.getQueuedOperations(profileId: 'fiona');
    expect(queued, hasLength(1));
    expect(queued.single.action, 'create');
    final payload = jsonDecode(queued.single.payloadJson!) as Map;
    expect(payload['profileId'], 'fiona');
    expect(payload['currentEpisode'], 3);
    expect(payload.containsKey('baseVersions'), isFalse);

    // It stops syncing with the server. As a private profile it is only
    // registered there by identity, so the household can send to it.
    requests.clear();
    await orchestrator.synchronizeNow();
    expect(requests.where((request) => !request.endsWith('/api/config')), [
      'PUT /api/share/private-profiles/fiona',
    ]);
  });

  group('a profile the server has only registered as private', () {
    Future<void> holdFiona({required String ownerDeviceId}) async {
      await database.setSetting(
        key: 'session.serverProfilesJson',
        value: jsonEncode([
          {
            'id': 'fiona',
            'name': 'Fiona',
            'ownerKind': 'device',
            'ownerDeviceId': ownerDeviceId,
          },
        ]),
      );
      await database.setSetting(key: 'device.id', value: 'device-1');
      await database.setSetting(key: 'session.activeProfileId', value: 'fiona');
      await database.upsertShow(
        LocalShow(
          id: 'show-1',
          profileId: 'fiona',
          title: 'Severance',
          status: 'watching',
          updatedAt: 1782864000000,
        ),
      );
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: 'unsent',
          profileId: 'fiona',
          entityType: 'show',
          entityId: 'show-1',
          action: 'update',
          payloadJson: jsonEncode({'id': 'show-1', 'rating': 3}),
          createdAt: 1782864000000,
        ),
      );
    }

    ({SyncOrchestrator orchestrator, List<String> events}) refusing({
      required String? takenLocalBy,
    }) {
      final events = <String>[];
      return (
        events: events,
        orchestrator: SyncOrchestrator(
          database: database,
          deviceIdProvider: () async => 'device-1',
          profileIdProvider: () async => 'fiona',
          onProfileRemovedFromServer: (profile) => events.add('kept'),
          onProfileTakenLocalElsewhere: (profile) => events.add('dropped'),
          httpClient: MockClient(
            (request) async => http.Response(
              jsonEncode({
                'error': "This profile isn't on this server.",
                'profileNotFound': true,
                'takenLocal': true,
                'takenLocalBy': takenLocalBy,
              }),
              404,
            ),
          ),
        ),
      );
    }

    test('is dropped from another device, unsent changes and all', () async {
      await holdFiona(ownerDeviceId: 'device-2');
      final (:orchestrator, :events) = refusing(takenLocalBy: 'device-2');

      await orchestrator.synchronizeNow();

      expect(events, ['dropped']);
      expect(
        await SessionBootstrapService.storedProfile(database, 'fiona'),
        isNull,
      );
      expect(await database.getShows(profileId: 'fiona'), isEmpty);
      expect(await database.countQueuedOperations(profileId: 'fiona'), 0);
      expect(await database.getSetting('session.activeProfileId'), isNull);
    });

    test('is kept as private on the device that made it', () async {
      // Taking it local was cut short after the server's part.
      await holdFiona(ownerDeviceId: 'device-1');
      final (:orchestrator, :events) = refusing(takenLocalBy: 'device-1');

      await orchestrator.synchronizeNow();

      expect(events, ['kept']);
      expect(
        await SessionBootstrapService.isDeviceOnlyProfile(database, 'fiona'),
        isTrue,
      );
      expect(await database.getShows(profileId: 'fiona'), hasLength(1));
    });

    test('is kept as private, unsent changes and all, when it was deleted and '
        'another device registered the copy it kept', () async {
      await holdFiona(ownerDeviceId: 'device-2');
      final (:orchestrator, :events) = refusing(takenLocalBy: null);

      await orchestrator.synchronizeNow();

      expect(events, ['kept']);
      expect(await database.getShows(profileId: 'fiona'), hasLength(1));
      expect(
        await database.countQueuedOperations(profileId: 'fiona'),
        greaterThan(0),
      );
    });
  });

  test('a different server at the address gets nothing before the user agrees '
      'to switch', () async {
    // The address now reaches a server restored from another system's
    // backup, which does not have Fiona. Before the user answers the
    // switch question, a sync must not reach it: its "profile not found"
    // would make her private here, deciding the question for them.
    await saveProfiles(local: [], server: ['fiona']);
    await database.setSetting(
      key: ServerConnectionService.serverInstanceIdKey,
      value: 'home',
    );
    final sent = <String>[];
    final changes = <String>[];
    final client = MockClient((request) async {
      sent.add(request.url.path);
      if (request.url.path == '/api/config') {
        return http.Response(
          jsonEncode({
            'instanceId': 'restored',
            'serverName': 'Den',
            'protocol': ApiProtocol.version,
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'error': "This profile isn't on this server.",
          'profileNotFound': true,
        }),
        404,
      );
    });
    final orchestrator = SyncOrchestrator(
      database: database,
      deviceIdProvider: () async => 'device-1',
      profileIdProvider: () async => 'fiona',
      serverConnectionService: ServerConnectionService(
        database: database,
        httpClient: client,
        onServerChanged: (change) => changes.add(change.instanceId),
      ),
      httpClient: client,
    );

    await expectLater(
      orchestrator.synchronizeNow(),
      throwsA(isA<ServerIdentityMismatchException>()),
    );

    expect(sent, ['/api/config']);
    expect(changes, ['restored']);
    expect(
      await SessionBootstrapService.isDeviceOnlyProfile(database, 'fiona'),
      isFalse,
    );
  });

  test(
    'a server replaced while this device is connected refuses its requests',
    () async {
      // A full Replace from another system's backup changes the server's id
      // without a restart, so the device's settled connection still points
      // at it. The server refuses the request as meant for another server,
      // before the sync can reach "profile not found".
      await saveProfiles(local: [], server: ['fiona']);
      await database.setSetting(
        key: ServerConnectionService.serverInstanceIdKey,
        value: 'home',
      );
      var serverId = 'home';
      final sent = <(String, String?)>[];
      final changes = <String>[];
      final client = MockClient((request) async {
        final meantFor =
            request.headers[ServerConnectionService.instanceIdHeader];
        sent.add((request.url.path, meantFor));
        if (request.url.path == '/api/config') {
          return http.Response(
            jsonEncode({
              'instanceId': serverId,
              'serverName': 'Den',
              'protocol': ApiProtocol.version,
            }),
            200,
          );
        }
        if (meantFor != null && meantFor != serverId) {
          return http.Response(
            jsonEncode({'serverChanged': true, 'serverName': 'Den'}),
            409,
            headers: {ServerConnectionService.instanceIdHeader: serverId},
          );
        }
        return http.Response(
          jsonEncode({
            'error': "This profile isn't on this server.",
            'profileNotFound': true,
          }),
          404,
        );
      });
      final connection = ServerConnectionService(
        database: database,
        httpClient: client,
        onServerChanged: (change) => changes.add(change.instanceId),
      );
      final orchestrator = SyncOrchestrator(
        database: database,
        deviceIdProvider: () async => 'device-1',
        profileIdProvider: () async => 'fiona',
        serverConnectionService: connection,
        httpClient: client,
      );
      // Settled with the server this device knows.
      await connection.settledClient();
      serverId = 'restored';
      sent.clear();

      await expectLater(
        orchestrator.synchronizeNow(),
        throwsA(isA<ServerIdentityMismatchException>()),
      );

      expect(sent, [('/api/sync/generations', 'home')]);
      expect(changes, ['restored']);
      expect(
        await SessionBootstrapService.isDeviceOnlyProfile(database, 'fiona'),
        isFalse,
      );
      // The refusal dropped the settled connection: the next request
      // negotiates again and finds the other server.
      sent.clear();
      await expectLater(
        connection.settledClient(),
        throwsA(isA<ServerIdentityMismatchException>()),
      );
      expect(sent.map((request) => request.$1), ['/api/config']);
    },
  );

  group('sending before a profile is removed', () {
    LocalSyncQueueItem queued(String profileId) => LocalSyncQueueItem(
      operationId: 'op-$profileId',
      profileId: profileId,
      entityType: 'show',
      entityId: 'show-1',
      action: 'update',
      createdAt: 1000,
    );

    test('a profile with nothing to send needs no server', () async {
      await saveProfiles(local: [], server: ['ana']);

      expect(await orchestratorFor('ana').sendBeforeRemoving('ana'), isTrue);
    });

    test('a device-only profile has nothing to send', () async {
      await saveProfiles(local: ['ana'], server: []);
      await database.enqueueOperation(queued('ana'));

      expect(await orchestratorFor('ana').sendBeforeRemoving('ana'), isTrue);
    });

    test('a server that cannot be reached leaves the changes unsent, '
        'without failing', () async {
      await saveProfiles(local: [], server: ['ana']);
      await database.enqueueOperation(queued('ana'));

      expect(await orchestratorFor('ana').sendBeforeRemoving('ana'), isFalse);
    });

    test('a profile that is not active syncs as itself', () async {
      await saveProfiles(local: [], server: ['ana', 'ben']);
      await database.setSetting(
        key: ServerConnectionService.serverInstanceIdKey,
        value: 'home',
      );
      await database.enqueueOperation(queued('ben'));
      final profiles = <String?>[];
      final client = MockClient((request) async {
        if (request.url.path == '/api/config') {
          return http.Response(
            jsonEncode({
              'instanceId': 'home',
              'serverName': 'Den',
              'protocol': ApiProtocol.version,
            }),
            200,
          );
        }
        profiles.add(request.headers['x-profile-id']);
        return http.Response('unavailable', 503);
      });
      final orchestrator = SyncOrchestrator(
        database: database,
        deviceIdProvider: () async => 'device-1',
        profileIdProvider: () async => 'ana',
        serverConnectionService: ServerConnectionService(
          database: database,
          httpClient: client,
        ),
        httpClient: client,
      );

      expect(await orchestrator.sendBeforeRemoving('ben'), isFalse);
      expect(profiles, isNotEmpty);
      expect(profiles.toSet(), {'ben'});
    });
  });
}
