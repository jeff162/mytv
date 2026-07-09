import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/show_mutation_service.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ShowMutationService', () {
    late LocalDatabase database;

    setUpAll(() async {
      database = LocalDatabase.instance;
      await database.initialize();
    });

    test('show progress updates include base progress version', () async {
      final suffix = DateTime.now().microsecondsSinceEpoch.toString();
      final profileId = 'profile-$suffix';
      final showId = 'show-$suffix';
      const updatedAt = '2026-06-21T12:00:00.000Z';

      await database.upsertShow(
        LocalShow(
          id: showId,
          profileId: profileId,
          title: 'Progress Show',
          status: 'watching',
          updatedAt: updatedAt,
          rawJson: jsonEncode({
            'id': showId,
            'profileId': profileId,
            'title': 'Progress Show',
            'currentSeason': 6,
            'currentEpisode': 1,
            'progressVersion': 4,
            'updatedAt': updatedAt,
          }),
        ),
      );

      final service = ShowMutationService(
        database: database,
        tmdbService: TmdbService(database: database),
        profileIdProvider: () async => profileId,
      );

      await service.updateShow(
        LocalShow(
          id: showId,
          profileId: profileId,
          title: 'Progress Show',
          status: 'watching',
          updatedAt: updatedAt,
          rawJson: jsonEncode({
            'id': showId,
            'profileId': profileId,
            'title': 'Progress Show',
            'currentSeason': 6,
            'currentEpisode': 1,
            'progressVersion': 4,
            'updatedAt': updatedAt,
          }),
        ),
        title: 'Progress Show',
        service: null,
        status: 'watching',
        isArchived: false,
        payloadUpdates: const {
          'currentSeason': 6,
          'currentEpisode': 2,
        },
      );

      final queued = await database.getQueuedOperations(
        profileId: profileId,
      );
      final payload =
          jsonDecode(queued.single.payloadJson!) as Map<String, dynamic>;

      expect(payload['currentSeason'], 6);
      expect(payload['currentEpisode'], 2);
      expect(payload['progressVersion'], 5);
      expect(payload['baseVersions'], {'progress': 4});
    });
  });
}
