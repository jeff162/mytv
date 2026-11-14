import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/server/sync_reset_dialog.dart';

void main() {
  Future<void> open(
    WidgetTester tester,
    Future<bool> Function(SyncResetChoice choice) onChoose,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showSyncResetDialog(
              context: context,
              prompt: SyncResetPrompt.profileRestored,
              serverName: 'Home',
              unsyncedChanges: 2,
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

  testWidgets('closes only from its buttons', (tester) async {
    await open(tester, (_) async => true);

    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(dialog(), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(dialog(), findsOneWidget);
  });

  testWidgets('stays open when the choice fails, and closes when it works', (
    tester,
  ) async {
    final choices = <SyncResetChoice>[];
    var works = false;
    await open(tester, (choice) async {
      choices.add(choice);
      return works;
    });

    await tester.tap(find.text('Reload from server'));
    await tester.pumpAndSettle();
    expect(dialog(), findsOneWidget);

    works = true;
    await tester.tap(find.text("Keep this device's copy"));
    await tester.pumpAndSettle();
    expect(dialog(), findsNothing);
    expect(choices, [SyncResetChoice.server, SyncResetChoice.device]);
  });
}
