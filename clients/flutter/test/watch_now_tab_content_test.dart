import 'dart:convert';

import 'package:flutter/material.dart';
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

    final shows = [
      LocalShow(
        id: 'older-show',
        profileId: 'profile-1',
        title: 'Older Show',
        status: 'watching',
        updatedAt: '2026-07-01T00:00:00.000Z',
        service: 'Hulu',
        rawJson: jsonEncode({
          'currentSeason': 1,
          'currentEpisode': 1,
          'totalSeasons': 1,
          'episodesRemaining': 3,
          'lastWatchedAt': '2026-06-30T00:00:00.000Z',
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
        updatedAt: '2026-07-01T00:00:00.000Z',
        service: 'Hulu',
        rawJson: jsonEncode({
          'currentSeason': 2,
          'currentEpisode': 4,
          'totalSeasons': 3,
          'episodesRemaining': 5,
          'lastWatchedAt': '2026-07-02T00:00:00.000Z',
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
        updatedAt: '2026-07-01T00:00:00.000Z',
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
        updatedAt: '2026-07-01T00:00:00.000Z',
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
        updatedAt: '2026-07-01T00:00:00.000Z',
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
        updatedAt: '2026-07-01T00:00:00.000Z',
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
        updatedAt: '2026-07-01T00:00:00.000Z',
      ),
      const LocalSource(
        id: 'dormant',
        profileId: 'profile-1',
        name: 'Dormant Plus',
        type: 'streaming',
        isActive: false,
        updatedAt: '2026-07-01T00:00:00.000Z',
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
          ),
        ),
      ),
    );

    expect(find.text('NEW RELEASES'), findsOneWidget);
    expect(find.text('Fresh Season'), findsOneWidget);
    expect(find.text('1 new episode'), findsNWidgets(2));
    expect(find.text('NETFLIX'), findsOneWidget);
    expect(find.text('Paused Provider Show'), findsOneWidget);
    expect(find.text('DORMANT PLUS'), findsOneWidget);
    expect(find.text('SOURCE SUSPENDED'), findsOneWidget);
    expect(find.text('Too Far Behind'), findsNothing);
    expect(find.text('Acknowledged Latest'), findsNothing);
    expect(find.text('AVAILABLE NOW'), findsOneWidget);
    expect(find.text('Ready Show'), findsOneWidget);
    expect(find.text('Up Next: S2 E5'), findsOneWidget);
    expect(find.text('3 seasons'), findsOneWidget);
    expect(find.text('• 5 episodes remaining'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    expect(addTapped, isTrue);

    await tester.tap(find.widgetWithText(FilledButton, 'Start Watching').first);
    expect(startedShow?.id, 'new-release');

    await tester.tap(find.widgetWithText(TextButton, 'Dismiss').first);
    expect(dismissedShow?.id, 'new-release');

    await tester.tap(find.byTooltip('Update show progress').first);
    expect(progressShow?.id, 'watching-show');

    await tester.tap(find.widgetWithText(FilledButton, 'Watched').first);
    expect(watchedShow?.id, 'watching-show');
  });
}
