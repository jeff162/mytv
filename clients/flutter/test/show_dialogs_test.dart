import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/shows/show_dialogs.dart';
import 'package:mytv_flutter/src/tmdb/tmdb_models.dart';

void main() {
  testWidgets('create show dialog returns selected TMDB show details', (
    tester,
  ) async {
    CreateShowRequest? request;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showCreateShowDialog(
                    context: context,
                    searchShows: (query) async {
                      expect(query, 'better');
                      return const [
                        TmdbSearchResult(
                          tmdbId: 42,
                          title: 'Better Things',
                          year: '2016',
                          posterUrl: null,
                        ),
                      ];
                    },
                    fetchShowBundle: (tmdbId) async {
                      expect(tmdbId, 42);
                      return const TmdbShowBundle(
                        tmdbId: 42,
                        rawDetails: {'name': 'Better Things'},
                        suggestedService: 'Hulu',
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

    await tester.enterText(find.widgetWithText(TextField, 'Title'), 'better');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.text('Better Things'), findsOneWidget);
    expect(find.text('2016'), findsOneWidget);

    await tester.tap(find.text('Better Things'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.title, 'Better Things');
    expect(request!.service, 'Hulu');
    expect(request!.status, 'watching');
    expect(request!.tmdbBundle?.tmdbId, 42);
  });

  testWidgets('edit show dialog returns edited fields', (tester) async {
    EditShowRequest? request;
    const show = LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'Old Title',
      status: 'watching',
      service: 'Netflix',
      updatedAt: '2026-07-01T00:00:00.000Z',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showEditShowDialog(
                    context: context,
                    show: show,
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

    await tester.enterText(
      find.widgetWithText(TextField, 'Title'),
      'New Title',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Service (optional)'),
      '',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Status (watching/completed/paused)'),
      'completed',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.title, 'New Title');
    expect(request!.service, isNull);
    expect(request!.status, 'completed');
  });

  testWidgets('delete show dialog returns confirmation', (tester) async {
    bool? confirmed;
    const show = LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'Delete Me',
      status: 'watching',
      updatedAt: '2026-07-01T00:00:00.000Z',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  confirmed = await confirmDeleteShowDialog(
                    context: context,
                    show: show,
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
