import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/backup/backup_export.dart';
import 'package:mytv_flutter/src/settings/manage_data_page.dart';

Widget _page({
  bool serverConnected = true,
  void Function(ExportChoice)? onExport,
  VoidCallback? onImport,
  ProfileResetAvailability deleteAvailability =
      ProfileResetAvailability.onServer,
  VoidCallback? onDelete,
  VoidCallback? onReset,
}) {
  return MaterialApp(
    home: ManageDataPage(
      exporting: false,
      importing: false,
      serverConnected: serverConnected,
      deleteAvailability: deleteAvailability,
      isDeletingData: false,
      isResettingDevice: false,
      savingConfig: false,
      onExport: (choice, _) => onExport?.call(choice),
      onImport: (_) => onImport?.call(),
      onDeleteProfileData: onDelete ?? () {},
      onResetDeviceData: onReset ?? () {},
    ),
  );
}

void _useTallView(WidgetTester tester) {
  tester.view.physicalSize = const Size(500, 1400);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  testWidgets('Export Data asks what to export, then exports it', (
    tester,
  ) async {
    _useTallView(tester);
    final exported = <ExportChoice>[];
    await tester.pumpWidget(_page(onExport: exported.add));

    await tester.tap(find.text('Export Data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(exported, isEmpty);

    await tester.tap(find.text('Export Data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Shows-Only Backup'));
    await tester.pump();
    await tester.tap(find.text('Export Now'));
    await tester.pumpAndSettle();

    expect(exported, [ExportChoice.showsOnly]);
  });

  testWidgets('Full Server Backup cannot be picked without a server', (
    tester,
  ) async {
    _useTallView(tester);
    final exported = <ExportChoice>[];
    await tester.pumpWidget(
      _page(serverConnected: false, onExport: exported.add),
    );

    await tester.tap(find.text('Export Data'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Full Server Backup'));
    await tester.pump();
    await tester.tap(find.text('Export Now'));
    await tester.pumpAndSettle();

    expect(exported, [ExportChoice.profile]);
  });

  testWidgets('Import Data starts an import', (tester) async {
    _useTallView(tester);
    var imports = 0;
    await tester.pumpWidget(_page(onImport: () => imports++));

    await tester.tap(find.text('Import Data'));
    await tester.pump();

    expect(imports, 1);
  });

  testWidgets('Import Strategy returns the picked strategy', (tester) async {
    _useTallView(tester);
    final answers = <ImportStrategy?>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async => answers.add(
              await showImportStrategyDialog(
                context: context,
                showCount: 4,
                replace: ProfileResetAvailability.needsConnection,
              ),
            ),
            child: const Text('open'),
          ),
        ),
      ),
    );
    Future<void> open() async {
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
    }

    Future<void> tapCard(String title) async {
      await tester.ensureVisible(find.text(title));
      await tester.tap(find.text(title));
      await tester.pump();
    }

    await open();
    expect(find.text('Import Strategy'), findsOneWidget);
    expect(find.textContaining('4 shows', findRichText: true), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    // Replace cannot be picked without the server; Merge & Update is the
    // default.
    await open();
    await tapCard('Replace (Erase & Import)');
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Import Now'));
    await tester.pumpAndSettle();

    // The name is asked for only while importing as recommendations.
    await open();
    await tapCard('Import as Recommendations');
    await tester.enterText(find.byType(TextField), 'Jo');
    await tester.tap(find.text('Import Now'));
    await tester.pumpAndSettle();

    await open();
    await tapCard('Import as Recommendations');
    await tapCard('Merge & Update');
    expect(find.byType(TextField), findsNothing);
    await tester.tap(find.text('Import Now'));
    await tester.pumpAndSettle();

    expect(answers[0], isNull);
    expect(answers[1], isA<MergeImportStrategy>());
    expect(
      answers[2],
      isA<RecommendationsImportStrategy>().having(
        (s) => s.recommenderName,
        'recommenderName',
        'Jo',
      ),
    );
    expect(answers[3], isA<MergeImportStrategy>());
  });

  testWidgets('Replace can be picked where it can run', (tester) async {
    _useTallView(tester);
    for (final (replace, picked) in [
      (ProfileResetAvailability.onServer, true),
      (ProfileResetAvailability.onDevice, true),
      (ProfileResetAvailability.needsConnection, false),
      (ProfileResetAvailability.notSyncing, false),
    ]) {
      ImportStrategy? answer;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => answer = await showImportStrategyDialog(
                context: context,
                showCount: 1,
                replace: replace,
              ),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Replace (Erase & Import)'));
      await tester.pump();
      await tester.tap(find.text('Import Now'));
      await tester.pumpAndSettle();

      expect(
        answer,
        picked ? isA<ReplaceImportStrategy>() : isA<MergeImportStrategy>(),
        reason: '$replace',
      );
    }
  });

  testWidgets('Clear Device Data needs a second tap within 3 seconds', (
    tester,
  ) async {
    _useTallView(tester);
    var resets = 0;
    await tester.pumpWidget(_page(onReset: () => resets++));

    await tester.tap(find.text('Clear Device Data'));
    await tester.pump();
    expect(resets, 0);
    expect(find.text('Tap again to confirm'), findsOneWidget);

    await tester.pump(const Duration(seconds: 4));
    await tester.tap(find.text('Clear Device Data'));
    await tester.pump();
    expect(resets, 0);

    await tester.tap(find.text('Tap again to confirm'));
    await tester.pump();
    expect(resets, 1);
  });

  testWidgets('Delete All My Data needs a second tap', (tester) async {
    _useTallView(tester);
    var deletes = 0;
    var resets = 0;
    await tester.pumpWidget(
      _page(onDelete: () => deletes++, onReset: () => resets++),
    );

    await tester.tap(find.text('Delete All My Data'));
    await tester.pump();
    expect(deletes, 0);

    await tester.tap(find.text('Tap again to confirm'));
    await tester.pump();
    expect(deletes, 1);
    expect(resets, 0);
  });

  testWidgets('Delete All My Data runs only where Replace can', (tester) async {
    _useTallView(tester);
    for (final (availability, runs) in [
      (ProfileResetAvailability.onServer, true),
      (ProfileResetAvailability.onDevice, true),
      (ProfileResetAvailability.needsConnection, false),
      (ProfileResetAvailability.notSyncing, false),
    ]) {
      var deletes = 0;
      await tester.pumpWidget(
        _page(deleteAvailability: availability, onDelete: () => deletes++),
      );

      await tester.tap(find.text('Delete All My Data'));
      await tester.pump();
      final confirm = find.text('Tap again to confirm');
      await tester.tap(
        confirm.evaluate().isEmpty ? find.text('Delete All My Data') : confirm,
      );
      await tester.pump();

      expect(deletes, runs ? 1 : 0, reason: '$availability');
    }
  });

  test('backup file names follow the web', () {
    final now = DateTime(2026, 3, 7);
    expect(
      backupFileName(
        mdnsName: 'mytv',
        scope: 'Jamie & Co',
        showsOnly: false,
        now: now,
      ),
      'mytv-backup-mytv-Jamie-Co-complete-2026-03-07.json',
    );
    expect(
      backupFileName(mdnsName: null, scope: '!!', showsOnly: true, now: now),
      'mytv-backup-mytv-showsonly-2026-03-07.json',
    );
    expect(
      recommendationsFileName(now),
      'mytv-recommendations-2026-03-07.json',
    );
  });
}
