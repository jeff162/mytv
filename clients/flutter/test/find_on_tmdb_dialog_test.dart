import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/find_on_tmdb_dialog.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_models.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_service.dart';

TmdbSearchResult _result(
  int id,
  String title, {
  MediaType mediaType = MediaType.tv,
}) => TmdbSearchResult(
  mediaType: mediaType,
  tmdbId: id,
  title: title,
  year: '2020',
  posterUrl: null,
);

LocalShow _show({int season = 1, int episode = 2, String? service}) =>
    LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'fjord',
      status: 'watching',
      service: service,
      updatedAt: 1,
      rawJson: jsonEncode({
        'mediaType': 'tv',
        'currentSeason': season,
        'currentEpisode': episode,
      }),
    );

const _details = <String, Object?>{
  'id': 1,
  'name': 'Fjord Line',
  'first_air_date': '2020-01-01',
  'watch_region': 'US',
  'watch_providers': {
    'flatrate': [
      {'provider_name': 'Hulu', 'display_priority': 1},
    ],
  },
  'seasons': [
    {'season_number': 1, 'episode_count': 4, 'air_date': '2020-01-01'},
  ],
};

void main() {
  late TmdbMatch? match;
  late List<String> searches;

  Future<void> open(
    WidgetTester tester, {
    LocalShow? show,
    List<TmdbSearchResult>? results,
    Object? searchError,
  }) async {
    match = null;
    searches = [];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () async {
                match = await showFindOnTmdbDialog(
                  context: context,
                  title: 'fjord',
                  mediaType: MediaType.tv,
                  search: (query) async {
                    searches.add(query);
                    if (searchError != null) throw searchError;
                    return results ??
                        [
                          _result(1, 'Fjord Line'),
                          _result(2, 'Fjord Film', mediaType: MediaType.movie),
                          _result(3, 'Fjord Owned'),
                        ];
                  },
                  fetchBundle: (_, tmdbId) async => TmdbShowBundle(
                    tmdbId: tmdbId,
                    rawDetails: _details,
                    posterUrl: null,
                  ),
                  takenLabel: (result) =>
                      result.tmdbId == 3 ? 'Archived' : null,
                  show: show,
                  sources: const [
                    LocalSource(
                      id: 'hulu',
                      profileId: 'profile-1',
                      name: 'Hulu',
                      type: 'streaming',
                      isActive: true,
                      updatedAt: 1,
                    ),
                  ],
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
  }

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  testWidgets('searches the typed title, for titles of its type not had yet', (
    tester,
  ) async {
    await open(tester, show: _show());
    expect(searches, ['fjord']);
    expect(find.text('Fjord Film'), findsNothing);

    expect(find.text('ARCHIVED'), findsOneWidget);
    await tap(tester, 'Fjord Owned');
    expect(find.text('Use This Title'), findsNothing);
  });

  testWidgets('shows what stays, and saves with the one service it is on', (
    tester,
  ) async {
    await open(tester, show: _show());
    await tap(tester, 'Fjord Line');
    expect(
      find.text(
        'Your progress (S1 E2), rating and notes stay. Up Next: S1 E3.',
      ),
      findsOneWidget,
    );
    await tap(tester, 'Use This Title');
    expect(match?.bundle.tmdbId, 1);
    expect(match?.service, 'Hulu');
  });

  testWidgets('a service the show has is not asked for', (tester) async {
    await open(tester, show: _show(service: 'Netflix'));
    await tap(tester, 'Fjord Line');
    await tap(tester, 'Use This Title');
    expect(match?.service, isNull);
  });

  testWidgets('says when TMDB does not list the position', (tester) async {
    await open(tester, show: _show(season: 3));
    await tap(tester, 'Fjord Line');
    expect(find.textContaining("doesn't list the episode"), findsOneWidget);
    expect(find.textContaining('Up Next'), findsNothing);
  });

  testWidgets('a recommendation keeps its people and notes', (tester) async {
    await open(tester);
    await tap(tester, 'Fjord Line');
    expect(find.text('Who recommended it and the notes stay.'), findsOneWidget);
    await tap(tester, 'Use This Title');
    expect(match?.service, isNull);
  });

  testWidgets('says when there is no TMDB key', (tester) async {
    await open(
      tester,
      searchError: TmdbServiceException('no key', keyMissing: true),
    );
    expect(
      find.text(
        'No TMDB API key on this device. Add one in Local Configuration to '
        'search.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('says when no title of its type is found', (tester) async {
    await open(tester, results: const []);
    expect(find.text('No shows found. Try another spelling.'), findsOneWidget);
  });
}
