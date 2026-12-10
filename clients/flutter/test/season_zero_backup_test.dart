import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/shows/episode_marks.dart';

// A backup's season 0 position becomes marks on the way in, as on the
// server, and the backup's own marks win.
void main() {
  test('converts a backup, whose own marks win', () {
    final converted = withoutSeasonZeroPositions({
      'shows': [
        {'id': 'a', 'currentSeason': 0, 'currentEpisode': 2, 'updatedAt': 7},
        {'id': 'b', 'currentSeason': 2, 'currentEpisode': 3},
      ],
      'episodeMarks': [
        {
          'showId': 'a',
          'seasonNumber': 0,
          'episodeNumber': 1,
          'state': 'skipped',
          'updatedAt': 9,
        },
      ],
    });
    final shows = converted['shows'] as List;
    expect(shows[0]['currentSeason'], 1);
    expect(shows[0]['currentEpisode'], 0);
    expect(shows[1]['currentSeason'], 2);
    final marks = converted['episodeMarks'] as List;
    expect(
      [for (final mark in marks) '${mark['episodeNumber']} ${mark['state']}'],
      ['1 skipped', '2 watched'],
    );
  });
}
