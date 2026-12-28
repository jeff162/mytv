import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/recommended_by_field.dart';
import 'package:mytv_flutter/src/recommendations/recommender_rows.dart';
import 'package:mytv_flutter/src/shows/show_dialogs.dart';

void main() {
  testWidgets('edit show dialog returns edited fields', (tester) async {
    EditShowRequest? request;
    const show = LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'Old Title',
      status: 'watching',
      service: 'Netflix',
      updatedAt: 1782864000000,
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
    await tester.tap(find.byType(DropdownButtonFormField<String>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('caught up').last);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.title, 'New Title');
    expect(request!.service, isNull);
    expect(request!.status, 'caught-up');
  });

  testWidgets('archive dialog completes caught-up shows', (tester) async {
    ArchiveShowRequest? request;
    final show = LocalShow(
      id: 'show-1',
      profileId: 'profile-1',
      title: 'Archive Me',
      status: 'caught-up',
      updatedAt: 1782864000000,
      rawJson: jsonEncode({
        'currentSeason': 1,
        'currentEpisode': 8,
        'tmdbData': {
          'seasons': [
            {'season_number': 1, 'episode_count': 8, 'air_date': '2024-01-01'},
          ],
        },
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showArchiveShowDialog(
                    context: context,
                    show: show,
                    reviewOnly: false,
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
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Archive'));
    await tester.tap(find.widgetWithText(FilledButton, 'Archive'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.status, 'completed');
    expect(request!.isArchived, isTrue);
  });

  testWidgets('archiving a movie records where it was watched, starting '
      'from the one source it is included on', (tester) async {
    ArchiveShowRequest? request;
    LocalSource source(String name) => LocalSource(
      id: name,
      profileId: 'profile-1',
      name: name,
      type: 'streaming',
      isActive: true,
      updatedAt: 1,
    );
    final movie = LocalShow(
      id: 'movie-1',
      profileId: 'profile-1',
      title: 'Past Lives',
      status: 'watching',
      updatedAt: 1782864000000,
      rawJson: jsonEncode({
        'mediaType': 'movie',
        'tmdbData': {
          'watch_providers': {
            'flatrate': [
              {'provider_name': 'Netflix'},
            ],
            'rent': [
              {'provider_name': 'Apple TV'},
            ],
          },
        },
      }),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () async {
                request = await showArchiveShowDialog(
                  context: context,
                  show: movie,
                  reviewOnly: false,
                  sources: [source('Netflix'), source('Apple TV')],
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
    await tester.ensureVisible(find.widgetWithText(FilledButton, 'Archive'));
    await tester.tap(find.widgetWithText(FilledButton, 'Archive'));
    await tester.pumpAndSettle();

    expect(request!.service, 'Netflix');
    expect(request!.isArchived, isTrue);
  });

  Finder star(int value) => find.byWidgetPredicate(
    (widget) =>
        widget is Semantics &&
        (widget.properties.label?.startsWith('$value of 3') ?? false),
  );

  /// Opens the review dialog; the returned list receives what it saves.
  Future<List<ArchiveShowRequest?>> openReviewDialog(
    WidgetTester tester, {
    Map<String, Object?> payload = const {},
    RecommendedByContext? recommendedBy,
    List<RecommenderEntry> recommenders = const [],
  }) async {
    final saved = <ArchiveShowRequest?>[];
    final show = LocalShow(
      id: 'review-me',
      profileId: 'profile-1',
      title: 'Review Me',
      status: 'watching',
      updatedAt: 1782864000000,
      rawJson: jsonEncode(payload),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () async {
                saved.add(
                  await showArchiveShowDialog(
                    context: context,
                    show: show,
                    reviewOnly: true,
                    recommendedBy: recommendedBy,
                    recommenders: recommenders,
                  ),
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
    return saved;
  }

  Future<void> save(WidgetTester tester) async {
    // A frame for Save to come on after the last change.
    await tester.pump();
    await tester.tap(find.byTooltip('Save'));
    await tester.pumpAndSettle();
  }

  testWidgets('Notes on a movie not yet watched does not ask where it was '
      'watched', (tester) async {
    final saved = await openReviewDialog(
      tester,
      payload: {'mediaType': 'movie'},
    );
    expect(find.text('WATCHED ON'), findsNothing);
    await tester.tap(star(2));
    await save(tester);
    expect(saved.single!.service, isNull);
  });

  testWidgets('the Notes dialog saves who recommended the show', (
    tester,
  ) async {
    final saved = await openReviewDialog(
      tester,
      recommendedBy: RecommendedByContext(
        contacts: const [],
        recommenders: const [],
        titleOf: (_) => null,
        addFriend: (_) async => null,
        linkRows: (_, _) async {},
      ),
      recommenders: [(contactId: null, name: 'Sid')],
    );
    expect(find.text('RECOMMENDED BY'), findsOneWidget);
    expect(find.text('Sid'), findsOneWidget);
    // Typed and not entered: kept as text on save.
    await tester.enterText(
      find.widgetWithText(TextField, 'Add someone else'),
      'Pat',
    );
    await save(tester);
    expect(saved.single!.recommenders, [
      (contactId: null, name: 'Sid'),
      (contactId: null, name: 'Pat'),
    ]);
  });

  testWidgets('without the field the Notes dialog leaves recommenders alone', (
    tester,
  ) async {
    final saved = await openReviewDialog(tester);
    expect(find.text('RECOMMENDED BY'), findsNothing);
    await tester.tap(star(2));
    await save(tester);
    expect(saved.single!.recommenders, isNull);
  });

  testWidgets('a change put back leaves nothing to save or discard', (
    tester,
  ) async {
    final saved = await openReviewDialog(tester);
    await tester.tap(star(2));
    await tester.pump();
    await tester.tap(star(2));
    await save(tester);
    expect(find.text('Notes & Review'), findsOneWidget);
    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(saved, [null]);
  });

  testWidgets('review dialog saves a rating, Suggest to others and notes', (
    tester,
  ) async {
    final saved = await openReviewDialog(tester);
    expect(find.text('Not rated'), findsOneWidget);

    await tester.ensureVisible(star(2));
    await tester.tap(star(2));
    await tester.pump();
    expect(find.text('OK'), findsOneWidget);
    await tester.ensureVisible(find.byType(Switch));
    await tester.tap(find.byType(Switch));
    await tester.enterText(find.byType(TextField), 'Worth it.');
    await save(tester);

    expect(saved.single?.payloadUpdates, {
      'rating': 2,
      'suggestToOthers': true,
      'comments': 'Worth it.',
    });
    expect(saved.single?.status, 'watching');
    expect(saved.single?.isArchived, isFalse);
  });

  testWidgets('clearing the notes saves null, as Accept and Add Title do', (
    tester,
  ) async {
    final saved = await openReviewDialog(
      tester,
      payload: {'comments': 'Worth it.'},
    );
    await tester.enterText(find.byType(TextField), '  ');
    await save(tester);
    expect(saved.single?.payloadUpdates['comments'], isNull);
  });

  // Sending null for an untouched "" would be a change to sync, and could
  // overwrite notes written since on another device.
  testWidgets('an untouched blank box keeps the blank value stored', (
    tester,
  ) async {
    final saved = await openReviewDialog(tester, payload: {'comments': ''});
    await tester.tap(star(2));
    await save(tester);
    expect(saved.single?.payloadUpdates['comments'], '');
  });

  // A rating added by mistake can be taken back, and saving needs none,
  // because the dialog also holds notes on a show not yet finished.
  testWidgets('tapping the current rating clears it, and saving needs no '
      'rating', (tester) async {
    final saved = await openReviewDialog(
      tester,
      payload: {'rating': 3, 'suggestToOthers': true},
    );
    expect(find.text('Liked it'), findsOneWidget);

    await tester.ensureVisible(star(3));
    await tester.tap(star(3));
    await tester.pump();
    expect(find.text('Not rated'), findsOneWidget);
    await save(tester);

    expect(saved.single?.payloadUpdates['rating'], 0);
    expect(saved.single?.payloadUpdates['suggestToOthers'], isTrue);
  });

  testWidgets('archive dialog completes a returning show with everything '
      'aired watched, and archives early one with episodes left', (
    tester,
  ) async {
    Future<String> archive(int currentEpisode) async {
      ArchiveShowRequest? request;
      final show = LocalShow(
        id: 'show-1',
        profileId: 'profile-1',
        title: 'Returning Show',
        status: 'caught-up',
        updatedAt: 1782864000000,
        rawJson: jsonEncode({
          'currentSeason': 3,
          'currentEpisode': currentEpisode,
          'tmdbData': {
            'status': 'Returning Series',
            'seasons': [
              {
                'season_number': 3,
                'episode_count': 10,
                'air_date': '2024-01-01',
              },
              {'season_number': 4, 'episode_count': 0},
            ],
          },
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          key: UniqueKey(),
          home: Scaffold(
            body: Builder(
              builder: (context) => FilledButton(
                onPressed: () async {
                  request = await showArchiveShowDialog(
                    context: context,
                    show: show,
                    reviewOnly: false,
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
      await tester.ensureVisible(find.widgetWithText(FilledButton, 'Archive'));
      await tester.tap(find.widgetWithText(FilledButton, 'Archive'));
      await tester.pumpAndSettle();
      expect(request!.isArchived, isTrue);
      return request!.status;
    }

    expect(await archive(10), 'completed');
    expect(await archive(7), 'archived');
  });

  Future<void> openReview(WidgetTester tester) async {
    final show = LocalShow(
      id: 'review-me',
      profileId: 'profile-1',
      title: 'Review Me',
      status: 'watching',
      updatedAt: 1782864000000,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () => showArchiveShowDialog(
                context: context,
                show: show,
                reviewOnly: true,
              ),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byIcon(Icons.star_border_rounded).at(1));
    await tester.tap(find.byIcon(Icons.star_border_rounded).at(1));
    await tester.enterText(find.byType(TextField), 'Worth it.');
    await tester.ensureVisible(find.byIcon(Icons.share_outlined));
  }

  List<MethodCall> recordCalls(WidgetTester tester, MethodChannel channel) {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      calls.add(call);
      return null;
    });
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
    return calls;
  }

  const reviewText =
      '📺 Reviewing: Review Me\nRating: ⭐⭐ OK\n"Worth it."\n\nShared via MyTV';

  testWidgets('review share opens the share sheet on phones', (tester) async {
    final shares = recordCalls(
      tester,
      const MethodChannel('dev.fluttercommunity.plus/share'),
    );
    final platform = recordCalls(tester, SystemChannels.platform);
    await openReview(tester);

    await tester.tap(find.byIcon(Icons.share_outlined));
    await tester.pumpAndSettle();

    expect(shares.single.arguments['text'], reviewText);
    expect(
      platform.where((call) => call.method == 'Clipboard.setData'),
      isEmpty,
    );
  });

  testWidgets('review share copies on Linux', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    try {
      final shares = recordCalls(
        tester,
        const MethodChannel('dev.fluttercommunity.plus/share'),
      );
      final platform = recordCalls(tester, SystemChannels.platform);
      await openReview(tester);

      await tester.tap(find.byIcon(Icons.share_outlined));
      await tester.pump();

      expect(shares, isEmpty);
      final copy = platform.singleWhere(
        (call) => call.method == 'Clipboard.setData',
      );
      expect(copy.arguments['text'], reviewText);
      expect(find.byIcon(Icons.check), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
