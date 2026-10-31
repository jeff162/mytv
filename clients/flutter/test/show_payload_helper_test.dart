import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/shows/show_payload_helper.dart';

void main() {
  group('ShowPayloadHelper', () {
    group('posterUrl', () {
      String? tmdbUrl(String? path) =>
          path == null ? null : 'https://image.tmdb.org/t/p/w500$path';

      test('unwraps a server image-proxy path to its TMDB address', () {
        final url = ShowPayloadHelper.posterUrl({
          'posterUrl':
              '/api/image-proxy?url=https%3A%2F%2Fimage.tmdb.org%2Ft%2Fp%2Fw500%2Fabc.jpg',
        }, tmdbUrl);
        expect(url, 'https://image.tmdb.org/t/p/w500/abc.jpg');
      });

      test('falls back to the TMDB poster path for other hostless paths', () {
        final url = ShowPayloadHelper.posterUrl({
          'posterUrl': '/images/abc.jpg',
          'tmdbData': {'poster_path': '/fallback.jpg'},
        }, tmdbUrl);
        expect(url, 'https://image.tmdb.org/t/p/w500/fallback.jpg');
      });

      test('rewrites TMDB addresses to the requested card size', () {
        expect(
          ShowPayloadHelper.posterUrl(
            {
              'posterUrl':
                  '/api/image-proxy?url=https%3A%2F%2Fimage.tmdb.org%2Ft%2Fp%2Fw500%2Fabc.jpg',
            },
            tmdbUrl,
            tmdbSize: 'w342',
          ),
          'https://image.tmdb.org/t/p/w342/abc.jpg',
        );
        expect(
          ShowPayloadHelper.posterUrl(
            {
              'tmdbData': {'poster_path': '/fallback.jpg'},
            },
            tmdbUrl,
            tmdbSize: 'w342',
          ),
          'https://image.tmdb.org/t/p/w342/fallback.jpg',
        );
        expect(
          ShowPayloadHelper.posterUrl(
            {'posterUrl': 'https://example.com/poster.jpg'},
            tmdbUrl,
            tmdbSize: 'w342',
          ),
          'https://example.com/poster.jpg',
        );
      });

      test('uses a full address as-is', () {
        final url = ShowPayloadHelper.posterUrl({
          'posterUrl': 'https://image.tmdb.org/t/p/w500/direct.jpg',
          'tmdbData': {'poster_path': '/fallback.jpg'},
        }, tmdbUrl);
        expect(url, 'https://image.tmdb.org/t/p/w500/direct.jpg');
      });
    });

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

    test('next episode label uses custom season names like the web app', () {
      final payload = {
        'currentSeason': 13,
        'currentEpisode': 2,
        'tmdbData': {
          'seasons': [
            {'season_number': 13, 'episode_count': 6, 'name': 'Flux'},
          ],
        },
      };

      expect(ShowPayloadHelper.nextEpisodeLabel(payload), 'Flux E3');
    });

    test('watch progress ignores stale cached remaining episode counts', () {
      final payload = {
        'currentSeason': 1,
        'currentEpisode': 1,
        'episodesRemaining': 99,
        'tmdbData': {
          'seasons': [
            {'season_number': 1, 'episode_count': 2, 'air_date': '2026-07-01'},
          ],
        },
      };

      final tmdbData = ShowPayloadHelper.extractTmdbData(payload);

      expect(ShowPayloadHelper.estimateEpisodesRemaining(tmdbData, 1, 1), 1);
      expect(ShowPayloadHelper.hasNewContent(payload), isTrue);
    });

    test(
      'new content is suppressed when latest aired episode is acknowledged',
      () {
        final payload = {
          'currentSeason': 1,
          'currentEpisode': 0,
          'lastAcknowledgedEpisode': 'S1E8',
          'tmdbData': {
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 8,
                'air_date': '2026-07-01',
              },
            ],
          },
        };

        expect(ShowPayloadHelper.hasNewContent(payload), isFalse);
      },
    );

    test(
      'new content is suppressed when more than one episode is unwatched',
      () {
        final payload = {
          'currentSeason': 1,
          'currentEpisode': 0,
          'tmdbData': {
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 8,
                'air_date': '2026-07-01',
              },
            ],
          },
        };

        expect(ShowPayloadHelper.hasNewContent(payload), isFalse);
      },
    );

    test('new content is suppressed for shows archived early', () {
      final payload = {
        'currentSeason': 1,
        'currentEpisode': 1,
        'status': 'archived',
        'isArchived': true,
        'tmdbData': {
          'seasons': [
            {'season_number': 1, 'episode_count': 2, 'air_date': '2026-07-01'},
          ],
        },
      };

      expect(ShowPayloadHelper.hasNewContent(payload), isFalse);
    });

    test('available content follows web no-tmdb behavior', () {
      final payload = {'currentSeason': 1, 'currentEpisode': 0};

      expect(ShowPayloadHelper.hasAvailableContent(payload), isFalse);
      expect(ShowPayloadHelper.isCaughtUp(payload), isTrue);
    });

    test('available content remains when one aired episode is unwatched', () {
      final payload = {
        'currentSeason': 1,
        'currentEpisode': 1,
        'tmdbData': {
          'seasons': [
            {'season_number': 1, 'episode_count': 2, 'air_date': '2026-07-01'},
          ],
        },
      };

      expect(ShowPayloadHelper.hasAvailableContent(payload), isTrue);
      expect(ShowPayloadHelper.isCaughtUp(payload), isFalse);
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

    test('watched progress stays on the episode just watched', () {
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

      expect(updates['currentSeason'], 2);
      expect(updates['currentEpisode'], 6);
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

    test('fully watched excludes returning shows', () {
      final returningPayload = {
        'currentSeason': 3,
        'currentEpisode': 8,
        'tmdbData': {
          'status': 'Returning Series',
          'seasons': [
            {'season_number': 3, 'episode_count': 8},
          ],
        },
      };
      final endedPayload = {
        'currentSeason': 3,
        'currentEpisode': 8,
        'tmdbData': {
          'status': 'Ended',
          'seasons': [
            {'season_number': 3, 'episode_count': 8},
          ],
        },
      };

      expect(ShowPayloadHelper.isFullyWatched(returningPayload), isFalse);
      expect(ShowPayloadHelper.isFullyWatched(endedPayload), isTrue);
    });

    test('announced season does not become new watchable content yet', () {
      final payload = {
        'currentSeason': 3,
        'currentEpisode': 10,
        'status': 'caught-up',
        'tmdbData': {
          'status': 'Returning Series',
          'seasons': [
            {'season_number': 3, 'episode_count': 10, 'air_date': '2025-01-01'},
            {'season_number': 4, 'episode_count': 0, 'air_date': null},
          ],
        },
      };

      expect(ShowPayloadHelper.nextEpisodeLabel(payload), isNull);
      expect(ShowPayloadHelper.lastWatchedEpisodeLabel(payload), 'S3 E10');
      expect(ShowPayloadHelper.hasNewContent(payload), isFalse);
      expect(ShowPayloadHelper.upcomingSeason(payload)?.seasonNumber, 4);
      expect(ShowPayloadHelper.upcomingSeason(payload)?.status, 'announced');
    });

    test('released new season becomes watchable content', () {
      final payload = {
        'currentSeason': 3,
        'currentEpisode': 10,
        'status': 'caught-up',
        'tmdbData': {
          'status': 'Returning Series',
          'seasons': [
            {'season_number': 3, 'episode_count': 10, 'air_date': '2025-01-01'},
            {'season_number': 4, 'episode_count': 1, 'air_date': '2026-07-01'},
          ],
        },
      };

      expect(ShowPayloadHelper.nextEpisodeLabel(payload), 'S4 E1');
      expect(ShowPayloadHelper.hasNewContent(payload), isTrue);
    });

    test('future-dated episode rows do not count as available content', () {
      final payload = {
        'currentSeason': 1,
        'currentEpisode': 5,
        'status': 'watching',
        'tmdbData': {
          'status': 'Returning Series',
          'seasons': [
            {
              'season_number': 1,
              'episode_count': 7,
              'air_date': '2026-01-01',
              'episodes': [
                for (var episode = 1; episode <= 5; episode++)
                  {'episode_number': episode, 'air_date': '2026-01-01'},
                {'episode_number': 6, 'air_date': '2099-01-01'},
                {'episode_number': 7, 'air_date': '2099-01-08'},
              ],
            },
          ],
        },
      };

      final tmdbData = ShowPayloadHelper.extractTmdbData(payload);

      expect(ShowPayloadHelper.estimateEpisodesRemaining(tmdbData, 1, 5), 0);
      expect(ShowPayloadHelper.nextEpisodeLabel(payload), isNull);
      expect(ShowPayloadHelper.hasNewContent(payload), isFalse);

      final updates = ShowPayloadHelper.watchedProgressUpdates(
        payload,
        watchedAt: '2026-07-08T12:00:00.000Z',
      );
      expect(updates['currentSeason'], 1);
      expect(updates['currentEpisode'], 5);
      expect(updates['status'], 'caught-up');
    });

    test('aired episode rows become available content', () {
      final payload = {
        'currentSeason': 1,
        'currentEpisode': 5,
        'status': 'caught-up',
        'tmdbData': {
          'status': 'Returning Series',
          'seasons': [
            {
              'season_number': 1,
              'episode_count': 7,
              'air_date': '2026-01-01',
              'episodes': [
                for (var episode = 1; episode <= 6; episode++)
                  {'episode_number': episode, 'air_date': '2026-01-01'},
                {'episode_number': 7, 'air_date': '2099-01-08'},
              ],
            },
          ],
        },
      };

      final tmdbData = ShowPayloadHelper.extractTmdbData(payload);

      expect(ShowPayloadHelper.estimateEpisodesRemaining(tmdbData, 1, 5), 1);
      expect(ShowPayloadHelper.nextEpisodeLabel(payload), 'S1 E6');
      expect(ShowPayloadHelper.hasNewContent(payload), isTrue);

      final updates = ShowPayloadHelper.watchedProgressUpdates(
        payload,
        watchedAt: '2026-07-08T12:00:00.000Z',
      );
      expect(updates['currentSeason'], 1);
      expect(updates['currentEpisode'], 6);
      expect(updates['status'], 'caught-up');
    });
  });
}
