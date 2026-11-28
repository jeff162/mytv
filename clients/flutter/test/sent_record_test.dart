import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/recommendations/sent_record.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';

import 'support/test_database.dart';

void main() {
  final fixture = _loadFixture();
  for (final fixtureCase
      in (fixture['cases'] as List<dynamic>).cast<Map<String, dynamic>>()) {
    test('sent summary fixture: ${fixtureCase['id']}', () {
      final sent = [
        for (final row
            in (fixtureCase['sent'] as List<dynamic>)
                .cast<Map<String, dynamic>>())
          (
            friendProfileId: row['friendProfileId'] as String,
            mediaType: readMediaType(row['mediaType'])!,
            tmdbId: row['tmdbId'] as int?,
            title: row['title'] as String,
          ),
      ];
      final shows = [
        for (final show
            in (fixtureCase['shows'] as List<dynamic>)
                .cast<Map<String, dynamic>>())
          (
            title: show['title'] as String,
            mediaType: readMediaType(show['mediaType'])!,
            tmdbId: show['tmdbId'] as int?,
          ),
      ];
      final actual = {
        for (final friend in (fixtureCase['friends'] as List<dynamic>))
          friend as String: countSentToFriend(shows, sent, friend),
      };
      expect(actual, fixtureCase['expected']);
    });
  }

  group('SentRecordService', () {
    late LocalDatabase database;

    setUpAll(() async {
      database = await initializeTestDatabase();
    });

    test('stores a row per show per friend and queues each for sync', () async {
      final profileId = 'profile-${DateTime.now().microsecondsSinceEpoch}';
      final rows = await SentRecordService(database: database).recordSent(
        profileId: profileId,
        shows: [
          (title: 'Severance', mediaType: MediaType.tv, tmdbId: 95396),
          (title: 'Heat', mediaType: MediaType.movie, tmdbId: null),
        ],
        // A friend named twice is recorded once.
        friendProfileIds: ['alice', 'bob', 'alice'],
      );
      expect(rows, hasLength(4));

      final stored = await database.getSentRecommendations(
        profileId: profileId,
      );
      expect(
        stored.map(
          (row) => (row.friendProfileId, row.title, row.mediaType, row.tmdbId),
        ),
        unorderedEquals([
          ('alice', 'Severance', MediaType.tv, 95396),
          ('alice', 'Heat', MediaType.movie, null),
          ('bob', 'Severance', MediaType.tv, 95396),
          ('bob', 'Heat', MediaType.movie, null),
        ]),
      );

      final queued = await database.getQueuedOperations(profileId: profileId);
      expect(queued.map((item) => (item.entityType, item.action)).toSet(), {
        ('sent', 'create'),
      });
      expect(queued.map((item) => item.entityId).toSet(), {
        for (final row in rows) row.id,
      });
    });
  });
}

Map<String, dynamic> _loadFixture() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/sent-summary.json');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/sent-summary.json');
    }
    directory = parent;
  }
}
