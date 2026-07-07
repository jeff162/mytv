import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/sources/source_dialogs.dart';

void main() {
  testWidgets('create source dialog returns source fields', (tester) async {
    SourceDialogRequest? request;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showCreateSourceDialog(context: context);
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

    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Hulu');
    await tester.enterText(
      find.widgetWithText(TextField, 'Network (optional)'),
      'FX',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Alias For Source ID (optional)'),
      'max-source',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Provided By Source ID (optional)'),
      'ignored-provider-source',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Suspended At ISO timestamp (optional)'),
      '2026-07-01T00:00:00.000Z',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.name, 'Hulu');
    expect(request!.type, 'streaming');
    expect(request!.networkName, 'FX');
    expect(request!.aliasForSourceId, 'max-source');
    expect(request!.providedBySourceId, 'ignored-provider-source');
    expect(request!.suspendedAt, '2026-07-01T00:00:00.000Z');
  });

  testWidgets('edit source dialog returns edited source fields', (
    tester,
  ) async {
    SourceDialogRequest? request;
    const source = LocalSource(
      id: 'source-1',
      profileId: 'profile-1',
      name: 'Old Source',
      type: 'streaming',
      isActive: true,
      updatedAt: '2026-07-01T00:00:00.000Z',
      networkName: 'Old Network',
      aliasForSourceId: 'old-alias',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showEditSourceDialog(
                    context: context,
                    source: source,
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
      find.widgetWithText(TextField, 'Name'),
      'New Source',
    );
    await tester.enterText(find.widgetWithText(TextField, 'Type'), 'channel');
    await tester.enterText(
      find.widgetWithText(TextField, 'Network (optional)'),
      '',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Alias For Source ID (optional)'),
      '',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Provided By Source ID (optional)'),
      'provider-1',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.name, 'New Source');
    expect(request!.type, 'channel');
    expect(request!.networkName, isNull);
    expect(request!.aliasForSourceId, isNull);
    expect(request!.providedBySourceId, 'provider-1');
    expect(request!.suspendedAt, isNull);
  });

  testWidgets('delete source dialog returns confirmation', (tester) async {
    bool? confirmed;
    const source = LocalSource(
      id: 'source-1',
      profileId: 'profile-1',
      name: 'Delete Me',
      type: 'streaming',
      isActive: true,
      updatedAt: '2026-07-01T00:00:00.000Z',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  confirmed = await confirmDeleteSourceDialog(
                    context: context,
                    source: source,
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
