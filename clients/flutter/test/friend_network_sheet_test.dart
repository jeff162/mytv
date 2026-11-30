import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/contacts/friend_network_sheet.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/share_bundle.dart';
import 'package:mytv_flutter/src/recommendations/import_ui.dart';
import 'package:mytv_flutter/src/recommendations/share_import_service.dart';

void main() {
  LocalContact contact(String name, {String? friendProfileId, String? secret}) {
    return LocalContact(
      id: 'contact-$name',
      profileId: 'me',
      name: name,
      updatedAt: 1782864000000,
      friendProfileId: friendProfileId,
      secret: secret,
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
  test('a friend invite carries the name, profile id and secret', () {
    final invite = buildFriendInvite(
      name: 'Jamie',
      profileId: 'profile-1',
      secret: 'ABCD1234',
    );
    final lines = invite.split('\n');
    expect(lines.first, '-----BEGIN MYTV BUNDLE-----');
    expect(lines.last, '-----END MYTV BUNDLE-----');
    expect(jsonDecode(utf8.decode(base64Decode(lines[1]))), {
      'type': 'mytv-friend-invite',
      'name': 'Jamie',
      'profileId': 'profile-1',
      'secret': 'ABCD1234',
    });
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
              loadShareSecret: () async => 'MYSECRET',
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
              checkShareCode: (_) async => const SecretMismatch(),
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
      String secret = '',
    }) async {
      final fields = find.byType(TextField);
      await tester.enterText(fields.at(0), name);
      await tester.enterText(fields.at(1), profileId);
      await tester.enterText(fields.at(2), secret);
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

    testWidgets('refuses a friend already added with the same secret', (
      tester,
    ) async {
      await openForm(
        tester,
        contacts: [contact('Sally', friendProfileId: 'sally', secret: 'S1')],
      );
      await fillAndSave(tester, name: 'Sal', profileId: 'sally', secret: 'S1');
      expect(added, isEmpty);
      expect(deleted, isEmpty);
    });

    testWidgets('a profile ID needs a secret', (tester) async {
      await openForm(tester);
      final secretOptional = find.text(
        'SHARED SECRET (OPTIONAL)',
        findRichText: true,
      );
      expect(secretOptional, findsOneWidget);
      await fillAndSave(tester, name: 'Dana', profileId: 'dana');
      expect(added, isEmpty);
      expect(find.text(friendSecretRequiredMessage), findsOneWidget);
      // With an ID entered, the secret is no longer marked optional.
      expect(secretOptional, findsNothing);
    });

    testWidgets('a known friend with a new secret replaces the old entry', (
      tester,
    ) async {
      final old = contact('Sally', friendProfileId: 'sally', secret: 'S1');
      await openForm(tester, contacts: [old]);
      await fillAndSave(
        tester,
        name: ' Sally ',
        profileId: ' sally ',
        secret: 'S2',
      );
      expect(deleted, [old]);
      expect(added.single.name, 'Sally');
      expect(added.single.friendProfileId, 'sally');
      expect(added.single.secret, 'S2');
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
