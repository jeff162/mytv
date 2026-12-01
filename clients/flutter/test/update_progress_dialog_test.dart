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

Future<void> _pickEpisode(WidgetTester tester, String label) async {
  await _tap(tester, find.byType(DropdownButtonFormField<int>).last);
  await tester.tap(find.text(label).last);
  await tester.pumpAndSettle();
}

Future<void> _save(WidgetTester tester) =>
    _tap(tester, find.text('Save Changes'));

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
    expect(request.payloadUpdates['currentSeason'], 1);
    expect(request.payloadUpdates['currentEpisode'], 8);
    expect(request.payloadUpdates['lastAcknowledgedEpisode'], 'S1E8');
  });

  testWidgets('a caught-up show opens at its newly aired season', (
    tester,
  ) async {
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
            'seasons': [
              {
                'season_number': 3,
                'episode_count': 10,
                'air_date': '2025-01-01',
              },
              {
                'season_number': 4,
                'episode_count': 1,
                'air_date': '2026-07-01',
              },
            ],
          },
        },
      ),
    );
    await _save(tester);

    final request = harness.request!;
    expect(request.status, 'watching');
    expect(request.payloadUpdates['currentSeason'], 4);
    expect(request.payloadUpdates['currentEpisode'], 0);
    expect(
      request.payloadUpdates.containsKey('lastAcknowledgedEpisode'),
      isFalse,
    );
  });

  testWidgets('a same-season new release can be marked caught up', (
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
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 7,
                'air_date': '2025-01-01',
                'episodes': [
                  for (var episode = 1; episode <= 6; episode++)
                    {'episode_number': episode, 'air_date': '2026-01-01'},
                  {'episode_number': 7, 'air_date': '2099-01-01'},
                ],
              },
            ],
          },
        },
      ),
    );
    await _pickEpisode(tester, 'Ep 6');
    await _save(tester);

    final request = harness.request!;
    expect(request.status, 'watching');
    expect(request.payloadUpdates['currentSeason'], 1);
    expect(request.payloadUpdates['currentEpisode'], 6);
    expect(request.payloadUpdates['lastAcknowledgedEpisode'], 'S1E6');
  });

  testWidgets('a future-dated episode does not pull a caught-up show back '
      'to watching', (tester) async {
    final harness = await _open(
      tester,
      _show(
        status: 'watching',
        payload: {
          'currentSeason': 1,
          'currentEpisode': 5,
          'tmdbData': {
            'status': 'Returning Series',
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 6,
                'air_date': '2025-01-01',
                'episodes': [
                  for (var episode = 1; episode <= 5; episode++)
                    {'episode_number': episode, 'air_date': '2026-01-01'},
                  {'episode_number': 6, 'air_date': '2099-01-01'},
                ],
              },
            ],
          },
        },
      ),
    );
    await _save(tester);

    final request = harness.request!;
    expect(request.status, 'watching');
    expect(request.payloadUpdates['currentEpisode'], 5);
    expect(request.payloadUpdates['lastAcknowledgedEpisode'], 'S1E5');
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
    expect(request.payloadUpdates['currentSeason'], 4);
    expect(request.payloadUpdates['currentEpisode'], 2);
    expect(
      request.payloadUpdates.containsKey('lastAcknowledgedEpisode'),
      isFalse,
    );
    expect(harness.fetchedSeasons, isEmpty);
  });

  testWidgets('stored episodes fill the pickers, and a future one cannot be '
      'picked', (tester) async {
    final harness = await _open(
      tester,
      _show(
        status: 'watching',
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
            'seasons': [
              {
                'season_number': 1,
                'name': 'Season 1',
                'episode_count': 2,
                'air_date': '2025-01-01',
                'episodes': [
                  {
                    'episode_number': 1,
                    'name': 'Pilot',
                    'air_date': '2025-01-01',
                  },
                  {
                    'episode_number': 2,
                    'name': 'Future Episode',
                    'air_date': '2099-01-01',
                  },
                ],
              },
            ],
          },
        },
      ),
      sources: const [
        LocalSource(
          id: 'hulu',
          profileId: 'profile-1',
          name: 'Hulu',
          type: 'streaming',
          isActive: true,
          updatedAt: 1782864000000,
        ),
      ],
    );

    expect(find.byType(DropdownButtonFormField<int>), findsNWidgets(2));
    expect(find.byType(ServicePicker), findsOneWidget);
    expect(find.text('Suggested: Netflix'), findsOneWidget);
    expect(harness.fetchedSeasons, isEmpty, reason: 'episodes are stored');

    await _tap(tester, find.byType(DropdownButtonFormField<int>).last);
    expect(find.text('Ep 1: Pilot'), findsOneWidget);
    // Tapping the future episode picks nothing: the menu stays open.
    await tester.tap(find.text('Ep 2 — 2099-01-01').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Ep 1: Pilot').last);
    await tester.pumpAndSettle();
    await _save(tester);

    final request = harness.request!;
    expect(request.payloadUpdates['currentEpisode'], 1);
    expect(request.status, 'watching');
    expect(request.payloadUpdates['lastAcknowledgedEpisode'], 'S1E1');
    // The TMDB suggestion is only a hint: no service was picked.
    expect(request.service, isNull);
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
        {'episode_number': 1, 'name': 'Return', 'air_date': '2020-01-01'},
        {'episode_number': 2, 'name': 'Finale', 'air_date': '2020-01-08'},
      ],
    );
    expect(harness.fetchedSeasons, [2]);

    await _pickEpisode(tester, 'Ep 1: Return');
    await _save(tester);
    expect(harness.request!.payloadUpdates['currentEpisode'], 1);
    expect(harness.request!.status, 'watching');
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

    await _pickEpisode(tester, 'Ep 2');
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
    await _save(tester);
    expect(unmoved.request!.status, 'want-to-watch');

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
}
