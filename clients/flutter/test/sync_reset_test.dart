import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/generated/protocol.dart';
import 'package:mytv_flutter/src/auth/auth_service.dart';
import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/home/home_snapshot_service.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/server/server_connection_service.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';
import 'package:mytv_flutter/src/sync/local_sync_service.dart';
import 'package:mytv_flutter/src/sync/sync_client.dart';
import 'package:mytv_flutter/src/sync/sync_orchestrator.dart';
import 'package:mytv_flutter/src/sync/sync_reset_store.dart';
import 'package:mytv_flutter/src/sync/sync_types.dart';

import 'support/test_database.dart';

// A restore or wipe on the server reaches this device through sync
// generations (docs/architecture.md, "Restores and wipes reach devices";
// docs/sync-scenarios.md scenario 15). These tests run the orchestrator
// against a fake server that refuses changes the way the real one does.

const _profileId = 'jo';

/// The household server, as far as a device's sync can see it.
class _FakeServer {
  int profileGeneration = 0;
  int householdSourcesGeneration = 0;
  bool householdMode = false;

  /// How far the server has purged its log. A device whose cursor is older
  /// missed changes that are gone.
  int purgedThrough = 0;

  /// Raised just before the next push is answered, as if a restore landed
  /// while this device was syncing.
  bool resetDuringNextPush = false;

  /// This run of the server, and the runs its database remembers. A device
  /// that synced during a run not remembered marks the profile restored, as
  /// the real server does for a database put back from an older copy.
  var run = {'number': 2, 'id': 'run-2'};
  var runsKept = {'run-1', 'run-2'};

  /// The query of each `GET /api/sync/generations`.
  final generationReads = <Map<String, String>>[];

  /// What `POST /api/import` was sent.
  final imports = <Map<String, Object?>>[];
  int dataDeletes = 0;

  final shows = <Map<String, Object?>>[];
  final sources = <Map<String, Object?>>[];
  final pushedOperations = <Map<String, Object?>>[];
  final requests = <String>[];

  void replaceProfile({List<Map<String, Object?>> shows = const []}) {
    profileGeneration++;
    this.shows
      ..clear()
      ..addAll(shows);
  }

  void replaceHouseholdSources(List<Map<String, Object?>> sources) {
    householdSourcesGeneration++;
    this.sources
      ..clear()
      ..addAll(sources);
  }

  /// Turning household sources on or off: the sources this profile syncs
  /// become [sources], the shared list or its own, and the generation goes
  /// up, as `server/routes/accountSettings.ts` does.
  void toggleHouseholdSources(bool on, List<Map<String, Object?>> sources) {
    householdMode = on;
    householdSourcesGeneration++;
    this.sources
      ..clear()
      ..addAll(sources);
  }

  Map<String, Object?> get _generations => {
    'profile': profileGeneration,
    'householdSources': householdSourcesGeneration,
  };

  late final client = MockClient((request) async {
    requests.add('${request.method} ${request.url.path}');
    http.Response json(Object body) => http.Response(jsonEncode(body), 200);
    switch (request.url.path) {
      case '/api/config':
        return json({
          'instanceId': 'server-1',
          'serverName': 'Den',
          'protocol': ApiProtocol.version,
        });
      case '/api/sync/generations':
        final query = request.url.queryParameters;
        generationReads.add(query);
        final startId = query['startId'];
        if (query['profileGeneration'] == '$profileGeneration' &&
            startId != null &&
            !runsKept.contains(startId)) {
          profileGeneration++;
          householdSourcesGeneration++;
        }
        return json({
          'success': true,
          'generations': _generations,
          'serverStart': run,
        });
      case '/api/sync/push':
        return json(_push(jsonDecode(request.body) as Map<String, Object?>));
      case '/api/sync/pull':
        final since = int.parse(request.url.queryParameters['since'] ?? '0');
        final latest = purgedThrough > 10 ? purgedThrough : 10;
        return json({
          'success': true,
          'cursor': latest,
          'latestSequence': latest,
          'hasMore': false,
          'snapshotRequired': since < purgedThrough,
          'generations': _generations,
          'operations': const [],
        });
      case '/api/sync/snapshot':
        return json({
          'success': true,
          'shows': shows,
          'sources': sources,
          'recommendations': const [],
          'contacts': const [],
          'received': const [],
          'cursor': purgedThrough > 10 ? purgedThrough : 10,
          'generations': _generations,
        });
      case '/api/sources':
        return json(sources);
      case '/api/account-settings':
        return json({
          'householdSources': householdMode,
          'enableAI': true,
          'showRecommendations': true,
        });
      case '/api/import':
        final body = jsonDecode(request.body) as Map<String, Object?>;
        imports.add(body);
        final backup = body['backup'] as Map;
        replaceProfile(
          shows: [
            for (final show in (backup['shows'] as List).cast<Map>())
              show.cast<String, Object?>(),
          ],
        );
        return json({'success': true});
      case '/api/data' when request.method == 'DELETE':
        dataDeletes++;
        replaceProfile();
        return json({'success': true});
      default:
        return json({'success': true});
    }
  });

  Map<String, Object?> _push(Map<String, Object?> body) {
    if (resetDuringNextPush) {
      resetDuringNextPush = false;
      profileGeneration++;
    }
    final operations = (body['operations'] as List).cast<Map>();
    if ((body['cursor'] as int) < purgedThrough) {
      return {
        'success': true,
        'snapshotRequired': true,
        'errors': [
          for (final op in operations)
            {'operationId': op['operationId'], 'error': 'snapshot required'},
        ],
      };
    }
    final known = (body['generations'] as Map?) ?? const {};
    bool differs(String scope, int current) =>
        known[scope] != null && known[scope] != current;
    final resetRequired = {
      'profile': differs('profile', profileGeneration),
      'householdSources': differs(
        'householdSources',
        householdSourcesGeneration,
      ),
    };
    final errors = <Map<String, Object?>>[];
    for (final op in operations) {
      final scope = op['entityType'] == 'source' && householdMode
          ? 'householdSources'
          : 'profile';
      if (resetRequired[scope]!) {
        errors.add({'operationId': op['operationId'], 'error': 'reset'});
      } else {
        pushedOperations.add(op.cast<String, Object?>());
      }
    }
    return {
      'success': true,
      'accepted': operations.length - errors.length,
      'applied': operations.length - errors.length,
      'skipped': errors.length,
      'errors': errors,
      'resetRequired': resetRequired,
      'generations': _generations,
    };
  }
}

Map<String, Object?> _serverShow(String id, String title) => {
  'id': id,
  'profileId': _profileId,
  'title': title,
  'status': 'watching',
  'currentSeason': 1,
  'currentEpisode': 1,
  'updatedAt': 5000,
};

Map<String, Object?> _serverSource(String id, String name) => {
  'id': id,
  'profileId': '__household__',
  'name': name,
  'type': 'streaming',
  'isActive': true,
  'updatedAt': 5000,
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase database;
  late _FakeServer server;
  late List<PendingSyncReset> prompts;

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
      key: 'session.serverProfilesJson',
      value: jsonEncode([
        {'id': _profileId, 'name': 'Jo', 'originKind': 'server'},
      ]),
    );
    server = _FakeServer();
    prompts = [];
  });

  SyncOrchestrator orchestrator() => SyncOrchestrator(
    database: database,
    authService: AuthService(database: database),
    deviceIdProvider: () async => 'device-1',
    profileIdProvider: () async => _profileId,
    onResetPending: prompts.add,
    httpClient: server.client,
  );

  Future<void> useHouseholdSources() async {
    server.householdMode = true;
    await database.setSetting(
      key: SessionBootstrapService.serverAccountSettingsKey,
      value: jsonEncode({'householdSources': true}),
    );
    await database.setSetting(
      key: HomeSnapshotService.useHouseholdSourcesKey,
      value: 'true',
    );
  }

  Future<void> addLocalShow(String id, {bool queued = true}) async {
    await database.upsertShow(
      LocalShow(
        id: id,
        profileId: _profileId,
        title: id,
        status: 'watching',
        updatedAt: 1000,
        rawJson: jsonEncode({'id': id, 'title': id}),
      ),
    );
    if (queued) await _queue(database, 'show', id);
  }

  Future<void> addLocalSource(String id, {bool queued = true}) async {
    await database.upsertSource(
      LocalSource(
        id: id,
        profileId: _profileId,
        name: id,
        type: 'streaming',
        isActive: true,
        updatedAt: 1000,
      ),
    );
    if (queued) await _queue(database, 'source', id);
  }

  Future<List<String>> localShowIds() async => [
    for (final show in await database.getShows(profileId: _profileId)) show.id,
  ]..sort();

  Future<List<String>> localSourceIds() async => [
    for (final source in await database.getSources(profileId: _profileId))
      source.id,
  ]..sort();

  Future<int> queued({Set<String>? entityTypes}) => database
      .countQueuedOperations(profileId: _profileId, entityTypes: entityTypes);

  SyncResetStore store() => SyncResetStore(database);

  test('a first sync takes the server\'s generations without asking', () async {
    server.profileGeneration = 3;

    await orchestrator().synchronizeNow();

    expect(prompts, isEmpty);
    expect(await store().profileGeneration(_profileId), 3);
  });

  group('a database put back from an older copy', () {
    test(
      'a sync sends what it last synced against and keeps the run',
      () async {
        await orchestrator().synchronizeNow();
        expect(server.generationReads.single, isEmpty);
        final start = await store().serverStart();
        expect(start?.number, 2);
        expect(start?.id, 'run-2');

        await orchestrator().synchronizeNow();
        expect(server.generationReads.last, {
          'profileGeneration': '0',
          'cursor': '10',
          'startNumber': '2',
          'startId': 'run-2',
        });
        expect(prompts, isEmpty);
      },
    );

    test('asks as after a restore when the server has lost the run', () async {
      await orchestrator().synchronizeNow();
      await addLocalShow('offline-edit');
      // Put back from a copy taken before run 2, then started again.
      server.run = {'number': 2, 'id': 'run-2-again'};
      server.runsKept = {'run-1', 'run-2-again'};

      await orchestrator().synchronizeNow();

      expect(prompts.single.kind, SyncResetKind.profileRestored);
      expect(await queued(), 1);
      expect((await store().serverStart())?.id, 'run-2-again');
    });
  });

  group('a profile reset', () {
    setUp(() async {
      await orchestrator().synchronizeNow();
      await addLocalShow('offline-edit');
      server.replaceProfile(shows: [_serverShow('restored', 'Restored')]);
      server.requests.clear();
    });

    test('asks before sending or applying anything', () async {
      await orchestrator().synchronizeNow();

      expect(prompts.single.kind, SyncResetKind.profileRestored);
      expect(prompts.single.unsyncedChanges, 1);
      expect(server.requests, ['GET /api/config', 'GET /api/sync/generations']);
      expect(await localShowIds(), ['offline-edit']);
      expect(await queued(), 1);
    });

    test(
      'reloading drops this device\'s changes and takes the server\'s copy',
      () async {
        await orchestrator().reloadProfileFromServer();

        expect(await localShowIds(), ['restored']);
        expect(await queued(), 0);
        expect(server.pushedOperations, isEmpty);

        await orchestrator().synchronizeNow();
        expect(prompts, isEmpty);
      },
    );

    test(
      'keeping this device\'s copy stops syncing it until it is reloaded',
      () async {
        await orchestrator().keepDeviceCopy();
        server.requests.clear();

        await orchestrator().synchronizeNow();

        expect(server.requests, isEmpty);
        expect(prompts, isEmpty);
        expect(await localShowIds(), ['offline-edit']);
        expect(await queued(), 1);
        expect(await store().isKeptOnDevice(_profileId), isTrue);

        await orchestrator().reloadProfileFromServer();
        expect(await store().isKeptOnDevice(_profileId), isFalse);
        expect(await localShowIds(), ['restored']);
      },
    );
  });

  test('a reset during a push keeps the refused changes and asks', () async {
    await orchestrator().synchronizeNow();
    await addLocalShow('offline-edit');
    server.resetDuringNextPush = true;

    await orchestrator().synchronizeNow();

    expect(prompts.single.kind, SyncResetKind.profileRestored);
    expect(server.pushedOperations, isEmpty);
    expect(await queued(), 1);
  });

  group('a household sources reset', () {
    setUp(() async {
      await useHouseholdSources();
      await orchestrator().synchronizeNow();
      await addLocalShow('offline-show');
      await addLocalSource('offline-source');
      server.replaceHouseholdSources([_serverSource('shared', 'Shared')]);
    });

    test('holds back only the sources and asks about them', () async {
      await orchestrator().synchronizeNow();

      expect(prompts.single.kind, SyncResetKind.householdSourcesRestored);
      expect(prompts.single.unsyncedChanges, 1);
      expect(
        [for (final op in server.pushedOperations) op['entityId']],
        ['offline-show'],
      );
      expect(await localSourceIds(), ['offline-source']);
      expect(await queued(entityTypes: {'source'}), 1);

      // Still waiting for an answer, so the next sync asks again.
      await orchestrator().synchronizeNow();
      expect(prompts, hasLength(2));
    });

    test('reloading replaces only the sources', () async {
      await orchestrator().synchronizeNow();

      await orchestrator().reloadHouseholdSourcesFromServer();

      expect(await localSourceIds(), ['shared']);
      expect(await queued(), 0);
      expect(await localShowIds(), ['offline-show']);
      await orchestrator().synchronizeNow();
      expect(prompts, hasLength(1));
    });

    test('keeping this device\'s list stops using household sources', () async {
      await orchestrator().stopUsingHouseholdSources();
      server.pushedOperations.clear();

      await orchestrator().synchronizeNow();

      expect(prompts, isEmpty);
      expect(
        await database.getSetting(HomeSnapshotService.useHouseholdSourcesKey),
        'false',
      );
      // Its own list is left alone, and its source changes stay here.
      expect(await localSourceIds(), ['offline-source']);
      expect(
        [for (final op in server.pushedOperations) op['entityType']],
        ['show'],
      );
    });
  });

  group('a device away too long', () {
    setUp(() async {
      await orchestrator().synchronizeNow();
      // Its cursor is 10; the server purged past it while it was away.
      server.purgedThrough = 20;
      server.shows.add(_serverShow('server-show', 'Server Show'));
    });

    test('with changes of its own asks before dropping them', () async {
      await addLocalShow('offline-edit');

      await orchestrator().synchronizeNow();

      expect(prompts.single.kind, SyncResetKind.deviceAway);
      expect(prompts.single.unsyncedChanges, 1);
      expect(await queued(), 1);
      expect(await localShowIds(), ['offline-edit']);
    });

    test('with nothing to lose reloads without asking', () async {
      await addLocalShow('stale-copy', queued: false);

      await orchestrator().synchronizeNow();

      expect(prompts, isEmpty);
      expect(await localShowIds(), ['server-show']);
    });
  });

  group('turning household sources on or off', () {
    test(
      'a device using them takes the server\'s list without asking',
      () async {
        await useHouseholdSources();
        server.sources.add(_serverSource('shared-old', 'Netflix'));
        await orchestrator().synchronizeNow();
        expect(await localSourceIds(), ['shared-old']);

        // Off: the profile's own list is back. This device still has the
        // setting it last read, saying household sources are on.
        server.toggleHouseholdSources(false, [
          {..._serverSource('jo-netflix', 'Netflix'), 'profileId': _profileId},
        ]);
        await orchestrator().synchronizeNow();
        expect(prompts, isEmpty);
        expect(await localSourceIds(), ['jo-netflix']);

        // On again: a new copy of the shared list, with new ids.
        server.toggleHouseholdSources(true, [
          _serverSource('shared-new', 'Netflix'),
        ]);
        await orchestrator().synchronizeNow();
        expect(prompts, isEmpty);
        expect(await localSourceIds(), ['shared-new']);
      },
    );

    test('a device with unsent source changes asks first', () async {
      await useHouseholdSources();
      server.sources.add(_serverSource('shared-old', 'Netflix'));
      await orchestrator().synchronizeNow();
      await addLocalSource('offline-source');

      server.toggleHouseholdSources(false, const []);
      await orchestrator().synchronizeNow();

      expect(prompts.single.kind, SyncResetKind.householdSourcesRestored);
      expect(await queued(entityTypes: {'source'}), 1);
    });

    test('a device that never chose them keeps its own list', () async {
      server.sources.add({
        ..._serverSource('mine', 'Mine'),
        'profileId': _profileId,
      });
      await orchestrator().synchronizeNow();
      expect(await localSourceIds(), ['mine']);

      server.toggleHouseholdSources(true, [_serverSource('shared', 'Shared')]);
      await orchestrator().synchronizeNow();
      await orchestrator().synchronizeNow();

      expect(prompts, isEmpty);
      expect(await localSourceIds(), ['mine']);
    });
  });

  test('a device not using household sources keeps its own list', () async {
    await useHouseholdSources();
    await database.setSetting(
      key: HomeSnapshotService.useHouseholdSourcesKey,
      value: 'false',
    );
    await addLocalSource('mine', queued: false);
    server.sources.add(_serverSource('shared', 'Shared'));

    await orchestrator().synchronizeNow();

    expect(await localSourceIds(), ['mine']);
  });

  group('Replace through the server', () {
    final backup = <String, Object?>{
      'type': 'mytv-backup-all',
      'shows': [_serverShow('from-backup', 'From Backup')],
    };

    test('sends queued changes first, then reloads without asking', () async {
      await orchestrator().synchronizeNow();
      await addLocalShow('offline-edit');

      final replaced = await orchestrator().replaceProfileOnServer(backup);

      expect(replaced, isTrue);
      expect(server.pushedOperations.single['entityId'], 'offline-edit');
      expect(server.imports.single['strategy'], 'replace');
      expect(await localShowIds(), ['from-backup']);
      expect(await queued(), 0);
      await orchestrator().synchronizeNow();
      expect(prompts, isEmpty);
    });

    test('changes nothing while a reset is waiting', () async {
      await orchestrator().synchronizeNow();
      await addLocalShow('offline-edit');
      server.replaceProfile();

      final replaced = await orchestrator().replaceProfileOnServer(backup);

      expect(replaced, isFalse);
      expect(server.imports, isEmpty);
      expect(prompts.single.kind, SyncResetKind.profileRestored);
      expect(await localShowIds(), ['offline-edit']);
    });
  });

  group('Delete All My Data through the server', () {
    test('sends queued changes first, then reloads without asking', () async {
      server.shows.add(_serverShow('on-server', 'On Server'));
      await orchestrator().synchronizeNow();
      await addLocalShow('offline-edit');

      final deleted = await orchestrator().deleteProfileDataOnServer();

      expect(deleted, isTrue);
      expect(server.pushedOperations.single['entityId'], 'offline-edit');
      expect(server.dataDeletes, 1);
      expect(await localShowIds(), isEmpty);
      expect(await queued(), 0);
      await orchestrator().synchronizeNow();
      expect(prompts, isEmpty);
    });

    test('changes nothing while a reset is waiting', () async {
      await orchestrator().synchronizeNow();
      await addLocalShow('offline-edit');
      server.replaceProfile();

      final deleted = await orchestrator().deleteProfileDataOnServer();

      expect(deleted, isFalse);
      expect(server.dataDeletes, 0);
      expect(prompts.single.kind, SyncResetKind.profileRestored);
      expect(await localShowIds(), ['offline-edit']);
    });
  });

  test(
    'source changes that cannot be sent do not hold back the rest',
    () async {
      for (var i = 0; i < 3; i++) {
        await addLocalSource('source-$i');
      }
      await addLocalShow('show-after-sources');
      final service = LocalSyncService(
        database: database,
        cursor: 0,
        profileId: _profileId,
        syncSources: false,
        batchSize: 2,
        syncClient: SyncClient.forTesting(
          baseUrl: 'http://mytv.local:3000',
          deviceId: 'device-1',
          authTokenProvider: () async => null,
          accountIdProvider: () async => 'local',
          profileIdProvider: () async => _profileId,
          httpClient: server.client,
        ),
      );

      await service.pushQueuedOperations();

      expect(
        [for (final op in server.pushedOperations) op['entityId']],
        ['show-after-sources'],
      );
      expect(await queued(entityTypes: {'source'}), 3);
    },
  );
}

Future<void> _queue(LocalDatabase database, String entityType, String id) {
  return database.enqueueOperation(
    LocalSyncQueueItem(
      operationId: 'op-$id',
      profileId: _profileId,
      entityType: entityType,
      entityId: id,
      action: 'create',
      payloadJson: jsonEncode({
        'id': id,
        'profileId': _profileId,
        'title': id,
        'name': id,
        'updatedAt': 1000,
      }),
      createdAt: 1000,
    ),
  );
}
