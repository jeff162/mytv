import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/home/watch_now_tab_content.dart';
import 'package:mytv_flutter/src/local/local_models.dart';

void main() {
  testWidgets('renders available-now and new-release cards with callbacks', (
    tester,
  ) async {
    var addTapped = false;
    LocalShow? startedShow;
    LocalShow? dismissedShow;
    LocalShow? watchedShow;
    LocalShow? progressShow;
    LocalShow? notesShow;

    final shows = [
      LocalShow(
        id: 'older-show',
        profileId: 'profile-1',
        title: 'Older Show',
        status: 'watching',
        updatedAt: 1782864000000,
        service: 'Hulu',
        rawJson: jsonEncode({
          'currentSeason': 1,
          'currentEpisode': 1,
          'totalSeasons': 1,
          'episodesRemaining': 3,
          'lastWatchedAt': 1782777600000,
          'tmdbData': {
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 4,
                'air_date': '2026-07-01',
              },
            ],
          },
        }),
      ),
      LocalShow(
        id: 'watching-show',
        profileId: 'profile-1',
        title: 'Ready Show',
        status: 'watching',
        updatedAt: 1782864000000,
        service: 'Hulu',
        rawJson: jsonEncode({
          'currentSeason': 2,
          'currentEpisode': 4,
          'totalSeasons': 3,
          'episodesRemaining': 5,
          'lastWatchedAt': 1782950400000,
          'tmdbData': {
            'seasons': [
              {
                'season_number': 2,
                'episode_count': 9,
                'air_date': '2026-07-01',
              },
            ],
          },
        }),
      ),
      LocalShow(
        id: 'new-release',
        profileId: 'profile-1',
        title: 'Fresh Season',
        status: 'completed',
        updatedAt: 1782864000000,
        service: 'Netflix',
        rawJson: jsonEncode({
          'currentSeason': 1,
          'currentEpisode': 1,
          'lastAiredDate': '2026-07-01',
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
      LocalShow(
        id: 'suspended-release',
        profileId: 'profile-1',
        title: 'Paused Provider Show',
        status: 'completed',
        updatedAt: 1782864000000,
        service: 'Dormant Plus',
        rawJson: jsonEncode({
          'currentSeason': 1,
          'currentEpisode': 1,
          'lastAiredDate': '2026-07-01',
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
      LocalShow(
        id: 'too-far-behind',
        profileId: 'profile-1',
        title: 'Too Far Behind',
        status: 'caught-up',
        updatedAt: 1782864000000,
        service: 'Netflix',
        rawJson: jsonEncode({
          'currentSeason': 1,
          'currentEpisode': 0,
          'lastAiredDate': '2026-07-01',
          'tmdbData': {
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 8,
                'air_date': '2026-07-01',
              },
            ],
          },
        }),
      ),
      LocalShow(
        id: 'acknowledged-latest',
        profileId: 'profile-1',
        title: 'Acknowledged Latest',
        status: 'caught-up',
        updatedAt: 1782864000000,
        service: 'Netflix',
        rawJson: jsonEncode({
          'currentSeason': 1,
          'currentEpisode': 0,
          'lastAcknowledgedEpisode': 'S1E8',
          'lastAiredDate': '2026-07-01',
          'tmdbData': {
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 8,
                'air_date': '2026-07-01',
              },
            ],
          },
        }),
      ),
    ];

    final sources = [
      const LocalSource(
        id: 'hulu',
        profileId: 'profile-1',
        name: 'Hulu',
        type: 'streaming',
        isActive: true,
        updatedAt: 1782864000000,
      ),
      const LocalSource(
        id: 'dormant',
        profileId: 'profile-1',
        name: 'Dormant Plus',
        type: 'streaming',
        isActive: false,
        updatedAt: 1782864000000,
      ),
    ];

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WatchNowTabContent(
            shows: shows,
            sources: sources,
            posterUrlForPath: (path) => null,
            onAddShow: () {
              addTapped = true;
            },
            onStartWatchingNewRelease: (show) {
              startedShow = show;
            },
            onDismissNewRelease: (show) {
              dismissedShow = show;
            },
            onMarkShowWatched: (show) {
              watchedShow = show;
            },
            onUpdateProgress: (show) {
              progressShow = show;
            },
            onEditNotes: (show) {
              notesShow = show;
            },
          ),
        ),
      ),
    );

    expect(find.text('NEW RELEASES'), findsOneWidget);
    expect(find.text('Fresh Season'), findsOneWidget);
    expect(find.text('1 NEW EPISODE'), findsNWidgets(2));
    expect(find.text('Paused Provider Show'), findsOneWidget);
    expect(find.text('SOURCE SUSPENDED'), findsOneWidget);
    expect(find.text('Too Far Behind'), findsNothing);
    expect(find.text('Acknowledged Latest'), findsNothing);
    expect(find.text('AVAILABLE NOW'), findsOneWidget);
    expect(find.text('Ready Show'), findsWidgets);
    expect(find.text('Up Next: S2 E5'), findsOneWidget);
    expect(find.text('3 SEASONS'), findsOneWidget);
    expect(find.text('• 5 EPISODES REMAINING'), findsOneWidget);
    await tester.tap(find.byTooltip('Add show'));
    expect(addTapped, isTrue);

    await tester.tap(find.widgetWithText(FilledButton, 'Start Watching').first);
    expect(startedShow?.id, 'new-release');

    await tester.tap(find.widgetWithText(TextButton, 'DISMISS').first);
    expect(dismissedShow?.id, 'new-release');

    // The progress line opens Update Progress; the pencil opens Notes.
    await tester.tap(find.text('Up Next: S2 E5'));
    expect(progressShow?.id, 'watching-show');
    expect(notesShow, isNull);

    await tester.tap(find.byTooltip('Notes').first);
    expect(notesShow?.id, 'watching-show');

    await tester.tap(find.widgetWithText(FilledButton, 'Watched').first);
    expect(watchedShow?.id, 'watching-show');
  });

  testWidgets(
    'new releases use the carrier pause date for a show on a carried network',
    (tester) async {
      // Bravo is carried by fubo, and fubo was paused on 2026-08-01.
      final pausedAt = DateTime(2026, 8, 1).millisecondsSinceEpoch;

      LocalShow bravoShow(String id, String title, String airDate) => LocalShow(
        id: id,
        profileId: 'profile-1',
        title: title,
        status: 'completed',
        updatedAt: 1782864000000,
        service: 'Bravo',
        rawJson: jsonEncode({
          'currentSeason': 1,
          'currentEpisode': 1,
          'lastAiredDate': airDate,
          'tmdbData': {
            'seasons': [
              {'season_number': 1, 'episode_count': 2, 'air_date': airDate},
            ],
          },
        }),
      );

      final sources = [
        LocalSource(
          id: 'fubo',
          profileId: 'profile-1',
          name: 'fubo',
          type: 'streaming',
          isActive: false,
          suspendedAt: pausedAt,
          updatedAt: 1782864000000,
        ),
        const LocalSource(
          id: 'bravo',
          profileId: 'profile-1',
          name: 'Bravo',
          type: 'network',
          isActive: true,
          providedBySourceId: 'fubo',
          updatedAt: 1782864000000,
        ),
      ];

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: WatchNowTabContent(
              shows: [
                bravoShow('before-pause', 'Aired Before Pause', '2026-07-01'),
                bravoShow('after-pause', 'Aired After Pause', '2026-09-01'),
              ],
              sources: sources,
              posterUrlForPath: (path) => null,
              onAddShow: () {},
              onStartWatchingNewRelease: (show) {},
              onDismissNewRelease: (show) {},
              onMarkShowWatched: (show) {},
              onUpdateProgress: (show) {},
              onEditNotes: (show) {},
            ),
          ),
        ),
      );

      expect(find.text('Aired After Pause'), findsOneWidget);
      expect(find.text('Aired Before Pause'), findsNothing);
    },
  );
}
