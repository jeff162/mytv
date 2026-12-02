import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';
import 'package:mytv_flutter/src/shows/show_status.dart';

void main() {
  final fixture = _loadFixture();
  List<Map<String, dynamic>> rows(String key) =>
      (fixture[key] as List<dynamic>).cast<Map<String, dynamic>>();

  test('show status fixture: converted', () {
    for (final row in rows('converted')) {
      final show = row['show'] as Map<String, dynamic>;
      expect(
        ShowPayloadHelper.convertedStatus({
          ...show,
          'mediaType': show['isMovie'] == true ? 'movie' : 'tv',
          if (show['hasAired'] == true)
            'tmdbData': {
              'seasons': [
                {
                  'season_number': 1,
                  'episode_count': 3,
                  'air_date': '2020-01-01',
                },
              ],
            },
        }),
        row['expected'],
        reason: row['id'] as String,
      );
    }
  });

  test('show status fixture: added', () {
    for (final row in rows('added')) {
      final added = row['added'] as Map<String, dynamic>;
      expect(
        ShowStatus.added(
          isMovie: added['isMovie'] as bool? ?? false,
          start: added['start'] as bool? ?? false,
          caughtUp: added['caughtUp'] as bool? ?? false,
          hasAired: added['hasAired'] as bool? ?? false,
          season: added['season'] as int? ?? 1,
          episode: added['episode'] as int? ?? 0,
          firstSeason: added['firstSeason'] as int? ?? 1,
        ),
        row['expected'],
        reason: row['id'] as String,
      );
    }
  });

  test('show status fixture: after Update Progress', () {
    for (final row in rows('progress')) {
      final progress = row['progress'] as Map<String, dynamic>;
      expect(
        ShowStatus.afterProgress(
          status: progress['status'] as String,
          isArchived: progress['isArchived'] as bool? ?? false,
          moved: progress['moved'] as bool? ?? false,
          caughtUp: progress['caughtUp'] as bool? ?? false,
          hasAired: progress['hasAired'] as bool? ?? false,
        ),
        row['expected'],
        reason: row['id'] as String,
      );
    }
  });

  test('show status fixture: started before startedAt', () {
    for (final row in rows('started')) {
      final show = row['show'] as Map<String, dynamic>;
      expect(
        ShowStatus.startedBeforeStartedAt(
          status: show['status'] as String?,
          mediaType: show['mediaType'] as String?,
          currentSeason: show['currentSeason'] as int?,
          currentEpisode: show['currentEpisode'] as int?,
          lastWatchedAt: show['lastWatchedAt'] as int?,
        ),
        row['expected'],
        reason: row['id'] as String,
      );
    }
  });

  test('show status fixture: the startedAt an edit leaves', () {
    for (final row in rows('startedAt')) {
      expect(
        ShowStatus.startedAtOfEdit(
          (row['stored'] as Map<String, dynamic>).cast<String, Object?>(),
          (row['edit'] as Map<String, dynamic>).cast<String, Object?>(),
          row['now'] as int,
        ),
        row['expected'],
        reason: row['id'] as String,
      );
    }
  });

  // What the server's Watched-beats-Watch-Later rule reads
  // (server/showProgress.ts).
  group('a show edit sent to the server', () {
    const before = {
      'id': 's',
      'profileId': 'p',
      'status': 'watching',
      'currentSeason': 1,
      'currentEpisode': 3,
      'progressVersion': 4,
    };

    Map<String, Object?>? sent(
      Map<String, Object?> from,
      Map<String, Object?> changes,
    ) => ShowPayloadHelper.showUpdateOperation(
      before: from,
      after: {...from, ...changes},
    );

    test('Watch Later carries the progress version, and no position', () {
      final operation = sent(before, {'status': 'want-to-watch'})!;
      expect(operation['status'], 'want-to-watch');
      expect(operation['baseVersions'], {'progress': 4});
      expect(operation.containsKey('currentEpisode'), isFalse);
    });

    test('Watched on a show already watching sends no status', () {
      final operation = sent(before, {'currentEpisode': 4})!;
      expect(operation.containsKey('status'), isFalse);
      expect(operation['baseVersions'], {'progress': 4});
    });

    test('a position that leaves the show in Want to Watch says so', () {
      final wanted = {...before, 'status': 'want-to-watch'};
      expect(sent(wanted, {'currentEpisode': 4})!['status'], 'want-to-watch');
    });
  });
}

Map<String, dynamic> _loadFixture() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/show-status.json');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/show-status.json');
    }
    directory = parent;
  }
}
