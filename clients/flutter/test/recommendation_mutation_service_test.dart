import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/recommendation_mutation_service.dart';
import 'package:mytv_flutter/src/recommendations/recommender_rows.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_models.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase database;

  setUpAll(() async {
    database = await initializeTestDatabase();
  });

  // Every test uses the same title, whose details all profiles share.
  setUp(() => database.resetAllData());

  Future<(RecommendationMutationService, LocalRecommendation)> seed({
    String? notes = 'Watch it with subtitles',
    Map<String, Object?>? tmdbData,
    MediaType mediaType = MediaType.tv,
  }) async {
    final profileId = 'profile-${DateTime.now().microsecondsSinceEpoch}';
    final recommendation = LocalRecommendation(
      id: 'rec-$profileId',
      profileId: profileId,
      title: 'The White Lotus',
      updatedAt: 1782864000000,
      service: 'HBO Max',
      notes: notes,
      rawJson: jsonEncode({
        'mediaType': mediaType.name,
        'tmdbId': 111803,
        'posterUrl': 'https://image.tmdb.org/t/p/w500/rec-poster.jpg',
        'tmdbData': ?tmdbData,
      }),
    );
    await database.upsertRecommendation(recommendation);
    return (
      RecommendationMutationService(
        database: database,
        profileIdProvider: () async => profileId,
      ),
      recommendation,
    );
  }

  Map<String, Object?> payloadOf(LocalShow show) =>
      ShowPayloadHelper.decodeObjectMap(show.rawJson);

  // Cases come from the server's POST /api/recommendations/:id/accept.
  test(
    'accept creates a Want to Watch show from the recommendation and its TMDB '
    'details, then deletes the recommendation',
    () async {
      final (service, recommendation) = await seed();
      final bundle = TmdbShowBundle(
        tmdbId: 111803,
        rawDetails: const {
          'name': 'The White Lotus (TMDB name)',
          'number_of_seasons': 3,
          'number_of_episodes': 22,
          'next_episode_to_air': {'air_date': '2027-02-15'},
          'last_episode_to_air': {'air_date': '2025-04-06'},
        },
        posterUrl: 'https://image.tmdb.org/t/p/w500/tmdb-poster.jpg',
      );

      final show = (await service.acceptRecommendation(
        recommendation,
        service: 'Max',
        tmdbBundle: bundle,
      ))!.show;

      final stored = (await database.getShows(
        profileId: recommendation.profileId,
      )).single;
      final payload = payloadOf(stored);
      expect(stored.id, show.id);
      // TMDB's name and poster are the title's, for every row that uses it.
      expect(stored.title, 'The White Lotus (TMDB name)');
      // The source picked for this profile, not where the recommender
      // watches it.
      expect(stored.service, 'Max');
      expect(stored.status, 'want-to-watch');
      expect(stored.isArchived, isFalse);
      expect(payload['currentSeason'], 1);
      expect(payload['currentEpisode'], 0);
      expect(payload['tmdbId'], 111803);
      expect(
        payload['posterUrl'],
        'https://image.tmdb.org/t/p/w500/tmdb-poster.jpg',
      );
      expect(payload['totalSeasons'], 3);
      expect(payload['totalEpisodes'], 22);
      expect(payload['nextEpisodeReleaseDate'], '2027-02-15');
      expect(payload['lastAiredDate'], '2025-04-06');
      expect(payload['tmdbData'], isNotNull);
      // The notes as they are; who recommended it is in its rows.
      expect(payload['comments'], 'Watch it with subtitles');

      expect(
        await database.getRecommendations(profileId: recommendation.profileId),
        isEmpty,
      );
      final queued = await database.getQueuedOperations(
        profileId: recommendation.profileId,
      );
      expect(
        queued.map((op) => (op.entityType, op.action, op.entityId)),
        containsAll([
          ('show', 'create', show.id),
          ('recommendation', 'delete', recommendation.id),
        ]),
      );
    },
  );

  test('accept carries the recommendation\'s recommenders to the show, '
      'queued between the show and the delete', () async {
    final (service, recommendation) = await seed();
    final profileId = recommendation.profileId;
    await database.upsertContact(
      LocalContact(
        id: 'sally-$profileId',
        profileId: profileId,
        name: 'Sally',
        updatedAt: 1,
      ),
    );
    for (final (contactId, name) in [
      ('sally-$profileId', 'Sally'),
      (null, 'Uncle Bob'),
    ]) {
      await RecommenderRows(database: database).add(
        profileId: profileId,
        parentKind: 'recommendation',
        parentId: recommendation.id,
        contactId: contactId,
        name: name,
      );
    }

    final show = (await service.acceptRecommendation(
      recommendation,
      service: null,
    ))!.show;

    // The recommendation's own went with it.
    final rows = await database.getRecommenders(profileId: profileId);
    expect(rows.map((row) => (row.parentKind, row.parentId, row.contactId)), [
      ('show', show.id, 'sally-$profileId'),
      ('show', show.id, null),
    ]);
    final queued = await database.getQueuedOperations(profileId: profileId);
    expect(
      queued
          .where(
            (op) =>
                op.entityType != 'recommender' ||
                op.entityId!.startsWith('show:'),
          )
          .map((op) => (op.entityType, op.action)),
      [
        ('show', 'create'),
        ('recommender', 'create'),
        ('recommender', 'create'),
        ('recommendation', 'delete'),
      ],
    );
  });

  test('accept without TMDB details keeps the TMDB id for a later refresh, '
      'and leaves comments empty with no notes', () async {
    final (service, recommendation) = await seed(notes: null);

    final show = (await service.acceptRecommendation(
      recommendation,
      service: null,
    ))!.show;

    final payload = payloadOf(show);
    expect(payload['tmdbId'], 111803);
    expect(payload['tmdbData'], isNull);
    expect(payload.containsKey('comments'), isFalse);
  });

  test('accept gives a movie no service, and a show with none picked none, '
      'whatever the recommendation names', () async {
    final (movies, movie) = await seed(mediaType: MediaType.movie);
    expect(
      (await movies.acceptRecommendation(movie, service: 'Max'))!.show.service,
      isNull,
    );
    final (shows, show) = await seed();
    expect(
      (await shows.acceptRecommendation(show, service: ' '))!.show.service,
      isNull,
    );
  });

  test('accept offline starts the show from the stored TMDB details', () async {
    final (service, recommendation) = await seed(
      tmdbData: {
        'number_of_seasons': 3,
        'number_of_episodes': 22,
        'last_episode_to_air': {'air_date': '2025-04-06'},
      },
    );

    final payload = payloadOf(
      (await service.acceptRecommendation(recommendation, service: null))!.show,
    );
    expect(payload['tmdbId'], 111803);
    expect(payload['totalSeasons'], 3);
    expect(payload['lastAiredDate'], '2025-04-06');
    expect(
      payload['posterUrl'],
      'https://image.tmdb.org/t/p/w500/rec-poster.jpg',
    );
  });

  test('accept takes notes pulled since the list drew it', () async {
    final (service, drawn) = await seed();
    await database.upsertRecommendation(
      LocalRecommendation(
        id: drawn.id,
        profileId: drawn.profileId,
        title: drawn.title,
        updatedAt: drawn.updatedAt + 1000,
        service: drawn.service,
        notes: 'Skip the first episode',
        rawJson: drawn.rawJson,
      ),
    );

    final result = await service.acceptRecommendation(drawn, service: null);

    expect(payloadOf(result!.show)['comments'], 'Skip the first episode');
    // Undo puts back the recommendation as accepted.
    expect(result.accepted.notes, 'Skip the first episode');
  });

  test('accept of a recommendation gone since the list drew it does '
      'nothing', () async {
    final (service, drawn) = await seed();
    await database.deleteEntity(table: 'recommendations', id: drawn.id);

    expect(await service.acceptRecommendation(drawn, service: null), isNull);
    expect(await database.getShows(profileId: drawn.profileId), isEmpty);
    expect(
      await database.getQueuedOperations(profileId: drawn.profileId),
      isEmpty,
    );
  });

  test('stored TMDB details are cache data: filling them leaves '
      'updatedAt and the sync queue alone', () async {
    final (service, recommendation) = await seed();
    Future<Map<String, Object?>> fetch(MediaType mediaType, int tmdbId) async {
      expect((mediaType, tmdbId), (MediaType.tv, 111803));
      return {'number_of_seasons': 3, 'vote_average': 7.6};
    }

    expect(await service.fillTmdbDetails(recommendation, fetch), isTrue);
    Future<LocalRecommendation> stored() async =>
        (await database.getRecommendations(
          profileId: recommendation.profileId,
        )).single;
    expect((await stored()).tmdbData, {
      'number_of_seasons': 3,
      'vote_average': 7.6,
    });
    expect((await stored()).updatedAt, recommendation.updatedAt);

    expect(
      await database.getQueuedOperations(profileId: recommendation.profileId),
      isEmpty,
    );
  });

  test('a movie recommendation asks for its movie details', () async {
    final (service, recommendation) = await seed(mediaType: MediaType.movie);
    final asked = <(MediaType, int)>[];
    expect(
      await service.fillTmdbDetails(recommendation, (mediaType, tmdbId) async {
        asked.add((mediaType, tmdbId));
        return {'release_date': '2023-07-21'};
      }),
      isTrue,
    );
    expect(asked, [(MediaType.movie, 111803)]);
  });

  test('restore after accept puts the recommendation back under a new id '
      'with its TMDB id, poster and details', () async {
    final (service, recommendation) = await seed(
      tmdbData: {'number_of_seasons': 3},
    );
    await service.acceptRecommendation(recommendation, service: null);

    await service.restoreRecommendation(
      recommendation,
      recommenders: [(contactId: null, name: 'Sally')],
    );

    final restored = (await database.getRecommendations(
      profileId: recommendation.profileId,
    )).single;
    expect(restored.id, isNot(recommendation.id));
    expect(restored.title, recommendation.title);
    // Undo puts back who recommended it.
    expect(
      (await database.getRecommenders(
        profileId: recommendation.profileId,
        parentKind: 'recommendation',
        parentId: restored.id,
      )).map((row) => row.name),
      ['Sally'],
    );
    expect(restored.service, recommendation.service);
    expect(restored.notes, recommendation.notes);
    final raw = ShowPayloadHelper.decodeObjectMap(restored.rawJson);
    expect(raw['tmdbId'], 111803);
    expect(raw['posterUrl'], 'https://image.tmdb.org/t/p/w500/rec-poster.jpg');
    expect(restored.tmdbData, {'number_of_seasons': 3});

    final queued = await database.getQueuedOperations(
      profileId: recommendation.profileId,
    );
    final create = queued.lastWhere(
      (op) => op.entityType == 'recommendation' && op.action == 'create',
    );
    expect(create.entityId, restored.id);
    expect(jsonDecode(create.payloadJson!), containsPair('tmdbId', 111803));
  });

  test(
    'a match gives it the TMDB title, and its undo takes that back',
    () async {
      const profileId = 'profile-match';
      const typed = LocalRecommendation(
        id: 'rec-match',
        profileId: profileId,
        title: 'white lotus',
        updatedAt: 1782864000000,
        service: 'Max',
        notes: 'Start here',
        rawJson: '{"mediaType":"tv"}',
      );
      await database.upsertRecommendation(typed);
      final service = RecommendationMutationService(
        database: database,
        profileIdProvider: () async => profileId,
      );

      Future<LocalRecommendation> stored() async => (await database
          .getRecommendation(profileId: profileId, id: typed.id))!;
      Future<Map<String, Object?>> lastSent() async {
        final queued = await database.getQueuedOperations(profileId: profileId);
        expect(queued.last.action, 'update');
        return ShowPayloadHelper.decodeObjectMap(queued.last.payloadJson)
          ..remove('updatedAt');
      }

      final undo = await service.matchTitle(
        typed,
        const TmdbShowBundle(
          tmdbId: 111803,
          rawDetails: {'id': 111803, 'name': 'The White Lotus'},
          posterUrl: 'https://image.tmdb.org/t/p/w500/lotus.jpg',
        ),
      );

      final matched = await stored();
      expect(matched.title, 'The White Lotus');
      expect(matched.notes, 'Start here');
      expect(matched.service, 'Max');
      expect(matched.tmdbData?['id'], 111803);
      expect(await lastSent(), {
        'id': typed.id,
        'profileId': profileId,
        'title': 'The White Lotus',
        'tmdbId': 111803,
      });

      await undo!();
      final undone = await stored();
      expect(undone.title, 'white lotus');
      expect(undone.notes, 'Start here');
      expect(undone.tmdbData, isNull);
      expect((await lastSent())['tmdbId'], isNull);

      await service.deleteRecommendation(undone);
      expect(
        await service.matchTitle(
          typed,
          const TmdbShowBundle(tmdbId: 1, rawDetails: {}, posterUrl: null),
        ),
        isNull,
      );
    },
  );
}
