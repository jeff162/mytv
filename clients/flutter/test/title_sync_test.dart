import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mytv_flutter/src/generated/protocol.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/local/title_freshness.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';
import 'package:mytv_flutter/src/sync/sync_orchestrator.dart';
import 'package:mytv_flutter/src/sync/title_sync.dart';

import 'support/test_database.dart';

// What a sync does with titles. The server's own rules are tested in
// server/tests/titleSync.test.ts, and the two together in cross_client/.

const _profileId = 'sid';

Map<String, Object?> _details(int tmdbId, String name, {String? provider}) => {
  'id': tmdbId,
  'title': name,
  'watch_region': 'US',
  if (provider != null)
    'watch_providers': {
      'flatrate': [
        {'provider_name': provider},
      ],
    },
};

/// A server with movies, keyed by TMDB id, each with what it holds for it.
class _FakeServer {
  final titles = <int, ({int? fetchedAt, Map<String, Object?>? details})>{};
  bool asksTmdb = false;

  /// The clock a fetch dated later is brought back to.
  int now = 1 << 50;
  bool failTitles = false;

  /// When the server found each movie available for the profile.
  final availableSince = <int, int?>{};
  final requests = <String>[];

  /// The titles each `POST /api/sync/titles` sent and asked for.
  final exchanges = <(List<int> sent, List<int> wanted)>[];

  late final client = MockClient((request) async {
    http.Response json(Object body) => http.Response(jsonEncode(body), 200);
    final route = '${request.method} ${request.url.path}';
    requests.add(route);
    switch (route) {
      case 'GET /api/config':
        return json({
          'instanceId': 'server-1',
          'serverName': 'Den',
          'protocol': ApiProtocol.version,
        });
      case 'GET /api/sync/generations':
        return json({
          'success': true,
          'generations': {'profile': 0, 'householdSources': 0},
        });
      case 'GET /api/sync/pull':
        return json({
          'success': true,
          'cursor': 5,
          'latestSequence': 5,
          'hasMore': false,
          'operations': const [],
        });
      case 'GET /api/sync/snapshot':
        return json({
          'success': true,
          'shows': [
            for (final id in titles.keys)
              {
                'id': 'show-$id',
                'profileId': _profileId,
                'title': 'Film $id',
                'status': 'watching',
                'mediaType': 'movie',
                'tmdbId': id,
                'availableSince': availableSince[id],
                'updatedAt': 1000,
              },
          ],
          'cursor': 5,
          'generations': {'profile': 0, 'householdSources': 0},
        });
      case 'GET /api/sync/titles':
        if (failTitles) return http.Response('{"error":"boom"}', 500);
        return json({
          'success': true,
          'watchRegion': 'US',
          'asksTmdb': asksTmdb,
          'titles': [
            for (final MapEntry(key: id, value: title) in titles.entries)
              {
                'mediaType': 'movie',
                'tmdbId': id,
                'fetchedAt': title.fetchedAt,
                'watchRegion': title.details?['watch_region'],
                'hasDetails': title.details != null,
                'hasPoster': false,
              },
          ],
        });
      case 'POST /api/sync/titles':
        final body = jsonDecode(request.body) as Map<String, Object?>;
        final sent = (body['send'] as List).cast<Map<String, Object?>>();
        final wanted = [
          for (final row in body['want'] as List) (row as Map)['tmdbId'] as int,
        ];
        exchanges.add(([for (final row in sent) row['tmdbId'] as int], wanted));
        final stored = <Map<String, Object?>>[];
        for (final row in sent) {
          final id = row['tmdbId'] as int;
          final fetchedAt = row['fetchedAt'] as int?;
          final storedAt = fetchedAt != null && fetchedAt > now
              ? now
              : fetchedAt;
          titles[id] = (
            fetchedAt: storedAt,
            details: row['tmdbData'] as Map<String, Object?>?,
          );
          // Standing in for what the server works out from the details.
          availableSince[id] = 7777;
          stored.add({
            'mediaType': 'movie',
            'tmdbId': id,
            'fetchedAt': storedAt,
          });
        }
        return json({
          'success': true,
          'stored': stored,
          'titles': [
            for (final id in wanted)
              {
                'mediaType': 'movie',
                'tmdbId': id,
                'fetchedAt': titles[id]!.fetchedAt,
                'posterUrl': null,
                'tmdbData': jsonEncode(titles[id]!.details),
              },
          ],
        });
      case final path when path.startsWith('PATCH /api/sync/devices/'):
        return json({'success': true});
    }
    return http.Response('{"error":"not found"}', 404);
  });
}

void main() {
  late LocalDatabase database;
  late _FakeServer server;
  late TitleHolder device;

  setUpAll(() async => database = await initializeTestDatabase());
  setUp(() async {
    await database.resetAllData();
    server = _FakeServer();
    device = const TitleHolder(watchRegion: 'US', asksTmdb: false);
    for (final (key, value) in [
      ('connection.serverBaseUrl', 'http://mytv.test'),
      ('session.serverInstanceId', 'server-1'),
      ('session.activeProfileId', _profileId),
    ]) {
      await database.setSetting(key: key, value: value);
    }
  });

  SyncOrchestrator orchestrator() => SyncOrchestrator(
    database: database,
    deviceIdProvider: () async => 'device-1',
    profileIdProvider: () async => _profileId,
    titleHolderProvider: () async => device,
    httpClient: server.client,
  );
  Future<void> sync() => orchestrator().synchronizeNow();

  Future<void> addShow(
    int tmdbId, {
    Map<String, Object?>? details,
    int? fetchedAt,
    int? availableSince,
  }) async {
    await database.upsertShow(
      LocalShow(
        id: 'show-$tmdbId',
        profileId: _profileId,
        title: 'Film $tmdbId',
        status: 'watching',
        updatedAt: 1000,
        rawJson: jsonEncode({
          'id': 'show-$tmdbId',
          'mediaType': 'movie',
          'tmdbId': tmdbId,
          'tmdbData': details,
          'availableSince': availableSince,
          'updatedAt': 1000,
        }),
      ),
    );
    await database.updateTitle(MediaType.movie, tmdbId, {
      'fetchedAt': fetchedAt,
    });
  }

  Future<(Object?, int?)> held(int tmdbId) async {
    final title = await database.usedTitle(MediaType.movie, tmdbId);
    return (title?.details?['title'], title?.fetchedAt);
  }

  Future<Object?> availableSince(int tmdbId) async =>
      ShowPayloadHelper.decodeObjectMap(
        (await database.getShow(
          profileId: _profileId,
          id: 'show-$tmdbId',
        ))!.rawJson,
      )['availableSince'];

  test('a sync takes the titles the server holds newer, and sends those this '
      'device does', () async {
    server.titles.addAll({
      1: (fetchedAt: 2000, details: _details(1, 'Server')),
      2: (fetchedAt: 1000, details: _details(2, 'Server')),
      3: (fetchedAt: 1000, details: _details(3, 'Same')),
      4: (fetchedAt: null, details: _details(4, 'New here')),
    });
    await addShow(1, details: _details(1, 'Device'), fetchedAt: 1000);
    await addShow(2, details: _details(2, 'Device'), fetchedAt: 2000);
    await addShow(3, details: _details(3, 'Same'), fetchedAt: 1000);

    await sync();

    expect(await held(1), ('Server', 2000));
    expect(await held(2), ('Device', 2000));
    expect(await held(4), ('New here', null));
    expect(server.titles[2]!.details!['title'], 'Device');
    expect(
      [
        for (final (sent, wanted) in server.exchanges)
          (sent.join(), wanted.join()),
      ],
      [('2', ''), ('', '14')],
    );

    server.exchanges.clear();
    await sync();
    expect(server.exchanges, isEmpty, reason: 'both hold the same now');
  });

  test('titles go in batches', () async {
    const count = TitleSync.batchSize + 1;
    for (var id = 1; id <= count; id++) {
      server.titles[id] = (fetchedAt: 2000, details: _details(id, 'Film'));
    }
    await sync();
    expect(
      [for (final (_, wanted) in server.exchanges) wanted.length],
      [TitleSync.batchSize, 1],
    );
    expect(await held(count), ('Film', 2000));
  });

  test('a title the server dated differently is dated the same '
      'here', () async {
    server
      ..now = 5000
      ..titles[1] = (fetchedAt: 1000, details: _details(1, 'Server'));
    await addShow(1, details: _details(1, 'Device'), fetchedAt: 9000);
    await sync();
    expect(await held(1), ('Device', 5000));
  });

  test('a movie this device found available is marked as the server marks it '
      'once it has the details', () async {
    server.titles[1] = (fetchedAt: 1000, details: _details(1, 'Server'));
    await addShow(
      1,
      details: _details(1, 'Device', provider: 'Netflix'),
      fetchedAt: 2000,
      availableSince: 2000,
    );
    await sync();
    expect(await availableSince(1), 7777);
  });

  test('a movie this device found available stays new while the server keeps '
      'another copy, and not once the two hold the same', () async {
    // A server that asks TMDB itself takes no other region's copy.
    server
      ..asksTmdb = true
      ..titles[1] = (fetchedAt: 1000, details: _details(1, 'Server'));
    device = const TitleHolder(watchRegion: 'CA', asksTmdb: true);
    await addShow(
      1,
      details: {..._details(1, 'Device'), 'watch_region': 'CA'},
      fetchedAt: 2000,
      availableSince: 2000,
    );
    await sync();
    expect(await held(1), ('Device', 2000));
    expect(await availableSince(1), 2000);

    server.titles[1] = (fetchedAt: 2000, details: _details(1, 'Server'));
    await sync();
    expect(await availableSince(1), isNull);
  });

  test('joining brings the titles with the rows, or nothing', () async {
    server.titles[1] = (fetchedAt: 2000, details: _details(1, 'Server'));
    server.failTitles = true;
    await expectLater(
      orchestrator().joinProfile(_profileId),
      throwsA(isA<Exception>()),
    );
    expect(await database.getShows(profileId: _profileId), isEmpty);

    server.failTitles = false;
    await orchestrator().joinProfile(_profileId);
    expect(await held(1), ('Server', 2000));
  });

  test('reloading from the server after a reset takes its titles', () async {
    server.titles[1] = (fetchedAt: 2000, details: _details(1, 'Server'));
    await addShow(1, details: _details(1, 'Device'), fetchedAt: 1000);
    await orchestrator().reloadProfileFromServer();
    expect(await held(1), ('Server', 2000));
  });
}
