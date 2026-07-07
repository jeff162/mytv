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
    LocalShow? watchedShow;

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
        }),
      ),
      LocalShow(
        id: 'new-release',
        profileId: 'profile-1',
        title: 'Fresh Season',
        status: 'completed',
        updatedAt: '2026-07-01T00:00:00.000Z',
        service: 'Netflix',
        rawJson: jsonEncode({'episodesRemaining': 1}),
      ),
      LocalShow(
        id: 'suspended-release',
        profileId: 'profile-1',
        title: 'Paused Provider Show',
        status: 'completed',
        updatedAt: '2026-07-01T00:00:00.000Z',
        service: 'Dormant Plus',
        rawJson: jsonEncode({'episodesRemaining': 2}),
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
            onMarkShowWatched: (show) {
              watchedShow = show;
            },
          ),
        ),
      ),
    );

    expect(find.text('NEW RELEASES'), findsOneWidget);
    expect(find.text('Fresh Season'), findsOneWidget);
    expect(find.text('1 episode remaining • NETFLIX'), findsOneWidget);
    expect(find.text('Paused Provider Show'), findsOneWidget);
    expect(
      find.text('2 episodes remaining • DORMANT PLUS • source suspended'),
      findsOneWidget,
    );
    expect(find.text('AVAILABLE NOW'), findsOneWidget);
    expect(find.text('Ready Show'), findsOneWidget);
    expect(
      find.text('Up Next: S2 E5 • 3 seasons • 5 episodes remaining • HULU'),
      findsOneWidget,
    );
    expect(
      tester.getTopLeft(find.text('Ready Show')).dy,
      lessThan(tester.getTopLeft(find.text('Older Show')).dy),
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Add'));
    expect(addTapped, isTrue);

    await tester.tap(find.widgetWithText(FilledButton, 'Start Watching').first);
    expect(startedShow?.id, 'new-release');

    await tester.tap(find.widgetWithText(FilledButton, 'Watched').first);
    expect(watchedShow?.id, 'watching-show');
  });
}
