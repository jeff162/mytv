import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/recommender_rows.dart';
import 'package:mytv_flutter/src/shows/episode_marks.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';
import 'package:mytv_flutter/src/sync/local_sync_service.dart';
import 'package:mytv_flutter/src/sync/profile_upload_queue.dart';
import 'package:mytv_flutter/src/sync/sync_client.dart';
import 'package:mytv_flutter/src/sync/sync_types.dart';

import 'support/test_database.dart';

const _profileId = 'profile';

void main() {
  late LocalDatabase database;

  setUpAll(() async => database = await initializeTestDatabase());
  setUp(() => database.resetAllData());

  LocalEpisodeMark mark(
    int episode, {
    EpisodeMarkState state = EpisodeMarkState.skipped,
    int updatedAt = 1000,
    int? tmdbEpisodeId,
    String showId = 's',
  }) => LocalEpisodeMark(
    profileId: _profileId,
    showId: showId,
    seasonNumber: 1,
    episodeNumber: episode,
    state: state,
    updatedAt: updatedAt,
    tmdbEpisodeId: tmdbEpisodeId,
  );
  final showRow = {
    'id': 's',
    'profileId': _profileId,
    'title': 'Andor',
    'status': 'watching',
    'currentSeason': 1,
    'currentEpisode': 1,
    'updatedAt': 1000,
  };
  Future<void> storeShow() => database.upsertShow(
    LocalShow(
      id: 's',
      profileId: _profileId,
      title: 'Andor',
      status: 'watching',
      updatedAt: 1000,
      rawJson: jsonEncode(showRow),
    ),
  );
  Future<Map<int, EpisodeMarkState>> stored() async => {
    for (final m in await database.getEpisodeMarks(profileId: _profileId))
      m.episodeNumber: m.state,
  };
  Future<List<LocalSyncQueueItem>> queue() =>
      database.getQueuedOperations(profileId: _profileId);

  final refused = <String>[];
  LocalSyncService service({
    List<LocalEpisodeMark> marks = const [],
    List<LocalEpisodeMark> pulled = const [],
    String? refuseWith,
  }) => LocalSyncService(
    database: database,
    cursor: 0,
    profileId: _profileId,
    onChangesRefused: refused.add,
    syncClient: SyncClient.forTesting(
      baseUrl: 'http://localhost:3000',
      deviceId: 'device',
      authTokenProvider: () async => null,
      accountIdProvider: () async => 'local',
      profileIdProvider: () async => _profileId,
      httpClient: MockClient((request) async {
        final body = switch (request.url.path) {
          '/api/sync/snapshot' => {
            'shows': [showRow],
            'episodeMarks': [for (final m in marks) m.toRow()],
            'cursor': 0,
            'generations': {'profile': 0, 'householdSources': 0},
          },
          '/api/sync/pull' => {
            'cursor': pulled.length,
            'latestSequence': pulled.length,
            'hasMore': false,
            'operations': [
              for (final (i, m) in pulled.indexed)
                {
                  'sequence': i + 1,
                  'operationId': 'pulled-$i',
                  'profileId': _profileId,
                  'deviceId': 'other',
                  'entityType': 'episode_mark',
                  'entityId': m.id,
                  'action': 'create',
                  'payload': m.toRow(),
                  'createdAt': 5000,
                  'receivedAt': 5000,
                },
            ],
          },
          '/api/sync/push' => {
            'success': true,
            'skipped': 1,
            'errors': [
              for (final op
                  in (jsonDecode(request.body) as Map)['operations'] as List)
                {
                  'operationId': (op as Map)['operationId'],
                  'error': refuseWith,
                },
            ],
          },
          _ => {'success': true},
        };
        return http.Response(jsonEncode({'success': true, ...body}), 200);
      }),
    ),
  );

  setUp(refused.clear);

  test('a show is read with its marks, which are not stored in it', () async {
    await storeShow();
    await database.storeEpisodeMark(mark(2));
    for (final show in [
      (await database.getShows(profileId: _profileId)).single,
      (await database.getShow(profileId: _profileId, id: 's'))!,
    ]) {
      final payload = ShowPayloadHelper.decodeObjectMap(show.rawJson);
      expect(ShowPayloadHelper.regularMarks(payload), [
        (season: 1, episode: 2, state: EpisodeMarkState.skipped),
      ]);
      expect(showCreatePayload(show).containsKey('marks'), isFalse);

      await database.upsertShow(show);
      final row = await database.getEntityRow(table: 'shows', id: 's');
      expect(jsonDecode(row!['rawJson'] as String), showRow);
    }
    expect(await stored(), {2: EpisodeMarkState.skipped});
  });

  test('a show\'s delete takes its marks', () async {
    await storeShow();
    await database.storeEpisodeMark(mark(2));
    await database.deleteEntity(table: 'shows', id: 's');
    expect(await stored(), isEmpty);
  });

  test('a mark made here is queued, and an older one is not stored', () async {
    final marks = EpisodeMarks(database: database);
    expect(await marks.store(mark(2, tmdbEpisodeId: 7)), isTrue);
    for (final at in [900, 1000]) {
      expect(
        await marks.store(
          mark(2, state: EpisodeMarkState.watched, updatedAt: at),
        ),
        isFalse,
      );
    }
    final item = (await queue()).single;
    expect(
      (item.entityType, item.entityId, item.action),
      ('episode_mark', 's:1:2', 'create'),
    );
    expect(jsonDecode(item.payloadJson!), mark(2, tmdbEpisodeId: 7).toRow());

    // A newer edit that does not know TMDB's id keeps it.
    await marks.store(mark(2, updatedAt: 1100));
    final kept = await database.getEpisodeMarks(profileId: _profileId);
    expect((kept.single.updatedAt, kept.single.tmdbEpisodeId), (1100, 7));
  });

  test('pulled marks: the newest edit wins, one with a change queued here '
      'waits, and one without its show is left out', () async {
    await storeShow();
    await database.storeEpisodeMark(mark(2, updatedAt: 3000));
    await database.storeEpisodeMark(mark(3, updatedAt: 1000));
    await EpisodeMarks(database: database).store(mark(4, updatedAt: 1000));

    LocalEpisodeMark watched(int episode, {String showId = 's'}) => mark(
      episode,
      state: EpisodeMarkState.watched,
      updatedAt: 2000,
      showId: showId,
    );
    await service(
      pulled: [
        for (final episode in [2, 3, 4, 5]) watched(episode),
        watched(6, showId: 'gone'),
      ],
    ).pullAndApply();

    expect(await stored(), {
      2: EpisodeMarkState.skipped,
      3: EpisodeMarkState.watched,
      4: EpisodeMarkState.skipped,
      5: EpisodeMarkState.watched,
    });
  });

  test('the authoritative snapshot replaces marks, except those with a change '
      'queued here', () async {
    await storeShow();
    await database.storeEpisodeMark(mark(2, updatedAt: 3000));
    await database.storeEpisodeMark(mark(3));
    final marks = EpisodeMarks(database: database);
    await marks.store(mark(4));
    await marks.store(mark(5));

    await service(
      marks: [
        for (final episode in [2, 4])
          mark(episode, state: EpisodeMarkState.watched, updatedAt: 2000),
      ],
    ).seedFromServerSnapshot(authoritative: true);

    expect(await stored(), {
      2: EpisodeMarkState.watched,
      4: EpisodeMarkState.skipped,
      5: EpisodeMarkState.skipped,
    });
  });

  test('marks sent in a show update stay while it is queued, and give way to '
      "the server's when it is refused", () async {
    await storeShow();
    // Moving back cleared the mark on episode 5 and skipped episode 6.
    final edits = [
      mark(5, state: EpisodeMarkState.cleared, updatedAt: 3000),
      mark(6, updatedAt: 3000),
    ];
    await database.storeLocalEdit(
      marks: edits,
      operations: [
        LocalSyncQueueItem(
          operationId: 'back',
          profileId: _profileId,
          entityType: 'show',
          entityId: 's',
          action: 'update',
          payloadJson: jsonEncode({
            'id': 's',
            'currentSeason': 1,
            'currentEpisode': 1,
            'baseVersions': {'progress': 1},
            'marks': [for (final m in edits) m.toRow()],
          }),
          createdAt: 3000,
        ),
      ],
    );
    final serverMarks = [
      mark(5, state: EpisodeMarkState.watched, updatedAt: 2000),
    ];
    final edited = {5: EpisodeMarkState.cleared, 6: EpisodeMarkState.skipped};

    await service(
      marks: serverMarks,
    ).seedFromServerSnapshot(authoritative: true);
    expect(await stored(), edited);

    await service(
      marks: serverMarks,
      refuseWith: 'stale show progress version',
    ).pushQueuedOperations();
    expect(await queue(), isEmpty);
    expect(await stored(), {5: EpisodeMarkState.watched});
  });

  test('the new episode count leaves out marked episodes', () {
    int? count(List<LocalEpisodeMark> marks) =>
        ShowPayloadHelper.newReleaseBadge({
          'currentSeason': 1,
          'currentEpisode': 1,
          'marks': [for (final m in marks) m.toRow()],
          'tmdbData': {
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 4,
                'air_date': '2020-01-01',
              },
            ],
          },
        })?.count;
    expect(count([]), 3);
    expect(count([mark(2)]), 2);
    expect(count([mark(1, state: EpisodeMarkState.watched)]), 3);
    expect(count([mark(4)]), isNull);
  });

  test('joining a profile stores its marks', () async {
    await service().storeJoinedSnapshot(
      ProfileSnapshot(
        shows: [showRow],
        sources: const [],
        recommendations: const [],
        contacts: const [],
        received: const [],
        episodeMarks: [mark(2).toRow()],
        cursor: 3,
        generations: const SyncGenerations(profile: 0, householdSources: 0),
      ),
      settings: const {},
    );
    expect(await stored(), {2: EpisodeMarkState.skipped});
  });

  test('a profile queued for upload again carries its marks and recommenders, '
      'after the rows they need', () async {
    await storeShow();
    await database.storeEpisodeMark(mark(2));
    await database.upsertRecommendation(
      const LocalRecommendation(
        id: 'r',
        profileId: _profileId,
        title: 'Shogun',
        updatedAt: 1000,
      ),
    );
    await database.upsertContact(
      const LocalContact(
        id: 'c',
        profileId: _profileId,
        name: 'Sid',
        updatedAt: 1000,
      ),
    );
    for (final (kind, id) in [('show', 's'), ('recommendation', 'r')]) {
      await database.insertRecommender(
        LocalRecommender(
          id: '$kind:$id:contact:c',
          profileId: _profileId,
          parentKind: kind,
          parentId: id,
          contactId: 'c',
          name: 'Sid',
          createdAt: 1000,
        ),
      );
    }
    await requeueProfileForUpload(database, _profileId);
    expect(
      [for (final item in await queue()) item.entityType],
      [
        'show',
        'episode_mark',
        'recommendation',
        'contact',
        'recommender',
        'recommender',
      ],
    );
  });

  test(
    'a mark or recommender refused because its show is gone is dropped without a message, '
    'and one that lost is reported',
    () async {
      await storeShow();
      final marks = EpisodeMarks(database: database);
      await marks.store(mark(2));
      await service(
        refuseWith: "stale episode mark after its show's delete",
      ).pushQueuedOperations();
      expect(await queue(), isEmpty);
      expect(refused, isEmpty);

      await RecommenderRows(database: database).add(
        profileId: _profileId,
        parentKind: 'show',
        parentId: 's',
        contactId: null,
        name: 'Pat',
      );
      await service(
        refuseWith: "stale recommender create after its parent's delete",
      ).pushQueuedOperations();
      expect(await queue(), isEmpty);
      expect(refused, isEmpty);

      await marks.store(mark(3));
      await service(refuseWith: 'stale episode mark').pushQueuedOperations();
      expect(await queue(), isEmpty);
      expect(refused.single, contains('Andor'));
    },
  );
}
