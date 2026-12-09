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
    // Every profile can be edited, as on the web.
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
                    profiles: const [AppProfile(id: 'profile-1', name: 'Main')],
                    serverName: 'Home',
                    connected: true,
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
                    serverName: 'Home',
                    connected: true,
                    profiles: const [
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

  Future<void> openAddDialog(
    WidgetTester tester, {
    required List<AppProfile> profiles,
    required bool connected,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () => showServerProfileAddDialog(
                  context: context,
                  profiles: profiles,
                  serverName: 'Home',
                  connected: connected,
                ),
                child: const Text('Open'),
              );
            },
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  testWidgets('server add profile dialog says when every profile is here', (
    tester,
  ) async {
    await openAddDialog(tester, profiles: const [], connected: true);

    expect(
      find.text('Every profile on Home is already on this device.'),
      findsOneWidget,
    );
  });

  testWidgets('server add profile dialog offers none while offline', (
    tester,
  ) async {
    await openAddDialog(
      tester,
      profiles: const [AppProfile(id: 'profile-2', name: 'Kid')],
      connected: false,
    );

    expect(find.textContaining("Can't reach Home right now"), findsOneWidget);
    expect(find.text('Kid'), findsNothing);
    expect(find.text('Create new profile'), findsOneWidget);
  });

  Future<bool?> confirmRemove(
    WidgetTester tester, {
    String? serverName,
    int unsentChanges = 0,
    required String expectedMessage,
    required String button,
  }) async {
    bool? confirmed;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) {
              return FilledButton(
                onPressed: () async {
                  confirmed = await confirmRemoveProfileDialog(
                    context: context,
                    profileName: 'Alice',
                    serverName: serverName,
                    unsentChanges: unsentChanges,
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
    expect(find.text(expectedMessage), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, button));
    await tester.pumpAndSettle();
    return confirmed;
  }

  testWidgets('removing a device-only profile asks to delete it', (
    tester,
  ) async {
    final confirmed = await confirmRemove(
      tester,
      expectedMessage:
          'Delete "Alice" and its shows from this device? It isn\'t on a '
          "server, so this can't be undone.",
      button: 'Delete',
    );

    expect(confirmed, isTrue);
  });

  testWidgets('removing a server profile says it stays on the server', (
    tester,
  ) async {
    final confirmed = await confirmRemove(
      tester,
      serverName: 'Home',
      expectedMessage:
          'Remove "Alice" from this device? It stays on Home, and Add '
          'Profile brings it back.',
      button: 'Remove',
    );

    expect(confirmed, isTrue);
  });

  testWidgets('removing a server profile names its unsent changes', (
    tester,
  ) async {
    final confirmed = await confirmRemove(
      tester,
      serverName: 'Home',
      unsentChanges: 2,
      expectedMessage:
          'Remove "Alice" from this device? It stays on Home, and Add '
          "Profile brings it back. 2 changes haven't been sent to Home yet. "
          "They're sent first if Home can be reached, and lost if it can't.",
      button: 'Remove',
    );

    expect(confirmed, isTrue);
  });
}
