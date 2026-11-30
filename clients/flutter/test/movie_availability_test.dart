import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/movie_availability.dart';

void main() {
  final fixture = _loadFixture();
  final today = fixture['today'] as String;

  for (final fixtureCase
      in (fixture['cases'] as List<dynamic>).cast<Map<String, dynamic>>()) {
    test('movie availability fixture: ${fixtureCase['id']}', () {
      final result = MovieAvailabilityRules.availability(
        _map(fixtureCase['tmdbData']),
        _sources(fixtureCase['sources']),
        today,
      );
      final expected = fixtureCase['expected'] as Map<String, dynamic>;
      expect(result.section.name, expected['section']);
      expect(result.line.toJson(), expected['line']);
    });
  }

  final since = fixture['availableSince'] as Map<String, dynamic>;
  for (final sinceCase
      in (since['cases'] as List<dynamic>).cast<Map<String, dynamic>>()) {
    test('movie availableSince fixture: ${sinceCase['id']}', () {
      expect(
        MovieAvailabilityRules.availableSinceAfterRefresh(
          previousTmdbData: _map(sinceCase['previous']),
          nextTmdbData: _map(sinceCase['next']),
          availableSince: sinceCase['availableSince'] as int?,
          sources: _sources(since['sources']),
          now: since['now'] as int,
          today: today,
        ),
        sinceCase['expected'],
      );
    });
  }

  final watchedOn = fixture['watchedOn'] as Map<String, dynamic>;
  for (final watchedOnCase
      in (watchedOn['cases'] as List<dynamic>).cast<Map<String, dynamic>>()) {
    test('watched on fixture: ${watchedOnCase['id']}', () {
      final result = MovieAvailabilityRules.watchedOnSuggestions(
        _map(watchedOnCase['tmdbData']),
        _sources(watchedOnCase['sources']),
      );
      final expected = watchedOnCase['expected'] as Map<String, dynamic>;
      expect(result.matches, expected['matches']);
      expect(result.prefill, expected['prefill']);
    });
  }

  test('movie sections fixture: membership and order', () {
    final sections = fixture['sections'] as Map<String, dynamic>;
    final shows = (sections['shows'] as List<dynamic>)
        .cast<Map<String, dynamic>>()
        .map(
          (show) => LocalShow(
            id: show['id'] as String,
            profileId: 'profile-1',
            title: show['title'] as String,
            status: 'watching',
            isArchived: show['isArchived'] == true,
            updatedAt: 1577836800000,
            rawJson: jsonEncode({
              'mediaType': show['mediaType'],
              'createdAt': show['createdAt'],
              'tmdbData': show['tmdbData'],
            }),
          ),
        );
    final result = MovieAvailabilityRules.sections(
      shows,
      _sources(sections['sources']),
      today,
    );
    List<String> ids(List<MovieListing> listings) =>
        listings.map((listing) => listing.movie.id).toList();
    final expected = sections['expected'] as Map<String, dynamic>;
    expect(ids(result.available), expected['available']);
    expect(ids(result.elsewhere), expected['elsewhere']);
    expect(ids(result.coming), expected['coming']);
  });
}

Map<String, Object?>? _map(Object? value) =>
    value is Map ? value.cast<String, Object?>() : null;

List<LocalSource> _sources(Object? value) => (value as List<dynamic>)
    .cast<Map<String, dynamic>>()
    .map(
      (source) => LocalSource(
        id: source['id'] as String,
        profileId: 'profile-1',
        name: source['name'] as String,
        type: (source['type'] as String?) ?? 'streaming',
        isActive: source['isActive'] != false,
        updatedAt: 1577836800000,
        networkName: source['networkName'] as String?,
        aliasForSourceId: source['aliasForSourceId'] as String?,
        providedBySourceId: source['providedBySourceId'] as String?,
        suspendedAt: source['suspendedAt'] as int?,
      ),
    )
    .toList();

Map<String, dynamic> _loadFixture() {
  var directory = Directory.current;
  while (true) {
    final file = File(
      '${directory.path}/test/fixtures/movie-availability.json',
    );
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/movie-availability.json');
    }
    directory = parent;
  }
}
