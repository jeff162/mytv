import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/contacts/friend_network_sheet.dart';
import 'package:mytv_flutter/src/generated/shared_messages.dart';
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
    const bundle = ShareBundle(
      senderName: 'Alice',
      shows: [
        ShareBundleShow(title: 'Severance', mediaType: MediaType.tv),
        ShareBundleShow(title: 'Shogun', mediaType: MediaType.tv),
      ],
      timestamp: 1,
    );
    shareCode = shareMessage(
      await buildShareCode(senderId: 'alice-profile', bundle: bundle),
    );
    preview = ShareImportPreview(
      contact: const LocalContact(
        id: 'contact-alice',
        profileId: 'me',
        name: 'Alice',
        updatedAt: 1,
        friendProfileId: 'alice-profile',
      ),
      senderId: 'alice-profile',
      bundle: bundle,
      kinds: const [IncomingShowKind.fresh, IncomingShowKind.receivedBefore],
    );
  });

  final invite = buildFriendInvite(name: 'Carol', profileId: 'carol-profile');
  final backup =
      '-----BEGIN MYTV BUNDLE-----\n'
      '${base64Encode(utf8.encode(jsonEncode({'type': 'mytv-backup-all'})))}\n'
      '-----END MYTV BUNDLE-----';

  group('Recs import panel', () {
    late List<FriendDraft> friendDrafts;
    late List<ShareImportPreview> imported;
    late ShareImportCheck checkResult;
    String? inviteRefusal;

    Future<void> pumpPanel(WidgetTester tester) async {
      friendDrafts = [];
      imported = [];
      inviteRefusal = null;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ImportRecommendationPanel(
              checkShareCode: (_) async => checkResult,
              importShareCode: (preview) async {
                imported.add(preview);
                return 2;
              },
              checkFriendInvite: (_) async => inviteRefusal,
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
    });

    testWidgets('an invite from a friend already added is refused at once', (
      tester,
    ) async {
      await pumpPanel(tester);
      inviteRefusal = 'Carol is already in your Friend Network!';
      await paste(tester, invite);
      expect(find.text(inviteRefusal!), findsOneWidget);
      expect(friendDrafts, isEmpty);
    });

    testWidgets('a code damaged on the way is refused', (tester) async {
      checkResult = const DamagedShareCode();
      await pumpPanel(tester);
      await paste(tester, shareCode);
      expect(find.text(SharedMessages.shareDamaged), findsOneWidget);
      expect(imported, isEmpty);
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
      expect(
        find.text(SharedMessages.shareUnknownSender('Dana')),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(friendDrafts, isEmpty);

      await tester.tap(find.text('IMPORT NOW'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('OK'));
      await tester.pumpAndSettle();
      expect(friendDrafts.single.name, 'Dana');
      expect(friendDrafts.single.friendProfileId, 'dana-profile');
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
