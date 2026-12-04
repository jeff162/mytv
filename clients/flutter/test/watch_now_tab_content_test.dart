import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/home/watch_now_tab_content.dart';
import 'package:mytv_flutter/src/home/list_controls_bar.dart';
import 'package:mytv_flutter/src/shows/list_controls.dart';
import 'package:mytv_flutter/src/local/local_models.dart';

void main() {
  testWidgets('an empty page can be pulled to refresh', (tester) async {
    var refreshes = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WatchNowTabContent(
            shows: const [],
            libraryShows: const [],
            viewKey: '',
            listKey: '',
            onRefresh: () async => refreshes++,
            controls: ListControls(
              search: '',
              onSearch: (_) {},
              sort: ListSort.lastWatched,
              onSort: (_) {},
            ),
            sources: const [],
            posterUrlForPath: (path) => null,
            onAddShow: () {},
            onStartWatchingNewRelease: (_) {},
            onDismissNewRelease: (_) {},
            onWatchLater: (_) {},
            onCaughtUp: (_) {},
            onMarkShowWatched: (_) {},
            onOpenSpecials: (_) {},
            onUpdateProgress: (_) {},
            onEditNotes: (_) {},
            onArchive: (_) {},
            onThereIsMore: (_) {},
            onAddMovieSource: (_) async {},
            view: WatchNowView.available,
            onViewChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, 300),
      1000,
    );
    await tester.pumpAndSettle();
    expect(refreshes, 1);
  });

  testWidgets('a card names its unwatched specials, which open Update '
      'Progress at them', (tester) async {
    // No regular episode is left, so the oldest special is Up Next, and the
    // card names the other.
    final show = LocalShow(
      id: 'specials',
      profileId: 'profile-1',
      title: 'Specials Show',
      status: 'watching',
      updatedAt: 1,
      rawJson: jsonEncode({
        'status': 'watching',
        'currentSeason': 1,
        'currentEpisode': 2,
        'tmdbData': {
          'seasons': [
            {
              'season_number': 0,
              'name': 'Specials',
              'episode_count': 2,
              'episodes': [
                {'episode_number': 1, 'air_date': '2019-06-01'},
                {'episode_number': 2, 'air_date': '2022-06-01'},
              ],
            },
            {'season_number': 1, 'episode_count': 2, 'air_date': '2020-01-01'},
          ],
        },
      }),
    );
    LocalShow? opened;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: WatchNowTabContent(
            shows: [show],
            libraryShows: [show],
            viewKey: '',
            listKey: '',
            onRefresh: () async {},
            controls: ListControls(
              search: '',
              onSearch: (_) {},
              sort: ListSort.lastWatched,
              onSort: (_) {},
            ),
            sources: const [],
            posterUrlForPath: (path) => null,
            onAddShow: () {},
            onStartWatchingNewRelease: (_) {},
            onDismissNewRelease: (_) {},
            onWatchLater: (_) {},
            onCaughtUp: (_) {},
            onMarkShowWatched: (_) {},
            onOpenSpecials: (show) => opened = show,
            onUpdateProgress: (_) {},
            onEditNotes: (_) {},
            onArchive: (_) {},
            onThereIsMore: (_) {},
            onAddMovieSource: (_) async {},
            view: WatchNowView.available,
            onViewChanged: (_) {},
          ),
        ),
      ),
    );

    expect(find.text('Up Next: Specials E1'), findsOneWidget);
    await tester.tap(find.text('1 SPECIAL'));
    expect(opened?.id, 'specials');
  });

  testWidgets('a card stays in place as its show changes, until a new visit', (
    tester,
  ) async {
    LocalShow show(String id, int episode, String status, int watchedAt) =>
        LocalShow(
          id: id,
          profileId: 'profile-1',
          title: id,
          status: status,
          updatedAt: watchedAt,
          rawJson: jsonEncode({
            'status': status,
            'currentSeason': 1,
            'currentEpisode': episode,
            'lastWatchedAt': watchedAt,
            'tmdbData': {
              'last_episode_to_air': {
                'season_number': 1,
                'episode_number': 3,
                'air_date': '2020-01-03',
              },
              'seasons': [
                {
                  'season_number': 1,
                  'episode_count': 3,
                  'air_date': '2020-01-01',
                },
              ],
            },
          }),
        );
    final watched = <String>[];
    Future<void> pump(List<LocalShow> shows, {String viewKey = 'visit'}) =>
        tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: WatchNowTabContent(
                shows: shows,
                libraryShows: shows,
                viewKey: viewKey,
                listKey: '',
                onRefresh: () async {},
                controls: ListControls(
                  search: '',
                  onSearch: (_) {},
                  sort: ListSort.lastWatched,
                  onSort: (_) {},
                ),
                sources: const [],
                posterUrlForPath: (path) => null,
                onAddShow: () {},
                onStartWatchingNewRelease: (_) {},
                onDismissNewRelease: (_) {},
                onWatchLater: (_) {},
                onCaughtUp: (_) {},
                onMarkShowWatched: (show) => watched.add(show.id),
                onOpenSpecials: (_) {},
                onUpdateProgress: (_) {},
                onEditNotes: (_) {},
                onArchive: (_) {},
                onThereIsMore: (_) {},
                onAddMovieSource: (_) async {},
                view: WatchNowView.available,
                onViewChanged: (_) {},
              ),
            ),
          ),
        );
    double top(String title) => tester.getTopLeft(find.text(title).last).dy;

    final first = show('First', 1, 'watching', 2000);
    await pump([first, show('Second', 1, 'watching', 1000)]);
    expect(top('First'), lessThan(top('Second')));

    // Watched: now the most recently watched, but still second.
    await pump([first, show('Second', 2, 'watching', 3000)]);
    expect(top('First'), lessThan(top('Second')));
    await tester.tap(find.text('Watched').last);
    expect(watched, ['Second']);

    // Watched again: out of episodes, but still listed, with nothing to mark.
    final caughtUp = show('Second', 3, 'watching', 4000);
    await pump([first, caughtUp]);
    expect(top('First'), lessThan(top('Second')));
    await tester.tap(find.widgetWithText(FilledButton, 'Caught Up'));
    expect(watched, ['Second']);

    await pump([first, caughtUp], viewKey: 'next visit');
    expect(find.text('Second'), findsNothing);
  });

  testWidgets('renders available-now and new-release cards with callbacks', (
    tester,
  ) async {
    // Tall enough to hold every card.
    tester.view.physicalSize = const Size(800, 2000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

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
        status: 'watching',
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
        status: 'completed',
        isArchived: true,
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
        status: 'completed',
        isArchived: true,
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
            libraryShows: shows,
            viewKey: '',
            listKey: '',
            onRefresh: () async {},
            controls: ListControls(
              search: '',
              onSearch: (_) {},
              sort: ListSort.lastWatched,
              onSort: (_) {},
            ),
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
            onWatchLater: (_) {},
            onCaughtUp: (_) {},
            onMarkShowWatched: (show) {
              watchedShow = show;
            },
            onOpenSpecials: (_) {},
            onUpdateProgress: (show) {
              progressShow = show;
            },
            onEditNotes: (show) {
              notesShow = show;
            },
            onArchive: (show) {},
            onThereIsMore: (_) {},
            onAddMovieSource: (name) async {},
            view: WatchNowView.available,
            onViewChanged: (view) {},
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
    expect(find.text('Ready Show'), findsWidgets);
    expect(find.text('Up Next: S2 E5'), findsOneWidget);
    expect(find.text('3 SEASONS'), findsOneWidget);
    expect(find.text('• 5 EPISODES REMAINING'), findsOneWidget);
    await tester.tap(find.byTooltip('Add title'));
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
              libraryShows: [
                bravoShow('before-pause', 'Aired Before Pause', '2026-07-01'),
                bravoShow('after-pause', 'Aired After Pause', '2026-09-01'),
              ],
              viewKey: '',
              listKey: '',
              onRefresh: () async {},
              controls: ListControls(
                search: '',
                onSearch: (_) {},
                sort: ListSort.lastWatched,
                onSort: (_) {},
              ),
              sources: sources,
              posterUrlForPath: (path) => null,
              onAddShow: () {},
              onStartWatchingNewRelease: (show) {},
              onDismissNewRelease: (show) {},
              onWatchLater: (_) {},
              onCaughtUp: (_) {},
              onMarkShowWatched: (show) {},
              onOpenSpecials: (_) {},
              onUpdateProgress: (show) {},
              onEditNotes: (show) {},
              onArchive: (show) {},
              onThereIsMore: (_) {},
              onAddMovieSource: (name) async {},
              view: WatchNowView.available,
              onViewChanged: (view) {},
            ),
          ),
        ),
      );

      expect(find.text('Aired After Pause'), findsOneWidget);
      expect(find.text('Aired Before Pause'), findsNothing);
    },
  );

  testWidgets(
    'the Movies tab lists movies by section and keeps them off Available',
    (tester) async {
      LocalShow movie(String id, String title, Map<String, Object?> tmdbData) =>
          LocalShow(
            id: id,
            profileId: 'profile-1',
            title: title,
            status: 'watching',
            updatedAt: 1782864000000,
            rawJson: jsonEncode({
              'id': id,
              'mediaType': 'movie',
              'createdAt': 1782864000000,
              'tmdbData': tmdbData,
            }),
          );
      final shows = [
        movie('on-netflix', 'Streaming Film', {
          'release_date': '2020-05-01',
          'runtime': 125,
          'watch_providers': {
            'flatrate': [
              {'provider_name': 'Netflix'},
            ],
            'rent': [
              {'provider_name': 'Apple TV'},
            ],
          },
        }),
        movie('to-rent', 'Rental Film', {
          'watch_providers': {
            'rent': [
              {'provider_name': 'Apple TV'},
            ],
          },
        }),
        movie('free', 'Free Film', {
          'watch_providers': {
            'ads': [
              {'provider_name': 'Pluto TV'},
            ],
          },
        }),
        movie('coming', 'Future Film', {'release_date': '2999-01-01'}),
      ];
      final sources = [
        const LocalSource(
          id: 'netflix',
          profileId: 'profile-1',
          name: 'Netflix',
          type: 'streaming',
          isActive: true,
          updatedAt: 1782864000000,
        ),
      ];
      var view = WatchNowView.available;
      LocalShow? watched;
      String? addedSource;
      // Tall enough to build every section of the lazy list.
      tester.view.physicalSize = const Size(800, 2000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => WatchNowTabContent(
                shows: shows,
                libraryShows: shows,
                viewKey: '',
                listKey: '',
                onRefresh: () async {},
                controls: ListControls(
                  search: '',
                  onSearch: (_) {},
                  sort: ListSort.lastWatched,
                  onSort: (_) {},
                ),
                sources: sources,
                posterUrlForPath: (path) => null,
                onAddShow: () {},
                onStartWatchingNewRelease: (show) {},
                onDismissNewRelease: (show) {},
                onWatchLater: (_) {},
                onCaughtUp: (_) {},
                onMarkShowWatched: (show) {},
                onOpenSpecials: (_) {},
                onUpdateProgress: (show) {},
                onEditNotes: (show) {},
                onArchive: (show) => watched = show,
                onThereIsMore: (_) {},
                onAddMovieSource: (name) async => addedSource = name,
                view: view,
                onViewChanged: (next) => setState(() => view = next),
              ),
            ),
          ),
        ),
      );

      expect(find.text('Streaming Film'), findsNothing);

      await tester.tap(find.text('Movies'));
      await tester.pumpAndSettle();

      expect(find.text('AVAILABLE'), findsOneWidget);
      expect(find.text('ELSEWHERE'), findsOneWidget);
      expect(find.text('COMING'), findsOneWidget);
      expect(find.text('On Netflix'), findsOneWidget);
      expect(find.text('Rent on Apple TV'), findsOneWidget);
      expect(find.text('2020 · 2H 5M'), findsOneWidget);

      await tester.tap(find.text('Watched').first);
      expect(watched?.id, 'on-netflix');

      await tester.tap(find.text('On Netflix'));
      await tester.pumpAndSettle();
      expect(find.text('Where to watch'), findsOneWidget);
      expect(find.text('YOUR SOURCE'), findsOneWidget);
      // Apple TV is a store to rent from, not a service to add.
      expect(find.text('Add as source'), findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Rent on Apple TV'));
      await tester.pumpAndSettle();
      expect(find.text('Add as source'), findsNothing);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Free on Pluto TV'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Add as source'));
      await tester.pumpAndSettle();
      expect(addedSource, 'Pluto TV');
      expect(find.text('YOUR SOURCE'), findsOneWidget);
      expect(find.text('Add as source'), findsNothing);
    },
  );

  testWidgets('the Caught Up tab groups shows and offers what each can do', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    final recent = DateTime.now().subtract(const Duration(days: 2));
    LocalShow show(
      String title, {
      int episode = 3,
      String status = 'watching',
      bool archived = false,
      Map<String, Object?>? tmdb = const {},
    }) => LocalShow(
      id: title,
      profileId: 'profile-1',
      title: title,
      status: status,
      isArchived: archived,
      updatedAt: 1,
      rawJson: jsonEncode({
        'status': status,
        'currentSeason': 1,
        'currentEpisode': episode,
        'totalSeasons': 2,
        'lastAiredDate': recent.toIso8601String().substring(0, 10),
        if (tmdb != null)
          'tmdbData': {
            'status': 'Returning Series',
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 3,
                'air_date': '2020-01-01',
              },
            ],
            ...tmdb,
          },
      }),
    );
    const ended = {'status': 'Ended'};
    final coming = show(
      'Soon',
      tmdb: {
        'next_episode_to_air': {'air_date': '2099-02-01'},
      },
    );
    final over = show('Over', tmdb: ended);
    final byHand = show('By Hand', status: 'caught-up', tmdb: null);
    final waiting = show(
      'Waiting',
      tmdb: {
        'seasons': [
          {'season_number': 1, 'episode_count': 3, 'air_date': '2020-01-01'},
          {'season_number': 2, 'episode_count': 0},
        ],
      },
    );
    final behind = show('Behind', episode: 2, tmdb: ended);
    final library = [coming, over, byHand, waiting, behind];

    final archived = <String>[];
    final more = <String>[];
    final watched = <String>[];
    var view = WatchNowView.available;
    var sort = SortList.caughtUp.choices.first;
    Future<void> pump(List<LocalShow> shows) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => WatchNowTabContent(
                shows: shows,
                libraryShows: shows,
                viewKey: '',
                listKey: '',
                onRefresh: () async {},
                controls: ListControls(
                  search: '',
                  onSearch: (_) {},
                  sort: view == WatchNowView.caughtUp
                      ? sort
                      : ListSort.lastWatched,
                  onSort: (_) {},
                ),
                sources: const [],
                posterUrlForPath: (_) => null,
                onAddShow: () {},
                onStartWatchingNewRelease: (_) {},
                onDismissNewRelease: (_) {},
                onMarkShowWatched: (show) => watched.add(show.id),
                onWatchLater: (_) {},
                onCaughtUp: (_) {},
                onOpenSpecials: (_) {},
                onUpdateProgress: (_) {},
                onEditNotes: (_) {},
                onArchive: (show) => archived.add(show.id),
                onThereIsMore: (show) => more.add(show.id),
                onAddMovieSource: (_) async {},
                view: view,
                onViewChanged: (next) => setState(() => view = next),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Finder button(String label) => find.widgetWithText(FilledButton, label);
    double top(String text) => tester.getTopLeft(find.text(text).last).dy;

    await pump(library);
    expect(find.text('Behind'), findsWidgets);
    expect(find.text('Over'), findsNothing);
    expect(find.text('NEW'), findsOneWidget);
    // Finished here, it stays and offers nothing under the same finger.
    final finished = show('Behind', tmdb: ended);
    await pump([coming, over, byHand, waiting, finished]);
    expect(find.text('NEW'), findsNothing);
    await tester.tap(button('Caught Up'));
    expect([...archived, ...watched], isEmpty);

    await tester.tap(find.text('Caught Up').first);
    await tester.pumpAndSettle();
    expect(view, WatchNowView.caughtUp);
    final order = [
      'COMING',
      'Soon',
      'NO DATE YET',
      'By Hand',
      'Waiting',
      'ENDED',
      'Behind',
      'Over',
    ];
    for (var i = 1; i < order.length; i++) {
      expect(
        top(order[i - 1]),
        lessThan(top(order[i])),
        reason: '${order[i - 1]} above ${order[i]}',
      );
    }
    expect(find.text('COMING FEB 1, 2099'), findsOneWidget);
    expect(find.text('S2 ANNOUNCED'), findsOneWidget);
    expect(find.textContaining('Up Next'), findsNothing);
    expect(find.text('NEW'), findsNothing);

    await tester.tap(button('Archive').last);
    expect(archived, ['Over']);
    await tester.tap(button("There's More"));
    expect(more, ['By Hand']);
    // Soon and Waiting have nothing to do.
    expect(button('Caught Up'), findsNWidgets(2));
    await tester.tap(button('Caught Up').first);
    await tester.tap(button('Caught Up').last);
    expect(
      [archived, more, watched],
      [
        ['Over'],
        ['By Hand'],
        isEmpty,
      ],
    );

    // What became of each shows on its card, which stays: one archived, one
    // put aside, and one with something to watch again.
    await pump([
      coming,
      show('Over', status: 'completed', archived: true, tmdb: ended),
      show('By Hand', tmdb: null),
      show('Waiting', status: 'want-to-watch'),
      finished,
    ]);
    expect(button('Archived'), findsOneWidget);
    expect(button('Want to Watch'), findsOneWidget);
    await tester.tap(button('Watched'));
    expect(watched, ['By Hand']);

    // Any other sort is one list.
    sort = ListSort.title;
    await pump([coming, over, byHand, waiting, finished]);
    expect(find.text('COMING'), findsNothing);
    expect(top('Behind'), lessThan(top('By Hand')));
    expect(top('Over'), lessThan(top('Soon')));
  });

  test('a remembered tab that is not one reads as Available', () {
    expect(WatchNowView.parse('shows'), WatchNowView.available);
    expect(WatchNowView.parse(null), WatchNowView.available);
    expect(WatchNowView.parse('caughtUp'), WatchNowView.caughtUp);
  });
}
