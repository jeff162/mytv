import 'dart:convert';
import 'dart:io';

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
      });

      test('loads no address but a TMDB image', () {
        for (final stored in [
          'https://example.com/poster.jpg',
          'http://192.168.1.1/poster.jpg',
          '/api/image-proxy?url=http%3A%2F%2F192.168.1.1%2Fposter.jpg',
        ]) {
          expect(
            ShowPayloadHelper.posterUrl({
              'posterUrl': stored,
              'tmdbData': {'poster_path': '/fallback.jpg'},
            }, tmdbUrl),
            'https://image.tmdb.org/t/p/w500/fallback.jpg',
            reason: stored,
          );
        }
      });

      test('uses a full address as-is', () {
        final url = ShowPayloadHelper.posterUrl({
          'posterUrl': 'https://image.tmdb.org/t/p/w500/direct.jpg',
          'tmdbData': {'poster_path': '/fallback.jpg'},
        }, tmdbUrl);
        expect(url, 'https://image.tmdb.org/t/p/w500/direct.jpg');
      });
    });

    group('readPosterUrl follows the shared fixture', () {
      final fixture = _loadPosterFixture();
      for (final address in (fixture['loaded'] as List).cast<String>()) {
        test('keeps $address', () {
          expect(ShowPayloadHelper.readPosterUrl(address), address);
        });
      }
      for (final address in (fixture['refused'] as List).cast<String>()) {
        test('drops $address', () {
          expect(ShowPayloadHelper.readPosterUrl(address), isNull);
        });
      }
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

      expect(ShowPayloadHelper.estimateEpisodesRemaining(payload), 1);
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
          watchedAt: 1783425600000,
        );

        expect(updates['currentSeason'], 2);
        expect(updates['currentEpisode'], 5);
        expect(updates['status'], 'watching');
        expect(updates['isArchived'], false);
        expect(updates['lastWatchedAt'], 1783425600000);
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
        watchedAt: 1783425600000,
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
        watchedAt: 1783425600000,
      );

      expect(updates['currentSeason'], 2);
      expect(updates['currentEpisode'], 6);
      expect(updates['status'], 'watching');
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

      expect(ShowPayloadHelper.estimateEpisodesRemaining(payload), 0);
      expect(ShowPayloadHelper.nextEpisodeLabel(payload), isNull);
      expect(ShowPayloadHelper.hasNewContent(payload), isFalse);

      final updates = ShowPayloadHelper.watchedProgressUpdates(
        payload,
        watchedAt: 1783512000000,
      );
      expect(updates['currentSeason'], 1);
      expect(updates['currentEpisode'], 5);
      expect(updates['status'], 'watching');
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

      expect(ShowPayloadHelper.estimateEpisodesRemaining(payload), 1);
      expect(ShowPayloadHelper.nextEpisodeLabel(payload), 'S1 E6');
      expect(ShowPayloadHelper.hasNewContent(payload), isTrue);

      final updates = ShowPayloadHelper.watchedProgressUpdates(
        payload,
        watchedAt: 1783512000000,
      );
      expect(updates['currentSeason'], 1);
      expect(updates['currentEpisode'], 6);
      expect(updates['status'], 'watching');
    });
  });
}

Map<String, dynamic> _loadPosterFixture() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/poster-addresses.json');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/poster-addresses.json');
    }
    directory = parent;
  }
}
