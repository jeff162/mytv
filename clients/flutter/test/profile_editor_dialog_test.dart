// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:mytv_flutter/src/session/profile_avatar.dart';
import 'package:mytv_flutter/src/session/profile_editor_dialog.dart';
import 'package:mytv_flutter/src/session/session_models.dart';

void main() {
  late List<ProfileEdit> saves;
  late List<String?> saveResults;
  ProfileEditorOutcome? outcome;
  var closed = false;

  Future<void> open(
    WidgetTester tester, {
    AppProfile? profile,
    required ProfileSyncSetting sync,
    String? removeLabel,
  }) async {
    closed = false;
    outcome = null;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => FilledButton(
              onPressed: () async {
                outcome = await showProfileEditorDialog(
                  context: context,
                  profile: profile,
                  sync: sync,
                  removeLabel: removeLabel,
                  onSave: (edit) async {
                    saves.add(edit);
                    return saveResults.isEmpty ? null : saveResults.removeAt(0);
                  },
                );
                closed = true;
              },
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
  }

  Finder field(String hint) => find.widgetWithText(TextField, hint);

  // The dialog scrolls, and on the test screen its buttons can sit below the
  // fold.
  Future<void> tapButton(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.pumpAndSettle();
    await tester.tap(find.text(label));
  }

  setUp(() {
    saves = [];
    saveResults = [];
  });

  testWidgets('creating sends the name, initials, picked color and Private', (
    tester,
  ) async {
    await open(
      tester,
      sync: const ChoosableSync(
        serverName: 'Den',
        private: false,
        connected: true,
      ),
    );

    await tester.enterText(field('Name'), 'Ann Lee');
    await tester.enterText(field('Max 2'), 'zq');
    await tester.tap(find.bySemanticsLabel('Teal'));
    await tester.tap(find.text('Local to device'));
    await tester.pumpAndSettle();
    await tapButton(tester, 'Create');
    await tester.pumpAndSettle();

    expect(saves, hasLength(1));
    expect(saves.single.name, 'Ann Lee');
    expect(saves.single.initials, 'ZQ');
    expect(saves.single.color, '00695c');
    expect(saves.single.private, isTrue);
    expect(outcome, ProfileEditorOutcome.saved);
  });

  testWidgets('the preview shows the name\'s initials until some are typed', (
    tester,
  ) async {
    await open(tester, sync: const NoServerSync());
    ProfileAvatar preview() =>
        tester.widget<ProfileAvatar>(find.byType(ProfileAvatar));

    await tester.enterText(field('Name'), 'Ann Lee');
    await tester.pump();
    expect(displayInitials(preview().profile), 'AL');

    await tester.enterText(field('Max 2'), 'q');
    await tester.pump();
    expect(displayInitials(preview().profile), 'Q');
  });

  testWidgets('a failed save keeps the dialog and what was typed', (
    tester,
  ) async {
    saveResults = ['You need to be connected.'];
    await open(
      tester,
      profile: const AppProfile(id: 'p', name: 'Old', color: '2e7d32'),
      sync: const OnServerSync(serverName: 'Den'),
    );

    await tester.enterText(field('Name'), 'New');
    await tapButton(tester, 'Save');
    await tester.pumpAndSettle();

    expect(closed, isFalse);
    expect(find.text('New'), findsOneWidget);

    await tapButton(tester, 'Save');
    await tester.pumpAndSettle();
    expect(saves.map((edit) => edit.name), ['New', 'New']);
    expect(saves.last.color, '2e7d32');
    expect(outcome, ProfileEditorOutcome.saved);
  });

  testWidgets('a profile on the server cannot be made private', (tester) async {
    await open(
      tester,
      profile: const AppProfile(id: 'p', name: 'Sid'),
      sync: const OnServerSync(serverName: 'Den'),
    );

    await tester.tap(find.text('Local to device'));
    await tester.pumpAndSettle();
    await tapButton(tester, 'Save');
    await tester.pumpAndSettle();

    expect(saves.single.private, isFalse);
  });

  testWidgets(
    'without a server there is no choice and the profile is private',
    (tester) async {
      await open(tester, sync: const NoServerSync());

      expect(find.text('Local to device'), findsNothing);
      expect(find.text('Sync with server'), findsNothing);
      await tester.enterText(field('Name'), 'Solo');
      await tapButton(tester, 'Create');
      await tester.pumpAndSettle();

      expect(saves.single.private, isTrue);
    },
  );

  testWidgets('Remove is offered when named, and saves nothing', (
    tester,
  ) async {
    const profile = AppProfile(id: 'p', name: 'Jo');
    await open(
      tester,
      profile: profile,
      sync: const OnServerSync(serverName: 'Den'),
    );
    expect(find.text('Delete Profile'), findsNothing);
    expect(find.text('Remove from This Device'), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(outcome, isNull);

    await open(
      tester,
      profile: profile,
      sync: const ChoosableSync(
        serverName: 'Den',
        private: true,
        connected: true,
      ),
      removeLabel: 'Delete Profile',
    );
    await tester.ensureVisible(find.text('Delete Profile'));
    await tester.tap(find.text('Delete Profile'));
    await tester.pumpAndSettle();

    expect(outcome, ProfileEditorOutcome.removeRequested);
    expect(saves, isEmpty);
  });

  testWidgets('a name is required', (tester) async {
    await open(tester, sync: const NoServerSync());

    await tapButton(tester, 'Create');
    await tester.pumpAndSettle();

    expect(saves, isEmpty);
    expect(closed, isFalse);
  });
}
