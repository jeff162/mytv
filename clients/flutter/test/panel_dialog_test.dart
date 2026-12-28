// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mytv_flutter/src/theme/panel_dialog.dart';

void main() {
  Future<void> open(
    WidgetTester tester, {
    bool unsaved = false,
    bool busy = false,
    double bodyHeight = 100,
    Widget? footer,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => showDialog<void>(
              context: context,
              barrierDismissible: false,
              builder: (context) => PanelDialog(
                title: 'Panel',
                unsaved: unsaved,
                busy: busy,
                footer: footer,
                actions: [PanelSaveButton(onPressed: () {})],
                child: SizedBox(height: bodyHeight, child: const Text('Body')),
              ),
            ),
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Future<void> tapOutside(WidgetTester tester) async {
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
  }

  testWidgets('with nothing unsaved, a tap outside closes it', (tester) async {
    await open(tester);
    await tester.tap(find.text('Body'));
    await tester.pumpAndSettle();
    expect(find.text('Panel'), findsOneWidget);
    await tapOutside(tester);
    expect(find.text('Panel'), findsNothing);
  });

  testWidgets('unsaved changes are only discarded after asking', (
    tester,
  ) async {
    await open(tester, unsaved: true);
    await tapOutside(tester);
    expect(find.text('Panel'), findsOneWidget);
    expect(find.text('Discard'), findsNothing);

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Keep editing'));
    await tester.pumpAndSettle();
    expect(find.text('Panel'), findsOneWidget);

    // The system's back gesture asks too.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Panel'), findsNothing);
  });

  testWidgets('nothing closes it while it saves', (tester) async {
    await open(tester, unsaved: true, busy: true);
    await tapOutside(tester);
    await tester.tap(find.byTooltip('Close'));
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Discard'), findsNothing);
    expect(find.text('Panel'), findsOneWidget);
  });

  testWidgets('Close and Save stay in view as the body scrolls', (
    tester,
  ) async {
    await open(tester, bodyHeight: 3000);
    final close = tester.getCenter(find.byTooltip('Close'));
    final save = tester.getCenter(find.byTooltip('Save'));
    expect(close.dx, lessThan(save.dx));
    await tester.drag(
      find.byType(SingleChildScrollView),
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.byTooltip('Close')), close);
    expect(tester.getCenter(find.byTooltip('Save')), save);
  });

  testWidgets('a footer scrolls with the body where there is no height for '
      'both', (tester) async {
    tester.view.physicalSize = const Size(640, 200);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await open(
      tester,
      bodyHeight: 300,
      footer: TextButton(
        onPressed: () => Navigator.of(tester.element(find.text('Panel'))).pop(),
        child: const SizedBox(height: 110, child: Text('Add')),
      ),
    );
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.text('Add'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Add'));
    await tester.pumpAndSettle();
    expect(find.text('Panel'), findsNothing);
  });
}
