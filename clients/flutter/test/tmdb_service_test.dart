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

  test("a show's bundle takes one request, plus each season once", () async {
    final database = await initializeTestDatabase();
    final requests = <String>[];
    final client = MockClient((request) async {
      requests.add(request.url.path);
      if (request.url.path.contains('/season/')) {
        return http.Response(
          jsonEncode({
            'episodes': [
              {'id': 4567, 'episode_number': 1},
            ],
          }),
          200,
        );
      }
      return http.Response(
        jsonEncode({
          'id': 7,
          'name': 'Example',
          'last_episode_to_air': {'season_number': 2},
          'seasons': [
            {'season_number': 1},
            {'season_number': 2},
          ],
          'watch/providers': {
            'results': {
              'US': {
                'flatrate': [
                  {'provider_name': 'Netflix'},
                ],
              },
            },
          },
        }),
        200,
      );
    });
    final service = TmdbService(
      httpClient: client,
      database: database,
      secureSettings: _KeyedSettings(database),
    );

    final bundle = await service.fetchShowBundle(7, currentSeasons: [1]);

    expect(requests..sort(), [
      '/3/tv/7',
      '/3/tv/7/season/1',
      '/3/tv/7/season/2',
    ]);
    // Kept for episode marks.
    final season = (bundle.rawDetails['seasons'] as List).first as Map;
    expect(((season['episodes'] as List).single as Map)['id'], 4567);
    expect(bundle.rawDetails['watch_providers'], {
      'flatrate': [
        {'provider_name': 'Netflix'},
      ],
    });
    expect(bundle.rawDetails['service'], 'Netflix');
    expect(bundle.rawDetails.containsKey('watch/providers'), isFalse);
  });

  test(
    "season 0's dates are fetched too, without taking a regular season's place",
    () async {
      final database = await initializeTestDatabase();
      final requests = <String>[];
      final client = MockClient((request) async {
        if (request.url.path.contains('/season/')) {
          requests.add(request.url.path);
          return http.Response(
            jsonEncode({
              'episodes': [
                {'id': 1, 'episode_number': 1, 'air_date': '2024-01-01'},
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'id': 7,
            'last_episode_to_air': {'season_number': 5},
            'next_episode_to_air': {'season_number': 6},
            'seasons': [
              for (var number = 0; number <= 6; number++)
                {'season_number': number},
            ],
          }),
          200,
        );
      });
      final service = TmdbService(
        httpClient: client,
        database: database,
        secureSettings: _KeyedSettings(database),
      );

      final bundle = await service.fetchShowBundle(7, currentSeasons: [1]);

      expect(requests..sort(), [
        for (final number in [0, 1, 2, 5, 6]) '/3/tv/7/season/$number',
      ]);
      final specials = (bundle.rawDetails['seasons'] as List).first as Map;
      expect(
        ((specials['episodes'] as List).single as Map)['air_date'],
        '2024-01-01',
      );
    },
  );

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
