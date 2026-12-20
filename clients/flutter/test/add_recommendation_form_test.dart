import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/home/recs_tab_content.dart';
import 'package:mytv_flutter/src/recommendations/share_import_service.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/add_recommendation_form.dart';
import 'package:mytv_flutter/src/recommendations/recommended_by_field.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_models.dart';

void main() {
  late List<String> queries;
  late List<RecommendationDraft> saved;
  late bool saveSucceeds;

  setUp(() {
    queries = [];
    saved = [];
    saveSucceeds = true;
  });

  Future<List<TmdbSearchResult>> search(String query) async {
    queries.add(query);
    return const [
      TmdbSearchResult(
        mediaType: MediaType.tv,
        tmdbId: 95396,
        title: 'Severance',
        year: '2022',
        posterUrl: 'https://image.tmdb.org/t/p/w92/severance.jpg',
      ),
      TmdbSearchResult(
        mediaType: MediaType.movie,
        tmdbId: 95396,
        title: 'Severance',
        year: '2006',
        posterUrl: null,
      ),
    ];
  }

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RecsTabContent(
            recommendations: const [],
            shows: const [],
            sources: const [],
            posterUrlForPath: (_) => null,
            recommendedBy: RecommendedByContext(
              contacts: const [
                LocalContact(
                  id: 'c-sally',
                  profileId: 'me',
                  name: 'Sally',
                  updatedAt: 1,
                ),
              ],
              recommenders: const [],
              titleOf: (_) => null,
              addFriend: (_) async => null,
              linkRows: (_, _) async {},
            ),
            searchShows: search,
            onSaveRecommendation: (draft) async {
              saved.add(draft);
              return saveSucceeds;
            },
            onAcceptRecommendation: (_) async => true,
            onDeleteRecommendation: (_) {},
            onMissingDetails: (_) {},
            onFindOnTmdb: (_) {},
            onShare: () {},
            onOpenFriendNetwork: ([_]) {},
            checkShareCode: (_) async => const DamagedShareCode(),
            onAddSource: (_) async {},
            importShareCode: (_) async => 0,
            checkFriendInvite: (_) async => null,
            householdInbox: const [],
            onAcceptInboxItem: (_) {},
            onDeclineInboxItem: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('Add Recommendation'));
    await tester.pumpAndSettle();
  }

  Finder field(String hint) => find.widgetWithText(TextField, hint);

  // The web searches 400 ms after typing stops, from three characters.
  testWidgets('searches after a pause once three characters are typed', (
    tester,
  ) async {
    await pumpPage(tester);

    await tester.enterText(field('Title'), 'Se');
    await tester.pump(const Duration(milliseconds: 500));
    expect(queries, isEmpty);

    await tester.enterText(field('Title'), 'Sev');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(field('Title'), 'Seve');
    await tester.pump(const Duration(milliseconds: 500));
    expect(queries, ['Seve']);
  });

  testWidgets('picking a suggestion fills in the title and keeps the show, '
      'and saving closes the form', (tester) async {
    await pumpPage(tester);
    await tester.enterText(field('Title'), 'seve');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    await tester.tap(find.text('2022'));
    await tester.pumpAndSettle();
    expect(find.text('2022'), findsNothing);

    // Picked from the friends listed as the name is typed.
    await tester.enterText(field('Recommended by'), 'sal');
    await tester.pump();
    await tester.tap(find.widgetWithText(ListTile, 'Sally'));
    await tester.pump();
    // Typed and not entered, so kept as text.
    await tester.enterText(field('Add someone else'), ' Uncle Bob ');
    await tester.tap(find.text('Save Recommendation'));
    await tester.pumpAndSettle();

    expect(saved.single.title, 'Severance');
    expect(saved.single.recommenders, [
      (contactId: 'c-sally', name: 'Sally'),
      (contactId: null, name: 'Uncle Bob'),
    ]);
    expect(saved.single.service, isNull);
    expect(saved.single.notes, isNull);
    expect(saved.single.tmdbId, 95396);
    expect(
      saved.single.posterUrl,
      'https://image.tmdb.org/t/p/w500/severance.jpg',
    );
    expect(find.text('Save Recommendation'), findsNothing);
  });

  testWidgets('editing the title after picking a suggestion drops the show', (
    tester,
  ) async {
    await pumpPage(tester);
    await tester.enterText(field('Title'), 'seve');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2022'));
    await tester.pumpAndSettle();

    await tester.enterText(field('Title'), 'Severance UK');
    await tester.tap(find.text('Save Recommendation'));
    await tester.pumpAndSettle();

    expect(saved.single.title, 'Severance UK');
    expect(saved.single.tmdbId, isNull);
    expect(saved.single.posterUrl, isNull);
  });

  testWidgets('a picked movie saves as a movie, and a typed title saves the '
      'type chosen for it', (tester) async {
    await pumpPage(tester);
    expect(find.text('TV'), findsOneWidget, reason: 'the type choice');
    await tester.enterText(field('Title'), 'seve');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(find.text('MOVIE'), findsOneWidget);

    await tester.tap(find.text('2006'));
    await tester.pumpAndSettle();
    expect(find.text('Movie'), findsNothing, reason: 'the pick sets the type');
    await tester.tap(find.text('Save Recommendation'));
    await tester.pumpAndSettle();
    expect(saved.single.mediaType, MediaType.movie);
    expect(saved.single.tmdbId, 95396);

    await tester.tap(find.byTooltip('Add Recommendation'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Movie'));
    await tester.pump();
    await tester.enterText(field('Title'), 'Home video');
    await tester.tap(find.text('Save Recommendation'));
    await tester.pumpAndSettle();
    expect(saved.last.mediaType, MediaType.movie);
    expect(saved.last.tmdbId, isNull);
  });

  testWidgets('the form stays open when saving fails, and needs a title', (
    tester,
  ) async {
    await pumpPage(tester);

    await tester.tap(find.text('Save Recommendation'));
    await tester.pumpAndSettle();
    expect(saved, isEmpty);

    saveSucceeds = false;
    await tester.enterText(field('Title'), 'Severance');
    await tester.tap(find.text('Save Recommendation'));
    await tester.pumpAndSettle();
    expect(saved, hasLength(1));
    expect(find.text('Save Recommendation'), findsOneWidget);
  });
}
