import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/show_dialogs.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_models.dart';

void main() {
  testWidgets('create show dialog returns selected TMDB show details', (
    tester,
  ) async {
    CreateShowRequest? request;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showCreateShowDialog(
                    context: context,
                    searchShows: (query) async {
                      expect(query, 'better');
                      return const [
                        TmdbSearchResult(
                          tmdbId: 42,
                          title: 'Better Things',
                          year: '2016',
                          posterUrl: null,
                        ),
                      ];
                    },
                    fetchShowBundle: (tmdbId) async {
                      expect(tmdbId, 42);
                      return const TmdbShowBundle(
                        tmdbId: 42,
                        rawDetails: {'name': 'Better Things'},
                        suggestedService: 'Hulu',
                        posterUrl: null,
                      );
                    },
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'better');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Better Things'), findsOneWidget);
    expect(find.text('2016'), findsOneWidget);

    await tester.tap(find.text('Better Things'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.title, 'Better Things');
    expect(request!.service, 'Hulu');
    expect(request!.status, 'watching');
    expect(request!.tmdbBundle?.tmdbId, 42);
  });

  testWidgets('edit show dialog returns edited fields', (tester) async {
    EditShowRequest? request;
    const show = LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'Old Title',
      status: 'watching',
      service: 'Netflix',
      updatedAt: '2026-07-01T00:00:00.000Z',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showEditShowDialog(
                    context: context,
                    show: show,
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'Title'),
      'New Title',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Service (optional)'),
      '',
    );
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('caught up').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.title, 'New Title');
    expect(request!.service, isNull);
    expect(request!.status, 'caught-up');
  });

  testWidgets('delete show dialog returns confirmation', (tester) async {
    bool? confirmed;
    const show = LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'Delete Me',
      status: 'watching',
      updatedAt: '2026-07-01T00:00:00.000Z',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  confirmed = await confirmDeleteShowDialog(
                    context: context,
                    show: show,
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(
      find.text('Delete "Delete Me" locally and queue the delete for sync?'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(confirmed, isTrue);
  });

  testWidgets('update progress dialog marks caught up at latest episode', (
    tester,
  ) async {
    UpdateProgressRequest? request;
    final show = LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'Update Me',
      status: 'watching',
      service: 'Netflix',
      updatedAt: '2026-07-01T00:00:00.000Z',
      rawJson: jsonEncode({
        'currentSeason': 1,
        'currentEpisode': 7,
        'tmdbData': {
          'seasons': [
            {'season_number': 1, 'episode_count': 8, 'air_date': '2024-01-01'},
          ],
        },
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showUpdateProgressDialog(
                    context: context,
                    show: show,
                    sources: const [],
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Caught Up'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.status, 'caught-up');
    expect(request!.payloadUpdates['currentSeason'], 1);
    expect(request!.payloadUpdates['currentEpisode'], 8);
    expect(request!.payloadUpdates['lastAcknowledgedEpisode'], 'S1E8');
  });

  testWidgets('update progress dialog uses metadata-backed pickers', (
    tester,
  ) async {
    UpdateProgressRequest? request;
    final show = LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'Picker Show',
      status: 'watching',
      updatedAt: '2026-07-01T00:00:00.000Z',
      rawJson: jsonEncode({
        'currentSeason': 1,
        'currentEpisode': 0,
        'tmdbData': {
          'service': 'Netflix',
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
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showUpdateProgressDialog(
                    context: context,
                    show: show,
                    sources: const [
                      LocalSource(
                        id: 'hulu',
                        profileId: 'profile-1',
                        name: 'Hulu',
                        type: 'streaming',
                        isActive: true,
                        updatedAt: '2026-07-01T00:00:00.000Z',
                      ),
                    ],
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.byType(DropdownButtonFormField<int>), findsNWidgets(2));
    expect(find.byType(DropdownButtonFormField<String>), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Season'), findsNothing);
    expect(find.widgetWithText(TextField, 'Last Episode'), findsNothing);
    expect(find.text('Suggested: Netflix'), findsOneWidget);

    await tester.tap(find.byType(DropdownButtonFormField<int>).last);
    await tester.pumpAndSettle();
    expect(find.text('Ep 1: Pilot'), findsOneWidget);
    expect(find.text('Ep 2 - 2099-01-01'), findsOneWidget);

    await tester.tap(find.text('Ep 1: Pilot').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save Changes'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.payloadUpdates['currentEpisode'], 1);
    expect(request!.status, 'caught-up');
    expect(request!.payloadUpdates['lastAcknowledgedEpisode'], 'S1E1');
  });

  testWidgets('archive dialog completes caught-up shows', (tester) async {
    ArchiveShowRequest? request;
    final show = LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'Archive Me',
      status: 'caught-up',
      updatedAt: '2026-07-01T00:00:00.000Z',
      rawJson: jsonEncode({
        'currentSeason': 1,
        'currentEpisode': 8,
        'tmdbData': {
          'seasons': [
            {'season_number': 1, 'episode_count': 8, 'air_date': '2024-01-01'},
          ],
        },
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showArchiveShowDialog(
                    context: context,
                    show: show,
                    reviewOnly: false,
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Archive Show'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.status, 'completed');
    expect(request!.isArchived, isTrue);
  });
}
