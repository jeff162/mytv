import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/recommended_by_field.dart';
import 'package:mytv_flutter/src/shows/add_show_dialog.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_models.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_service.dart';

LocalSource _source(String name) => LocalSource(
  id: name.toLowerCase(),
  profileId: 'profile-1',
  name: name,
  type: 'streaming',
  isActive: true,
  updatedAt: 1782864000000,
);

const _result = TmdbSearchResult(
  mediaType: MediaType.tv,
  tmdbId: 42,
  title: 'Better Things',
  year: '2016',
  posterUrl: null,
);

/// Specials first in TMDB's list, a season with its episodes stored, and
/// one with only a count, as `fetchTitleBundle` leaves seasons it skipped.
Map<String, Object?> _details({List<String> providers = const ['Hulu']}) => {
  'name': 'Better Things',
  'overview': 'A working actress raises three daughters.',
  'watch_providers': {
    'flatrate': [
      for (final (index, name) in providers.indexed)
        {'provider_name': name, 'display_priority': index},
    ],
  },
  'seasons': [
    {
      'season_number': 0,
      'name': 'Specials',
      'episode_count': 1,
      'air_date': '2015-06-01',
    },
    {
      'season_number': 1,
      'name': 'Season 1',
      'episode_count': 2,
      'air_date': '2016-09-08',
      'episodes': [
        {'episode_number': 1, 'name': 'Pilot', 'air_date': '2016-09-08'},
        {'episode_number': 2, 'name': 'Period', 'air_date': '2016-09-15'},
      ],
    },
    {
      'season_number': 2,
      'name': 'Season 2',
      'episode_count': 2,
      'air_date': '2017-09-14',
    },
  ],
};

const _movie = TmdbSearchResult(
  mediaType: MediaType.movie,
  tmdbId: 42,
  title: 'Better Things',
  year: '1999',
  posterUrl: null,
);

/// A movie's stored details: no seasons, providers from every kind.
Map<String, Object?> _movieDetails() => {
  'title': 'Better Things',
  'overview': 'A film that shares its name with a series.',
  'release_date': '1999-05-01',
  'watch_region': 'US',
  'watch_providers': {
    'flatrate': [
      {'provider_name': 'Hulu', 'display_priority': 1},
    ],
  },
};

class _Harness {
  CreateShowRequest? request;
  final fetchedSeasons = <int>[];
  final fetchedBundles = <(MediaType, int)>[];
  final searches = <String>[];
}

Future<_Harness> _open(
  WidgetTester tester, {
  bool search = true,
  List<TmdbSearchResult> results = const [_result],
  Map<String, Object?>? details,
  Map<String, Object?>? movieDetails,
  List<LocalSource>? sources,
  Map<String, String> tracked = const {},
  List<LibraryTitle> libraryTitles = const [],
  Object? searchError,
  RecommendedByContext? recommendedBy,
}) async {
  final harness = _Harness();
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => FilledButton(
            onPressed: () async {
              harness.request = await showCreateShowDialog(
                context: context,
                searchShows: search
                    ? (query) async {
                        harness.searches.add(query);
                        if (searchError != null) throw searchError;
                        return results;
                      }
                    : null,
                fetchBundle: (mediaType, tmdbId) async {
                  harness.fetchedBundles.add((mediaType, tmdbId));
                  return TmdbShowBundle(
                    tmdbId: tmdbId,
                    rawDetails: mediaType == MediaType.movie
                        ? movieDetails ?? _movieDetails()
                        : details ?? _details(),
                    posterUrl: null,
                  );
                },
                fetchSeasonEpisodes: (tmdbId, season) async {
                  harness.fetchedSeasons.add(season);
                  return [
                    {
                      'episode_number': 1,
                      'name': 'Episode 1',
                      'air_date': '2017-09-14',
                    },
                    {
                      'episode_number': 2,
                      'name': 'Finale',
                      'air_date': '2017-09-21',
                    },
                  ];
                },
                sources: sources ?? [_source('Hulu'), _source('Netflix')],
                trackedStatusByTitle: tracked,
                libraryTitles: libraryTitles,
                recommendedBy: recommendedBy,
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

Future<void> _typeAndWait(WidgetTester tester, String text) async {
  await tester.enterText(find.byType(TextField).first, text);
  await tester.pump(const Duration(milliseconds: 400));
  await tester.pumpAndSettle();
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _pick(WidgetTester tester, Finder dropdown, String item) async {
  await _tap(tester, dropdown);
  await tester.tap(find.text(item).last);
  await tester.pumpAndSettle();
}

/// The add button, which names where the title goes.
final _addButton = find.byWidgetPredicate(
  (widget) =>
      widget is Text &&
      (widget.data == 'WANT TO WATCH' || widget.data == 'ADD TO WATCHING'),
);

void main() {
  // A missing or refused key is something the user can put right, so each
  // says so rather than the general failure; anything else TMDB answers
  // stays general.
  testWidgets('a missing or refused TMDB key is named, apart from other '
      'failures', (tester) async {
    Future<String> messageFor(Object error) async {
      await tester.pumpWidget(const SizedBox());
      await _open(tester, searchError: error);
      await _typeAndWait(tester, 'Better');
      final note = find.textContaining('enter the title manually');
      expect(note, findsOneWidget);
      return (tester.widget<Text>(note)).data!;
    }

    final missing = await messageFor(
      TmdbServiceException('not configured', keyMissing: true),
    );
    final refused = await messageFor(
      TmdbServiceException('TMDB request failed: 401', statusCode: 401),
    );
    final failed = await messageFor(
      TmdbServiceException('TMDB request failed: 500', statusCode: 500),
    );
    final offline = await messageFor(
      const SocketException('Failed host lookup'),
    );
    expect({missing, refused, failed, offline}, hasLength(4));
    expect(missing, contains('No TMDB API key'));
    expect(refused, contains("didn't accept"));
  });

  testWidgets('without TMDB, search says so plainly and Enter opens Manual '
      'Entry, which still saves', (tester) async {
    final harness = await _open(
      tester,
      searchError: const SocketException('Failed host lookup'),
    );
    await _typeAndWait(tester, 'Better');

    expect(
      find.text("Can't reach TMDB. You can still enter the title manually."),
      findsOneWidget,
    );
    expect(find.textContaining('SocketException'), findsNothing);

    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(
      find.text("Can't reach TMDB. You can still enter the title manually."),
      findsOneWidget,
    );
    expect(find.text('Better'), findsOneWidget);

    await _tap(tester, _addButton);
    expect(harness.request?.title, 'Better');
    expect(harness.request?.tmdbBundle, isNull);
  });

  testWidgets('a picked result starts at its first regular season, with the '
      'one matching source picked', (tester) async {
    final harness = await _open(tester);
    await _typeAndWait(tester, 'bet');
    await _tap(tester, find.text('Better Things'));

    expect(find.text('BETTER THINGS'), findsOneWidget);
    expect(find.text('Season 1 (2016)'), findsOneWidget);
    expect(find.text('Hulu'), findsOneWidget);

    await _tap(tester, _addButton);

    final request = harness.request!;
    expect(request.title, 'Better Things');
    expect(request.service, 'Hulu');
    expect(request.status, 'want-to-watch');
    expect(request.tmdbBundle?.tmdbId, 42);
    expect(request.payloadUpdates['currentSeason'], 1);
    expect(request.payloadUpdates['currentEpisode'], 0);
    // The latest aired episode is acknowledged so the show is not new.
    expect(request.payloadUpdates['lastAcknowledgedEpisode'], 'S2E2');
  });

  testWidgets('a season with only a count loads its episodes, and they are '
      'saved with the show', (tester) async {
    final harness = await _open(tester);
    await _typeAndWait(tester, 'bet');
    await _tap(tester, find.text('Better Things'));
    expect(harness.fetchedSeasons, isEmpty);

    await _pick(
      tester,
      find.byType(DropdownButtonFormField<int>).first,
      'Season 2 (2017)',
    );
    expect(harness.fetchedSeasons, [2]);
    await _pick(
      tester,
      find.byType(DropdownButtonFormField<int>).last,
      'Ep 2: Finale',
    );
    await _tap(tester, _addButton);

    final request = harness.request!;
    expect(request.payloadUpdates['currentSeason'], 2);
    expect(request.payloadUpdates['currentEpisode'], 2);
    final seasons = request.tmdbBundle!.rawDetails['seasons'] as List;
    expect((seasons[2] as Map)['episodes'], hasLength(2));
  });

  testWidgets('Start Watching adds a show not started as watching', (
    tester,
  ) async {
    final harness = await _open(tester, search: false);
    await tester.enterText(find.byType(TextField).first, 'By Hand');
    await tester.pump();
    await _tap(tester, find.text('START WATCHING'));
    expect(harness.request!.status, 'watching');
  });

  testWidgets("I'm Caught Up saves the latest aired episode", (tester) async {
    final harness = await _open(tester);
    await _typeAndWait(tester, 'bet');
    await _tap(tester, find.text('Better Things'));
    await _tap(tester, find.byType(Switch));
    await _tap(tester, _addButton);

    final request = harness.request!;
    expect(request.status, 'watching');
    expect(request.payloadUpdates['currentSeason'], 2);
    expect(request.payloadUpdates['currentEpisode'], 2);
  });

  testWidgets('with several matching sources no service is picked', (
    tester,
  ) async {
    final harness = await _open(
      tester,
      details: _details(providers: ['Hulu', 'Netflix']),
    );
    await _typeAndWait(tester, 'bet');
    await _tap(tester, find.text('Better Things'));
    expect(find.text('Select a service...'), findsOneWidget);

    await _tap(tester, _addButton);
    expect(harness.request!.service, isNull);
  });

  testWidgets('a search with no match goes to manual entry with the title', (
    tester,
  ) async {
    final harness = await _open(tester, results: const []);
    await tester.enterText(find.byType(TextField).first, 'Homemade');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();

    expect(find.text('Manual Entry'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Homemade'), findsOneWidget);
    await tester.enterText(find.widgetWithText(TextField, 'Season #'), '3');
    await tester.enterText(find.widgetWithText(TextField, 'Not started'), '4');
    await _tap(tester, _addButton);

    final request = harness.request!;
    expect(request.title, 'Homemade');
    expect(request.tmdbBundle, isNull);
    expect(request.payloadUpdates, {'currentSeason': 3, 'currentEpisode': 4});
  });

  testWidgets('without search, Add Show opens on manual entry and needs a '
      'title', (tester) async {
    final harness = await _open(tester, search: false);
    expect(find.text('Manual Entry'), findsOneWidget);

    await _tap(tester, _addButton);
    expect(harness.request, isNull);
    expect(find.text('Manual Entry'), findsOneWidget);

    await tester.enterText(find.widgetWithText(TextField, 'Title...'), 'Mine');
    await tester.pump();
    await _tap(tester, _addButton);
    expect(harness.request!.title, 'Mine');
  });

  // A show added on a friend's word records who and why from the start.
  testWidgets('Add Show saves who recommended it and notes', (tester) async {
    final harness = await _open(
      tester,
      search: false,
      recommendedBy: RecommendedByContext(
        contacts: const [
          LocalContact(id: 'c-sid', profileId: 'me', name: 'Sid', updatedAt: 1),
        ],
        recommenders: const [],
        titleOf: (_) => null,
        addFriend: (_) async => null,
        linkRows: (_, _) async {},
      ),
    );
    await tester.enterText(find.widgetWithText(TextField, 'Title...'), 'Mine');
    final recommendedBy = find.widgetWithText(TextField, 'Recommended by');
    await tester.ensureVisible(recommendedBy);
    await tester.tap(recommendedBy);
    await tester.enterText(recommendedBy, 'si');
    await tester.pump();
    final sid = find.widgetWithText(ListTile, 'Sid');
    await tester.ensureVisible(sid);
    await tester.pump();
    await tester.tap(sid);
    await tester.pump();
    final notes = find.widgetWithText(TextField, "Why it's worth watching...");
    await tester.ensureVisible(notes);
    await tester.enterText(notes, 'Sid swears by it');
    await _tap(tester, _addButton);
    expect(harness.request!.recommenders, [(contactId: 'c-sid', name: 'Sid')]);
    expect(harness.request!.payloadUpdates['comments'], 'Sid swears by it');
  });

  testWidgets('tracked results are badged, wait behind See all, and cannot '
      'be picked', (tester) async {
    final harness = await _open(
      tester,
      results: const [
        TmdbSearchResult(
          mediaType: MediaType.tv,
          tmdbId: 1,
          title: 'Tracked Watching',
          year: '2020',
          posterUrl: null,
        ),
        TmdbSearchResult(
          mediaType: MediaType.tv,
          tmdbId: 2,
          title: 'Tracked Completed',
          year: '2021',
          posterUrl: null,
        ),
        TmdbSearchResult(
          mediaType: MediaType.tv,
          tmdbId: 3,
          title: 'New One',
          year: '2022',
          posterUrl: null,
        ),
      ],
      tracked: const {'tv:1': 'watching', 'tv:2': 'completed'},
    );
    await _typeAndWait(tester, 'sh');
    expect(find.text('New One'), findsNothing, reason: 'needs 3 characters');

    await _typeAndWait(tester, 'show');
    expect(find.text('New One'), findsOneWidget);
    expect(find.text('Tracked Watching'), findsNothing);
    await _tap(tester, find.text('SEE ALL 3 RESULTS'));
    expect(find.text('TRACKING'), findsOneWidget);
    expect(find.text('COMPLETED'), findsOneWidget);

    await _tap(tester, find.text('Tracked Watching'));
    expect(find.text('Search shows and movies'), findsOneWidget);
    expect(harness.request, isNull);
  });

  testWidgets('a picked movie opens that movie, with no position, service '
      'or Caught Up, and saves as a movie', (tester) async {
    final harness = await _open(tester, results: const [_result, _movie]);
    await _typeAndWait(tester, 'bet');
    expect(find.text('TV'), findsOneWidget);
    expect(find.text('MOVIE'), findsOneWidget);
    expect(find.text('1999'), findsOneWidget);

    await _tap(tester, find.text('1999'));
    expect(harness.fetchedBundles, [(MediaType.movie, 42)]);
    expect(find.text('BETTER THINGS'), findsOneWidget);
    expect(find.text('MOVIE'), findsOneWidget);
    expect(find.text('SEASON'), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(find.text('Hulu'), findsNothing, reason: 'no service picker');

    await _tap(tester, _addButton);
    final request = harness.request!;
    expect(request.mediaType, MediaType.movie);
    expect(request.title, 'Better Things');
    expect(request.service, isNull);
    expect(request.status, 'want-to-watch');
    expect(request.tmdbBundle?.tmdbId, 42);
    expect(request.payloadUpdates, {'currentSeason': 1, 'currentEpisode': 0});
  });

  testWidgets('a tracked show does not mark the movie with its TMDB id', (
    tester,
  ) async {
    final harness = await _open(
      tester,
      results: const [_result, _movie],
      tracked: const {'tv:42': 'watching'},
    );
    await _typeAndWait(tester, 'bet');
    await _tap(tester, find.text('SEE ALL 2 RESULTS'));
    expect(find.text('TRACKING'), findsOneWidget);

    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(harness.fetchedBundles, [(MediaType.movie, 42)]);
  });

  testWidgets('Enter opens from results already loaded for the same text, '
      'and searches when the text has changed', (tester) async {
    final harness = await _open(tester);
    await _typeAndWait(tester, 'better');
    expect(harness.searches, ['better']);

    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(harness.searches, [
      'better',
    ], reason: 'the loaded results answer it');
    expect(harness.fetchedBundles, [(MediaType.tv, 42)]);

    await _tap(tester, find.text('BACK'));
    await tester.enterText(find.byType(TextField).first, 'better things');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(harness.searches, ['better', 'better things']);
    expect(harness.fetchedBundles, [(MediaType.tv, 42), (MediaType.tv, 42)]);
  });

  testWidgets('manual entry saves the chosen type, and points out only a '
      'title of that type', (tester) async {
    final harness = await _open(
      tester,
      search: false,
      libraryTitles: const [(title: 'Fargo', mediaType: MediaType.tv)],
    );
    await tester.enterText(find.widgetWithText(TextField, 'Title...'), 'Fargo');
    await tester.pump();
    expect(
      find.text('You already have a show called “Fargo”.'),
      findsOneWidget,
    );

    await _tap(tester, find.text('Movie'));
    expect(find.textContaining('You already have'), findsNothing);
    expect(find.widgetWithText(TextField, 'Season #'), findsNothing);

    await _tap(tester, _addButton);
    final request = harness.request!;
    expect(request.mediaType, MediaType.movie);
    expect(request.tmdbBundle, isNull);
    expect(request.service, isNull);
    expect(request.payloadUpdates, {'currentSeason': 1, 'currentEpisode': 0});
  });

  testWidgets('a title entered by hand after Back takes nothing from the '
      'result it left', (tester) async {
    final harness = await _open(tester);
    await _typeAndWait(tester, 'bet');
    await _tap(tester, find.text('Better Things'));
    await _tap(tester, find.text('BACK'));
    await _tap(tester, find.text('SKIP SEARCH AND ENTER MANUALLY'));
    await tester.enterText(find.widgetWithText(TextField, 'Title...'), 'Mine');
    await _tap(tester, find.text('Movie'));
    await _tap(tester, _addButton);

    final request = harness.request!;
    expect(request.mediaType, MediaType.movie);
    expect(request.tmdbBundle, isNull);
  });

  test('tracked labels name each library status', () {
    expect(trackedShowLabel('watching'), 'Tracking');
    expect(trackedShowLabel('want-to-watch'), 'Want to Watch');
    expect(trackedShowLabel('archived'), 'Archived');
    expect(trackedShowLabel('completed'), 'Completed');
  });
}
