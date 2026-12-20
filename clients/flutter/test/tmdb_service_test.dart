import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/security/secure_settings_service.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_service.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // The server's cases are in server/tests/tmdb.test.ts.
  group('a show', () {
    late TmdbService service;
    late List<List<int>> asked;
    late List<int> seasonNumbers;
    int? latest;

    setUp(() async {
      final database = await initializeTestDatabase();
      asked = [];
      service = TmdbService(
        database: database,
        secureSettings: _KeyedSettings(database),
        httpClient: MockClient((request) async {
          expect(request.url.path, '/3/tv/7');
          final appended = request.url.queryParameters['append_to_response']!
              .split(',');
          if (appended.length > 20) return http.Response('{}', 400);
          final seasons = [
            for (final name in appended)
              if (name.startsWith('season/')) int.parse(name.split('/')[1]),
          ];
          asked.add(seasons);
          return http.Response(
            jsonEncode({
              'id': 7,
              'name': 'Example',
              'last_episode_to_air': {'season_number': latest},
              'seasons': [
                for (final number in seasonNumbers) {'season_number': number},
              ],
              if (appended.contains('watch/providers'))
                'watch/providers': {
                  'results': {
                    'US': {
                      'flatrate': [
                        {'provider_name': 'Netflix'},
                      ],
                    },
                  },
                },
              for (final season in seasons)
                if (seasonNumbers.contains(season))
                  'season/$season': {
                    'episodes': [
                      {
                        'id': 4567,
                        'episode_number': 1,
                        'name': 'One',
                        'air_date': '2024-01-01',
                        'crew': [1],
                      },
                    ],
                  },
            }),
            200,
          );
        }),
      );
    });

    List<Object?> datedSeasons(Map<String, Object?> details) => [
      for (final season in (details['seasons'] as List).cast<Map>())
        if (season['episodes'] != null) season['season_number'],
    ];

    test('with stored details takes one request, its seasons picked from '
        'them', () async {
      seasonNumbers = [0, 1, 2, 3, 4, 5];
      latest = 5;
      final bundle = await service.fetchShowBundle(
        7,
        currentSeasons: [1],
        stored: {
          'last_episode_to_air': {'season_number': 5},
          'seasons': [
            for (final number in seasonNumbers) {'season_number': number},
          ],
        },
      );
      expect(asked, [
        [1, 2, 5, 0, 6],
      ]);
      final details = bundle.rawDetails;
      expect(datedSeasons(details), [0, 1, 2, 5]);
      expect(((details['seasons'] as List)[1] as Map)['episodes'], [
        {
          'id': 4567,
          'episode_number': 1,
          'name': 'One',
          'air_date': '2024-01-01',
        },
      ]);
      expect(details['watch_providers'], {
        'flatrate': [
          {'provider_name': 'Netflix'},
        ],
      });
      expect(details['service'], 'Netflix');
      expect(details.keys.where((key) => key.contains('/')), isEmpty);
    });

    test('gets seasons the answer calls for in one more request', () async {
      seasonNumbers = [0, 1, 2, 3];
      latest = 3;
      final bundle = await service.fetchShowBundle(7);
      expect(asked, [
        <int>[],
        [3, 0],
      ]);
      expect(datedSeasons(bundle.rawDetails), [0, 3]);
    });

    test('has more seasons than TMDB takes in one request split', () async {
      seasonNumbers = [for (var number = 1; number <= 50; number++) number];
      latest = null;
      final bundle = await service.fetchShowBundle(
        7,
        currentSeasons: seasonNumbers,
      );
      expect(asked.map((seasons) => seasons.length), [19, 20, 11]);
      expect(datedSeasons(bundle.rawDetails), seasonNumbers);
    });
  });

  for (final fixtureCase in _cases('tmdb-search.json')) {
    test('tmdb search fixture: ${fixtureCase['id']}', () {
      final results = TmdbService.readSearchResults(
        fixtureCase['response'] as Map<String, dynamic>,
      );
      expect([
        for (final result in results)
          {
            'mediaType': result.mediaType.name,
            'tmdbId': result.tmdbId,
            'title': result.title,
            'year': result.year,
            'posterUrl': result.posterUrl,
          },
      ], fixtureCase['expected']);
    });
  }

  for (final fixtureCase in _cases('tmdb-movie-details.json')) {
    test('tmdb movie details fixture: ${fixtureCase['id']}', () {
      expect(
        TmdbService.movieDetailsAsStored(
          fixtureCase['response'] as Map<String, dynamic>,
          fixtureCase['region'] as String,
        ),
        fixtureCase['expected'],
      );
    });
  }
}

List<Map<String, dynamic>> _cases(String name) {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/$name');
    if (file.existsSync()) {
      final fixture =
          jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
      return (fixture['cases'] as List<dynamic>).cast<Map<String, dynamic>>();
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/$name');
    }
    directory = parent;
  }
}

class _KeyedSettings extends SecureSettingsService {
  _KeyedSettings(LocalDatabase database) : super(database: database);

  @override
  Future<String?> readTmdbApiKey() async => 'test-key';
}
