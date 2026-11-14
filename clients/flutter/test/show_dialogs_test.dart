import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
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
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Archive Show'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Archive Show'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.status, 'completed');
    expect(request!.isArchived, isTrue);
  });

  testWidgets('review dialog needs a rating before it saves', (tester) async {
    ArchiveShowRequest? request;
    var closed = false;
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
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showArchiveShowDialog(
                    context: context,
                    show: show,
                    reviewOnly: true,
                  );
                  closed = true;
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
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Save Review'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save Review'));
    await tester.pumpAndSettle();
    expect(closed, isFalse);

    await tester.ensureVisible(find.byIcon(Icons.star_border_rounded).at(2));
    await tester.tap(find.byIcon(Icons.star_border_rounded).at(2));
    await tester.enterText(find.byType(TextField), 'Worth it.');
    await tester.ensureVisible(
      find.widgetWithText(FilledButton, 'Save Review'),
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save Review'));
    await tester.pumpAndSettle();

    expect(request?.payloadUpdates, {'rating': 3, 'comments': 'Worth it.'});
    expect(request?.status, 'watching');
    expect(request?.isArchived, isFalse);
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
      await tester.ensureVisible(
        find.widgetWithText(FilledButton, 'Archive Show'),
      );
      await tester.tap(find.widgetWithText(FilledButton, 'Archive Show'));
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
      '📺 Reviewing: Review Me\nRating: ⭐⭐\n"Worth it."\n\nShared via MyTV';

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
