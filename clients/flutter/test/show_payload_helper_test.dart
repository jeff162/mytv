import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/shows/show_payload_helper.dart';

void main() {
  group('ShowPayloadHelper', () {
    test('next episode label points one episode past stored progress', () {
      final payload = {
        'currentSeason': 2,
        'currentEpisode': 4,
        'tmdbData': {
          'seasons': [
            {'season_number': 2, 'episode_count': 6},
          ],
        },
      };

      expect(ShowPayloadHelper.nextEpisodeLabel(payload), 'S2 E5');
    });

    test(
      'watched progress advances one episode without completing the show',
      () {
        final payload = {
          'currentSeason': 2,
          'currentEpisode': 4,
          'tmdbData': {
            'seasons': [
              {'season_number': 2, 'episode_count': 6},
            ],
          },
        };

        final updates = ShowPayloadHelper.watchedProgressUpdates(
          payload,
          watchedAt: '2026-07-07T12:00:00.000Z',
        );

        expect(updates['currentSeason'], 2);
        expect(updates['currentEpisode'], 5);
        expect(updates['status'], 'watching');
        expect(updates['isArchived'], false);
        expect(updates['lastWatchedAt'], '2026-07-07T12:00:00.000Z');
      },
    );

    test('watched progress moves to the next season when present', () {
      final payload = {
        'currentSeason': 2,
        'currentEpisode': 5,
        'tmdbData': {
          'seasons': [
            {'season_number': 2, 'episode_count': 6},
            {'season_number': 3, 'episode_count': 8},
          ],
        },
      };

      final updates = ShowPayloadHelper.watchedProgressUpdates(
        payload,
        watchedAt: '2026-07-07T12:00:00.000Z',
      );

      expect(updates['currentSeason'], 3);
      expect(updates['currentEpisode'], 0);
      expect(updates['status'], 'watching');
    });

    test('watched progress marks caught up at the end of known seasons', () {
      final payload = {
        'currentSeason': 2,
        'currentEpisode': 5,
        'tmdbData': {
          'seasons': [
            {'season_number': 2, 'episode_count': 6},
          ],
        },
      };

      final updates = ShowPayloadHelper.watchedProgressUpdates(
        payload,
        watchedAt: '2026-07-07T12:00:00.000Z',
      );

      expect(updates['currentSeason'], 2);
      expect(updates['currentEpisode'], 6);
      expect(updates['status'], 'caught-up');
    });
  });
}
