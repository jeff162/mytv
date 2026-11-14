import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/theme/toast_stack.dart';

void main() {
  Future<ToastController> pumpStack(WidgetTester tester) async {
    final controller = ToastController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        home: Stack(children: [ToastStack(controller: controller)]),
      ),
    );
    return controller;
  }

  testWidgets('stacks from the top with the newest toast lowest', (
    tester,
  ) async {
    final controller = await pumpStack(tester);
    controller.undo('Marked watched: First', () {});
    controller.undo('Marked watched: Second', () {});
    await tester.pumpAndSettle();

    final first = tester.getTopLeft(find.text('Marked watched: First'));
    final second = tester.getTopLeft(find.text('Marked watched: Second'));
    expect(first.dy, lessThan(second.dy));
    expect(first.dy, lessThan(100));
    await tester.pump(ToastController.undoDuration);
  });

  testWidgets('undoing one toast restarts the undo window on the others', (
    tester,
  ) async {
    final controller = await pumpStack(tester);
    var undoneFirst = false;
    controller.undo('Marked watched: First', () => undoneFirst = true);
    controller.undo('Marked watched: Second', () {});
    await tester.pumpAndSettle();

    // Most of the window has passed when the user undoes the first one.
    await tester.pump(const Duration(seconds: 4));
    await tester.tap(
      find.descendant(
        of: find.ancestor(
          of: find.text('Marked watched: First'),
          matching: find.byType(Row),
        ),
        matching: find.text('UNDO'),
      ),
    );
    await tester.pump();
    expect(undoneFirst, isTrue);
    expect(find.text('Marked watched: First'), findsNothing);

    // Without the restart, Second would have expired one second later.
    await tester.pump(const Duration(seconds: 4));
    expect(find.text('Marked watched: Second'), findsOneWidget);
    await tester.pump(const Duration(seconds: 1, milliseconds: 100));
    expect(find.text('Marked watched: Second'), findsNothing);
  });

  testWidgets('dismiss removes a toast without undoing it', (tester) async {
    final controller = await pumpStack(tester);
    var undone = false;
    controller.undo('Marked watched: Show', () => undone = true);
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pump();
    expect(find.text('Marked watched: Show'), findsNothing);
    expect(undone, isFalse);
  });

  testWidgets('plain messages expire after the message duration', (
    tester,
  ) async {
    final controller = await pumpStack(tester);
    controller.show('Show created locally and queued for sync.');
    await tester.pump();
    expect(find.text('UNDO'), findsNothing);
    await tester.pump(ToastController.messageDuration);
    await tester.pump();
    expect(
      find.text('Show created locally and queued for sync.'),
      findsNothing,
    );
  });

  testWidgets('toasts show over a page pushed on top, and taps pass through', (
    tester,
  ) async {
    final controller = ToastController();
    addTearDown(controller.dispose);
    final navigatorKey = GlobalKey<NavigatorState>();
    var pageTaps = 0;
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: navigatorKey,
        builder: (context, child) =>
            ToastLayer(controller: controller, child: child!),
        home: const Scaffold(body: Text('Home')),
      ),
    );

    navigatorKey.currentState!.push(
      MaterialPageRoute<void>(
        builder: (_) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () => pageTaps++,
              child: const Text('Page button'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    controller.show('Saved');
    await tester.pumpAndSettle();
    expect(find.text('Saved'), findsOneWidget);
    expect(tester.getTopLeft(find.text('Saved')).dy, lessThan(100));

    await tester.tap(find.text('Page button'));
    expect(pageTaps, 1);

    await tester.tap(find.byTooltip('Dismiss'));
    await tester.pumpAndSettle();
    expect(find.text('Saved'), findsNothing);
  });
}
