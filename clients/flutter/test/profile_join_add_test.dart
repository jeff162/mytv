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
import 'package:mytv_flutter/src/sync/sync_reset_store.dart';

import 'support/test_database.dart';

// Joining a server profile and adding a device's profile to the server
// each finish whole or leave nothing behind (docs/sync-scenarios.md,
// scenarios 2 and 3). A profile waiting to join is added on the next sync
// that reaches the server it was made for, and a private one never is.

/// The server, as far as joining and adding can see it.
class _FakeServer {
  bool failSnapshot = false;
  bool failAdd = false;

  /// The status a refused add answers with.
  int? refuseAdd;
  bool offline = false;
  String instanceId = 'server-1';
  final requests = <http.Request>[];
  final addBodies = <Map<String, Object?>>[];
  final acknowledged = <int>[];

  late final client = MockClient((request) async {
    if (offline) throw http.ClientException('Connection refused');
    http.Response json(Object body, [int status = 200]) =>
        http.Response(jsonEncode(body), status);
    final route = '${request.method} ${request.url.path}';
    // The connection's negotiation, not work on a profile.
    if (route == 'GET /api/config') {
      return json({
        'instanceId': instanceId,
        'serverName': 'Den',
        'protocol': ApiProtocol.version,
      });
    }
    requests.add(request);
    switch (route) {
      case 'GET /api/sync/titles':
        return json({
          'success': true,
          'watchRegion': 'US',
          'asksTmdb': false,
          'titles': const [],
        });
      case 'GET /api/sync/snapshot':
        if (failSnapshot) return json({'error': 'boom'}, 500);
        return json({
          'success': true,
          'shows': [
            {
              'id': 'show-1',
              'profileId': 'sid',
              'title': 'Severance',
              'status': 'watching',
              'currentSeason': 2,
              'currentEpisode': 4,
              'updatedAt': 5000,
            },
          ],
          'sources': [
            {
              'id': 'source-1',
              'profileId': 'sid',
              'name': 'Netflix',
              'type': 'streaming',
              'isActive': 1,
              'updatedAt': 5000,
            },
          ],
          'recommendations': [
            {'id': 'rec-1', 'title': 'Dark', 'updatedAt': 5000},
          ],
          'contacts': [
            {'id': 'contact-1', 'name': 'Alex', 'updatedAt': 5000},
          ],
          'received': [
            {
              'id': 'received-1',
              'contactId': 'contact-1',
              'friendProfileId': 'alex',
              'receivedAt': 4000,
              'tmdbId': 70523,
              'title': 'Dark',
            },
          ],
          'cursor': 42,
          'generations': {'profile': 3, 'householdSources': 0},
        });
      case 'POST /api/sync/profiles':
        if (failAdd) return json({'error': 'boom'}, 500);
        if (refuseAdd case final status?) {
          return json({'error': 'Profile name is required.'}, status);
        }
        final body = (jsonDecode(request.body) as Map).cast<String, Object?>();
        addBodies.add(body);
        final operations = body['operations'] as List;
        return json({
          'success': true,
          'profile': body['profile'],
          'accepted': operations.length,
          'applied': operations.length,
          'storedOnly': 0,
          'skipped': 0,
          'errors': const [],
          'cursor': 57,
          'snapshotRequired': false,
          'generations': {'profile': 2, 'householdSources': 0},
          'resetRequired': {'profile': false, 'householdSources': false},
        });
      case final path when path.startsWith('PATCH /api/sync/devices/'):
        acknowledged.add(
          ((jsonDecode(request.body) as Map)['cursor'] as num).toInt(),
        );
        return json({'success': true});
    }
    return json({'error': 'not found'}, 404);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase database;
  late _FakeServer server;
  final joined = <String>[];
  final refused = <(String, String)>[];

  setUpAll(() async {
    database = await initializeTestDatabase();
  });

  setUp(() async {
    await database.resetAllData();
    await database.saveClientConfig(
      const ClientAppConfig(
        serverBaseUrl: 'http://mytv.local:3000',
        useMdnsDiscovery: false,
      ),
    );
    await database.setSetting(
      key: ServerConnectionService.serverInstanceIdKey,
      value: 'server-1',
    );
    await database.setSetting(
      key: ServerConnectionService.serverNameKey,
      value: 'Den',
    );
    server = _FakeServer();
    joined.clear();
    refused.clear();
  });

  // The active profile is someone else's: joining and adding work on a
  // profile before it becomes the active one.
  SyncOrchestrator orchestrator() => SyncOrchestrator(
    database: database,
    deviceIdProvider: () async => 'device-1',
    profileIdProvider: () async => 'someone-else',
    onProfileJoinedServer: (profile, serverName) =>
        joined.add('${profile.id}@$serverName'),
    onProfileJoinRefused: (profile, serverName, reason) =>
        refused.add((profile.id, reason)),
    httpClient: server.client,
  );

  Future<void> saveProfiles({
    List<Map<String, Object?>> local = const [],
    List<Map<String, Object?>> serverSide = const [],
  }) async {
    await database.setSetting(
      key: 'session.localProfilesJson',
      value: jsonEncode(local),
    );
    await database.setSetting(
      key: 'session.serverProfilesJson',
      value: jsonEncode(serverSide),
    );
  }

  test('Search for Matches goes with a profile joining the server, over a '
      'change queued before it was private', () async {
    await saveProfiles(
      local: [
        {'id': 'robin', 'name': 'Robin', 'searchForMatches': true},
      ],
    );
    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: 'old-setting',
        profileId: 'robin',
        entityType: 'profile',
        entityId: 'robin',
        action: 'update',
        payloadJson: jsonEncode({'id': 'robin', 'searchForMatches': true}),
        createdAt: 1,
      ),
    );
    await SessionBootstrapService(
      database: database,
      httpClient: server.client,
    ).saveLocalSearchForMatches('robin', false);

    await orchestrator().addProfileToServer(
      (await SessionBootstrapService.storedProfile(database, 'robin'))!,
    );

    final body = server.addBodies.single;
    expect((body['profile'] as Map)['searchForMatches'], isFalse);
    expect(body['operations'], isEmpty);
  });

  test('a name and picture edited on this device alone are not undone by '
      'older edits when the profile joins', () async {
    await saveProfiles(
      local: [
        {'id': 'robin', 'name': 'Rob', 'initials': 'RO', 'color': '00695c'},
      ],
    );
    for (final (index, change) in [
      {'name': 'Rob', 'initials': 'RO'},
      {'color': '00695c'},
      {'searchForMatches': true},
    ].indexed) {
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: 'old-edit-$index',
          profileId: 'robin',
          entityType: 'profile',
          entityId: 'robin',
          action: 'update',
          payloadJson: jsonEncode({'id': 'robin', ...change}),
          createdAt: index,
        ),
      );
    }
    await SessionBootstrapService(
      database: database,
      httpClient: server.client,
    ).updateLocalProfile(
      profileId: 'robin',
      name: 'Robin',
      initials: null,
      color: '2e7d32',
      private: false,
    );

    await orchestrator().joinWaitingProfiles();

    final body = server.addBodies.single;
    final sent = body['profile'] as Map;
    expect(
      (sent['name'], sent['initials'], sent['color']),
      ('Robin', null, '2e7d32'),
    );
    // A setting the editor does not hold keeps its change.
    expect(
      [for (final op in body['operations'] as List) (op as Map)['operationId']],
      ['old-edit-2'],
    );
  });

  group('joining a server profile', () {
    setUp(() async {
      await saveProfiles(
        serverSide: [
          {'id': 'sid', 'name': 'Sid', 'ownerKind': 'server'},
        ],
      );
    });

    test('stores the whole profile and where it stands', () async {
      expect(await orchestrator().needsJoin('sid'), isTrue);

      await orchestrator().joinProfile('sid');

      final shows = await database.getShows(profileId: 'sid');
      expect(shows.map((show) => show.title), ['Severance']);
      final counts = await database.getCounts(profileId: 'sid');
      expect(counts.sources, 1);
      expect(counts.recommendations, 1);
      expect(counts.contacts, 1);
      expect(
        await database.getReceivedRecommendations(
          profileId: 'sid',
          friendProfileId: 'alex',
        ),
        [
          isA<LocalReceivedRecommendation>().having(
            (received) => received.id,
            'id',
            'received-1',
          ),
        ],
      );
      expect(await database.getSetting('sync.lastCursor.server-1.sid'), '42');
      expect(await SyncResetStore(database).profileGeneration('sid'), 3);
      // Acting as the profile being joined, not the active one.
      expect(server.requests.first.headers['x-profile-id'], 'sid');
      // Acknowledging the cursor registers this device.
      expect(server.acknowledged, [42]);
      expect(await orchestrator().needsJoin('sid'), isFalse);
    });

    test('that fails leaves nothing behind', () async {
      server.failSnapshot = true;

      await expectLater(orchestrator().joinProfile('sid'), throwsA(anything));

      final counts = await database.getCounts(profileId: 'sid');
      expect(counts.shows + counts.sources + counts.contacts, 0);
      expect(await database.getSetting('sync.lastCursor.server-1.sid'), isNull);
      expect(await orchestrator().needsJoin('sid'), isTrue);
    });

    test('is not needed for a profile this device already holds', () async {
      await database.upsertShow(
        LocalShow(
          id: 'kept-show',
          profileId: 'sid',
          title: 'Kept',
          status: 'watching',
          updatedAt: 1000,
          rawJson: jsonEncode({'id': 'kept-show', 'title': 'Kept'}),
        ),
      );

      expect(await orchestrator().needsJoin('sid'), isFalse);
    });

    test(
      'is not needed without a server or for a device-only profile',
      () async {
        await saveProfiles(
          local: [
            {'id': 'jo', 'name': 'Jo', 'ownerKind': 'device'},
          ],
          serverSide: [
            {'id': 'sid', 'name': 'Sid', 'ownerKind': 'server'},
          ],
        );
        expect(await orchestrator().needsJoin('jo'), isFalse);

        await database.deleteSetting(
          ServerConnectionService.serverInstanceIdKey,
        );
        expect(await orchestrator().needsJoin('sid'), isFalse);
      },
    );
  });

  group('adding a device profile to the server', () {
    const jo = AppProfile(
      id: 'jo',
      name: 'Jo',
      initials: 'JX',
      color: '00695c',
      ownerKind: 'device',
      ownerDeviceId: 'device-1',
      ownerDeviceName: "Jo's phone",
    );

    setUp(() async {
      await saveProfiles(local: [jo.toJson()]);
      for (final id in ['a', 'b', 'c']) {
        await database.enqueueOperation(
          LocalSyncQueueItem(
            operationId: 'op-$id',
            profileId: 'jo',
            entityType: 'show',
            entityId: 'show-$id',
            action: 'create',
            payloadJson: jsonEncode({'id': 'show-$id', 'title': id}),
            createdAt: 1000,
          ),
        );
      }
    });

    test('sends the profile and everything queued in one request', () async {
      await orchestrator().addProfileToServer(jo);

      expect(server.addBodies, hasLength(1));
      final body = server.addBodies.single;
      expect(body['deviceId'], 'device-1');
      // The same id, so friends who added the profile by id still have it.
      expect(body['profile'], {
        'id': 'jo',
        'name': 'Jo',
        'initials': 'JX',
        'color': '00695c',
        'ownerKind': 'device',
        'ownerDeviceId': 'device-1',
        'ownerDeviceName': "Jo's phone",
        'searchForMatches': true,
      });
      expect(
        [
          for (final op in body['operations'] as List)
            (op as Map)['operationId'],
        ],
        ['op-a', 'op-b', 'op-c'],
      );
      expect(server.requests.first.headers['x-profile-id'], 'jo');

      expect(
        await SessionBootstrapService.isDeviceOnlyProfile(database, 'jo'),
        isFalse,
      );
      expect((await database.getCounts(profileId: 'jo')).queuedOperations, 0);
      expect(await database.getSetting('sync.lastCursor.server-1.jo'), '57');
      expect(await SyncResetStore(database).profileGeneration('jo'), 2);
    });

    test('that fails leaves the profile on this device as it was', () async {
      server.failAdd = true;

      await expectLater(
        orchestrator().addProfileToServer(jo),
        throwsA(anything),
      );

      expect(
        await SessionBootstrapService.isDeviceOnlyProfile(database, 'jo'),
        isTrue,
      );
      expect((await database.getCounts(profileId: 'jo')).queuedOperations, 3);
      expect(await database.getSetting('sync.lastCursor.server-1.jo'), isNull);
    });
  });

  group('a profile waiting to join', () {
    const jo = AppProfile(id: 'jo', name: 'Jo', ownerKind: 'device');
    const pat = AppProfile(
      id: 'pat',
      name: 'Pat',
      ownerKind: 'device',
      private: true,
    );

    Future<Set<String>> waitingIds() async => {
      for (final profile in await SessionBootstrapService.waitingToJoinProfiles(
        database,
      ))
        profile.id,
    };

    setUp(() async {
      await saveProfiles(local: [jo.toJson(), pat.toJson()]);
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: 'op-jo',
          profileId: 'jo',
          entityType: 'show',
          entityId: 'show-jo',
          action: 'create',
          payloadJson: jsonEncode({'id': 'show-jo', 'title': 'Dark'}),
          createdAt: 1000,
        ),
      );
    });

    test('joins on the next sync, though not active; a private one stays '
        'on the device', () async {
      await orchestrator().joinWaitingProfiles();

      expect(
        [for (final body in server.addBodies) (body['profile'] as Map)['id']],
        ['jo'],
      );
      expect(joined, ['jo@Den']);
      expect(
        await SessionBootstrapService.isDeviceOnlyProfile(database, 'jo'),
        isFalse,
      );
      expect(
        await SessionBootstrapService.isDeviceOnlyProfile(database, 'pat'),
        isTrue,
      );
      expect(await waitingIds(), isEmpty);
    });

    test('refused, becomes private with its data kept', () async {
      server.refuseAdd = 400;

      await orchestrator().joinWaitingProfiles();

      expect(refused, [('jo', 'Profile name is required.')]);
      expect(await waitingIds(), isEmpty);
      expect(
        await SessionBootstrapService.isDeviceOnlyProfile(database, 'jo'),
        isTrue,
      );
      expect((await database.getCounts(profileId: 'jo')).queuedOperations, 1);

      server.addBodies.clear();
      await orchestrator().joinWaitingProfiles();
      expect(server.addBodies, isEmpty);
    });

    test('keeps waiting when the server fails or cannot be reached', () async {
      server.failAdd = true;
      await expectLater(
        orchestrator().joinWaitingProfiles(),
        throwsA(anything),
      );
      expect(await waitingIds(), {'jo'});

      server
        ..failAdd = false
        ..offline = true;
      await expectLater(
        orchestrator().joinWaitingProfiles(),
        throwsA(isA<http.ClientException>()),
      );
      expect(await waitingIds(), {'jo'});
      expect(refused, isEmpty);
    });

    test('is not sent to a different server at the same address', () async {
      server.instanceId = 'server-2';

      await expectLater(
        orchestrator().joinWaitingProfiles(),
        throwsA(isA<ServerIdentityMismatchException>()),
      );

      expect(server.addBodies, isEmpty);
      expect(await waitingIds(), {'jo'});
    });

    test(
      'an entry saved before profiles had Private reads as private',
      () async {
        await saveProfiles(
          local: [
            {'id': 'jo', 'name': 'Jo', 'ownerKind': 'device'},
          ],
        );

        await orchestrator().joinWaitingProfiles();

        expect(server.requests, isEmpty);
        expect(await waitingIds(), isEmpty);
      },
    );

    test('a profile the server lost is kept private, not sent back', () async {
      await saveProfiles(
        serverSide: [
          {'id': 'sid', 'name': 'Sid', 'ownerKind': 'server'},
        ],
      );

      final kept = await SessionBootstrapService.keepOnDeviceOnly(
        database,
        'sid',
      );

      expect(kept?.private, isTrue);
      expect(
        await SessionBootstrapService.isDeviceOnlyProfile(database, 'sid'),
        isTrue,
      );
      expect(await waitingIds(), isEmpty);
    });
  });
}
