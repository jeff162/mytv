import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/recommendation_dialogs.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_models.dart';

void main() {
  testWidgets('create recommendation dialog returns fields', (tester) async {
    RecommendationDialogRequest? request;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showCreateRecommendationDialog(
                    context: context,
                    searchShows: (query) async {
                      expect(query, 'sever');
                      return const [
                        TmdbSearchResult(
                          tmdbId: 55,
                          title: 'Severance',
                          year: '2022',
                          posterUrl: null,
                        ),
                      ];
                    },
                    fetchShowBundle: (tmdbId) async {
                      expect(tmdbId, 55);
                      return const TmdbShowBundle(
                        tmdbId: 55,
                        rawDetails: {'name': 'Severance'},
                        suggestedService: 'Apple TV+',
                        posterUrl: null,
                      );
                    },
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'sever');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Severance'), findsOneWidget);
    expect(find.text('2022'), findsOneWidget);

    await tester.tap(find.text('Severance'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, 'Recommender (optional)'),
      'Alice',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Notes (optional)'),
      'Office dread, but pretty.',
    );
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.title, 'Severance');
    expect(request!.recommender, 'Alice');
    expect(request!.service, 'Apple TV+');
    expect(request!.notes, 'Office dread, but pretty.');
  });

  testWidgets('edit recommendation dialog returns edited fields', (
    tester,
  ) async {
    RecommendationDialogRequest? request;
    const recommendation = LocalRecommendation(
      id: 'rec-1',
      profileId: 'profile-1',
      title: 'Old Rec',
      updatedAt: '2026-07-01T00:00:00.000Z',
      recommender: 'Bob',
      service: 'Hulu',
      notes: 'Old note',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showEditRecommendationDialog(
                    context: context,
                    recommendation: recommendation,
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'New Rec');
    await tester.enterText(
      find.widgetWithText(TextField, 'Recommender (optional)'),
      '',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Service (optional)'),
      'Netflix',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Notes (optional)'),
      '',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.title, 'New Rec');
    expect(request!.recommender, isNull);
    expect(request!.service, 'Netflix');
    expect(request!.notes, isNull);
  });

  testWidgets('delete recommendation dialog returns confirmation', (
    tester,
  ) async {
    bool? confirmed;
    const recommendation = LocalRecommendation(
      id: 'rec-1',
      profileId: 'profile-1',
      title: 'Delete Me',
      updatedAt: '2026-07-01T00:00:00.000Z',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  confirmed = await confirmDeleteRecommendationDialog(
                    context: context,
                    recommendation: recommendation,
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(
      find.text('Delete "Delete Me" locally and queue the delete for sync?'),
      findsOneWidget,
    );

    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(confirmed, isTrue);
  });
}
