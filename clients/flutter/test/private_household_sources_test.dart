import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/discovery/server_discovery_service.dart';
import 'package:mytv_flutter/src/generated/protocol.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/server/server_connection_service.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';
import 'package:mytv_flutter/src/session/session_models.dart';
import 'package:mytv_flutter/src/sources/household_sources_service.dart';
import 'package:mytv_flutter/src/sources/source_mutation_service.dart';
import 'package:mytv_flutter/src/sync/sync_orchestrator.dart';
import 'package:mytv_flutter/src/sync/sync_reset_store.dart';

import 'support/test_database.dart';

// A private profile, kept on this device, using the household source list
// (ADR-007): its registration carries the choice, it syncs that list and
// nothing else, and its user is asked about the copy here when the list is
// gone.

const _robin = 'robin';
const _sid = 'sid';

/// The server, as far as a device with private profiles sees it.
class _FakeServer {
  String instanceId = 'server-1';
  bool reachable = true;

  /// Whether a profile on the server uses the household list.
  bool listInUse = true;

  /// The private profiles registered as using it from this device.
  final users = <String>{};
  int householdGeneration = 0;
  final householdSources = <Map<String, Object?>>[];
  final profiles = <Map<String, Object?>>[];

  /// What reached the server that matters here, in order: `register robin
  /// true`, `push robin h-max`, `add robin true`.
  final events = <String>[];
  final paths = <String>[];

  bool get _hasList => listInUse || users.isNotEmpty;

  late final client = MockClient((request) async {
    if (!reachable) throw http.ClientException('unreachable');
    final path = request.url.path;
    final household = request.url.queryParameters['scope'] == 'household';
    final profileId = request.headers['x-profile-id'] ?? '';
    http.Response json(Object body, [int status = 200]) =>
        http.Response(jsonEncode(body), status);
    if (path == '/api/config') {
      return json({
        'instanceId': instanceId,
        'serverName': 'Den',
        'protocol': ApiProtocol.version,
      });
    }
    paths.add('${request.method} $path${household ? ' (household)' : ''}');
    final body = request.body.isEmpty
        ? const <String, Object?>{}
        : (jsonDecode(request.body) as Map).cast<String, Object?>();
    if (path.startsWith('/api/share/private-profiles/')) {
      final id = path.split('/').last;
      if (request.method == 'DELETE') {
        users.remove(id);
        events.add('unregister $id');
        return json({'success': true});
      }
      final asked = body['useHouseholdSources'] == true;
      final granted = asked && _hasList;
      granted ? users.add(id) : users.remove(id);
      events.add('register $id $asked');
      return json({
        'id': id,
        'useHouseholdSources': granted,
        'householdSourcesInUse': listInUse || users.any((other) => other != id),
      });
    }
    if (path == '/api/profiles') return json(profiles);
    if (path == '/api/share/recipients') return json(const []);
    if (path == '/api/sync/profiles') {
      final profile = (body['profile'] as Map).cast<String, Object?>();
      final uses = profile['useHouseholdSources'] == true;
      if (uses && !_hasList) {
        return json({'error': 'gone', 'householdSourcesGone': true}, 409);
      }
      events.add('add ${profile['id']} $uses');
      return json({
        'success': true,
        'profile': profile,
        'cursor': 0,
        'errors': const [],
        'generations': {'profile': 0, 'householdSources': householdGeneration},
      });
    }
    if (!household) {
      return json({'error': 'not here', 'profileNotFound': true}, 404);
    }
    if (!users.contains(profileId)) {
      return json({'error': 'no', 'householdSourcesNotUsed': true}, 409);
    }
    final generations = {'profile': 0, 'householdSources': householdGeneration};
    switch (path) {
      case '/api/sync/push':
        for (final op in (body['operations'] as List).cast<Map>()) {
          events.add('push $profileId ${op['entityId']}');
          final payload = (op['payload'] as Map).cast<String, Object?>();
          householdSources.add({...payload, 'updatedAt': 5000});
        }
        return json({
          'success': true,
          'errors': const [],
          'generations': generations,
        });
      case '/api/sync/pull':
        return json({
          'success': true,
          'cursor': 10,
          'latestSequence': 10,
          'operations': const [],
        });
      default:
        return json({
          'success': true,
          'sources': householdSources,
          'cursor': 10,
          'generations': generations,
        });
    }
  });
}

class _NoDiscovery extends ServerDiscoveryService {
  const _NoDiscovery();

  @override
  Future<List<DiscoveredServer>> discover({
    Duration timeout = const Duration(seconds: 4),
  }) async => const [];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase database;
  late _FakeServer server;
  final unavailable = <String>[];

  setUpAll(() async {
    database = await initializeTestDatabase();
  });

  Map<String, Object?> source(String id, String name) => {
    'id': id,
    'profileId': householdSourceScopeId,
    'name': name,
    'type': 'streaming',
    'isActive': true,
    'updatedAt': 1000,
  };

  Future<void> storePrivate(List<AppProfile> profiles) => database.setSetting(
    key: 'session.localProfilesJson',
    value: jsonEncode([for (final profile in profiles) profile.toJson()]),
  );

  AppProfile private(String id, {bool uses = false, String? name}) =>
      AppProfile(
        id: id,
        name: name ?? id,
        ownerKind: 'device',
        private: true,
        useHouseholdSources: uses,
        householdJoinedAt: uses ? 500 : null,
      );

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
    await database.setSetting(key: 'device.id', value: 'phone');
    await database.setSetting(key: 'session.activeProfileId', value: _robin);
    await storePrivate([private(_robin)]);
    server = _FakeServer()
      ..householdSources.add(source('h-netflix', 'Netflix'));
    unavailable.clear();
  });

  SyncOrchestrator orchestrator() => SyncOrchestrator(
    database: database,
    deviceIdProvider: () async => 'phone',
    profileIdProvider: () async => _robin,
    onHouseholdSourcesUnavailable: (profile) => unavailable.add(profile.id),
    httpClient: server.client,
  );

  SessionBootstrapService bootstrap() => SessionBootstrapService(
    database: database,
    discoveryService: const _NoDiscovery(),
    httpClient: server.client,
    startupNetworkBudget: const Duration(minutes: 1),
  );

  HouseholdSourcesService service() => HouseholdSourcesService(
    database: database,
    bootstrapService: bootstrap(),
  );

  Future<AppProfile> profile([String id = _robin]) async =>
      (await SessionBootstrapService.storedProfile(database, id))!;

  Future<List<String>> names(String scopeId) async => [
    for (final source in await database.getSources(profileId: scopeId))
      source.name,
  ]..sort();

  /// Adds a source as Manage Sources does, to the list Robin uses.
  Future<void> addSource(String name) =>
      SourceMutationService(
        database: database,
        profileIdProvider: () async => _robin,
      ).createSource(
        name: name,
        type: 'streaming',
        networkName: null,
        aliasForSourceId: null,
        providedBySourceId: null,
        suspendedAt: null,
      );

  Future<void> join() async {
    await service().join(await profile());
    await orchestrator().synchronizeNow();
    server.events.clear();
    server.paths.clear();
  }

  /// The server's list goes, as when its last user is removed on the web.
  void loseList() {
    server
      ..listInUse = false
      ..users.clear()
      ..householdSources.clear()
      ..householdGeneration += 1;
  }

  test(
    'joining registers first, then syncs the household list alone',
    () async {
      expect(await service().join(await profile()), isTrue);
      await orchestrator().synchronizeNow();

      expect(server.events, ['register robin true']);
      expect(server.paths.first, startsWith('PUT'));
      expect(server.paths.skip(1), everyElement(endsWith('(household)')));
      expect(await names(householdSourceScopeId), ['Netflix']);

      await addSource('Max');
      await orchestrator().synchronizeNow();
      expect(server.householdSources, hasLength(2));
      expect(await database.countQueuedOperations(profileId: _robin), 0);
    },
  );

  test('the status knows of a use only the server can see', () async {
    expect((await service().status(await profile())).householdInUse, isFalse);
    await orchestrator().synchronizeNow();
    expect((await service().status(await profile())).householdInUse, isTrue);
  });

  test('leaving offline sends the list its changes before the server hears of '
      'it, even when a household send registers first', () async {
    await join();
    server.reachable = false;
    await addSource('Max');
    expect(await service().leave(await profile(), 'copy'), isFalse);
    expect(await names(_robin), ['Max', 'Netflix']);
    expect((await profile()).useHouseholdSources, isFalse);
    await expectLater(orchestrator().synchronizeNow(), throwsA(anything));

    server.reachable = true;
    await orchestrator().registerPrivateProfiles();
    expect(server.events, ['register robin true']);
    await orchestrator().synchronizeNow();

    final push = server.events.indexWhere((e) => e.startsWith('push robin'));
    final left = server.events.indexOf('register robin false');
    expect(push, isPositive);
    expect(left, greaterThan(push));
    expect(server.users, isEmpty);
    // Nobody here uses it now.
    expect(await names(householdSourceScopeId), isEmpty);
    expect(await service().holdsHouseholdList(), isFalse);
  });

  test('a profile that is not active leaves too', () async {
    await storePrivate([private(_robin), private(_sid, uses: true)]);
    server.users.add(_sid);
    await database.upsertSource(
      LocalSource.fromRow({
        ...source('h-netflix', 'Netflix'),
        'isActive': 1,
        'detailsVersion': 1,
        'availabilityVersion': 1,
        'relationshipVersion': 1,
      }),
    );
    await service().leave(await profile(_sid), 'restore');

    await orchestrator().synchronizeNow();

    expect(server.events, contains('register sid false'));
    expect(server.users, isEmpty);
  });

  test('editing the profile keeps Household Sources', () async {
    await join();
    await bootstrap().updateLocalProfile(
      profileId: _robin,
      name: 'Robin B',
      initials: null,
      color: '2e7d32',
      private: true,
    );
    final saved = await profile();
    expect(saved.name, 'Robin B');
    expect(saved.sharesHouseholdSources, isTrue);
    expect(saved.householdJoinedAt, isNotNull);
  });

  group('when the list is gone', () {
    test('the copy is set aside, in use and unsent, until the user keeps its '
        'sources', () async {
      await join();
      await addSource('Max');
      loseList();

      await orchestrator().synchronizeNow();

      final aside = (await profile()).householdSourcesAside;
      expect(aside, isNotNull);
      expect((await profile()).useHouseholdSources, isTrue);
      expect(await names((await profile()).sourceScopeId), ['Max', 'Netflix']);
      expect(await names(householdSourceScopeId), isEmpty);
      expect(server.events, isNot(contains(startsWith('push'))));
      expect(unavailable, isEmpty);

      // Another list on the server meanwhile is another one.
      server
        ..listInUse = true
        ..householdSources.add(source('h-hulu', 'Hulu'))
        ..events.clear();
      await addSource('Peacock');
      await orchestrator().synchronizeNow();
      expect(server.events, ['register robin false']);

      final status = await service().status(await profile());
      expect(status.householdOnlyCount, 3);
      await service().leave(await profile(), 'copy');

      expect((await profile()).useHouseholdSources, isFalse);
      expect((await profile()).householdSourcesAside, isNull);
      expect(await names(_robin), ['Max', 'Netflix', 'Peacock']);
      expect(await names(aside!), isEmpty);
      expect(await database.countQueuedOperations(profileId: aside), 0);
    });

    test('discarding goes back to the own list, and the copy goes with the '
        'last answer', () async {
      await storePrivate([private(_robin), private(_sid, uses: true)]);
      server.users.add(_sid);
      await addSource('Old');
      await join();
      loseList();
      await orchestrator().synchronizeNow();
      final aside = (await profile()).householdSourcesAside!;
      expect((await profile(_sid)).householdSourcesAside, aside);

      await service().leave(await profile(), 'restore');
      expect(await names(_robin), ['Old']);
      expect(await names(aside), ['Netflix']);

      await bootstrap().removeProfileFromDevice(_sid);
      expect(await names(aside), isEmpty);
    });

    test('a join refused with nothing here goes back to the own list and says '
        'so', () async {
      server.listInUse = false;
      await service().join(await profile());
      await orchestrator().synchronizeNow();
      expect((await profile()).useHouseholdSources, isFalse);
      expect(unavailable, [_robin]);
    });

    test(
      'a list started again on the server is reloaded without asking',
      () async {
        await join();
        loseList();
        server
          ..listInUse = true
          ..householdSources.add(source('h-hulu', 'Hulu'));
        await orchestrator().synchronizeNow();
        expect((await profile()).householdSourcesAside, isNull);
        expect(await names(householdSourceScopeId), ['Hulu']);
      },
    );

    test(
      'switching to another server asks, whether or not it has a list',
      () async {
        await join();
        server
          ..instanceId = 'server-2'
          ..users.clear();
        server.householdSources
          ..clear()
          ..add(source('h-hulu', 'Hulu'));

        await bootstrap().connectToConfiguredServer(
          allowServerIdentityChange: true,
        );
        await orchestrator().synchronizeNow();

        expect((await profile()).householdSourcesAside, isNotNull);
        expect(await names((await profile()).sourceScopeId), ['Netflix']);
        expect(server.users, isEmpty);
        expect(await names(householdSourceScopeId), isEmpty);
      },
    );

    test('changes left unsent by a leave are not sent to another server\'s '
        'list', () async {
      await join();
      server.reachable = false;
      await addSource('Max');
      await service().leave(await profile(), 'restore');
      server
        ..reachable = true
        ..instanceId = 'server-2'
        ..users.clear();
      server.householdSources
        ..clear()
        ..add(source('h-hulu', 'Hulu'));

      await bootstrap().connectToConfiguredServer(
        allowServerIdentityChange: true,
      );
      await service().join(await profile());
      await orchestrator().synchronizeNow();

      expect(server.events.where((e) => e.startsWith('push')), isEmpty);
      expect(await names(householdSourceScopeId), ['Hulu']);
    });

    test('a profile joining the server waits for the answer', () async {
      await join();
      loseList();
      await SessionBootstrapService.setProfilePrivate(
        database,
        _robin,
        private: false,
      );
      await orchestrator().synchronizeNow();
      await orchestrator().synchronizeNow();
      expect((await profile()).householdSourcesAside, isNotNull);
      expect(server.events.where((e) => e.startsWith('add')), isEmpty);

      await service().leave(await profile(), 'copy');
      await orchestrator().joinWaitingProfiles();
      expect(server.events.last, 'add robin false');
    });
  });

  test('joining the server carries the use of the list', () async {
    await join();
    await SessionBootstrapService.setProfilePrivate(
      database,
      _robin,
      private: false,
    );
    await orchestrator().joinWaitingProfiles();
    expect(server.events, ['add robin true']);
    expect((await profile()).sharesHouseholdSources, isTrue);
    expect(await names(householdSourceScopeId), ['Netflix']);
  });

  test('a leave queued on the server is not sent after a later private '
      'choice', () async {
    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: 'old-leave',
        profileId: _robin,
        entityType: 'profile',
        entityId: _robin,
        action: 'update',
        payloadJson: jsonEncode({'id': _robin, 'useHouseholdSources': false}),
        createdAt: 1,
      ),
    );
    await service().join(await profile());
    expect(await database.countQueuedOperations(profileId: _robin), 0);
  });

  test('deleting the profile here sends its changes to the list, then drops '
      'the copy', () async {
    await join();
    await addSource('Max');
    final sync = orchestrator();
    await sync.sendBeforeRemoving(_robin);
    await bootstrap().removeProfileFromDevice(_robin);
    await sync.unregisterPrivateProfile(_robin);

    expect(server.householdSources, hasLength(2));
    expect(server.events.last, 'unregister robin');
    expect(await names(householdSourceScopeId), isEmpty);
    expect(
      await SyncResetStore(
        database,
      ).householdSourcesGeneration(householdSourceScopeId),
      isNull,
    );
  });
}
