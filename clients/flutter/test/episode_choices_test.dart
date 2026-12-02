import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/episode_marks.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';

// The choices Update Progress offers, held to the web's by the shared
// fixture (server/tests/episodeChoices.test.ts runs the same cases).

const _kinds = {
  'up-to': EpisodeChoiceKind.upTo,
  'caught-up': EpisodeChoiceKind.caughtUp,
  'watched': EpisodeChoiceKind.watched,
  'skip': EpisodeChoiceKind.skip,
  'not-watched': EpisodeChoiceKind.notWatched,
};

List<MarkChange> _marksOf(Map<String, dynamic> marks) => [
  for (final MapEntry(:key, :value) in marks.entries)
    (
      season: int.parse(key.split(':')[0]),
      episode: int.parse(key.split(':')[1]),
      state: EpisodeMarkState.values.byName(value as String),
      tmdbEpisodeId: null,
    ),
];

Map<String, String> _byEpisode(Iterable<MarkChange> marks) => {
  for (final mark in marks) '${mark.season}:${mark.episode}': mark.state.name,
};

/// [marks] with [edits] stored over them, as the database would.
List<MarkChange> _withEdits(
  List<MarkChange> marks,
  List<LocalEpisodeMark> edits,
) => [
  for (final mark in marks)
    if (!edits.any(
      (e) => e.seasonNumber == mark.season && e.episodeNumber == mark.episode,
    ))
      mark,
  for (final edit in edits)
    (
      season: edit.seasonNumber,
      episode: edit.episodeNumber,
      state: edit.state,
      tmdbEpisodeId: edit.tmdbEpisodeId,
    ),
];

void main() {
  final fixture = _loadFixture();
  for (final c in (fixture['cases'] as List).cast<Map<String, dynamic>>()) {
    test('episode choice: ${c['id']}', () {
      final position = (c['position'] as List).cast<int>();
      final show = ProgressState(
        currentSeason: position[0],
        currentEpisode: position[1],
        marks: _marksOf(c['marks'] as Map<String, dynamic>),
      );
      final choices = (c['choices'] as List).cast<List>().fold(
        <EpisodeChoice>[],
        (made, choice) => addChoice(
          made,
          EpisodeChoice(
            _kinds[choice[0]]!,
            season: choice[1] as int,
            episode: choice[2] as int,
          ),
        ),
      );
      final after = applyChoices(show, choices);
      final changes = changedMarks(show.marks, after.marks);
      expect([after.currentSeason, after.currentEpisode], c['after']);
      expect(_byEpisode(changes), c['changed']);

      List<LocalEpisodeMark> dated(List<MarkChange> changes) =>
          datedMarks(const [], changes, profileId: 'p', showId: 's', now: 10);
      final written = _withEdits(show.marks, dated(changes));
      final undone = _byEpisode(
        _withEdits(written, dated(restoredMarks(show.marks, changes))),
      );
      final before = c['marks'] as Map<String, dynamic>;
      for (final MapEntry(:key, :value) in undone.entries) {
        expect(value, before[key] ?? 'cleared', reason: key);
      }
    });
  }

  test('an edit is dated after the one it replaces, when the clock steps '
      'back', () {
    final stored = [
      const LocalEpisodeMark(
        profileId: 'p',
        showId: 's',
        seasonNumber: 1,
        episodeNumber: 1,
        state: EpisodeMarkState.skipped,
        updatedAt: 500,
      ),
    ];
    final change = (
      season: 1,
      episode: 1,
      state: EpisodeMarkState.watched,
      tmdbEpisodeId: null,
    );
    int at(int now) => datedMarks(
      stored,
      [change],
      profileId: 'p',
      showId: 's',
      now: now,
    ).single.updatedAt;
    expect(at(100), 501);
    expect(at(900), 900);
  });

  test(
    "Watched on an Up Next before the position marks it, with TMDB's id",
    () {
      final show = <String, Object?>{
        'currentSeason': 1,
        'currentEpisode': 2,
        'marks': [
          {'seasonNumber': 1, 'episodeNumber': 1, 'state': 'unwatched'},
        ],
        'tmdbData': {
          'seasons': [
            {
              'season_number': 1,
              'episode_count': 2,
              'episodes': [
                for (final n in [1, 2])
                  {'id': n + 70, 'episode_number': n, 'air_date': '2020-01-01'},
              ],
            },
          ],
        },
      };
      final choice = watchedChoice(show)!;
      expect(
        (choice.kind, choice.season, choice.episode, choice.tmdbEpisodeId),
        (EpisodeChoiceKind.watched, 1, 1, 71),
      );
      final after = applyChoices(ProgressState.of(show), [choice]);
      expect(
        ShowPayloadHelper.nextWatchableEpisode({
          ...show,
          'marks': [
            for (final mark in after.marks)
              {
                'seasonNumber': mark.season,
                'episodeNumber': mark.episode,
                'state': mark.state.name,
              },
          ],
        }),
        isNull,
      );
      expect(
        watchedChoice({...show, 'currentEpisode': 1, 'marks': []}),
        isNull,
      );
    },
  );
}

Map<String, dynamic> _loadFixture() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/episode-choices.json');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/episode-choices.json');
    }
    directory = parent;
  }
}
