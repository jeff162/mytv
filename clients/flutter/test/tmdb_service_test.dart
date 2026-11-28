import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_service.dart';

void main() {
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
