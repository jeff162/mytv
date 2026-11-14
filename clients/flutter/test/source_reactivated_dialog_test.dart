import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/sources/source_reactivated_dialog.dart';
import 'package:mytv_flutter/src/sources/source_reactivation.dart';

LocalShow _show(Map<String, Object?> tmdbData) {
  return LocalShow(
    id: 'show-1',
    profileId: 'profile-1',
    title: 'A Show',
    status: 'caught-up',
    updatedAt: 0,
    isArchived: true,
    rawJson: jsonEncode({'tmdbData': tmdbData}),
  );
}

void main() {
  test('badge labels follow the web wording', () {
    final named = _show({
      'seasons': [
        {'season_number': 2, 'name': 'The Return'},
      ],
    });
    final plain = _show({
      'seasons': [
        {'season_number': 2, 'name': 'Season 2'},
      ],
    });

    expect(
      restoreBadgeLabel(named, (type: 'season', season: 2, count: null)),
      'New Season The Return',
    );
    expect(
      restoreBadgeLabel(plain, (type: 'season', season: 2, count: null)),
      'New Season S2',
    );
    expect(
      restoreBadgeLabel(plain, (type: 'episode', season: null, count: 1)),
      'New Episodes +1',
    );
  });

  testWidgets('the summary lists the restored shows and closes from Got it '
      'only', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showSourceReactivatedDialog(
              context: context,
              sourceName: 'DirecTV',
              shows: const [
                (title: 'Show One', badgeLabel: 'New Episodes +1'),
                (title: 'Show Two', badgeLabel: 'New Season S2'),
              ],
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.text('DirecTV is available again'), findsOneWidget);
    expect(find.textContaining('restored 2 completed shows'), findsOneWidget);
    expect(find.text('Show One'), findsOneWidget);
    expect(find.text('NEW SEASON S2'), findsOneWidget);

    // A tap outside does not close it.
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.text('DirecTV is available again'), findsOneWidget);

    await tester.tap(find.text('Got it'));
    await tester.pumpAndSettle();
    expect(find.text('DirecTV is available again'), findsNothing);
  });
}
