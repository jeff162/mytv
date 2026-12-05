import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/contacts/friend_network_sheet.dart';
import 'package:mytv_flutter/src/generated/shared_messages.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/share_bundle.dart';
import 'package:mytv_flutter/src/recommendations/share_import_service.dart';

void main() {
  LocalContact contact(String name, {String? friendProfileId}) {
    return LocalContact(
      id: 'contact-$name',
      profileId: 'me',
      name: name,
      updatedAt: 1782864000000,
      friendProfileId: friendProfileId,
    );
  }

  LocalRecommender row(String name, {String parentId = 'show-1'}) {
    return LocalRecommender(
      id: 'show:$parentId:name:${name.trim().toLowerCase()}',
      profileId: 'me',
      parentKind: 'show',
      parentId: parentId,
      name: name,
      createdAt: 1782864000000,
    );
  }

  // Same rule as the server's GET /api/contacts/suggestions.
  test('name suggestions are text recommenders who are not friends yet', () {
    expect(
      friendNameSuggestions(
        [
          row('Sally'),
          row('sally', parentId: 'show-2'),
          row('Peter'),
          row(' charlie '),
          row('Bob'),
          LocalRecommender(
            id: 'show:show-1:contact:c-dana',
            profileId: 'me',
            parentKind: 'show',
            parentId: 'show-1',
            contactId: 'c-dana',
            name: 'Dana',
            createdAt: 1,
          ),
        ],
        [contact('peter'), contact('Bob')],
      ),
      ['Sally', 'charlie'],
    );
  });

  // The web invite, which the web's import reads back field for field.
  test('a friend invite carries the name and profile id', () {
    final invite = buildFriendInvite(name: 'Jamie', profileId: 'profile-1');
    final lines = invite.split('\n');
    expect(lines.first, '-----BEGIN MYTV BUNDLE-----');
    expect(lines.last, '-----END MYTV BUNDLE-----');
    expect(jsonDecode(utf8.decode(base64Decode(lines[1]))), {
      'type': 'mytv-friend-invite',
      'name': 'Jamie',
      'profileId': 'profile-1',
    });
  });

  // An invite is checked when imported, not only on Save.
  testWidgets('an invite from a friend already added is refused at once', (
    tester,
  ) async {
    final added = <FriendDraft>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FriendNetworkSheet(
            profileId: 'me',
            profileName: 'Jamie',
            loadData: () async => (
              contacts: [contact('Sally', friendProfileId: 'sally')],
              recommenders: const <LocalRecommender>[],
              titleOf: (LocalRecommender _) => null,
            ),
            onAddFriend: (draft) async {
              added.add(draft);
              return null;
            },
            onRenameFriend: (_, _) async {},
            onLinkRecommenders: (_, _) async {},
            onDeleteFriend: (_) async {},
            checkShareCode: (_) async => const DamagedShareCode(),
            importShareCode: (_) async => 0,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('IMPORT'));
    await tester.tap(find.text('IMPORT'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextField),
      buildFriendInvite(name: 'Sal', profileId: 'sally'),
    );
    await tester.pump();
    await tester.ensureVisible(find.text('Import'));
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();
    expect(find.text(SharedMessages.friendExists('Sally')), findsOneWidget);
    expect(find.text('Save Friend'), findsNothing);
    expect(added, isEmpty);
  });

  group('Add Friend', () {
    late List<FriendDraft> added;
    late List<LocalContact> deleted;
    late List<(List<String>, String)> linked;

    Future<void> openForm(
      WidgetTester tester, {
      List<LocalContact> contacts = const [],
      List<LocalRecommender> recommenders = const [],
    }) async {
      added = [];
      deleted = [];
      linked = [];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FriendNetworkSheet(
              profileId: 'me',
              profileName: 'Jamie',
              loadData: () async => (
                contacts: contacts,
                recommenders: recommenders,
                titleOf: (LocalRecommender r) => 'Title of ${r.parentId}',
              ),
              onAddFriend: (draft) async {
                added.add(draft);
                return contact(draft.name);
              },
              onRenameFriend: (_, _) async {},
              onLinkRecommenders: (rows, contactId) async =>
                  linked.add(([for (final r in rows) r.parentId], contactId)),
              onDeleteFriend: (contact) async => deleted.add(contact),
              checkShareCode: (_) async => const DamagedShareCode(),
              importShareCode: (_) async => 0,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('ADD FRIEND'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ADD FRIEND'));
      await tester.pumpAndSettle();
    }

    Future<void> fillAndSave(
      WidgetTester tester, {
      required String name,
      String profileId = '',
    }) async {
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), name);
      await tester.enterText(fields.at(1), profileId);
      await tester.pump();
      await tester.ensureVisible(find.text('Save Friend'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save Friend'));
      await tester.pumpAndSettle();
    }

    testWidgets('refuses adding this profile itself', (tester) async {
      await openForm(tester);
      await fillAndSave(tester, name: 'Me again', profileId: 'me');
      expect(added, isEmpty);
    });

    testWidgets('refuses a friend already added', (tester) async {
      await openForm(
        tester,
        contacts: [contact('Sally', friendProfileId: 'sally')],
      );
      await fillAndSave(tester, name: 'Sal', profileId: ' sally ');
      expect(added, isEmpty);
      expect(deleted, isEmpty);
    });

    testWidgets('adds a friend by name and profile ID', (tester) async {
      await openForm(tester);
      await fillAndSave(tester, name: ' Dana ', profileId: ' dana ');
      expect(added.single.name, 'Dana');
      expect(added.single.friendProfileId, 'dana');
    });

    // Friends can share a name, so the shows naming the new friend as text
    // are listed for the user to tick, all ticked to start.
    testWidgets('a new friend is offered the shows that name them as text', (
      tester,
    ) async {
      await openForm(
        tester,
        recommenders: [
          row('Uncle Bob', parentId: 'show-1'),
          row('uncle bob', parentId: 'show-2'),
          row('Sally', parentId: 'show-3'),
        ],
      );
      await fillAndSave(tester, name: 'Uncle Bob');

      expect(find.text('Is this Uncle Bob?'), findsOneWidget);
      expect(find.text('Title of show-1'), findsOneWidget);
      expect(find.text('Title of show-3'), findsNothing);
      await tester.tap(find.text('Clear all'));
      await tester.pump();
      await tester.tap(find.text('Title of show-2'));
      await tester.pump();
      await tester.tap(find.text('Link'));
      await tester.pumpAndSettle();
      expect(linked.single.$1, ['show-2']);
      expect(linked.single.$2, 'contact-Uncle Bob');
    });

    testWidgets('Mark all ticks every show again', (tester) async {
      await openForm(
        tester,
        recommenders: [
          row('Bob'),
          row('bob', parentId: 'show-2'),
        ],
      );
      await fillAndSave(tester, name: 'Bob');
      await tester.tap(find.text('Clear all'));
      await tester.pump();
      await tester.tap(find.text('Mark all'));
      await tester.pump();
      await tester.tap(find.text('Link'));
      await tester.pumpAndSettle();
      expect(linked.single.$1.toSet(), {'show-1', 'show-2'});
    });
  });
}
