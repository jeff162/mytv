import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:mytv_flutter/src/auth/auth_service.dart';
import 'package:mytv_flutter/src/config/client_config.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/server/server_connection_service.dart';
import 'package:mytv_flutter/src/sync/sync_collisions.dart';
import 'package:mytv_flutter/src/sync/sync_orchestrator.dart';

import 'support/test_database.dart';

// A sync pulls, compares this device's queued changes with the server's
// rows, and sends only what does not collide (docs/backlog/local-first-sync.md,
// "Decisions"). Collisions no rule settles are held for the user.

const _profileId = 'jo';

LocalSyncQueueItem _sourceUpdate(
  String id,
  Map<String, Object?> fields, {
  required Map<String, int> base,
}) => LocalSyncQueueItem(
  operationId: 'op-$id',
  profileId: _profileId,
  entityType: 'source',
  entityId: id,
  action: 'update',
  payloadJson: jsonEncode({
    'id': id,
    'profileId': _profileId,
    ...fields,
    'baseVersions': base,
    'updatedAt': 3000,
  }),
  createdAt: 3000,
);

Map<String, Object?> _serverSource(
  String id, {
  String name = 'Hulu',
  int isActive = 1,
  int detailsVersion = 1,
  int availabilityVersion = 1,
}) => {
  'id': id,
  'profileId': _profileId,
  'name': name,
  'type': 'streaming',
  'isActive': isActive,
  'networkName': null,
  'aliasForSourceId': null,
  'providedBySourceId': null,
  'suspendedAt': null,
  'detailsVersion': detailsVersion,
  'availabilityVersion': availabilityVersion,
  'relationshipVersion': 1,
  'updatedAt': 2000,
};

void main() {
  group('comparing a queued change with the server row', () {
    QueuedChangeCheck check(
      LocalSyncQueueItem item,
      Map<String, Object?>? remote, {
      bool createdHere = false,
    }) => checkQueuedChange(item, remote: remote, createdHere: createdHere);

    test('a source part changed both here and elsewhere is held', () {
      final result = check(
        _sourceUpdate('s1', {'name': 'Hulu + Live'}, base: {'details': 1}),
        _serverSource('s1', name: 'Hulu (US)', detailsVersion: 2),
      );
      expect(
        result,
        isA<HoldForUser>()
            .having(
              (r) => r.collision.kind,
              'kind',
              SyncCollisionKind.changedElsewhere,
            )
            .having((r) => r.collision.groups, 'groups', ['details']),
      );
    });

    test('the same change made elsewhere is already on the server', () {
      final result = check(
        _sourceUpdate('s1', {'name': 'Hulu (US)'}, base: {'details': 1}),
        _serverSource('s1', name: 'Hulu (US)', detailsVersion: 2),
      );
      expect(result, isA<AlreadyOnServer>());
    });

    test('a part already on the server is trimmed from what is sent', () {
      final result = check(
        _sourceUpdate(
          's1',
          {'name': 'Hulu (US)', 'isActive': false, 'suspendedAt': 4000},
          base: {'details': 1, 'availability': 1},
        ),
        _serverSource('s1', name: 'Hulu (US)', detailsVersion: 2),
      );
      expect(result, isA<SendTrimmed>());
      final payload = (result as SendTrimmed).payload;
      expect(payload.containsKey('name'), isFalse);
      expect(payload['isActive'], false);
      expect(payload['baseVersions'], {'availability': 1});
    });

    test('a change with current versions is sent', () {
      final result = check(
        _sourceUpdate('s1', {'name': 'Hulu + Live'}, base: {'details': 1}),
        _serverSource('s1', availabilityVersion: 4),
      );
      expect(result, isA<SendAsIs>());
    });

    test('an update to a row deleted elsewhere is held', () {
      final update = _sourceUpdate('s1', {'name': 'X'}, base: {'details': 1});
      expect(
        check(update, null),
        isA<HoldForUser>().having(
          (r) => r.collision.kind,
          'kind',
          SyncCollisionKind.deletedElsewhere,
        ),
      );
      // Unless this device created it and has not sent that yet.
      expect(check(update, null, createdHere: true), isA<SendAsIs>());
    });

    test('a delete of a row edited elsewhere since is held', () {
      const delete = LocalSyncQueueItem(
        operationId: 'op-del',
        profileId: _profileId,
        entityType: 'show',
        entityId: 'show-1',
        action: 'delete',
        createdAt: 3000,
      );
      expect(
        check(delete, {'id': 'show-1', 'updatedAt': 5000}),
        isA<HoldForUser>().having(
          (r) => r.collision.kind,
          'kind',
          SyncCollisionKind.editedElsewhere,
        ),
      );
      expect(
        check(delete, {'id': 'show-1', 'updatedAt': 2000}),
        isA<SendAsIs>(),
      );
    });

    test('show edits are left to the server rules', () {
      final update = LocalSyncQueueItem(
        operationId: 'op-show',
        profileId: _profileId,
        entityType: 'show',
        entityId: 'show-1',
        action: 'update',
        payloadJson: jsonEncode({
          'id': 'show-1',
          'currentSeason': 1,
          'currentEpisode': 3,
          'baseVersions': {'progress': 1},
        }),
        createdAt: 3000,
      );
      expect(
        check(update, {
          'id': 'show-1',
          'progressVersion': 4,
          'updatedAt': 5000,
        }),
        isA<SendAsIs>(),
      );
    });
  });

  group('a sync', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    late LocalDatabase database;
    late _FakeServer server;
    late List<String> refused;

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
      await database.setSetting(
        key: 'sync.lastCursor.server-1.$_profileId',
        value: '10',
      );
      server = _FakeServer();
      refused = [];
    });

    SyncOrchestrator orchestrator() => SyncOrchestrator(
      database: database,
      authService: AuthService(database: database),
      deviceIdProvider: () async => 'device-1',
      profileIdProvider: () async => _profileId,
      onChangesRefused: refused.add,
      httpClient: server.client,
    );

    Future<void> renameLocally(String id, String name, {int base = 1}) async {
      await database.upsertSource(
        LocalSource(
          id: id,
          profileId: _profileId,
          name: name,
          type: 'streaming',
          isActive: true,
          updatedAt: 3000,
          detailsVersion: base + 1,
        ),
      );
      await database.enqueueOperation(
        _sourceUpdate(id, {'name': name}, base: {'details': base}),
      );
    }

    Future<List<LocalSyncQueueItem>> queue() =>
        database.getQueuedOperations(profileId: _profileId);

    test(
      'holds a collision, keeps this device\'s version, and sends the rest',
      () async {
        server.sources.add(
          _serverSource('s1', name: 'Hulu (US)', detailsVersion: 2),
        );
        server.sources.add(_serverSource('s2', name: 'Max'));
        await renameLocally('s1', 'Hulu + Live');
        await renameLocally('s2', 'HBO Max');

        await orchestrator().synchronizeNow();

        expect(server.pushedOperationIds, ['op-s2']);
        final held = (await queue()).single;
        expect(held.operationId, 'op-s1');
        final collision = SyncCollision.fromJsonText(held.collisionJson)!;
        expect(collision.kind, SyncCollisionKind.changedElsewhere);
        expect(collision.remote?['name'], 'Hulu (US)');
        // The snapshot pass leaves a row with a held change alone.
        final local = await database.getEntityRow(table: 'sources', id: 's1');
        expect(local?['name'], 'Hulu + Live');

        // Held changes are not sent on later syncs either.
        await orchestrator().synchronizeNow();
        expect(server.pushedOperationIds, ['op-s2']);
      },
    );

    test('releases a held change once nothing collides', () async {
      server.sources.add(
        _serverSource('s1', name: 'Hulu (US)', detailsVersion: 2),
      );
      await renameLocally('s1', 'Hulu + Live');
      await orchestrator().synchronizeNow();
      expect((await queue()).single.isHeld, isTrue);

      // Elsewhere, the source was renamed the same way.
      server.sources
        ..clear()
        ..add(_serverSource('s1', name: 'Hulu + Live', detailsVersion: 3));
      await orchestrator().synchronizeNow();

      expect(await queue(), isEmpty);
      expect(server.pushedOperationIds, isEmpty);
    });

    test('a change that lands mid-sync is compared again and held', () async {
      server.sources.add(_serverSource('s1', name: 'Hulu'));
      await renameLocally('s1', 'Hulu + Live');
      // Another device renames it between this device's compare and send.
      server.renameBeforeNextPush = ('s1', 'Hulu (US)');

      await orchestrator().synchronizeNow();

      expect(server.pushAttempts, 1);
      final held = (await queue()).single;
      expect(held.isHeld, isTrue);
      expect(
        SyncCollision.fromJsonText(held.collisionJson)!.remote?['name'],
        'Hulu (US)',
      );
    });

    test('a pulled change leaves a row with a queued change alone', () async {
      server.sources.add(_serverSource('s1', name: 'Hulu', detailsVersion: 1));
      await renameLocally('s1', 'Hulu + Live');
      server.pulled.add({
        'sequence': 11,
        'operationId': 'remote-1',
        'deviceId': 'device-2',
        'profileId': _profileId,
        'entityType': 'source',
        'entityId': 's1',
        'action': 'update',
        'payload': _serverSource('s1', isActive: 0, availabilityVersion: 2),
        'createdAt': 4000,
        'receivedAt': 4000,
      });
      // Pushing is refused so the row keeps its queued change throughout.
      server.refuseNextPush = true;

      await orchestrator().synchronizeNow();

      final local = await database.getEntityRow(table: 'sources', id: 's1');
      expect(local?['name'], 'Hulu + Live');
    });

    test('tells the user about a change the server refused by rule', () async {
      await database.upsertShow(
        LocalShow(
          id: 'show-1',
          profileId: _profileId,
          title: 'Severance',
          status: 'watching',
          updatedAt: 3000,
          rawJson: jsonEncode({'id': 'show-1', 'title': 'Severance'}),
        ),
      );
      await database.enqueueOperation(
        LocalSyncQueueItem(
          operationId: 'op-progress',
          profileId: _profileId,
          entityType: 'show',
          entityId: 'show-1',
          action: 'update',
          payloadJson: jsonEncode({
            'id': 'show-1',
            'currentSeason': 1,
            'currentEpisode': 2,
            'baseVersions': {'progress': 1},
          }),
          createdAt: 3000,
        ),
      );
      server.shows.add({
        'id': 'show-1',
        'profileId': _profileId,
        'title': 'Severance',
        'currentSeason': 1,
        'currentEpisode': 5,
        'progressVersion': 3,
        'updatedAt': 5000,
      });
      server.rejectWith = 'stale show progress version';

      await orchestrator().synchronizeNow();

      expect(refused.single, contains('Severance'));
      expect(await queue(), isEmpty);
    });
  });
}

/// The server, as far as a sync can see it, refusing changes the way the
/// real one does where a test asks it to.
class _FakeServer {
  final shows = <Map<String, Object?>>[];
  final sources = <Map<String, Object?>>[];
  final pulled = <Map<String, Object?>>[];
  final pushedOperationIds = <String>[];
  var pushAttempts = 0;

  /// Renames a source just before the next push is answered, and refuses a
  /// push of a stale rename of it as a conflict, as another device's change
  /// landing mid-sync would.
  (String, String)? renameBeforeNextPush;
  var refuseNextPush = false;
  String? rejectWith;

  late final client = MockClient((request) async {
    http.Response json(Object body) => http.Response(jsonEncode(body), 200);
    switch (request.url.path) {
      case '/api/sync/generations':
        return json({
          'success': true,
          'generations': {'profile': 0, 'householdSources': 0},
        });
      case '/api/sync/pull':
        final since = int.parse(request.url.queryParameters['since'] ?? '0');
        final operations = [
          for (final op in pulled)
            if ((op['sequence'] as int) > since) op,
        ];
        return json({
          'success': true,
          'cursor': operations.isEmpty ? since : operations.last['sequence'],
          'latestSequence': 20,
          'hasMore': false,
          'snapshotRequired': false,
          'operations': operations,
        });
      case '/api/sync/snapshot':
        return json({
          'success': true,
          'shows': shows,
          'sources': sources,
          'recommendations': const [],
          'contacts': const [],
          'received': const [],
          'cursor': 20,
          'generations': {'profile': 0, 'householdSources': 0},
        });
      case '/api/sync/push':
        pushAttempts++;
        return json(_push(jsonDecode(request.body) as Map<String, Object?>));
    }
    return json({'success': true});
  });

  Map<String, Object?> _push(Map<String, Object?> body) {
    final operations = (body['operations'] as List).cast<Map>();
    final conflicts = <Map<String, Object?>>[];
    final errors = <Map<String, Object?>>[];
    if (renameBeforeNextPush case (final id, final name)?) {
      renameBeforeNextPush = null;
      final index = sources.indexWhere((source) => source['id'] == id);
      final current = sources[index];
      sources[index] = {
        ...current,
        'name': name,
        'detailsVersion': (current['detailsVersion'] as int) + 1,
      };
    }
    for (final op in operations) {
      final id = op['operationId'] as String;
      if (refuseNextPush) {
        conflicts.add({
          'operationId': id,
          'error': 'stale source details version',
        });
        continue;
      }
      if (rejectWith != null) {
        errors.add({'operationId': id, 'error': rejectWith});
        continue;
      }
      final payload = (op['payload'] as Map).cast<String, Object?>();
      final base = (payload['baseVersions'] as Map?)?['details'];
      final source = sources
          .where((s) => s['id'] == op['entityId'])
          .firstOrNull;
      if (source != null && base != null && base != source['detailsVersion']) {
        conflicts.add({
          'operationId': id,
          'error': 'stale source details version',
        });
        continue;
      }
      pushedOperationIds.add(id);
    }
    refuseNextPush = false;
    return {
      'success': true,
      'accepted': pushedOperationIds.length,
      'applied': pushedOperationIds.length,
      'skipped': errors.length,
      'errors': errors,
      'conflicts': conflicts,
      'cursor': 20,
      'generations': {'profile': 0, 'householdSources': 0},
      'resetRequired': {'profile': false, 'householdSources': false},
    };
  }
}
