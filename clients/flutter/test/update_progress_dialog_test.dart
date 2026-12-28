import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/service_picker.dart';
import 'package:mytv_flutter/src/shows/update_progress_dialog.dart';

LocalShow _show({
  required String status,
  required Map<String, Object?> payload,
  String? service = 'Netflix',
}) => LocalShow(
  id: 'show-1',
  profileId: 'profile-1',
  title: 'Update Me',
  status: status,
  service: service,
  updatedAt: 1782864000000,
  rawJson: jsonEncode(payload),
);

class _Harness {
  UpdateProgressRequest? request;
  final fetchedSeasons = <int>[];
}

/// Opens the dialog. [fetchedEpisodes] is what TMDB returns for a season;
/// null makes the fetch fail, as offline.
Future<_Harness> _open(
  WidgetTester tester,
  LocalShow show, {
  List<LocalSource> sources = const [],
  List<Map<String, Object?>>? fetchedEpisodes = const [],
  bool atSpecials = false,
  VoidCallback? onFindOnTmdb,
}) async {
  final harness = _Harness();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            onPressed: () async {
              harness.request = await showUpdateProgressDialog(
                context: context,
                show: show,
                sources: sources,
                atSpecials: atSpecials,
                onFindOnTmdb: onFindOnTmdb,
                fetchSeasonEpisodes: (tmdbId, season) async {
                  harness.fetchedSeasons.add(season);
                  if (fetchedEpisodes == null) {
                    throw Exception('offline');
                  }
                  return fetchedEpisodes;
                },
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('Open'));
  await tester.pumpAndSettle();
  return harness;
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) => _tap(tester, find.byTooltip('Save'));

/// A season of [count] aired episodes named "Episode title N", and [future]
/// more not yet aired.
Map<String, Object?> _season(
  int number, {
  required int count,
  int future = 0,
  String? name,
}) => {
  'season_number': number,
  'name': ?name,
  'episode_count': count + future,
  'air_date': '2020-01-01',
  'episodes': [
    for (var n = 1; n <= count + future; n++)
      {
        'id': number * 100 + n,
        'episode_number': n,
        'name': 'Episode title $n',
        'air_date': n <= count ? '2020-01-01' : '2099-01-01',
      },
  ],
};

/// Taps a row of the episode list, which starts scrolled to the position
/// and builds only the rows in view.
Future<void> _tapEpisode(WidgetTester tester, String title) async {
  final list = find.descendant(
    of: find.byType(ListView),
    matching: find.byType(Scrollable),
  );
  if (find.text(title).evaluate().isEmpty) {
    await tester.scrollUntilVisible(find.text(title), -40, scrollable: list);
  }
  await _tap(tester, find.text(title));
}

Future<void> _more(WidgetTester tester, int episode, String choice) async {
  await _tap(tester, find.byTooltip('More for episode $episode'));
  await _tap(tester, find.text(choice));
}

void main() {
  testWidgets('Caught Up saves the latest aired episode', (tester) async {
    final harness = await _open(
      tester,
      _show(
        status: 'watching',
        payload: {
          'currentSeason': 1,
          'currentEpisode': 7,
          'tmdbData': {
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 8,
                'air_date': '2024-01-01',
              },
            ],
          },
        },
      ),
    );

    await _tap(tester, find.text("I'm Caught Up"));
    expect(find.text('Caught up with what has aired'), findsOneWidget);
    await _save(tester);

    final request = harness.request!;
    expect(request.status, 'watching');
    expect(request.payloadUpdates, {
      'currentSeason': 1,
      'currentEpisode': 8,
      'lastAcknowledgedEpisode': 'S1E8',
    });
    expect(request.marks, isEmpty);
  });

  testWidgets('a caught-up show opens at its newly aired season, which only '
      'lists it', (tester) async {
    final harness = await _open(
      tester,
      _show(
        status: 'watching',
        payload: {
          'tmdbId': 7,
          'currentSeason': 3,
          'currentEpisode': 10,
          'tmdbData': {
            'status': 'Returning Series',
            'seasons': [_season(3, count: 10), _season(4, count: 1)],
          },
        },
      ),
    );
    expect(find.text('Episode title 1'), findsOneWidget);
    expect(find.text('Episode title 10'), findsNothing);
    // Nothing to save, and nothing to ask about on closing.
    await _save(tester);
    expect(find.text('Update Show'), findsOneWidget);
    await _tap(tester, find.byTooltip('Close'));
    expect(find.text('Update Show'), findsNothing);
    expect(harness.request, isNull);
  });

  testWidgets('a tap is watched up to here, and a future episode cannot be '
      'chosen', (tester) async {
    final harness = await _open(
      tester,
      _show(
        status: 'want-to-watch',
        service: null,
        payload: {
          'tmdbId': 7,
          'currentSeason': 1,
          'currentEpisode': 0,
          'tmdbData': {
            'watch_providers': {
              'flatrate': [
                {'provider_name': 'Netflix', 'display_priority': 1},
              ],
            },
            'seasons': [_season(1, count: 3, future: 1)],
          },
        },
      ),
    );
    expect(find.byType(ServicePicker), findsOneWidget);
    expect(find.text('Suggested: Netflix'), findsOneWidget);
    expect(harness.fetchedSeasons, isEmpty, reason: 'episodes are stored');

    await _tap(tester, find.text('2099-01-01'));
    await _tap(tester, find.text('Episode title 3'));
    await _tap(tester, find.text('Episode title 2'));
    await _save(tester);

    final request = harness.request!;
    expect(request.payloadUpdates, {'currentSeason': 1, 'currentEpisode': 2});
    expect(request.status, 'watching');
    // The TMDB suggestion is only a hint: no service was picked.
    expect(request.service, isNull);
  });

  testWidgets('at the latest aired episode, it is acknowledged', (
    tester,
  ) async {
    final harness = await _open(
      tester,
      _show(
        status: 'watching',
        payload: {
          'currentSeason': 1,
          'currentEpisode': 5,
          'tmdbData': {
            'status': 'Returning Series',
            'seasons': [_season(1, count: 6, future: 1)],
          },
        },
      ),
    );
    await _tap(tester, find.text('Episode title 6'));
    await _save(tester);
    expect(harness.request!.payloadUpdates['lastAcknowledgedEpisode'], 'S1E6');
  });

  testWidgets('Skip and Not watched are marks, which move nothing and are not '
      'a watch', (tester) async {
    final harness = await _open(
      tester,
      _show(
        status: 'want-to-watch',
        payload: {
          'currentSeason': 1,
          'currentEpisode': 3,
          'marks': [
            {
              'seasonNumber': 1,
              'episodeNumber': 2,
              'state': 'skipped',
              'updatedAt': 1,
            },
          ],
          'tmdbData': {
            'seasons': [_season(1, count: 6)],
          },
        },
      ),
    );
    expect(find.text('SKIPPED'), findsOneWidget);
    await _more(tester, 5, 'Skip');
    await _more(tester, 2, 'Not watched');
    await _save(tester);

    final request = harness.request!;
    expect(request.status, 'want-to-watch');
    expect(request.payloadUpdates, isEmpty);
    expect(request.marks, [
      (
        season: 1,
        episode: 5,
        state: EpisodeMarkState.skipped,
        tmdbEpisodeId: 105,
      ),
      (
        season: 1,
        episode: 2,
        state: EpisodeMarkState.unwatched,
        tmdbEpisodeId: 102,
      ),
    ]);
  });

  testWidgets('Just this one marks an episode watched and starts the show', (
    tester,
  ) async {
    final harness = await _open(
      tester,
      _show(
        status: 'want-to-watch',
        payload: {
          'currentSeason': 1,
          'currentEpisode': 0,
          'tmdbData': {
            'seasons': [_season(1, count: 6)],
          },
        },
      ),
    );
    await _more(tester, 4, 'Just this one');
    await _save(tester);

    final request = harness.request!;
    expect(request.status, 'watching');
    expect(request.payloadUpdates, isEmpty);
    expect(request.marks.single.state, EpisodeMarkState.watched);
  });

  testWidgets('moving back clears the watched marks after the new position', (
    tester,
  ) async {
    final harness = await _open(
      tester,
      _show(
        status: 'watching',
        payload: {
          'currentSeason': 1,
          'currentEpisode': 5,
          'marks': [
            {
              'seasonNumber': 1,
              'episodeNumber': 7,
              'state': 'watched',
              'updatedAt': 1,
            },
          ],
          'tmdbData': {
            'seasons': [_season(1, count: 8)],
          },
        },
      ),
    );
    await _tapEpisode(tester, 'Episode title 2');
    await _save(tester);

    final request = harness.request!;
    expect(request.payloadUpdates, {'currentSeason': 1, 'currentEpisode': 2});
    expect(
      [for (final m in request.marks) (m.episode, m.state)],
      [(7, EpisodeMarkState.cleared)],
    );
  });

  testWidgets('a special is marked, never a position', (tester) async {
    final harness = await _open(
      tester,
      _show(
        status: 'watching',
        payload: {
          'currentSeason': 2,
          'currentEpisode': 3,
          'tmdbData': {
            'seasons': [
              _season(0, count: 2, name: 'Specials'),
              _season(1, count: 4),
              _season(2, count: 4),
            ],
          },
        },
      ),
    );
    await _tap(tester, find.byType(DropdownButtonFormField<int>));
    await tester.tap(find.text('Specials (2020) · 2 unwatched').last);
    await tester.pumpAndSettle();
    expect(find.text('None of this season'), findsNothing);

    // A tap moves the special to its next state rather than moving the
    // position: watched, skipped, unwatched, then round again.
    for (final label in ['Watched', 'Skipped', 'Not watched', 'Watched']) {
      await _tap(tester, find.text('Episode title 2'));
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('Episode title 2'),
            matching: find.byType(Row),
          ),
          matching: find.byWidgetPredicate(
            (widget) => widget is Icon && widget.semanticLabel == label,
          ),
        ),
        findsOneWidget,
        reason: label,
      );
    }
    await _save(tester);

    final request = harness.request!;
    // Specials left unwatched, so the user is going through them.
    expect(request.payloadUpdates, {'watchingSpecials': true});
    expect(request.marks, [
      (
        season: 0,
        episode: 2,
        state: EpisodeMarkState.watched,
        tmdbEpisodeId: 2,
      ),
    ]);
  });

  group('unwatched specials', () {
    // Caught up, so the specials are set aside and none is Up Next.
    LocalShow specialsShow() => _show(
      status: 'want-to-watch',
      payload: {
        'currentSeason': 1,
        'currentEpisode': 4,
        'lastAcknowledgedEpisode': 'S1E4',
        'marks': [
          {
            'seasonNumber': 0,
            'episodeNumber': 1,
            'state': 'watched',
            'updatedAt': 1,
          },
        ],
        'tmdbData': {
          'seasons': [
            _season(0, count: 3, future: 1, name: 'Specials'),
            _season(1, count: 4),
          ],
        },
      },
    );

    testWidgets('a line names them and lists Specials', (tester) async {
      await _open(tester, specialsShow());
      expect(find.text('Episode title 4'), findsOneWidget);
      await _tap(tester, find.text('2 unwatched specials'));
      expect(find.text('None of this season'), findsNothing);
      expect(find.text('Skip all'), findsOneWidget);
    });

    testWidgets('Skip all skips those that have aired, on Save', (
      tester,
    ) async {
      final harness = await _open(tester, specialsShow(), atSpecials: true);
      await _tap(tester, find.text('Skip all'));
      expect(find.text('Skip all'), findsNothing);
      expect(find.textContaining('unwatched special'), findsNothing);
      await _save(tester);

      final request = harness.request!;
      // Skipping watches nothing, so the status stays.
      expect(request.status, 'want-to-watch');
      expect(request.payloadUpdates, isEmpty);
      expect(request.marks, [
        for (final episode in [2, 3])
          (
            season: 0,
            episode: episode,
            state: EpisodeMarkState.skipped,
            tmdbEpisodeId: episode,
          ),
      ]);
    });
  });

  testWidgets('Update Progress opens at Up Next, in view: a special, or a '
      'newly aired season', (tester) async {
    Future<void> opensAt(Map<String, Object?> payload, String inView) async {
      await _open(
        tester,
        _show(
          status: 'watching',
          payload: {
            ...payload,
            'tmdbData': {
              'seasons': [
                _season(0, count: 30, name: 'Specials'),
                _season(1, count: 4),
                _season(2, count: 2),
              ],
            },
          },
        ),
      );
      expect(find.text(inView), findsOneWidget, reason: inView);
      await _tap(tester, find.byTooltip('Close'));
    }

    // Every special up to 25 watched: Up Next is the 26th, far down the list.
    await opensAt({
      'currentSeason': 2,
      'currentEpisode': 2,
      'marks': [
        for (var n = 1; n <= 25; n++)
          {
            'seasonNumber': 0,
            'episodeNumber': n,
            'state': 'watched',
            'updatedAt': 1,
          },
      ],
    }, 'Episode title 26');
    // At the end of season 1, with season 2 aired.
    await opensAt({'currentSeason': 1, 'currentEpisode': 4}, 'Season 2 (2020)');
  });

  testWidgets('an episode set back to Not watched is in view when it is Up '
      'Next, until a choice watches it', (tester) async {
    await _open(
      tester,
      _show(
        status: 'watching',
        payload: {
          'currentSeason': 1,
          'currentEpisode': 30,
          'marks': [
            {
              'seasonNumber': 1,
              'episodeNumber': 2,
              'state': 'unwatched',
              'updatedAt': 1,
            },
          ],
          'tmdbData': {
            'seasons': [_season(1, count: 30), _season(2, count: 0)],
          },
        },
      ),
    );
    expect(find.text('Episode title 2'), findsOneWidget);
    expect(find.text('Episode title 30'), findsNothing);

    // The list is placed again when its season is listed again.
    await _more(tester, 2, 'Just this one');
    for (final season in ['Season 2 (2020)', 'Season 1 (2020)']) {
      await _tap(tester, find.byType(DropdownButton<int>));
      await tester.tap(find.text(season).last);
      await tester.pumpAndSettle();
    }
    expect(find.text('Episode title 30'), findsOneWidget);
    expect(find.text('Episode title 2'), findsNothing);
  });

  testWidgets('I\'m Caught Up sets the specials aside, and watching one goes '
      'on through them', (tester) async {
    LocalShow show() => _show(
      status: 'watching',
      payload: {
        'currentSeason': 1,
        'currentEpisode': 2,
        'lastAcknowledgedEpisode': 'S1E2',
        'tmdbData': {
          'seasons': [
            _season(0, count: 2, name: 'Specials'),
            _season(1, count: 4),
          ],
        },
      },
    );
    var harness = await _open(tester, show());
    await _tap(tester, find.text("I'm Caught Up"));
    await _save(tester);
    expect(harness.request!.payloadUpdates['lastAcknowledgedEpisode'], 'S1E4');

    harness = await _open(tester, show(), atSpecials: true);
    await _tap(tester, find.text('Episode title 1'));
    await _save(tester);
    expect(harness.request!.payloadUpdates, {'watchingSpecials': true});
  });

  testWidgets('Unskip all puts every skipped special back, and leaves the '
      'watched one', (tester) async {
    Map<String, Object?> mark(int episode, String state) => {
      'seasonNumber': 0,
      'episodeNumber': episode,
      'state': state,
      'updatedAt': 1,
    };
    final harness = await _open(
      tester,
      _show(
        status: 'watching',
        payload: {
          'currentSeason': 1,
          'currentEpisode': 4,
          'marks': [mark(1, 'watched'), mark(2, 'skipped'), mark(4, 'skipped')],
          'tmdbData': {
            'seasons': [
              _season(0, count: 3, future: 1, name: 'Specials'),
              _season(1, count: 4),
            ],
          },
        },
      ),
      atSpecials: true,
    );
    // Episode 3 is unwatched and episodes 2 and 4 skipped, 4 before it aired.
    expect(find.text('Skip all'), findsOneWidget);
    await _tap(tester, find.text('Unskip all'));
    expect(find.text('Unskip all'), findsNothing);
    await _save(tester);

    expect(harness.request!.marks, [
      for (final episode in [2, 4])
        (
          season: 0,
          episode: episode,
          state: EpisodeMarkState.cleared,
          tmdbEpisodeId: null,
        ),
    ]);
  });

  testWidgets('without TMDB data the season and episode are typed in', (
    tester,
  ) async {
    final harness = await _open(
      tester,
      _show(
        status: 'watching',
        service: 'Plex',
        payload: {'currentSeason': 2, 'currentEpisode': 3},
      ),
    );
    await tester.enterText(find.byType(TextField).at(0), '4');
    await tester.enterText(find.byType(TextField).at(1), '2');
    await _save(tester);

    final request = harness.request!;
    expect(request.status, 'watching');
    expect(request.payloadUpdates, {'currentSeason': 4, 'currentEpisode': 2});
    expect(harness.fetchedSeasons, isEmpty);
  });

  testWidgets('a season stored with only a count loads its episodes', (
    tester,
  ) async {
    final harness = await _open(
      tester,
      _show(
        status: 'watching',
        payload: {
          'tmdbId': 7,
          'currentSeason': 2,
          'currentEpisode': 0,
          'tmdbData': {
            'seasons': [
              {
                'season_number': 2,
                'name': 'Season 2',
                'episode_count': 2,
                'air_date': '2020-01-01',
              },
            ],
          },
        },
      ),
      fetchedEpisodes: const [
        {
          'id': 51,
          'episode_number': 1,
          'name': 'Return',
          'air_date': '2020-01-01',
        },
        {
          'id': 52,
          'episode_number': 2,
          'name': 'Finale',
          'air_date': '2020-01-08',
        },
      ],
    );
    expect(harness.fetchedSeasons, [2]);

    await _tap(tester, find.text('Return'));
    await _save(tester);
    expect(harness.request!.payloadUpdates['currentEpisode'], 1);
  });

  testWidgets('offline, a season stored with only a count still lists its '
      'episodes', (tester) async {
    final harness = await _open(
      tester,
      _show(
        status: 'watching',
        payload: {
          'tmdbId': 7,
          'currentSeason': 2,
          'currentEpisode': 0,
          'tmdbData': {
            'seasons': [
              {
                'season_number': 2,
                'name': 'Season 2',
                'episode_count': 3,
                'air_date': '2020-01-01',
              },
            ],
          },
        },
      ),
      fetchedEpisodes: null,
    );
    expect(harness.fetchedSeasons, [2]);

    await _tap(tester, find.text('Episode 2'));
    await _save(tester);
    expect(harness.request!.payloadUpdates['currentEpisode'], 2);
  });

  testWidgets('a new position starts a show in Want to Watch, and a new '
      'service alone does not', (tester) async {
    final show = _show(
      status: 'want-to-watch',
      payload: {'currentSeason': 1, 'currentEpisode': 3},
    );
    final unmoved = await _open(tester, show);
    tester.widget<ServicePicker>(find.byType(ServicePicker)).onChanged('Hulu');
    await _save(tester);
    expect(unmoved.request!.service, 'Hulu');
    expect(unmoved.request!.status, 'want-to-watch');
    expect(unmoved.request!.payloadUpdates, isEmpty);

    final moved = await _open(tester, show);
    await tester.enterText(find.byType(TextField).at(1), '4');
    await _save(tester);
    expect(moved.request!.status, 'watching');
  });

  testWidgets('with nothing known to have aired, caught up is what the user '
      'says, until they pick another position', (tester) async {
    final show = _show(
      status: 'watching',
      payload: {'currentSeason': 1, 'currentEpisode': 3},
    );
    final said = await _open(tester, show);
    await _tap(tester, find.text("I'm Caught Up"));
    await _save(tester);
    expect(said.request!.status, 'caught-up');

    final changed = await _open(tester, show);
    await _tap(tester, find.text("I'm Caught Up"));
    await tester.enterText(find.byType(TextField).at(1), '4');
    await _save(tester);
    expect(changed.request!.status, 'watching');
  });

  testWidgets('a show with no TMDB id can go on to Find on TMDB', (
    tester,
  ) async {
    var asked = 0;
    final harness = await _open(
      tester,
      _show(status: 'watching', payload: const {'currentSeason': 1}),
      onFindOnTmdb: () => asked++,
    );
    await _tap(tester, find.text('Find on TMDB to list its episodes'));
    expect(asked, 1);
    expect(harness.request, isNull);
    expect(find.byTooltip('Save'), findsNothing);
  });
}
