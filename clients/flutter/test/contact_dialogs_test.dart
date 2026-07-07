import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/contacts/contact_dialogs.dart';
import 'package:mytv_flutter/src/local/local_models.dart';

void main() {
  testWidgets('create contact dialog returns fields', (tester) async {
    ContactDialogRequest? request;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showCreateContactDialog(context: context);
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

    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Alice');
    await tester.enterText(
      find.widgetWithText(TextField, 'Friend Profile ID (optional)'),
      'profile-alice',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Shared Secret (optional)'),
      'shared-secret',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.name, 'Alice');
    expect(request!.friendProfileId, 'profile-alice');
    expect(request!.secret, 'shared-secret');
  });

  testWidgets('edit contact dialog returns edited fields', (tester) async {
    ContactDialogRequest? request;
    const contact = LocalContact(
      id: 'contact-1',
      profileId: 'profile-1',
      name: 'Old Name',
      updatedAt: '2026-07-01T00:00:00.000Z',
      friendProfileId: 'old-profile',
      secret: 'old-secret',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  request = await showEditContactDialog(
                    context: context,
                    contact: contact,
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

    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'New Name');
    await tester.enterText(
      find.widgetWithText(TextField, 'Friend Profile ID (optional)'),
      '',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Shared Secret (optional)'),
      '',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(request, isNotNull);
    expect(request!.name, 'New Name');
    expect(request!.friendProfileId, isNull);
    expect(request!.secret, isNull);
  });

  testWidgets('delete contact dialog returns confirmation', (tester) async {
    bool? confirmed;
    const contact = LocalContact(
      id: 'contact-1',
      profileId: 'profile-1',
      name: 'Delete Me',
      updatedAt: '2026-07-01T00:00:00.000Z',
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  confirmed = await confirmDeleteContactDialog(
                    context: context,
                    contact: contact,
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
