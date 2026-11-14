import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/home/recs_tab_content.dart';
import 'package:mytv_flutter/src/recommendations/share_import_service.dart';
import 'package:mytv_flutter/src/recommendations/add_recommendation_form.dart';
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
        tmdbId: 95396,
        title: 'Severance',
        year: '2022',
        posterUrl: 'https://image.tmdb.org/t/p/w92/severance.jpg',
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
            friendNames: const ['Sally'],
            searchShows: search,
            onSaveRecommendation: (draft) async {
              saved.add(draft);
              return saveSucceeds;
            },
            onAcceptRecommendation: (_) async => true,
            onDeleteRecommendation: (_) {},
            onMissingDetails: (_) {},
            onShare: () {},
            onOpenFriendNetwork: ([_]) {},
            checkShareCode: (_) async => const SecretMismatch(),
            importShareCode: (_) async => 0,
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

    await tester.enterText(field('Show Title'), 'Se');
    await tester.pump(const Duration(milliseconds: 500));
    expect(queries, isEmpty);

    await tester.enterText(field('Show Title'), 'Sev');
    await tester.pump(const Duration(milliseconds: 300));
    await tester.enterText(field('Show Title'), 'Seve');
    await tester.pump(const Duration(milliseconds: 500));
    expect(queries, ['Seve']);
  });

  testWidgets('picking a suggestion fills in the title and keeps the show, '
      'and saving closes the form', (tester) async {
    await pumpPage(tester);
    await tester.enterText(field('Show Title'), 'seve');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();

    await tester.tap(find.text('2022'));
    await tester.pumpAndSettle();
    expect(find.text('2022'), findsNothing);

    await tester.enterText(field('Recommended by'), ' Sally ');
    await tester.tap(find.text('Save Recommendation'));
    await tester.pumpAndSettle();

    expect(saved.single.title, 'Severance');
    expect(saved.single.recommender, 'Sally');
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
    await tester.enterText(field('Show Title'), 'seve');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2022'));
    await tester.pumpAndSettle();

    await tester.enterText(field('Show Title'), 'Severance UK');
    await tester.tap(find.text('Save Recommendation'));
    await tester.pumpAndSettle();

    expect(saved.single.title, 'Severance UK');
    expect(saved.single.tmdbId, isNull);
    expect(saved.single.posterUrl, isNull);
  });

  testWidgets('the form stays open when saving fails, and needs a title', (
    tester,
  ) async {
    await pumpPage(tester);

    await tester.tap(find.text('Save Recommendation'));
    await tester.pumpAndSettle();
    expect(saved, isEmpty);

    saveSucceeds = false;
    await tester.enterText(field('Show Title'), 'Severance');
    await tester.tap(find.text('Save Recommendation'));
    await tester.pumpAndSettle();
    expect(saved, hasLength(1));
    expect(find.text('Save Recommendation'), findsOneWidget);
  });
}
