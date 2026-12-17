import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/backup/backup_export.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/household_inbox.dart';
import 'package:mytv_flutter/src/recommendations/recommendation_mutation_service.dart';
import 'package:mytv_flutter/src/recommendations/share_bundle.dart';
import 'package:mytv_flutter/src/recommendations/share_import_service.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';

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

  // The profile's recommender rows as (parent kind, parent title, friend
  // id, name), sorted.
  Future<List<(String, String, String?, String)>> recommenderRows(
    String profileId,
  ) async {
    final titles = {
      for (final show in await database.getShows(profileId: profileId))
        show.id: show.title,
      for (final rec in await database.getRecommendations(profileId: profileId))
        rec.id: rec.title,
    };
    return [
      for (final row in await database.getRecommenders(profileId: profileId))
        (row.parentKind, titles[row.parentId]!, row.contactId, row.name),
    ]..sort((a, b) => a.$2.compareTo(b.$2));
  }

  Future<Map<String, Object?>> code({String senderId = 'alice-profile'}) {
    return buildShareCode(
      senderId: senderId,
      bundle: const ShareBundle(
        senderName: 'Alice',
        shows: [
          ShareBundleShow(
            title: 'Severance',
            mediaType: MediaType.tv,
            service: 'Apple TV+',
            tmdbId: 95396,
          ),
          ShareBundleShow(
            title: 'the bear',
            mediaType: MediaType.tv,
            service: 'Hulu',
          ),
          ShareBundleShow(
            title: 'Shogun',
            mediaType: MediaType.tv,
            service: 'Hulu',
            tmdbId: 126308,
          ),
        ],
        timestamp: 1782864000000,
      ),
    );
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
        mediaType: MediaType.tv,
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
    // Alice recommended all three, the duplicate too, as the friend.
    final alice = 'contact-alice-$profileId';
    expect(await recommenderRows(profileId), [
      ('recommendation', 'Severance', alice, 'Alice'),
      ('recommendation', 'Shogun', alice, 'Alice'),
      ('recommendation', 'The Bear', alice, 'Alice'),
    ]);
    expect(queued.where((op) => op.entityType == 'recommender'), hasLength(3));

    // Everything is a recommendation now, so a second import adds nothing.
    final again = await service.check(await code()) as ShareImportPreview;
    expect(again.duplicateCount, 3);
  });

  // The same case as the server's "a shared movie is not the TV show with
  // its TMDB id or title" route test.
  test('a shared movie is not the TV show with its TMDB id or title', () async {
    final (service, profileId) = await seed();
    await database.upsertShow(
      LocalShow(
        id: 'show-severance-$profileId',
        profileId: profileId,
        title: 'Severance',
        status: 'watching',
        updatedAt: 1,
        rawJson: jsonEncode({'tmdbId': 95396}),
      ),
    );
    await database.upsertRecommendation(
      LocalRecommendation(
        id: 'rec-fargo-$profileId',
        profileId: profileId,
        title: 'Fargo',
        updatedAt: 1,
        rawJson: jsonEncode({'tmdbId': 60622}),
      ),
    );
    final shareCode = await buildShareCode(
      senderId: 'alice-profile',
      bundle: const ShareBundle(
        senderName: 'Alice',
        shows: [
          ShareBundleShow(
            title: 'Heat',
            mediaType: MediaType.movie,
            tmdbId: 95396,
          ),
          ShareBundleShow(
            title: 'Fargo',
            mediaType: MediaType.movie,
            tmdbId: 275,
          ),
          ShareBundleShow(
            title: 'Severance',
            mediaType: MediaType.tv,
            tmdbId: 95396,
          ),
        ],
        timestamp: 0,
      ),
    );

    final preview = await service.check(shareCode) as ShareImportPreview;
    expect(preview.kinds, [
      IncomingShowKind.fresh,
      IncomingShowKind.fresh,
      IncomingShowKind.duplicate,
    ]);
    expect(await service.import(preview), 2);
    final recommendations = [
      for (final rec in await database.getRecommendations(profileId: profileId))
        (rec.title, jsonDecode(rec.rawJson!)['mediaType'] ?? 'tv'),
    ]..sort((a, b) => '$a'.compareTo('$b'));
    expect(recommendations, [
      ('Fargo', 'movie'),
      ('Fargo', 'tv'),
      ('Heat', 'movie'),
    ]);
    final received = await database.getReceivedRecommendations(
      profileId: profileId,
      friendProfileId: 'alice-profile',
    );
    expect(received.map((row) => (row.title, row.mediaType)).toSet(), {
      ('Heat', MediaType.movie),
      ('Fargo', MediaType.movie),
      ('Severance', MediaType.tv),
    });
  });

  // The same case as the server's "an accepted send keeps only poster
  // addresses MyTV loads" route test.
  test('an import keeps only poster addresses MyTV loads', () async {
    final (service, profileId) = await seed();
    const tmdbPoster = 'https://image.tmdb.org/t/p/w500/dark.jpg';
    final shareCode = await buildShareCode(
      senderId: 'alice-profile',
      bundle: const ShareBundle(
        senderName: 'Alice',
        shows: [
          ShareBundleShow(
            title: 'Dark',
            mediaType: MediaType.tv,
            tmdbId: 70523,
            posterUrl: tmdbPoster,
          ),
          ShareBundleShow(
            title: 'Andor',
            mediaType: MediaType.tv,
            tmdbId: 83867,
            posterUrl: 'http://192.168.1.1/admin',
          ),
        ],
        timestamp: 0,
      ),
    );

    final preview = await service.check(shareCode) as ShareImportPreview;
    expect(await service.import(preview), 2);
    final posters = {
      for (final rec in await database.getRecommendations(profileId: profileId))
        rec.title: jsonDecode(rec.rawJson!)['posterUrl'],
    };
    expect(posters, {'Dark': tmdbPoster, 'Andor': null});
  });

  test('a code holding a title of no known media type is refused', () async {
    final (service, _) = await seed();
    // Shows written as given, as another version of MyTV might send them.
    final content = <String, Object?>{
      'type': shareCodeType,
      'v': shareCodeVersion,
      'senderId': 'alice-profile',
      'senderName': 'Alice',
      'shows': [
        {'title': 'Dune', 'mediaType': 'movie', 'tmdbId': 438631},
        {'title': 'Someone', 'mediaType': 'person', 'tmdbId': 1},
      ],
      'timestamp': 0,
    };
    final shareCode = {
      ...content,
      'integrityHash': await backupIntegrityHash(content),
    };
    expect(await service.check(shareCode), isA<UnreadableShareCode>());
  });

  test('a code from this profile itself is refused', () async {
    final (service, profileId) = await seed();
    expect(
      await service.check(await code(senderId: profileId)),
      isA<OwnShareCode>(),
    );
  });

  test('a code from someone who is not a friend asks to add them', () async {
    final (service, _) = await seed();
    final check = await service.check(await code(senderId: 'stranger'));
    expect(check, isA<UnknownSender>());
    expect((check as UnknownSender).profileId, 'stranger');
    expect(check.name, 'Alice');
  });

  // A code changed on the way is refused before anything else is read, as
  // the server's "a share code changed on the way is refused" route test.
  test('a code changed on the way is refused', () async {
    final (service, profileId) = await seed();
    final intact = await code();
    final shows = (intact['shows'] as List).cast<Map<String, Object?>>();
    for (final damaged in [
      {
        ...intact,
        'shows': [
          {...shows.first, 'title': 'Severence'},
          ...shows.skip(1),
        ],
      },
      {...intact, 'senderId': 'stranger'},
      {...intact}..remove('integrityHash'),
    ]) {
      expect(await service.check(damaged), isA<DamagedShareCode>());
    }
    expect(await database.getRecommendations(profileId: profileId), isEmpty);
    expect(await service.check(intact), isA<ShareImportPreview>());
  });

  // A private profile accepts a household send on the device, by the rules
  // of the server's accept (the "household inbox accept follows the share
  // import rules" route test).
  group('household send to a private profile', () {
    HouseholdInboxItem send({String senderProfileId = 'alice-profile'}) =>
        HouseholdInboxItem(
          id: 'send-1',
          senderProfileId: senderProfileId,
          senderName: 'Alice Smith',
          sentAt: 1782864000000,
          shows: const [
            HouseholdInboxShow(
              title: 'Severance',
              mediaType: MediaType.tv,
              service: 'Apple TV+',
              tmdbId: 95396,
            ),
            HouseholdInboxShow(
              title: 'The Bear',
              mediaType: MediaType.tv,
              service: 'Hulu',
              tmdbId: 136315,
            ),
            HouseholdInboxShow(
              title: 'shogun',
              mediaType: MediaType.tv,
              service: 'Hulu',
            ),
            HouseholdInboxShow(
              title: 'Andor',
              mediaType: MediaType.tv,
              service: 'Disney+',
              tmdbId: 83867,
            ),
          ],
        );

    Future<(ShareImportService, String)> seedLists() async {
      final (service, profileId) = await seed();
      await database.upsertShow(
        LocalShow(
          id: 'show-bear-$profileId',
          profileId: profileId,
          title: 'The Bear',
          status: 'watching',
          updatedAt: 1,
          isArchived: true,
          rawJson: jsonEncode({'tmdbId': 136315}),
        ),
      );
      await database.upsertRecommendation(
        LocalRecommendation(
          id: 'rec-shogun-$profileId',
          profileId: profileId,
          title: 'Shogun',
          updatedAt: 1,
          rawJson: jsonEncode({'tmdbId': 126308}),
        ),
      );
      return (service, profileId);
    }

    test('the device marks what the profile already has', () async {
      final (service, _) = await seedLists();
      final marked = await service.markExisting(send());
      expect(marked.shows.map((show) => show.existing), [
        null,
        ExistingShow.archived,
        ExistingShow.recommendation,
        null,
      ]);
    });

    test('accepting imports the new shows, credited to the friend', () async {
      final (service, profileId) = await seedLists();
      expect(await service.importHouseholdSend(send()), (
        imported: 2,
        skipped: 2,
      ));

      final added = [
        for (final recommendation in await database.getRecommendations(
          profileId: profileId,
        ))
          if (recommendation.id != 'rec-shogun-$profileId')
            recommendation.title,
      ];
      expect(added.toSet(), {'Severance', 'Andor'});
      final received = await database.getReceivedRecommendations(
        profileId: profileId,
        friendProfileId: 'alice-profile',
      );
      expect(received, hasLength(4));
      expect(received.map((row) => row.contactId).toSet(), {
        'contact-alice-$profileId',
      });
      final queued = await database.getQueuedOperations(profileId: profileId);
      expect(queued.where((op) => op.entityType == 'received'), hasLength(4));
      // The shows the profile had are credited too: the library show and
      // the recommendation, matched by title.
      final alice = 'contact-alice-$profileId';
      expect(await recommenderRows(profileId), [
        ('recommendation', 'Andor', alice, 'Alice'),
        ('recommendation', 'Severance', alice, 'Alice'),
        ('recommendation', 'Shogun', alice, 'Alice'),
        ('show', 'The Bear', alice, 'Alice'),
      ]);

      // A send listed again after a lost report adds nothing.
      expect(await service.importHouseholdSend(send()), (
        imported: 0,
        skipped: 4,
      ));
    });

    test('a sender who is not a friend is credited by profile name', () async {
      final (service, profileId) = await seed();
      await service.importHouseholdSend(send(senderProfileId: 'carol-profile'));
      final recommendations = await database.getRecommendations(
        profileId: profileId,
      );
      expect(recommendations, hasLength(4));
      final received = await database.getReceivedRecommendations(
        profileId: profileId,
        friendProfileId: 'carol-profile',
      );
      expect(received.map((row) => row.contactId).toSet(), {''});
      expect(
        {for (final row in await recommenderRows(profileId)) (row.$3, row.$4)},
        {(null, 'Alice Smith')},
      );
    });
  });

  // test/fixtures/share-import.json, which the server's shareImport.test.ts
  // also reads.
  group('shared fixture', () {
    const sender = 'friend-alice';
    const otherFriend = 'friend-sid';
    MediaType mediaTypeOf(Map<String, dynamic> row) =>
        MediaType.values.byName(row['mediaType'] as String? ?? 'tv');
    List<Map<String, dynamic>> rows(Map<String, dynamic> c, String key) =>
        (c[key] as List? ?? const []).cast<Map<String, dynamic>>();

    for (final c in _loadShareImportFixture()) {
      test(c['id'] as String, () async {
        final profileId = '${c['id']}-${DateTime.now().microsecondsSinceEpoch}';
        for (final (id, name, friend) in [
          ('alice', 'Alice', sender),
          ('sid', 'Sid', otherFriend),
        ]) {
          await database.upsertContact(
            LocalContact(
              id: '$profileId-$id',
              profileId: profileId,
              name: name,
              updatedAt: 1,
              friendProfileId: friend,
            ),
          );
        }
        for (final (i, show) in rows(c, 'library').indexed) {
          await database.upsertShow(
            LocalShow(
              id: '$profileId-show-$i',
              profileId: profileId,
              title: show['title'] as String,
              status: 'watching',
              updatedAt: 1,
              isArchived: show['isArchived'] == true,
              rawJson: jsonEncode({
                'mediaType': mediaTypeOf(show).name,
                'tmdbId': show['tmdbId'],
              }),
            ),
          );
        }
        for (final (i, rec) in rows(c, 'recommendations').indexed) {
          await database.upsertRecommendation(
            LocalRecommendation(
              id: '$profileId-rec-$i',
              profileId: profileId,
              title: rec['title'] as String,
              updatedAt: 1,
              rawJson: jsonEncode({
                'mediaType': mediaTypeOf(rec).name,
                'tmdbId': rec['tmdbId'],
              }),
            ),
          );
        }
        for (final (i, row) in rows(c, 'received').indexed) {
          final other = row['fromOtherFriend'] == true;
          await database.insertReceivedRecommendation(
            LocalReceivedRecommendation(
              id: '$profileId-received-$i',
              profileId: profileId,
              contactId: other ? '$profileId-sid' : '$profileId-alice',
              friendProfileId: other ? otherFriend : sender,
              receivedAt: 1,
              mediaType: mediaTypeOf(row),
              tmdbId: row['tmdbId'] as int?,
              title: row['title'] as String?,
            ),
          );
        }
        final service = ShareImportService(
          database: database,
          recommendations: RecommendationMutationService(
            database: database,
            profileIdProvider: () async => profileId,
          ),
          profileIdProvider: () async => profileId,
        );
        final shareCode = await buildShareCode(
          senderId: sender,
          bundle: ShareBundle(
            senderName: 'Alice',
            shows: [
              for (final show in rows(c, 'code'))
                ShareBundleShow(
                  title: show['title'] as String,
                  mediaType: mediaTypeOf(show),
                  tmdbId: show['tmdbId'] as int?,
                ),
            ],
            timestamp: 0,
          ),
        );

        final expected = c['expected'] as Map<String, dynamic>;
        final preview = await service.check(shareCode) as ShareImportPreview;
        expect([
          for (final kind in preview.kinds)
            kind == IncomingShowKind.fresh ? 'new' : kind.name,
        ], expected['kinds']);
        expect(await service.import(preview), expected['imported']);
        final recommendations = [
          for (final rec in await database.getRecommendations(
            profileId: profileId,
          ))
            {
              'title': rec.title,
              'mediaType':
                  (jsonDecode(rec.rawJson!) as Map)['mediaType'] ?? 'tv',
            },
        ];
        int compare(String a, String b) => a.compareTo(b);
        recommendations.sort(
          (a, b) => a['title'] == b['title']
              ? compare(a['mediaType'] as String, b['mediaType'] as String)
              : compare(a['title'] as String, b['title'] as String),
        );
        expect(recommendations, expected['recommendations']);
      });
    }
  });
}

List<Map<String, dynamic>> _loadShareImportFixture() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/share-import.json');
    if (file.existsSync()) {
      final fixture = jsonDecode(file.readAsStringSync()) as Map;
      return (fixture['cases'] as List).cast<Map<String, dynamic>>();
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/share-import.json');
    }
    directory = parent;
  }
}
