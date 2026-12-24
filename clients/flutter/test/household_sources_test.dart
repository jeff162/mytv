import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/generated/protocol.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/server/server_connection_service.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';
import 'package:mytv_flutter/src/session/session_models.dart';
import 'package:mytv_flutter/src/sources/household_sources_service.dart';
import 'package:mytv_flutter/src/sync/sync_client.dart';
import 'package:mytv_flutter/src/sync/sync_orchestrator.dart';
import 'package:mytv_flutter/src/sync/sync_reset_store.dart';

import 'support/test_database.dart';

// Household Sources as a profile's choice (ADR-007):
// the household list is kept here under its own id and synced as its own log,
// and joining or leaving works on this device's copies when it holds the
// list.

const _jo = 'jo';
const _sid = 'sid';

/// The server, as far as a device's sync of Jo can see it.
class _FakeServer {
  bool joUsesHousehold = false;
  final ownSources = <Map<String, Object?>>[];
  final householdSources = <Map<String, Object?>>[];

  /// What each log's next pull brings.
  final profilePull = <Map<String, Object?>>[];

  /// Each push, in order: `household` or `profile`, and its changes.
  final pushes = <(String, List<Map<String, Object?>>)>[];

  /// Each request's method and path, in order.
  final requests = <String>[];

  /// Whether take-local is refused, as for a device that did not make the
  /// profile.
  bool refuseTakeLocal = false;

  late final client = MockClient((request) async {
    requests.add('${request.method} ${request.url.path}');
    final household = request.url.queryParameters['scope'] == 'household';
    http.Response json(Object body) => http.Response(jsonEncode(body), 200);
    if (household && !joUsesHousehold) {
      return http.Response(
        jsonEncode({'error': 'not sharing', 'householdSourcesNotUsed': true}),
        409,
      );
    }
    const generations = {'profile': 0, 'householdSources': 0};
    switch (request.url.path) {
      case '/api/sync/take-local' when refuseTakeLocal:
        return http.Response(jsonEncode({'error': 'Only the device'}), 403);
      case '/api/config':
        return json({
          'instanceId': 'server-1',
          'serverName': 'Den',
          'protocol': ApiProtocol.version,
        });
      case '/api/sync/generations':
        return json({'success': true, 'generations': generations});
      case '/api/sync/pull':
        final operations = household ? const [] : [...profilePull];
        if (!household) profilePull.clear();
        return json({
          'success': true,
          'cursor': 10,
          'latestSequence': 10,
          'hasMore': false,
          'operations': operations,
        });
      case '/api/sync/titles':
        return json({
          'success': true,
          'watchRegion': 'US',
          'asksTmdb': false,
          'titles': const [],
        });
      case '/api/sync/snapshot':
        return json({
          'success': true,
          'sources': household ? householdSources : ownSources,
          'cursor': 10,
          'generations': generations,
        });
      case '/api/sync/push':
        final body = jsonDecode(request.body) as Map<String, Object?>;
        final operations = [
          for (final op in (body['operations'] as List).cast<Map>())
            op.cast<String, Object?>(),
        ];
        pushes.add((household ? 'household' : 'profile', operations));
        for (final op in operations) {
          final payload = op['payload'] as Map?;
          if (op['entityType'] == 'profile' &&
              payload?['useHouseholdSources'] is bool) {
            joUsesHousehold = payload!['useHouseholdSources'] as bool;
          }
        }
        return json({
          'success': true,
          'accepted': operations.length,
          'applied': operations.length,
          'errors': const [],
          'generations': generations,
        });
      default:
        return json({'success': true});
    }
  });
}

Map<String, Object?> _profileRow(String id, String name, bool shares) => {
  'id': id,
  'name': name,
  'originKind': 'server',
  'useHouseholdSources': shares ? 1 : 0,
};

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
    await database.setSetting(key: 'session.activeProfileId', value: _jo);
    server = _FakeServer();
  });

  Future<void> storeProfiles({required bool joShares, bool sidShares = true}) =>
      database.setSetting(
        key: 'session.serverProfilesJson',
        value: jsonEncode([
          _profileRow(_jo, 'Jo', joShares),
          _profileRow(_sid, 'Sid', sidShares),
        ]),
      );

  SyncOrchestrator orchestrator() => SyncOrchestrator(
    database: database,
    deviceIdProvider: () async => 'device-1',
    profileIdProvider: () async => _jo,
    httpClient: server.client,
  );

  HouseholdSourcesService service() => HouseholdSourcesService(
    database: database,
    bootstrapService: SessionBootstrapService(
      database: database,
      httpClient: server.client,
    ),
  );

  Future<AppProfile> jo() async =>
      (await SessionBootstrapService.storedProfile(database, _jo))!;

  Future<void> addSource(
    String scopeId,
    String id,
    String name, {
    String? alias,
    int updatedAt = 1000,
  }) => database.upsertSource(
    LocalSource(
      id: id,
      profileId: scopeId,
      name: name,
      type: 'streaming',
      isActive: true,
      aliasForSourceId: alias,
      updatedAt: updatedAt,
    ),
  );

  /// This device holds the household list, as after syncing it.
  Future<void> holdHouseholdList(Map<String, String> sources) async {
    for (final MapEntry(key: id, value: name) in sources.entries) {
      await addSource(householdSourceScopeId, id, name);
      server.householdSources.add({
        'id': id,
        'profileId': householdSourceScopeId,
        'name': name,
        'type': 'streaming',
        'isActive': true,
        'updatedAt': 1000,
      });
    }
    await SyncResetStore(
      database,
    ).setHouseholdSourcesGeneration(householdSourceScopeId, 0);
  }

  Future<Map<String, String?>> sourceNames(String scopeId) async => {
    for (final source in await database.getSources(profileId: scopeId))
      source.name: source.aliasForSourceId,
  };

  test('the status compares the two lists here by name', () async {
    await storeProfiles(joShares: true);
    await holdHouseholdList({'h-netflix': 'Netflix', 'h-max': 'Max'});
    await addSource(_jo, 'jo-netflix', 'netflix ');
    await addSource(_jo, 'jo-hulu', 'Hulu');

    final status = await service().status(await jo());

    expect(status.ownSourceCount, 2);
    expect(status.ownOnlyCount, 1);
    expect(status.householdOnlyCount, 1);
    expect(status.householdInUse, isTrue);
  });

  test('joining a list in use only switches to it', () async {
    await storeProfiles(joShares: false);
    await holdHouseholdList({'h-netflix': 'Netflix'});
    await addSource(_jo, 'jo-netflix', 'Netflix');
    await addSource(_jo, 'jo-hulu', 'Hulu');

    final needsSync = await service().join(await jo());

    expect(needsSync, isFalse);
    expect((await jo()).useHouseholdSources, isTrue);
    expect(await sourceNames(householdSourceScopeId), {'Netflix': null});
    // Jo's own list is kept to go back to.
    expect((await sourceNames(_jo)).keys, hasLength(2));

    await orchestrator().synchronizeNow();

    expect([for (final (log, _) in server.pushes) log], ['profile']);
    final join = server.pushes.single.$2.single['payload'] as Map;
    expect(join['useHouseholdSources'], isTrue);
  });

  test('joining a list nobody uses leaves starting it to the server', () async {
    await storeProfiles(joShares: false, sidShares: false);
    await holdHouseholdList({'h-old': 'Old'});
    await addSource(_jo, 'jo-netflix', 'Netflix');

    final needsSync = await service().join(await jo());

    expect(needsSync, isTrue);
    expect(await sourceNames(householdSourceScopeId), {'Old': null});
    final queued = await database.getQueuedOperations(profileId: _jo);
    expect(jsonDecode(queued.single.payloadJson!)['householdListsSent'], false);
  });

  test(
    'leaving sends the household changes first, then drops the list',
    () async {
      await storeProfiles(joShares: true, sidShares: false);
      server.joUsesHousehold = true;
      await holdHouseholdList({'h-netflix': 'Netflix'});
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: 'op-max',
          profileId: householdSourceScopeId,
          entityType: 'source',
          entityId: 'h-max',
          action: 'create',
          payloadJson: jsonEncode({
            'id': 'h-max',
            'profileId': householdSourceScopeId,
            'name': 'Max',
          }),
          createdAt: 1000,
        ),
      );

      final serverCopies = await service().leave(await jo(), 'restore');

      expect(serverCopies, isFalse);
      expect((await jo()).useHouseholdSources, isFalse);
      // Kept until the leave is sent.
      expect(await sourceNames(householdSourceScopeId), isNotEmpty);

      await orchestrator().synchronizeNow();

      expect(
        [for (final (log, _) in server.pushes) log],
        ['household', 'profile'],
      );
      expect(server.joUsesHousehold, isFalse);
      expect(await sourceNames(householdSourceScopeId), isEmpty);
      expect(
        await SyncResetStore(
          database,
        ).householdSourcesGeneration(householdSourceScopeId),
        isNull,
      );
    },
  );

  test('leaving with a copy adds the household sources to the own list '
      'here', () async {
    await storeProfiles(joShares: true);
    await holdHouseholdList({'h-max': 'Max', 'h-a': 'A', 'h-b': 'B'});
    // Newer, so read first: a source before the ones it links to.
    await addSource(
      householdSourceScopeId,
      'h-hbo',
      'HBO',
      alias: 'h-max',
      updatedAt: 2000,
    );
    await addSource(
      householdSourceScopeId,
      'h-a',
      'A',
      alias: 'h-b',
      updatedAt: 2000,
    );
    await addSource(_jo, 'jo-old', 'Old');
    await addSource(_jo, 'jo-max', 'max');
    // The other way round from the household's, so taking the household's
    // A before clearing B's link would be a loop.
    await addSource(_jo, 'jo-a', 'A');
    await addSource(_jo, 'jo-b', 'B', alias: 'jo-a');

    final serverMerges = await service().leave(await jo(), 'copy');

    expect(serverMerges, isFalse);
    final own = await database.getSources(profileId: _jo);
    final hbo = own.singleWhere((source) => source.name == 'HBO');
    expect(hbo.id, isNot('h-hbo'));
    // A source both had keeps its id and takes the household's version.
    expect(await sourceNames(_jo), {
      'Old': null,
      'Max': null,
      'A': 'jo-b',
      'B': null,
      'HBO': 'jo-max',
    });
    final queued = await database.getQueuedOperations(profileId: _jo);
    final sourceChanges = [
      for (final item in queued)
        if (item.entityType == 'source') '${item.action} ${item.entityId}',
    ];
    // Old is unchanged, so nothing is sent for it.
    expect(
      sourceChanges,
      unorderedEquals([
        'update jo-max',
        'update jo-a',
        'update jo-b',
        'create ${hbo.id}',
      ]),
    );
    // A source goes after the ones it links to.
    expect(
      sourceChanges.indexOf('update jo-b'),
      lessThan(sourceChanges.indexOf('update jo-a')),
    );
    expect(
      sourceChanges.indexOf('update jo-max'),
      lessThan(sourceChanges.indexOf('create ${hbo.id}')),
    );
    final leave = jsonDecode(queued.last.payloadJson!) as Map;
    expect(leave['householdLeave'], 'copy');
    expect(leave['householdListsSent'], isTrue);
    // The household list stays for Sid.
    expect(await sourceNames(householdSourceScopeId), hasLength(4));
  });

  test(
    'taking a profile local syncs it first, then keeps the household '
    'sources in its own list and queues everything for a later rejoin',
    () async {
      await storeProfiles(joShares: true);
      server.joUsesHousehold = true;
      await holdHouseholdList({'h-max': 'Max'});
      await addSource(_jo, 'jo-old', 'Old');
      await database.upsertShow(
        LocalShow(
          id: 'show-1',
          profileId: _jo,
          title: 'Andor',
          status: 'watching',
          updatedAt: 1000,
        ),
      );

      await orchestrator().takeProfileLocal(_jo);

      final paths = [
        for (final request in server.requests)
          if (request.startsWith('POST')) request,
      ];
      expect(paths.last, 'POST /api/sync/take-local');
      final profile = await jo();
      expect(profile.private, isTrue);
      expect(profile.useHouseholdSources, isFalse);
      expect(
        await SessionBootstrapService.isDeviceOnlyProfile(database, _jo),
        isTrue,
      );
      expect((await sourceNames(_jo)).keys, unorderedEquals(['Old', 'Max']));
      // Only creates of what it has, sources first, so Sync with server puts
      // it all back.
      final queued = await database.getQueuedOperations(profileId: _jo);
      expect({for (final item in queued) item.action}, {'create'});
      expect(
        [for (final item in queued) item.entityType],
        ['source', 'source', 'show'],
      );
    },
  );

  test('a failed take-local leaves the profile on the server', () async {
    await storeProfiles(joShares: false);
    server.refuseTakeLocal = true;

    await expectLater(
      orchestrator().takeProfileLocal(_jo),
      throwsA(isA<SyncClientException>()),
    );
    expect(
      await SessionBootstrapService.isDeviceOnlyProfile(database, _jo),
      isFalse,
    );
  });

  test(
    'a join pulled from elsewhere brings the list in the same sync',
    () async {
      await storeProfiles(joShares: false, sidShares: false);
      server.joUsesHousehold = true;
      server.householdSources.add({
        'id': 'shared',
        'profileId': householdSourceScopeId,
        'name': 'Shared',
        'type': 'streaming',
        'isActive': true,
        'updatedAt': 1000,
      });
      server.profilePull.add({
        'operationId': 'joined-on-the-web',
        'deviceId': 'server',
        'profileId': _jo,
        'entityType': 'profile',
        'entityId': _jo,
        'action': 'update',
        'payload': {'id': _jo, 'useHouseholdSources': true, 'updatedAt': 5000},
        'createdAt': 5000,
        'sequence': 9,
        'receivedAt': 5000,
      });

      await orchestrator().synchronizeNow();

      final profile = await jo();
      expect(profile.useHouseholdSources, isTrue);
      expect(profile.householdJoinedAt, 5000);
      expect(await sourceNames(householdSourceScopeId), {'Shared': null});
    },
  );
}
