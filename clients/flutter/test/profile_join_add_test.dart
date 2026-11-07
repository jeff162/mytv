import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/auth/auth_service.dart';
import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/server/server_connection_service.dart';
import 'package:mytv_flutter/src/session/profile_share_secret_store.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';
import 'package:mytv_flutter/src/session/session_models.dart';
import 'package:mytv_flutter/src/sync/sync_orchestrator.dart';
import 'package:mytv_flutter/src/sync/sync_reset_store.dart';

import 'support/test_database.dart';

// Joining a server profile and adding a device's profile to the server
// each finish whole or leave nothing behind (docs/backlog/local-first-sync.md,
// "Devices, the sync cursor and conflicts").

/// The server, as far as joining and adding can see it.
class _FakeServer {
  bool failSnapshot = false;
  bool failAdd = false;
  final requests = <http.Request>[];
  final addBodies = <Map<String, Object?>>[];
  final acknowledged = <int>[];

  late final client = MockClient((request) async {
    requests.add(request);
    http.Response json(Object body, [int status = 200]) =>
        http.Response(jsonEncode(body), status);
    final route = '${request.method} ${request.url.path}';
    switch (route) {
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
        final body = (jsonDecode(request.body) as Map).cast<String, Object?>();
        addBodies.add(body);
        final operations = body['operations'] as List;
        return json({
          'success': true,
          'profile': {...(body['profile'] as Map), 'accountId': 'local'},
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
      case final path when path.endsWith('/share-secret'):
        return json({'success': true, 'shareSecret': 'SIDSECRT'});
    }
    return json({'error': 'not found'}, 404);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase database;
  late _FakeServer server;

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
    server = _FakeServer();
  });

  // The active profile is someone else's: joining and adding work on a
  // profile before it becomes the active one.
  SyncOrchestrator orchestrator() => SyncOrchestrator(
    database: database,
    authService: AuthService(database: database),
    deviceIdProvider: () async => 'device-1',
    profileIdProvider: () async => 'someone-else',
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

  group('joining a server profile', () {
    setUp(() async {
      await saveProfiles(
        serverSide: [
          {'id': 'sid', 'name': 'Sid', 'originKind': 'server'},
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
      expect(await ProfileShareSecretStore(database).read('sid'), 'SIDSECRT');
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
            {'id': 'jo', 'name': 'Jo', 'originKind': 'device'},
          ],
          serverSide: [
            {'id': 'sid', 'name': 'Sid', 'originKind': 'server'},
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
      originKind: 'device',
      originDeviceId: 'device-1',
      originDeviceName: "Jo's phone",
    );

    setUp(() async {
      await saveProfiles(local: [jo.toJson()]);
      await ProfileShareSecretStore(database).save('jo', 'JOSECRET');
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
      // Same id and the secret friends already hold, so nothing breaks.
      expect(body['profile'], {
        'id': 'jo',
        'name': 'Jo',
        'originKind': 'device',
        'originDeviceId': 'device-1',
        'originDeviceName': "Jo's phone",
        'shareSecret': 'JOSECRET',
      });
      expect(
        [
          for (final op in body['operations'] as List)
            (op as Map)['operationId'],
        ],
        ['op-a', 'op-b', 'op-c'],
      );
      expect(server.requests.single.headers['x-profile-id'], 'jo');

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
}
