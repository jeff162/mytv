import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/session/local_profile_dialogs.dart';
import 'package:mytv_flutter/src/session/session_models.dart';

void main() {
  testWidgets('profile chooser shows cards and returns selected profile', (
    tester,
  ) async {
    ProfileChooserAction? action;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  action = await showProfileChooserDialog(
                    context: context,
                    activeProfileId: 'profile-1',
                    profiles: const [
                      AppProfile(id: 'profile-1', name: 'Cathy'),
                      AppProfile(id: 'profile-2', name: 'Jamie'),
                    ],
                    canEditProfile: (_) => true,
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

    expect(find.text('Select Profile'), findsOneWidget);
    expect(find.text('Cathy'), findsOneWidget);
    expect(find.text('Jamie'), findsOneWidget);
    expect(find.text('Add Profile'), findsOneWidget);
    expect(find.byIcon(Icons.edit_outlined), findsNWidgets(2));

    await tester.tap(find.text('Jamie'));
    await tester.pumpAndSettle();

    expect(action!.type, ProfileChooserActionType.select);
    expect(action!.profile!.id, 'profile-2');
  });

  testWidgets('profile chooser returns add action', (tester) async {
    ProfileChooserAction? action;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  action = await showProfileChooserDialog(
                    context: context,
                    activeProfileId: 'profile-1',
                    profiles: const [
                      AppProfile(id: 'profile-1', name: 'Cathy'),
                    ],
                    canEditProfile: (_) => false,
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

    await tester.tap(find.text('Add Profile'));
    await tester.pumpAndSettle();

    expect(action!.type, ProfileChooserActionType.add);
    expect(action!.profile, isNull);
  });

  testWidgets('create local profile dialog returns a profile name', (
    tester,
  ) async {
    String? name;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  name = await showCreateLocalProfileDialog(context: context);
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
      find.widgetWithText(TextField, 'Profile name'),
      'Alice',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Create'));
    await tester.pumpAndSettle();

    expect(name, 'Alice');
  });

  testWidgets('rename local profile dialog returns edited profile name', (
    tester,
  ) async {
    ProfileEditAction? action;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  action = await showRenameLocalProfileDialog(
                    context: context,
                    currentName: 'Old Name',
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
      find.widgetWithText(TextField, 'Profile name'),
      'New Name',
    );
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();

    expect(action!.type, ProfileEditActionType.save);
    expect(action!.name, 'New Name');
  });

  testWidgets('rename local profile dialog can request delete', (tester) async {
    ProfileEditAction? action;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  action = await showRenameLocalProfileDialog(
                    context: context,
                    currentName: 'Old Name',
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

    await tester.tap(find.text('Delete Profile'));
    await tester.pumpAndSettle();

    expect(action!.type, ProfileEditActionType.delete);
    expect(action!.name, isNull);
  });

  testWidgets('rename local profile dialog offers adding to a server', (
    tester,
  ) async {
    ProfileEditAction? action;
    String? serverName;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  action = await showRenameLocalProfileDialog(
                    context: context,
                    currentName: 'Jamie',
                    serverName: serverName,
                  );
                },
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );

    // Not offered without a connected server.
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.cloud_upload_outlined), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();

    serverName = 'Den';
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.cloud_upload_outlined));
    await tester.pumpAndSettle();

    expect(action!.type, ProfileEditActionType.addToServer);
  });

  testWidgets('server add profile dialog can choose create new', (
    tester,
  ) async {
    ProfileAddChoice? choice;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  choice = await showServerProfileAddDialog(
                    context: context,
                    activeProfileId: 'profile-1',
                    profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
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

    await tester.tap(find.text('Create new profile'));
    await tester.pumpAndSettle();

    expect(choice!.type, ProfileAddChoiceType.createNew);
    expect(choice!.profile, isNull);
  });

  testWidgets('server add profile dialog can connect existing profile', (
    tester,
  ) async {
    ProfileAddChoice? choice;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  choice = await showServerProfileAddDialog(
                    context: context,
                    activeProfileId: 'profile-1',
                    profiles: const [
                      AppProfile(id: 'profile-1', name: 'Main'),
                      AppProfile(id: 'profile-2', name: 'Main'),
                      AppProfile(
                        id: 'profile-3',
                        name: 'Main',
                        originKind: 'device',
                        originDeviceName: 'Kitchen tablet',
                      ),
                    ],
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

    expect(find.text('Main - Server'), findsOneWidget);
    expect(find.text('Main - Kitchen tablet'), findsOneWidget);

    await tester.tap(find.text('Main - Kitchen tablet'));
    await tester.pumpAndSettle();

    expect(choice!.type, ProfileAddChoiceType.connectExisting);
    expect(choice!.profile!.id, 'profile-3');
  });

  testWidgets('delete local profile dialog returns confirmation', (
    tester,
  ) async {
    bool? confirmed;

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  confirmed = await confirmDeleteLocalProfileDialog(
                    context: context,
                    profileName: 'Alice',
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

    expect(find.text('Delete "Alice" from this device?'), findsOneWidget);

    await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
    await tester.pumpAndSettle();

    expect(confirmed, isTrue);
  });
}
