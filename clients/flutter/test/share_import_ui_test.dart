import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/contacts/friend_network_sheet.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/import_recommendation_panel.dart';
import 'package:mytv_flutter/src/recommendations/import_ui.dart';
import 'package:mytv_flutter/src/recommendations/share_bundle.dart';
import 'package:mytv_flutter/src/recommendations/share_import_service.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';

void main() {
  late String shareCode;
  late ShareImportPreview preview;

  setUpAll(() async {
    shareCode = await encryptShareBundle(
      const ShareBundle(
        senderName: 'Alice',
        shows: [
          ShareBundleShow(title: 'Severance', mediaType: MediaType.tv),
          ShareBundleShow(title: 'Shogun', mediaType: MediaType.tv),
        ],
        timestamp: 1,
      ),
      secret: 'ALICEKEY',
      senderId: 'alice-profile',
    );
    final envelope = parseShareEnvelope(shareCode)!;
    preview = ShareImportPreview(
      contact: const LocalContact(
        id: 'contact-alice',
        profileId: 'me',
        name: 'Alice',
        updatedAt: 1,
        friendProfileId: 'alice-profile',
      ),
      envelope: envelope,
      bundle: await decryptShareBundle(envelope, secrets: ['ALICEKEY']),
      kinds: const [IncomingShowKind.fresh, IncomingShowKind.receivedBefore],
    );
  });

  final invite = buildFriendInvite(
    name: 'Carol',
    profileId: 'carol-profile',
    secret: 'CAROLKEY',
  );
  final backup =
      '-----BEGIN MYTV BUNDLE-----\n'
      '${base64Encode(utf8.encode(jsonEncode({'type': 'mytv-backup-all'})))}\n'
      '-----END MYTV BUNDLE-----';

  group('Recs import panel', () {
    late List<FriendDraft> friendDrafts;
    late List<ShareImportPreview> imported;
    late ShareImportCheck checkResult;
    late Map<String, String> householdSecrets;

    setUp(() => householdSecrets = {});

    Future<void> pumpPanel(WidgetTester tester) async {
      friendDrafts = [];
      imported = [];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ImportRecommendationPanel(
              checkShareCode: (_) async => checkResult,
              importShareCode: (preview) async {
                imported.add(preview);
                return 2;
              },
              loadHouseholdSecret: (id) async => householdSecrets[id],
              onAddFriend: friendDrafts.add,
              onClose: () {},
            ),
          ),
        ),
      );
      await tester.tap(find.text('OR PASTE MANUALLY'));
      await tester.pump();
    }

    Future<void> paste(WidgetTester tester, String text) async {
      await tester.enterText(find.byType(TextField), text);
      await tester.tap(find.text('IMPORT NOW'));
      await tester.pumpAndSettle();
    }

    testWidgets('an invite opens Add Friend filled in', (tester) async {
      await pumpPanel(tester);
      await paste(tester, 'Add me!\n$invite');
      expect(friendDrafts.single.name, 'Carol');
      expect(friendDrafts.single.friendProfileId, 'carol-profile');
      expect(friendDrafts.single.secret, 'CAROLKEY');
    });

    testWidgets('a backup is refused', (tester) async {
      await pumpPanel(tester);
      await paste(tester, backup);
      expect(find.text(backupImportMessage), findsOneWidget);
      expect(imported, isEmpty);
    });

    testWidgets('a code imports only once confirmed', (tester) async {
      checkResult = preview;
      await pumpPanel(tester);

      await paste(tester, shareCode);
      expect(
        find.textContaining(
          '1 new and 1 sent before recommendations from Alice',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(imported, isEmpty);

      await tester.tap(find.text('IMPORT NOW'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(imported, [preview]);
      expect(
        find.text('Imported 2 recommendations from Alice!'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 2));
    });

    testWidgets('a code from an unknown sender offers to add them', (
      tester,
    ) async {
      checkResult = const UnknownSender(
        profileId: 'dana-profile',
        name: 'Dana',
      );
      await pumpPanel(tester);
      await paste(tester, shareCode);
      expect(find.text(unknownFriendPrompt('Dana')), findsOneWidget);
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(friendDrafts.single.name, 'Dana');
      expect(friendDrafts.single.friendProfileId, 'dana-profile');
      expect(friendDrafts.single.secret, isNull);
    });

    testWidgets('a household sender is offered with their secret', (
      tester,
    ) async {
      householdSecrets['dana-profile'] = 'DANAKEY1';
      checkResult = const UnknownSender(
        profileId: 'dana-profile',
        name: 'Dana',
      );
      await pumpPanel(tester);
      await paste(tester, shareCode);
      expect(
        find.text(householdFriendPrompt('Dana', alreadyFriend: false)),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(friendDrafts, isEmpty);

      await tester.tap(find.text('IMPORT NOW'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(friendDrafts.single.friendProfileId, 'dana-profile');
      expect(friendDrafts.single.secret, 'DANAKEY1');
    });

    const savedWithoutSecret = MissingSecret(
      contact: LocalContact(
        id: 'contact-dana',
        profileId: 'me',
        name: 'Dana',
        updatedAt: 1,
        friendProfileId: 'dana-profile',
      ),
    );

    testWidgets('a friend saved without a secret is told to paste the invite', (
      tester,
    ) async {
      checkResult = savedWithoutSecret;
      await pumpPanel(tester);
      await paste(tester, shareCode);
      expect(find.text(missingSecretMessage('Dana')), findsOneWidget);
      expect(friendDrafts, isEmpty);
    });

    testWidgets('a household friend saved without a secret is offered it', (
      tester,
    ) async {
      householdSecrets['dana-profile'] = 'DANAKEY1';
      checkResult = savedWithoutSecret;
      await pumpPanel(tester);
      await paste(tester, shareCode);
      expect(
        find.text(householdFriendPrompt('Dana', alreadyFriend: true)),
        findsOneWidget,
      );
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(friendDrafts.single.name, 'Dana');
      expect(friendDrafts.single.secret, 'DANAKEY1');
    });
  });

  testWidgets('Friend Network previews a code, then imports on confirm', (
    tester,
  ) async {
    final imported = <ShareImportPreview>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: FriendNetworkSheet(
            profileId: 'me',
            profileName: 'Jamie',
            loadShareSecret: () async => 'MYSECRET',
            loadData: () async => (
              contacts: const <LocalContact>[],
              recommenders: const <LocalRecommender>[],
              titleOf: (LocalRecommender _) => null,
            ),
            onAddFriend: (_) async => null,
            onRenameFriend: (_, _) async {},
            onLinkRecommenders: (_, _) async {},
            onDeleteFriend: (_) async {},
            checkShareCode: (_) async => preview,
            importShareCode: (preview) async {
              imported.add(preview);
              return 2;
            },
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('IMPORT'));
    await tester.tap(find.text('IMPORT'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), shareCode);
    await tester.pump();
    await tester.ensureVisible(find.text('Import'));
    await tester.tap(find.text('Import'));
    await tester.pumpAndSettle();
    expect(find.text('Import Recommendations'), findsOneWidget);
    expect(find.text('Shogun'), findsOneWidget);
    expect(imported, isEmpty);

    await tester.ensureVisible(find.text('Confirm Import'));
    await tester.tap(find.text('Confirm Import'));
    await tester.pumpAndSettle();
    expect(imported, [preview]);
    expect(
      find.text('Successfully imported 2 recommendations from Alice!'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 3));
  });
}
