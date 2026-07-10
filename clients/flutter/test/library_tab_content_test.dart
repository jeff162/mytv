import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/home/library_tab_content.dart';
import 'package:mytv_flutter/src/local/local_models.dart';

void main() {
  Widget buildLibrary({
    required List<LocalShow> shows,
    List<LocalSource> sources = const [],
    int selectedBucketIndex = 0,
    bool filterNewOnly = false,
    List<String> bucketLabels = const [
      'Active (1)',
      'Suspended (0)',
      'Archived (0)',
    ],
    List<int> newCounts = const [0, 0, 0],
    ValueChanged<LocalShow>? onRestoreShow,
    ValueChanged<LocalShow>? onRecommendShow,
    ValueChanged<LocalShow>? onDeleteShow,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: LibraryTabContent(
          bucketLabels: bucketLabels,
          newCounts: newCounts,
          selectedBucketIndex: selectedBucketIndex,
          filterNewOnly: filterNewOnly,
          onBucketSelected: (_) {},
          onToggleNewFilter: () {},
          visibleShows: shows,
          showsSectionTitle: 'Shows',
          showsEmptyMessage: 'No shows',
          sourcesSectionTitle: 'Local Sources',
          sourcesEmptyMessage: 'No sources',
          sources: sources,
          posterUrlForPath: (path) => path == null ? null : 'https://img$path',
          onAddShow: () {},
          onUpdateProgress: (_) {},
          onArchiveShow: (_) {},
          onReviewShow: (_) {},
          onRestoreShow: onRestoreShow ?? (_) {},
          onRecommendShow: onRecommendShow ?? (_) {},
          onDeleteShow: onDeleteShow ?? (_) {},
          onAddSource: () {},
          onEditSource: (_) {},
          onToggleSourceActive: (_) {},
          onDeleteSource: (_) {},
        ),
      ),
    );
  }

  testWidgets(
    'caught-up announced seasons show last watched instead of new episodes',
    (tester) async {
      final shows = [
        LocalShow(
          id: 'ginny-georgia',
          profileId: 'profile-1',
          title: 'Ginny & Georgia',
          status: 'caught-up',
          updatedAt: '2026-07-01T00:00:00.000Z',
          rawJson: jsonEncode({
            'currentSeason': 3,
            'currentEpisode': 10,
            'status': 'caught-up',
            'tmdbData': {
              'status': 'Returning Series',
              'seasons': [
                {
                  'season_number': 3,
                  'episode_count': 10,
                  'air_date': '2025-01-01',
                },
                {'season_number': 4, 'episode_count': 0, 'air_date': null},
              ],
            },
          }),
        ),
      ];

      await tester.pumpWidget(buildLibrary(shows: shows));

      expect(find.text('Ginny & Georgia'), findsOneWidget);
      expect(find.text('CAUGHT UP'), findsOneWidget);
      expect(find.text('Last watched: S3 E10'), findsOneWidget);
      expect(find.text('S4 Announced'), findsOneWidget);
      expect(find.text('NEW EPISODES'), findsNothing);
    },
  );

  testWidgets('released new seasons show new episodes and the next episode', (
    tester,
  ) async {
    final shows = [
      LocalShow(
        id: 'new-season',
        profileId: 'profile-1',
        title: 'New Season Show',
        status: 'caught-up',
        updatedAt: '2026-07-01T00:00:00.000Z',
        rawJson: jsonEncode({
          'currentSeason': 3,
          'currentEpisode': 10,
          'status': 'caught-up',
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
        }),
      ),
    ];

    await tester.pumpWidget(buildLibrary(shows: shows));

    expect(find.text('New Season Show'), findsOneWidget);
    expect(find.text('NEW EPISODES'), findsOneWidget);
    expect(find.text('Up Next: S4 E1'), findsOneWidget);
    expect(find.text('CAUGHT UP'), findsNothing);
  });

  testWidgets('suspended shows group by displayed carrier source', (
    tester,
  ) async {
    final sources = [
      LocalSource(
        id: 'fubo',
        profileId: 'profile-1',
        name: 'FuboTV',
        type: 'streaming',
        isActive: false,
        updatedAt: '2026-07-01T00:00:00.000Z',
      ),
      LocalSource(
        id: 'bravo',
        profileId: 'profile-1',
        name: 'Bravo',
        type: 'network',
        isActive: true,
        updatedAt: '2026-07-01T00:00:00.000Z',
        providedBySourceId: 'fubo',
      ),
    ];
    final shows = [
      LocalShow(
        id: 'below-deck',
        profileId: 'profile-1',
        title: 'Below Deck',
        status: 'watching',
        service: 'Bravo',
        updatedAt: '2026-07-01T00:00:00.000Z',
        rawJson: jsonEncode({
          'currentSeason': 1,
          'currentEpisode': 1,
          'tmdbData': {
            'seasons': [
              {'season_number': 1, 'episode_count': 2},
            ],
          },
        }),
      ),
    ];

    await tester.pumpWidget(
      buildLibrary(
        shows: shows,
        sources: sources,
        selectedBucketIndex: 1,
        bucketLabels: const ['Active (0)', 'Suspended (1)', 'Archived (0)'],
      ),
    );

    expect(find.text('FUBOTV'), findsNWidgets(2));
    expect(find.text('Below Deck'), findsOneWidget);
    expect(find.text('BRAVO'), findsNothing);
  });

  testWidgets('source management opens from the library utility control', (
    tester,
  ) async {
    final sources = [
      LocalSource(
        id: 'netflix',
        profileId: 'profile-1',
        name: 'Netflix',
        type: 'streaming',
        isActive: true,
        updatedAt: '2026-07-01T00:00:00.000Z',
      ),
    ];

    await tester.pumpWidget(buildLibrary(shows: const [], sources: sources));

    expect(find.text('Netflix'), findsNothing);

    await tester.tap(find.byTooltip('Manage Sources'));
    await tester.pumpAndSettle();

    expect(find.text('Local Sources'), findsOneWidget);
    expect(find.text('Netflix'), findsOneWidget);
  });

  testWidgets('library cards expose a recommend action', (tester) async {
    LocalShow? recommendedShow;
    final shows = [
      LocalShow(
        id: 'show-1',
        profileId: 'profile-1',
        title: 'A Good Show',
        status: 'watching',
        updatedAt: '2026-07-01T00:00:00.000Z',
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LibraryTabContent(
            bucketLabels: const ['Active (1)', 'Suspended (0)', 'Archived (0)'],
            newCounts: const [0, 0, 0],
            selectedBucketIndex: 0,
            filterNewOnly: false,
            onBucketSelected: (_) {},
            onToggleNewFilter: () {},
            visibleShows: shows,
            showsSectionTitle: 'Shows',
            showsEmptyMessage: 'No shows',
            sourcesSectionTitle: 'Local Sources',
            sourcesEmptyMessage: 'No sources',
            sources: const [],
            posterUrlForPath: (_) => null,
            onAddShow: () {},
            onUpdateProgress: (_) {},
            onArchiveShow: (_) {},
            onReviewShow: (_) {},
            onRestoreShow: (_) {},
            onRecommendShow: (show) {
              recommendedShow = show;
            },
            onDeleteShow: (_) {},
            onAddSource: () {},
            onEditSource: (_) {},
            onToggleSourceActive: (_) {},
            onDeleteSource: (_) {},
          ),
        ),
      ),
    );

    await tester.tap(find.widgetWithText(OutlinedButton, 'Recommend'));
    await tester.pump();

    expect(recommendedShow?.title, 'A Good Show');
  });

  testWidgets('library cards route delete action', (tester) async {
    LocalShow? deletedShow;
    final shows = [
      LocalShow(
        id: 'show-1',
        profileId: 'profile-1',
        title: 'Delete Candidate',
        status: 'watching',
        updatedAt: '2026-07-01T00:00:00.000Z',
      ),
    ];

    await tester.pumpWidget(
      buildLibrary(
        shows: shows,
        onDeleteShow: (show) {
          deletedShow = show;
        },
      ),
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pump();

    expect(deletedShow?.title, 'Delete Candidate');
  });

  testWidgets('archived cards route unarchive action', (tester) async {
    LocalShow? restoredShow;
    final shows = [
      LocalShow(
        id: 'show-1',
        profileId: 'profile-1',
        title: 'Restore Candidate',
        status: 'completed',
        isArchived: true,
        updatedAt: '2026-07-01T00:00:00.000Z',
      ),
    ];

    await tester.pumpWidget(
      buildLibrary(
        shows: shows,
        selectedBucketIndex: 2,
        bucketLabels: const ['Active (0)', 'Suspended (0)', 'Archived (1)'],
        onRestoreShow: (show) {
          restoredShow = show;
        },
      ),
    );

    await tester.tap(find.widgetWithText(OutlinedButton, 'Unarchive'));
    await tester.pump();

    expect(restoredShow?.title, 'Restore Candidate');
  });

  testWidgets('archived shows split finished early from completed', (
    tester,
  ) async {
    final shows = [
      LocalShow(
        id: 'early',
        profileId: 'profile-1',
        title: 'Early Archive',
        status: 'archived',
        isArchived: true,
        updatedAt: '2026-07-01T00:00:00.000Z',
        rawJson: jsonEncode({'lastWatchedAt': '2026-07-02T00:00:00.000Z'}),
      ),
      LocalShow(
        id: 'complete',
        profileId: 'profile-1',
        title: 'Completed Show',
        status: 'completed',
        isArchived: true,
        updatedAt: '2026-07-01T00:00:00.000Z',
      ),
    ];

    await tester.pumpWidget(
      buildLibrary(
        shows: shows,
        selectedBucketIndex: 2,
        bucketLabels: const ['Active (0)', 'Suspended (0)', 'Archived (2)'],
      ),
    );

    expect(find.text('FINISHED EARLY'), findsOneWidget);
    expect(find.text('COMPLETED'), findsWidgets);
    expect(find.text('Early Archive'), findsOneWidget);
    expect(find.text('Completed Show'), findsOneWidget);
  });

  testWidgets('archived early shows do not surface new episode badges', (
    tester,
  ) async {
    final shows = [
      LocalShow(
        id: 'archived-early',
        profileId: 'profile-1',
        title: 'Archived Early',
        status: 'archived',
        isArchived: true,
        updatedAt: '2026-07-01T00:00:00.000Z',
        rawJson: jsonEncode({
          'currentSeason': 1,
          'currentEpisode': 1,
          'status': 'archived',
          'isArchived': true,
          'tmdbData': {
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 2,
                'air_date': '2026-07-01',
              },
            ],
          },
        }),
      ),
    ];

    await tester.pumpWidget(
      buildLibrary(
        shows: shows,
        selectedBucketIndex: 2,
        bucketLabels: const ['Active (0)', 'Suspended (0)', 'Archived (1)'],
      ),
    );

    expect(find.text('Archived Early'), findsOneWidget);
    expect(find.text('ARCHIVED'), findsOneWidget);
    expect(find.text('NEW EPISODES'), findsNothing);
  });

  testWidgets('archived cards show review details like the server card', (
    tester,
  ) async {
    final shows = [
      LocalShow(
        id: 'reviewed',
        profileId: 'profile-1',
        title: 'Reviewed Show',
        status: 'completed',
        isArchived: true,
        updatedAt: '2026-07-01T00:00:00.000Z',
        rawJson: jsonEncode({
          'rating': 4,
          'comments': 'A favorite finale.',
          'lastWatchedAt': '2026-07-02T00:00:00.000Z',
        }),
      ),
    ];

    await tester.pumpWidget(
      buildLibrary(
        shows: shows,
        selectedBucketIndex: 2,
        bucketLabels: const ['Active (0)', 'Suspended (0)', 'Archived (1)'],
      ),
    );

    expect(find.text('Reviewed Show'), findsOneWidget);
    expect(find.text('Last watched: 7/2/2026'), findsOneWidget);
    expect(find.text('"A favorite finale."'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsNWidgets(4));
  });
}
