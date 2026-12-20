import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';
import 'package:mytv_flutter/src/shows/title_match.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_models.dart';

// server/tests/titleMatch.test.ts reads the same cases.
void main() {
  final fixture =
      jsonDecode(
            File('../../test/fixtures/title-match.json').readAsStringSync(),
          )
          as Map<String, dynamic>;

  for (final fixtureCase
      in (fixture['cases'] as List).cast<Map<String, dynamic>>()) {
    test('found on TMDB: ${fixtureCase['name']}', () {
      final details = fixtureCase['details'] as Map<String, dynamic>;
      final expected = fixtureCase['expected'] as Map<String, dynamic>;
      final payload = <String, Object?>{
        ...fixtureCase['show'] as Map<String, dynamic>,
        'mediaType': fixtureCase['mediaType'],
      };
      final updates = matchedShowUpdates(
        payload,
        TmdbShowBundle(
          tmdbId: details['id'] as int,
          rawDetails: details,
          posterUrl: null,
        ),
      );

      expect(updates['tmdbId'], details['id']);
      expect(updates['title'], expected['title']);
      expect(
        updates['lastAcknowledgedEpisode'],
        expected['lastAcknowledgedEpisode'],
      );
      if (fixtureCase['mediaType'] == 'movie') return;
      final matched = {...payload, ...updates};
      expect(isPositionListed(matched), expected['positionListed']);
      if (expected['positionListed'] == true) {
        expect(ShowPayloadHelper.nextEpisodeLabel(matched), expected['upNext']);
      }
    });
  }
}
