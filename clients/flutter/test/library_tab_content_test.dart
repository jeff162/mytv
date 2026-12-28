import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/home/library_tab_content.dart';
import 'package:mytv_flutter/src/home/held_layout_builder.dart';
import 'package:mytv_flutter/src/home/list_controls_bar.dart';
import 'package:mytv_flutter/src/shows/just_watch_credit.dart';
import 'package:mytv_flutter/src/shows/list_controls.dart';
import 'package:mytv_flutter/src/local/local_models.dart';

void main() {
  Widget buildLibrary({
    required List<LocalShow> shows,
    List<LocalSource> sources = const [],
    LibraryState state = LibraryState.watching,
    ValueChanged<LibraryState>? onStateChanged,
    ValueChanged<LocalShow>? onArchiveShow,
    bool hasSuspendedShows = false,
    ValueChanged<LocalShow>? onRestoreShow,
    ValueChanged<LocalShow>? onShareShow,
    ValueChanged<LocalShow>? onDeleteShow,
    Set<String>? shareSelection,
    VoidCallback? onCancelShare,
    VoidCallback? onShareSelected,
    VoidCallback? onManageSources,
    Future<void> Function()? onRefresh,
    ListControls? controls,
    ValueChanged<LocalShow>? onStartWatching,
    ValueChanged<LocalShow>? onWatchLater,
    ValueChanged<LocalShow>? onFindOnTmdb,
    ValueChanged<LocalShow>? onOpenSpecials,
    List<HeldSection> searchable = const [],
    String viewKey = '',
    String listKey = '',
  }) {
    return MaterialApp(
      home: Scaffold(
        body: LibraryTabContent(
          hasSuspendedShows: hasSuspendedShows,
          state: state,
          onStateChanged: onStateChanged ?? (_) {},
          visibleShows: shows,
          libraryShows: [
            ...shows,
            for (final section in searchable) ...section.shows,
          ],
          viewKey: viewKey,
          listKey: listKey,
          onRefresh: onRefresh ?? () async {},
          controls:
              controls ??
              ListControls(
                search: '',
                onSearch: (_) {},
                sort: state.sortList.choices.first,
                onSort: (_) {},
              ),
          searchable: searchable,
          sources: sources,
          posterUrlForPath: (path) => path == null ? null : 'https://img$path',
          onAddShow: () {},
          onOpenSpecials: onOpenSpecials ?? (_) {},
          onUpdateProgress: (_) {},
          onArchiveShow: onArchiveShow ?? (_) {},
          onAddMovieSource: (_) async {},
          onEditNotes: (_) {},
          onFindOnTmdb: onFindOnTmdb ?? (_) {},
          onRestoreShow: onRestoreShow ?? (_) {},
          onStartWatching: onStartWatching ?? (_) {},
          onWatchLater: onWatchLater ?? (_) {},
          onShareShow: onShareShow ?? (_) {},
          onDeleteShow: onDeleteShow ?? (_) {},
          onManageSources: onManageSources ?? () {},
          shareSelection: shareSelection,
          onCancelShare: onCancelShare ?? () {},
          onShareSelected: onShareSelected ?? () {},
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
          updatedAt: 1782864000000,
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
      expect(find.text('S4 ANNOUNCED'), findsOneWidget);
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
        updatedAt: 1782864000000,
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
        updatedAt: 1782864000000,
      ),
      LocalSource(
        id: 'bravo',
        profileId: 'profile-1',
        name: 'Bravo',
        type: 'network',
        isActive: true,
        updatedAt: 1782864000000,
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
        updatedAt: 1782864000000,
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
        state: LibraryState.suspended,
        hasSuspendedShows: true,
      ),
    );

    expect(find.text('FUBOTV'), findsNWidgets(2));
    expect(find.text('Below Deck'), findsOneWidget);
    expect(find.text('BRAVO'), findsNothing);
  });

  testWidgets('suspended cards only badge episodes aired after the pause', (
    tester,
  ) async {
    // Bravo is carried by the paused fubo, so the pause date comes from the
    // carrier, not the show's own source.
    final sources = [
      LocalSource(
        id: 'fubo',
        profileId: 'profile-1',
        name: 'FuboTV',
        type: 'streaming',
        isActive: false,
        suspendedAt: 1590969600000,
        updatedAt: 1782864000000,
      ),
      LocalSource(
        id: 'bravo',
        profileId: 'profile-1',
        name: 'Bravo',
        type: 'network',
        isActive: true,
        updatedAt: 1782864000000,
        providedBySourceId: 'fubo',
      ),
    ];
    LocalShow belowDeck(String lastAiredDate) {
      return LocalShow(
        id: 'below-deck',
        profileId: 'profile-1',
        title: 'Below Deck',
        status: 'caught-up',
        service: 'Bravo',
        updatedAt: 1782864000000,
        rawJson: jsonEncode({
          'currentSeason': 1,
          'currentEpisode': 1,
          'status': 'caught-up',
          'lastAiredDate': lastAiredDate,
          'tmdbData': {
            'status': 'Returning Series',
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 2,
                'air_date': '2020-01-01',
              },
            ],
          },
        }),
      );
    }

    await tester.pumpWidget(
      buildLibrary(
        shows: [belowDeck('2020-01-08')],
        sources: sources,
        state: LibraryState.suspended,
        hasSuspendedShows: true,
      ),
    );
    expect(find.text('NEW EPISODES'), findsNothing);

    await tester.pumpWidget(
      buildLibrary(
        shows: [belowDeck('2020-07-01')],
        sources: sources,
        state: LibraryState.suspended,
        hasSuspendedShows: true,
      ),
    );
    expect(find.text('NEW EPISODES'), findsOneWidget);
  });

  testWidgets('a list shorter than the screen can be pulled to refresh', (
    tester,
  ) async {
    var refreshes = 0;
    await tester.pumpWidget(
      buildLibrary(shows: const [], onRefresh: () async => refreshes++),
    );
    await tester.fling(
      find.byType(CustomScrollView),
      const Offset(0, 300),
      1000,
    );
    await tester.pumpAndSettle();
    expect(refreshes, 1);
  });

  LocalShow titled(String title, {bool archived = false}) => LocalShow(
    id: title,
    profileId: 'profile-1',
    title: title,
    status: 'watching',
    isArchived: archived,
    updatedAt: 0,
  );

  testWidgets('Watch Later is on watching cards and Start Watching on Want to '
      'Watch, and neither on an archived one', (tester) async {
    LocalShow show(String status, {bool archived = false}) => LocalShow(
      id: status,
      profileId: 'profile-1',
      title: status,
      status: status,
      isArchived: archived,
      updatedAt: 0,
    );
    final later = <String>[];
    final started = <String>[];
    Future<void> pump(LocalShow only) => tester.pumpWidget(
      buildLibrary(
        shows: [only],
        onStartWatching: (show) => started.add(show.id),
        onWatchLater: (show) => later.add(show.id),
      ),
    );

    await pump(show('watching'));
    expect(find.text('Start Watching'), findsNothing);
    await tester.tap(find.text('Watch Later'));
    expect(later, ['watching']);

    await pump(show('want-to-watch'));
    expect(find.text('Watch Later'), findsNothing);
    await tester.tap(find.text('Start Watching'));
    expect(started, ['want-to-watch']);

    await pump(show('completed', archived: true));
    expect(find.text('Watch Later'), findsNothing);
    expect(find.text('Start Watching'), findsNothing);
  });

  testWidgets('a card names the unwatched specials, but not on Want to Watch', (
    tester,
  ) async {
    LocalShow show(String id, String status) => LocalShow(
      id: id,
      profileId: 'profile-1',
      title: id,
      status: status,
      updatedAt: 1,
      rawJson: jsonEncode({
        'status': status,
        'currentSeason': 1,
        'currentEpisode': 2,
        // Caught up, so the specials are set aside and none is Up Next.
        'lastAcknowledgedEpisode': 'S1E2',
        'tmdbData': {
          'seasons': [
            {
              'season_number': 0,
              'episode_count': 2,
              'episodes': [
                {'episode_number': 1, 'air_date': '2019-06-01'},
                {'episode_number': 2, 'air_date': '2019-07-01'},
              ],
            },
            {'season_number': 1, 'episode_count': 2, 'air_date': '2020-01-01'},
          ],
        },
      }),
    );
    LocalShow? opened;
    await tester.pumpWidget(
      buildLibrary(
        shows: [show('watching', 'watching')],
        onOpenSpecials: (show) => opened = show,
      ),
    );
    await tester.tap(find.text('2 specials'));
    expect(opened?.id, 'watching');

    await tester.pumpWidget(
      buildLibrary(
        shows: [show('later', 'want-to-watch')],
        state: LibraryState.wantToWatch,
      ),
    );
    expect(find.text('later'), findsOneWidget);
    expect(find.text('2 specials'), findsNothing);
  });

  testWidgets('a search covers every state', (tester) async {
    var search = 'bear';
    await tester.pumpWidget(
      StatefulBuilder(
        builder: (context, setState) => buildLibrary(
          shows: [titled('The Bear'), titled('Andor')],
          controls: ListControls(
            search: search,
            onSearch: (text) => setState(() => search = text),
            sort: ListSort.title,
            onSort: (_) {},
          ),
          searchable: [
            (
              key: 'Want to Watch',
              shows: [titled('The Bear'), titled('Andor')],
            ),
            (key: 'Archive', shows: [titled('Bear Park', archived: true)]),
          ],
        ),
      ),
    );
    expect(find.text('The Bear'), findsOneWidget);
    // Both states' titles are in the library, but only those listed are drawn.
    expect(find.text('Andor'), findsNothing);
    expect(find.text('WANT TO WATCH'), findsOneWidget);
    expect(find.text('ARCHIVE'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'nothing like it');
    await tester.pump();
    expect(find.text('No titles match your search.'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear search'));
    await tester.pump();
    expect(find.text('Andor'), findsOneWidget);
  });

  testWidgets('Suspended is offered while a show is suspended or it is the '
      'open state', (tester) async {
    final chosen = <LibraryState>[];
    Future<void> pump(LibraryState state, {required bool hasSuspended}) =>
        tester.pumpWidget(
          buildLibrary(
            shows: const [],
            state: state,
            hasSuspendedShows: hasSuspended,
            onStateChanged: chosen.add,
          ),
        );

    await pump(LibraryState.watching, hasSuspended: false);
    expect(find.text('Suspended'), findsNothing);
    await pump(LibraryState.suspended, hasSuspended: false);
    expect(find.text('Suspended'), findsOneWidget);
    await pump(LibraryState.watching, hasSuspended: true);
    await tester.tap(find.text('Suspended'));
    expect(chosen, [LibraryState.suspended]);
  });

  testWidgets('the state filter stays while the list scrolls', (tester) async {
    await tester.pumpWidget(
      buildLibrary(shows: [for (var i = 0; i < 12; i++) titled('Show $i')]),
    );
    final before = tester.getTopLeft(find.text('To Watch'));
    await tester.drag(find.byType(CustomScrollView), const Offset(0, -400));
    await tester.pump();
    expect(tester.getTopLeft(find.text('To Watch')), before);
  });

  testWidgets('an unwatched movie shows where to watch it and Watched, '
      'whatever source it was once watched on', (tester) async {
    LocalShow movie({required bool archived}) => LocalShow(
      id: 'movie',
      profileId: 'profile-1',
      title: 'A Movie',
      status: archived ? 'completed' : 'want-to-watch',
      service: 'Hulu',
      isArchived: archived,
      updatedAt: 0,
      rawJson: jsonEncode({
        'mediaType': 'movie',
        'tmdbData': {
          'watch_providers': {
            'flatrate': [
              {'provider_name': 'Hulu'},
            ],
          },
        },
      }),
    );
    final sources = [
      LocalSource(
        id: 'hulu',
        profileId: 'profile-1',
        name: 'Hulu',
        type: 'streaming',
        isActive: false,
        updatedAt: 0,
      ),
    ];
    final watched = <String>[];
    Future<void> pump(LocalShow only) => tester.pumpWidget(
      buildLibrary(
        shows: [only],
        sources: sources,
        state: LibraryState.all,
        onArchiveShow: (show) => watched.add(show.id),
      ),
    );

    await pump(movie(archived: false));
    expect(find.text('WATCHED ON HULU'), findsNothing);
    expect(find.text('SOURCE PAUSED'), findsNothing);
    expect(find.text('Start Watching'), findsNothing);
    expect(find.text('Archive Completed'), findsNothing);
    expect(find.byType(JustWatchCredit), findsOneWidget);
    await tester.tap(find.text('Watched'));
    expect(watched, ['movie']);
    await tester.tap(find.text('On Hulu · paused'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsOneWidget);
    await tester.tapAt(Offset.zero);
    await tester.pumpAndSettle();

    // The card stays for the visit once archived, as a watched movie's.
    await pump(movie(archived: true));
    expect(find.text('WATCHED ON HULU'), findsOneWidget);
    expect(find.text('Watched'), findsNothing);
    expect(find.text('Unarchive'), findsOneWidget);
    expect(find.byType(JustWatchCredit), findsNothing);
  });

  testWidgets('the letter strip reaches a card far outside the screen', (
    tester,
  ) async {
    final shows = [
      for (final letter in 'ABCDEFGHIJKLMNOPQRSTUVWXYZ'.split(''))
        for (var i = 0; i < 8; i++) titled('$letter show $i'),
    ];
    await tester.pumpWidget(buildLibrary(shows: shows));
    for (final letter in ['R', 'B', 'M', 'A']) {
      final strip = find.text(letter);
      await tester.tap(strip);
      await tester.pumpAndSettle();
      final card = find.text('$letter show 0');
      expect(card, findsOneWidget, reason: letter);
      // Below the pinned header, and in the top half of the screen.
      expect(tester.getTopLeft(card).dy, inInclusiveRange(100, 300));
    }
  });

  testWidgets('choosing what to list starts it at the top', (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final shows = [
      for (final letter in 'ABCDEFGHIJKLMNOPQRSTUVW'.split(''))
        for (var i = 0; i < 3; i++) titled('$letter show $i'),
      titled('The Last Thing'),
    ];
    Future<void> pump({
      String search = '',
      ListSort sort = ListSort.title,
      LibraryState state = LibraryState.watching,
      String viewKey = '',
      String listKey = '',
    }) async {
      await tester.pumpWidget(
        buildLibrary(
          shows: shows,
          state: state,
          viewKey: viewKey,
          listKey: listKey,
          controls: ListControls(
            search: search,
            onSearch: (_) {},
            sort: sort,
            onSort: (_) {},
          ),
          searchable: [(key: 'Watching', shows: shows)],
        ),
      );
      await tester.pumpAndSettle();
    }

    double offset() => tester
        .state<ScrollableState>(
          find
              .descendant(
                of: find.byType(CustomScrollView),
                matching: find.byType(Scrollable),
              )
              .first,
        )
        .position
        .pixels;
    Future<void> scrollDown() async {
      await pump();
      await tester.tap(find.text('J'));
      await tester.pumpAndSettle();
      expect(offset(), greaterThan(1000));
    }

    await scrollDown();
    // The keyboard is up, so even one result is taller than what is left.
    tester.view.viewInsets = const FakeViewPadding(bottom: 400);
    for (final search in ['t', 'the', 'the last']) {
      await pump(search: search);
      expect(offset(), 0, reason: search);
    }
    final result = tester.getTopLeft(find.text('The Last Thing')).dy;
    expect(
      result,
      greaterThan(tester.getBottomLeft(find.byType(ListControlsBar)).dy),
    );
    tester.view.viewInsets = FakeViewPadding.zero;

    await scrollDown();
    await pump(sort: ListSort.recentlyAdded);
    expect(offset(), 0, reason: 'sort');
    await scrollDown();
    await pump(state: LibraryState.archive);
    expect(offset(), 0, reason: 'state');
    await scrollDown();
    await pump(listKey: 'filtered');
    expect(offset(), 0, reason: 'filter');

    // A sync's new visit leaves the user where they have scrolled to.
    await scrollDown();
    final before = offset();
    await pump(viewKey: 'refreshed');
    expect(offset(), before);
  });

  testWidgets('source management opens from the library utility control', (
    tester,
  ) async {
    var opened = false;
    await tester.pumpWidget(
      buildLibrary(shows: const [], onManageSources: () => opened = true),
    );

    await tester.tap(find.byTooltip('Manage Sources'));
    await tester.pump();

    expect(opened, isTrue);
  });

  testWidgets('library cards expose a share action', (tester) async {
    LocalShow? sharedShow;
    final shows = [
      LocalShow(
        id: 'show-1',
        profileId: 'profile-1',
        title: 'A Good Show',
        status: 'watching',
        updatedAt: 1782864000000,
      ),
    ];

    await tester.pumpWidget(
      buildLibrary(shows: shows, onShareShow: (show) => sharedShow = show),
    );

    await tester.tap(find.text('Share'));
    await tester.pump();

    expect(sharedShow?.title, 'A Good Show');
  });

  testWidgets('share mode swaps the header and marks selected cards', (
    tester,
  ) async {
    LocalShow? toggledShow;
    var cancelled = false;
    var nextTapped = false;
    LibraryState? openedState;
    final shows = [
      for (final (id, title) in [('show-1', 'Alpha'), ('show-2', 'Beta')])
        LocalShow(
          id: id,
          profileId: 'profile-1',
          title: title,
          status: 'watching',
          updatedAt: 1782864000000,
        ),
    ];

    await tester.pumpWidget(
      buildLibrary(
        shows: shows,
        shareSelection: {'show-1'},
        onStateChanged: (state) => openedState = state,
        onShareShow: (show) => toggledShow = show,
        onCancelShare: () => cancelled = true,
        onShareSelected: () => nextTapped = true,
      ),
    );

    expect(find.text('1 Selected'), findsOneWidget);
    expect(find.text('My Library'), findsNothing);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.text('Share'), findsNothing);
    expect(find.text('Selected'), findsOneWidget);

    // The other states stay in reach, so a share can pick from any of them.
    await tester.tap(find.text('To Watch'));
    expect(openedState, LibraryState.wantToWatch);

    await tester.tap(find.text('Select'));
    expect(toggledShow?.id, 'show-2');
    await tester.tap(find.text('Next'));
    expect(nextTapped, isTrue);
    await tester.tap(find.byTooltip('Cancel sharing'));
    expect(cancelled, isTrue);
  });

  testWidgets('share mode Next does nothing with no shows selected', (
    tester,
  ) async {
    var nextTapped = false;
    await tester.pumpWidget(
      buildLibrary(
        shows: const [],
        shareSelection: const {},
        onShareSelected: () => nextTapped = true,
      ),
    );

    await tester.tap(find.text('Next'));
    expect(nextTapped, isFalse);
  });

  testWidgets('badges end level with the trash icon, which keeps a full tap '
      'area on a short card', (tester) async {
    await tester.pumpWidget(
      buildLibrary(
        state: LibraryState.archive,
        shows: [
          LocalShow(
            id: 'show-1',
            profileId: 'profile-1',
            title: 'Short Card',
            status: 'completed',
            isArchived: true,
            updatedAt: 1782864000000,
          ),
        ],
      ),
    );

    final icon = find.byIcon(Icons.delete_outline);
    final delete = find.byTooltip('Delete from history');
    final badge = find
        .ancestor(
          of: find.text('COMPLETED').last,
          matching: find.byType(Container),
        )
        .first;
    expect(
      tester.getTopRight(badge).dx,
      moreOrLessEquals(tester.getTopRight(icon).dx, epsilon: 1),
    );
    expect(
      tester.getTopLeft(delete).dy,
      greaterThanOrEqualTo(tester.getBottomLeft(badge).dy),
    );
    expect(tester.getSize(delete).height, greaterThanOrEqualTo(44));
  });

  testWidgets('library cards route delete action', (tester) async {
    LocalShow? deletedShow;
    final shows = [
      LocalShow(
        id: 'show-1',
        profileId: 'profile-1',
        title: 'Delete Candidate',
        status: 'watching',
        updatedAt: 1782864000000,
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

    await tester.tap(find.byTooltip('Delete from history'));
    await tester.pump();
    expect(deletedShow, isNull);

    await tester.tap(find.byTooltip('Tap again to delete'));
    await tester.pump();
    expect(deletedShow?.title, 'Delete Candidate');
  });

  testWidgets('library delete confirmation expires after three seconds', (
    tester,
  ) async {
    LocalShow? deletedShow;
    await tester.pumpWidget(
      buildLibrary(
        shows: [
          LocalShow(
            id: 'show-1',
            profileId: 'profile-1',
            title: 'Delete Candidate',
            status: 'watching',
            updatedAt: 1782864000000,
          ),
        ],
        onDeleteShow: (show) {
          deletedShow = show;
        },
      ),
    );

    await tester.tap(find.byTooltip('Delete from history'));
    await tester.pump(const Duration(seconds: 4));

    await tester.tap(find.byTooltip('Delete from history'));
    await tester.pump();
    expect(deletedShow, isNull);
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
        updatedAt: 1782864000000,
      ),
    ];

    await tester.pumpWidget(
      buildLibrary(
        shows: shows,
        state: LibraryState.archive,
        onRestoreShow: (show) {
          restoredShow = show;
        },
      ),
    );

    await tester.tap(find.text('Unarchive'));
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
        updatedAt: 1782864000000,
        rawJson: jsonEncode({'lastWatchedAt': 1782950400000}),
      ),
      LocalShow(
        id: 'complete',
        profileId: 'profile-1',
        title: 'Completed Show',
        status: 'completed',
        isArchived: true,
        updatedAt: 1782864000000,
      ),
    ];

    await tester.pumpWidget(
      buildLibrary(shows: shows, state: LibraryState.archive),
    );

    expect(find.text('FINISHED EARLY'), findsOneWidget);
    expect(find.text('COMPLETED'), findsWidgets);
    expect(find.text('Early Archive'), findsOneWidget);
    expect(find.text('Completed Show'), findsOneWidget);
  });

  testWidgets('an archived show is badged with the status it was archived '
      'with', (tester) async {
    LocalShow archivedShow(String status, int episode) {
      return LocalShow(
        id: status,
        profileId: 'profile-1',
        title: 'Show $status',
        status: status,
        isArchived: true,
        updatedAt: 1782864000000,
        rawJson: jsonEncode({
          'currentSeason': 1,
          'currentEpisode': episode,
          'tmdbData': {
            'status': 'Ended',
            'seasons': [
              {
                'season_number': 1,
                'episode_count': 8,
                'air_date': '2024-01-01',
              },
            ],
          },
        }),
      );
    }

    // Completed while new episodes later aired: still Completed, matching
    // its group.
    await tester.pumpWidget(
      buildLibrary(
        shows: [archivedShow('completed', 5)],
        state: LibraryState.archive,
      ),
    );
    expect(find.text('ARCHIVED'), findsNothing);
    // One for the "Completed" group header, one for the badge.
    expect(find.text('COMPLETED'), findsNWidgets(2));

    await tester.pumpWidget(
      buildLibrary(
        shows: [archivedShow('archived', 8)],
        state: LibraryState.archive,
      ),
    );
    expect(find.text('ARCHIVED'), findsOneWidget);
    expect(find.text('COMPLETED'), findsNothing);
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
        updatedAt: 1782864000000,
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
      buildLibrary(shows: shows, state: LibraryState.archive),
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
        updatedAt: 1782864000000,
        rawJson: jsonEncode({
          'rating': 2,
          'comments': 'A favorite finale.',
          'lastWatchedAt': 1782993600000,
        }),
      ),
    ];

    await tester.pumpWidget(
      buildLibrary(shows: shows, state: LibraryState.archive),
    );

    expect(find.text('Reviewed Show'), findsOneWidget);
    expect(find.text('Last watched: Jul 2, 2026'), findsOneWidget);
    expect(find.text('"A favorite finale."'), findsOneWidget);
    expect(find.byIcon(Icons.star_rounded), findsNWidgets(2));
  });

  testWidgets('only a title with no TMDB id offers Find on TMDB', (
    tester,
  ) async {
    LocalShow titled(String id, Map<String, Object?> payload) => LocalShow(
      id: id,
      profileId: 'profile-1',
      title: id,
      status: 'watching',
      updatedAt: 1782864000000,
      rawJson: jsonEncode(payload),
    );
    final found = <String>[];
    await tester.pumpWidget(
      buildLibrary(
        shows: [
          titled('typed', {}),
          titled('known', {'tmdbId': 5}),
        ],
        onFindOnTmdb: (show) => found.add(show.id),
      ),
    );
    await tester.tap(find.text('Find on TMDB'));
    expect(found, ['typed']);
  });
}
