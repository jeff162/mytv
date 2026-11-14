import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/server/sync_collision_dialog.dart';
import 'package:mytv_flutter/src/sync/sync_collisions.dart';

const _renamed = HeldRow(
  entityType: 'source',
  entityId: 's1',
  kind: SyncCollisionKind.changedElsewhere,
  groups: ['details'],
  local: {
    'id': 's1',
    'name': 'Hulu + Live',
    'type': 'streaming',
    'isActive': 0,
    'aliasForSourceId': 's2',
  },
  remote: {
    'id': 's1',
    'name': 'Hulu (US)',
    'type': 'streaming',
    'isActive': 1,
    'aliasForSourceId': null,
  },
);

void main() {
  String? sourceName(String id) => id == 's2' ? 'Hulu' : null;

  group('the fields compared', () {
    test('for a source, only the colliding groups\' differing fields', () {
      expect(collisionFields(_renamed, sourceName: sourceName), [
        const CollisionField('Name', 'Hulu + Live', 'Hulu (US)'),
      ]);
    });

    test('links are named by their source', () {
      const row = HeldRow(
        entityType: 'source',
        entityId: 's1',
        kind: SyncCollisionKind.changedElsewhere,
        groups: ['relationships'],
        local: {'aliasForSourceId': 's2'},
        remote: {'aliasForSourceId': null},
      );
      expect(collisionFields(row, sourceName: sourceName), [
        const CollisionField('Same as', 'Hulu', null),
      ]);
    });

    test('when one side deleted the row, the other side\'s values', () {
      const row = HeldRow(
        entityType: 'show',
        entityId: 'show-1',
        kind: SyncCollisionKind.deletedElsewhere,
        groups: [],
        local: {
          'title': 'Severance',
          'currentSeason': 2,
          'currentEpisode': 3,
          'rating': 4,
          'isArchived': 0,
        },
        remote: null,
      );
      final fields = collisionFields(row, sourceName: sourceName);
      expect(fields.map((field) => field.label), ['Last watched', 'Rating']);
      expect(fields.every((field) => field.other == null), isTrue);
    });
  });

  group('the dialog', () {
    late Future<bool> result;

    Future<void> open(
      WidgetTester tester,
      Future<bool> Function(SyncCollisionChoice choice) onChoose,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () => result = showSyncCollisionDialog(
                context: context,
                row: _renamed,
                sourceName: sourceName,
                onChoose: onChoose,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Finder dialog() => find.byType(Dialog);

    testWidgets('shows both versions', (tester) async {
      await open(tester, (_) async => true);

      expect(find.text('Hulu + Live'), findsWidgets);
      expect(find.text('Hulu (US)'), findsOneWidget);
    });

    testWidgets('can be closed without choosing', (tester) async {
      final choices = <SyncCollisionChoice>[];
      await open(tester, (choice) async {
        choices.add(choice);
        return true;
      });

      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();

      expect(dialog(), findsNothing);
      expect(choices, isEmpty);
      expect(await result, isFalse);
    });

    testWidgets('stays open when the choice fails, and closes when it works', (
      tester,
    ) async {
      final choices = <SyncCollisionChoice>[];
      var works = false;
      await open(tester, (choice) async {
        choices.add(choice);
        return works;
      });

      await tester.tap(find.text("Use server's version"));
      await tester.pumpAndSettle();
      expect(dialog(), findsOneWidget);

      works = true;
      await tester.tap(find.text('Keep this'));
      await tester.pumpAndSettle();

      expect(dialog(), findsNothing);
      expect(choices, [
        SyncCollisionChoice.useOther,
        SyncCollisionChoice.keepThisDevice,
      ]);
      expect(await result, isTrue);
    });
  });
}
