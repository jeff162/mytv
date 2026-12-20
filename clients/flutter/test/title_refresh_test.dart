import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/security/secure_settings_service.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';
import 'package:mytv_flutter/src/shows/title_refresh.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_service.dart';

import 'support/test_database.dart';

// The server's cases are in server/tests/titleRefresh.test.ts.
void main() {
  late LocalDatabase database;
  late TitleRefresh refresh;
  late Duration elapsed;

  // The TMDB paths asked for, the seasons appended to them, and what TMDB
  // answers to each path.
  late List<String> asked;
  late Set<int> askedSeasons;
  late Map<String, String> refusalHeaders;
  late int Function(String path) answer;
  late Future<void> Function(String path) beforeAnswer;
  Map<String, Object?> providers = const {};
  int? latestSeason;

  setUpAll(() async => database = await initializeTestDatabase());
  setUp(() async {
    await database.resetAllData();
    asked = [];
    askedSeasons = {};
    refusalHeaders = const {};
    answer = (_) => 200;
    beforeAnswer = (_) async {};
    providers = const {};
    latestSeason = null;
    elapsed = Duration.zero;
    refresh = TitleRefresh(
      database: database,
      elapsed: () => elapsed,
      tmdbService: TmdbService(
        database: database,
        secureSettings: _KeyedSettings(database),
        httpClient: MockClient((request) async {
          final path = request.url.path.replaceFirst('/3/', '/');
          asked.add(path);
          await beforeAnswer(path);
          final status = answer(path);
          if (status == 0) throw http.ClientException('Connection refused');
          if (status != 200) {
            return http.Response('{}', status, headers: refusalHeaders);
          }
          final seasons = RegExp(r'season/(\d+)')
              .allMatches(
                request.url.queryParameters['append_to_response'] ?? '',
              )
              .map((match) => int.parse(match[1]!))
              .toList();
          askedSeasons.addAll(seasons);
          final id = int.parse(path.split('/')[2]);
          return http.Response(
            jsonEncode({
              'id': id,
              'name': 'Title $id',
              'title': 'Title $id',
              for (final season in seasons)
                'season/$season': {
                  'episodes': [
                    {'episode_number': 1},
                  ],
                },
              'last_episode_to_air': {'season_number': latestSeason},
              if (path.startsWith('/tv/'))
                'seasons': [
                  for (var number = 1; number <= 6; number++)
                    {'season_number': number},
                ],
              'watch/providers': {
                'results': {'US': providers},
              },
            }),
            200,
          );
        }),
      ),
    );
  });

  List<String> asks() {
    final paths = [...asked]..sort();
    asked.clear();
    return paths;
  }

  Future<void> age(int tmdbId, Duration age) => database.updateTitle(
    MediaType.movie,
    tmdbId,
    {'fetchedAt': DateTime.now().subtract(age).millisecondsSinceEpoch},
  );

  Future<void> addTitle(
    int tmdbId, {
    String profileId = 'a',
    MediaType mediaType = MediaType.movie,
    int season = 1,
    Map<String, Object?>? tmdbData,
    Duration? fetched,
  }) async {
    await database.upsertShow(
      LocalShow(
        id: '$profileId$tmdbId',
        profileId: profileId,
        title: 'Typed $tmdbId',
        status: 'watching',
        updatedAt: 1000,
        rawJson: jsonEncode({
          'id': '$profileId$tmdbId',
          'mediaType': mediaType.name,
          'tmdbId': tmdbId,
          'currentSeason': season,
          'tmdbData':
              tmdbData ??
              (fetched == null
                  ? null
                  : {
                      'id': tmdbId,
                      'title': 'Stored $tmdbId',
                      'watch_region': 'US',
                    }),
        }),
      ),
    );
    if (fetched != null) await age(tmdbId, fetched);
  }

  Future<Map<String, Object?>> payload(int tmdbId, [String id = 'a']) async =>
      ShowPayloadHelper.decodeObjectMap(
        (await database.getShow(profileId: id, id: '$id$tmdbId'))!.rawJson,
      );

  test('opening the app fetches what is out of date, and Refresh all but what '
      'was just fetched', () async {
    await addTitle(1, fetched: const Duration(hours: 21));
    await addTitle(2, fetched: const Duration(hours: 19));
    await addTitle(3, fetched: const Duration(minutes: 1));
    await addTitle(4);
    await addTitle(5, profileId: 'b');

    expect(await refresh.isDue('a'), isTrue);
    expect(await refresh.refresh('a'), 2);
    expect(asks(), ['/movie/1', '/movie/4']);
    expect((await payload(1))['title'], 'Title 1');

    expect(await refresh.isDue('a'), isFalse);
    expect(await refresh.refresh('a', all: true), 1);
    expect(asks(), ['/movie/2']);
  });

  test('a show gets the episodes of the season each profile is on, and is '
      'fetched again when one moves past them', () async {
    await addTitle(1, mediaType: MediaType.tv);
    await addTitle(1, mediaType: MediaType.tv, season: 4, profileId: 'b');
    await refresh.refresh('a');
    expect(asks(), ['/tv/1']);
    expect(askedSeasons, containsAll([1, 2, 4, 5]));

    await database.updateTitle(MediaType.tv, 1, {
      'fetchedAt': DateTime.now()
          .subtract(const Duration(hours: 1))
          .millisecondsSinceEpoch,
    });
    expect(await refresh.isDue('a'), isFalse);
    await addTitle(1, mediaType: MediaType.tv, season: 2);
    expect(await refresh.isDue('a'), isTrue);
    expect(await refresh.refresh('a'), 1);
    expect(await refresh.isDue('a'), isFalse);
  });

  test('refreshes at the same time fetch a title once', () async {
    await addTitle(1);
    await addTitle(1, profileId: 'b');
    expect(await Future.wait([refresh.refresh('a'), refresh.refresh('b')]), [
      1,
      0,
    ]);
    expect(asks(), ['/movie/1']);
  });

  test('a show deleted while TMDB answers stays deleted', () async {
    await addTitle(1);
    await addTitle(2);
    beforeAnswer = (_) async {
      await database.deleteEntity(table: 'shows', id: 'a1');
      await database.deleteEntity(table: 'shows', id: 'a2');
    };
    expect(await refresh.refresh('a'), 0);
    expect(asked, hasLength(1));
    expect(await database.getShows(profileId: 'a'), isEmpty);
  });

  test('an edit made while TMDB answers is kept', () async {
    await addTitle(1, season: 1);
    beforeAnswer = (_) => addTitle(1, season: 3);
    expect(await refresh.refresh('a'), 1);
    expect((await payload(1))['currentSeason'], 3);
    expect((await payload(1))['title'], 'Title 1');
  });

  test('a movie that has just become available on a source is marked '
      'new', () async {
    await database.upsertSource(
      const LocalSource(
        id: 'netflix',
        profileId: 'a',
        name: 'Netflix',
        type: 'streaming',
        isActive: true,
        updatedAt: 1000,
      ),
    );
    const onNetflix = {
      'flatrate': [
        {'provider_name': 'Netflix'},
      ],
    };
    await addTitle(
      1,
      tmdbData: {'id': 1, 'watch_providers': <String, Object?>{}},
    );
    await addTitle(2, tmdbData: {'id': 2, 'watch_providers': onNetflix});
    providers = onNetflix;

    final before = DateTime.now().millisecondsSinceEpoch;
    await refresh.refresh('a');
    expect(
      (await payload(1))['availableSince'],
      isA<int>().having((at) => at, 'at', greaterThanOrEqualTo(before)),
    );
    expect((await payload(2))['availableSince'], isNull);
  });

  test('a title TMDB no longer knows is skipped and the rest '
      'refresh', () async {
    await addTitle(1);
    await addTitle(2);
    answer = (path) => path == '/movie/1' ? 404 : 200;
    expect(await refresh.refresh('a'), 1);
    expect((await payload(1))['tmdbData'], isNull);
  });

  for (final status in [0, 401, 429, 500]) {
    test('${status == 0 ? 'No connection' : 'A $status'} stops the refresh, '
        'and the next waits', () async {
      await addTitle(1);
      await addTitle(2);
      answer = (_) => status;
      await expectLater(refresh.refresh('a'), throwsA(isA<Exception>()));
      expect(asks(), hasLength(1));

      expect(await refresh.isDue('a'), isFalse);
      elapsed += TitleRefresh.retryAfterFailure;
      expect(await refresh.isDue('a'), isTrue);
    });
  }

  test('seasons TMDB is too busy for leave the title as it was, due '
      'again', () async {
    // The answer says a season is airing that nothing stored told of, and the
    // request for it is refused.
    latestSeason = 6;
    await addTitle(1, mediaType: MediaType.tv);
    answer = (_) => asked.length > 1 ? 429 : 200;
    await expectLater(
      refresh.refresh('a'),
      throwsA(isA<TmdbServiceException>()),
    );
    expect((await payload(1))['tmdbData'], isNull);

    // Settings' Refresh does not wait, and its success ends the wait.
    answer = (_) => 200;
    expect(await refresh.refresh('a', all: true), 1);
    await addTitle(2);
    expect(await refresh.isDue('a'), isTrue);
  });

  test('a short rate limit is waited out once, and a long one stops the '
      'refresh for as long', () async {
    await addTitle(1);
    refusalHeaders = const {'retry-after': '0'};
    answer = (_) => asked.length == 1 ? 429 : 200;
    expect(await refresh.refresh('a'), 1);
    expect(asks(), ['/movie/1', '/movie/1']);

    await addTitle(2);
    answer = (_) => 429;
    await expectLater(refresh.refresh('a'), throwsA(isA<Exception>()));
    expect(asks(), ['/movie/2', '/movie/2']);

    const longWait = Duration(hours: 1);
    refusalHeaders = {'retry-after': '${longWait.inSeconds}'};
    await expectLater(refresh.refresh('a'), throwsA(isA<Exception>()));
    expect(asks(), ['/movie/2']);
    elapsed += TitleRefresh.retryAfterFailure;
    expect(await refresh.isDue('a'), isFalse);
    elapsed += longWait;
    expect(await refresh.isDue('a'), isTrue);
  });

  test('a title refreshed weekly waits for a week, as the profile that opens '
      'the app uses it', () async {
    await addTitle(1, fetched: const Duration(hours: 48));
    await addTitle(1, profileId: 'b', fetched: const Duration(hours: 48));
    final movie = (await database.getShow(profileId: 'a', id: 'a1'))!;
    await database.upsertShow(
      LocalShow(
        id: movie.id,
        profileId: movie.profileId,
        title: movie.title,
        status: 'completed',
        isArchived: true,
        updatedAt: 2000,
        rawJson: movie.rawJson,
      ),
    );
    expect(await refresh.isDue('a'), isFalse);
    expect(await refresh.refresh('a'), 0);
    // Another profile has not watched it.
    expect(await refresh.isDue('b'), isTrue);
    expect(await refresh.refresh('a', all: true), 1);
    await age(1, const Duration(days: 7));
    expect(await refresh.isDue('a'), isTrue);

    await addTitle(
      2,
      profileId: 'c',
      mediaType: MediaType.tv,
      tmdbData: {'id': 2, 'status': 'Ended', 'watch_region': 'US'},
    );
    await database.updateTitle(MediaType.tv, 2, {
      'fetchedAt': DateTime.now()
          .subtract(const Duration(hours: 48))
          .millisecondsSinceEpoch,
    });
    expect(await refresh.isDue('c'), isFalse);
  });
}

class _KeyedSettings extends SecureSettingsService {
  _KeyedSettings(LocalDatabase database) : super(database: database);

  @override
  Future<String?> readTmdbApiKey() async => 'test-key';
}
