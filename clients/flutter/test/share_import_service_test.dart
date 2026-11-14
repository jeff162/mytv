import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/recommendation_mutation_service.dart';
import 'package:mytv_flutter/src/recommendations/share_bundle.dart';
import 'package:mytv_flutter/src/recommendations/share_import_service.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase database;

  setUpAll(() async {
    database = await initializeTestDatabase();
  });

  // Each test uses its own profile, so rows from other tests do not mix in.
  Future<(ShareImportService, String)> seed() async {
    final profileId = 'bob-${DateTime.now().microsecondsSinceEpoch}';
    await database.upsertContact(
      LocalContact(
        id: 'contact-alice-$profileId',
        profileId: profileId,
        name: 'Alice',
        updatedAt: 1,
        friendProfileId: 'alice-profile',
        secret: 'ALICEKEY',
      ),
    );
    final service = ShareImportService(
      database: database,
      recommendations: RecommendationMutationService(
        database: database,
        profileIdProvider: () async => profileId,
      ),
      profileIdProvider: () async => profileId,
    );
    return (service, profileId);
  }

  Future<ShareEnvelope> code({
    String secret = 'ALICEKEY',
    String senderId = 'alice-profile',
  }) async {
    return parseShareEnvelope(
      await encryptShareBundle(
        const ShareBundle(
          senderName: 'Alice',
          shows: [
            ShareBundleShow(
              title: 'Severance',
              service: 'Apple TV+',
              tmdbId: 95396,
            ),
            ShareBundleShow(title: 'the bear', service: 'Hulu'),
            ShareBundleShow(title: 'Shogun', service: 'Hulu', tmdbId: 126308),
          ],
          timestamp: 1782864000000,
        ),
        secret: secret,
        senderId: senderId,
      ),
    )!;
  }

  // The same case as the server's "share import preview and import agree on
  // duplicates and re-sends" route test.
  test('preview and import agree on duplicates and re-sends', () async {
    final (service, profileId) = await seed();
    await database.upsertRecommendation(
      LocalRecommendation(
        id: 'rec-bear-$profileId',
        profileId: profileId,
        title: 'The Bear',
        updatedAt: 1,
        rawJson: jsonEncode({'tmdbId': 136315}),
      ),
    );
    // Alice sent Shogun before; that recommendation has since been deleted.
    await database.insertReceivedRecommendation(
      LocalReceivedRecommendation(
        id: 'old-receipt-$profileId',
        profileId: profileId,
        contactId: 'contact-alice-$profileId',
        friendProfileId: 'alice-profile',
        receivedAt: 1,
        tmdbId: 126308,
      ),
    );

    final preview = await service.check(await code()) as ShareImportPreview;
    expect(preview.from, 'Alice');
    expect(preview.freshCount, 1);
    expect(preview.receivedBeforeCount, 1);
    expect(preview.duplicateCount, 1);

    expect(await service.import(preview), 2);
    final recommendations = await database.getRecommendations(
      profileId: profileId,
    );
    expect(recommendations.map((r) => r.title).toSet(), {
      'The Bear',
      'Severance',
      'Shogun',
    });
    final severance = recommendations.firstWhere((r) => r.title == 'Severance');
    expect(severance.recommender, 'Alice');
    expect(severance.service, 'Apple TV+');

    final received = await database.getReceivedRecommendations(
      profileId: profileId,
      friendProfileId: 'alice-profile',
    );
    expect(received, hasLength(4));
    final queued = await database.getQueuedOperations(profileId: profileId);
    expect(
      queued.where((op) => op.entityType == 'received').length,
      3,
      reason: 'every show in the code is a receipt for sync',
    );
    expect(
      queued.where(
        (op) => op.entityType == 'recommendation' && op.action == 'create',
      ),
      hasLength(2),
    );

    // Everything is a recommendation now, so a second import adds nothing.
    final again = await service.check(await code()) as ShareImportPreview;
    expect(again.duplicateCount, 3);
  });

  test('a code from someone who is not a friend asks to add them', () async {
    final (service, _) = await seed();
    final check = await service.check(await code(senderId: 'stranger'));
    expect(check, isA<UnknownSender>());
    expect((check as UnknownSender).profileId, 'stranger');
    expect(check.name, 'Alice');
  });

  test('a code no friend secret opens is refused', () async {
    final (service, _) = await seed();
    expect(
      await service.check(await code(secret: 'OTHERKEY')),
      isA<SecretMismatch>(),
    );
  });
}
