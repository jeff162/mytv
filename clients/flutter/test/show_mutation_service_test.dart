import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/show_mutation_service.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_service.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ShowMutationService', () {
    late LocalDatabase database;

    setUpAll(() async {
      database = await initializeTestDatabase();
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
        payloadUpdates: const {'currentSeason': 6, 'currentEpisode': 2},
      );

      final queued = await database.getQueuedOperations(profileId: profileId);
      final payload =
          jsonDecode(queued.single.payloadJson!) as Map<String, dynamic>;

      expect(payload['currentSeason'], 6);
      expect(payload['currentEpisode'], 2);
      expect(payload['progressVersion'], 5);
      expect(payload['baseVersions'], {'progress': 4});
    });

    test(
      'restore-style updates clear archive state and resume watching',
      () async {
        final suffix = DateTime.now().microsecondsSinceEpoch.toString();
        final profileId = 'profile-$suffix';
        final showId = 'show-$suffix';
        const updatedAt = '2026-06-21T12:00:00.000Z';
        final show = LocalShow(
          id: showId,
          profileId: profileId,
          title: 'Archived Show',
          status: 'completed',
          isArchived: true,
          updatedAt: updatedAt,
          rawJson: jsonEncode({
            'id': showId,
            'profileId': profileId,
            'title': 'Archived Show',
            'status': 'completed',
            'isArchived': true,
            'currentSeason': 1,
            'currentEpisode': 8,
            'updatedAt': updatedAt,
          }),
        );

        await database.upsertShow(show);

        final service = ShowMutationService(
          database: database,
          tmdbService: TmdbService(database: database),
          profileIdProvider: () async => profileId,
        );

        await service.updateShow(
          show,
          title: show.title,
          service: show.service,
          status: 'watching',
          isArchived: false,
        );

        final rows = await database.getShows(profileId: profileId);
        final restored = rows.single;
        final restoredPayload =
            jsonDecode(restored.rawJson!) as Map<String, dynamic>;
        final queued = await database.getQueuedOperations(profileId: profileId);
        final queuedPayload =
            jsonDecode(queued.single.payloadJson!) as Map<String, dynamic>;

        expect(restored.status, 'watching');
        expect(restored.isArchived, isFalse);
        expect(restoredPayload['status'], 'watching');
        expect(restoredPayload['isArchived'], isFalse);
        expect(queuedPayload['status'], 'watching');
        expect(queuedPayload['isArchived'], isFalse);
      },
    );
  });
}
