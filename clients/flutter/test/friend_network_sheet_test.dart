import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/contacts/friend_network_sheet.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/share_bundle.dart';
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

  LocalRecommendation rec(String recommender) {
    return LocalRecommendation(
      id: 'rec-$recommender',
      profileId: 'me',
      title: 'Show',
      updatedAt: 1782864000000,
      recommender: recommender,
    );
  }

  // Same rule as the server's GET /api/contacts/suggestions.
  test('name suggestions are recommenders who are not friends yet', () {
    expect(
      friendNameSuggestions(
        [rec('Sally, Peter'), rec(' charlie '), rec('Bob'), rec('')],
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

    Future<void> openForm(
      WidgetTester tester, {
      List<LocalContact> contacts = const [],
    }) async {
      added = [];
      deleted = [];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: FriendNetworkSheet(
              profileId: 'me',
              profileName: 'Jamie',
              loadShareSecret: () async => 'MYSECRET',
              loadData: () async => (
                contacts: contacts,
                recommendations: const <LocalRecommendation>[],
              ),
              onAddFriend: (draft) async => added.add(draft),
              onRenameFriend: (_, _) async {},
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
  });
}
