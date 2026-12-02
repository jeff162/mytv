import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/backup/backup_export.dart';
import 'package:mytv_flutter/src/backup/backup_import.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/recommendations/recommender_rows.dart';
import 'package:mytv_flutter/src/recommendations/share_bundle.dart';
import 'package:mytv_flutter/src/shows/episode_marks.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fixture = _loadFixture('backup-merge.json');
  final target = fixture['target'] as Map<String, dynamic>;
  // The backup as a restore reads it: an older format is brought up to
  // date first (`readImportFile`).
  late final Map<String, Object?> backup;
  final rawBackup = (fixture['backup'] as Map).cast<String, Object?>();
  final expected = fixture['expected'] as Map<String, dynamic>;

  late LocalDatabase database;

  setUpAll(() async {
    database = await initializeTestDatabase();
    final file = await readImportFile(jsonEncode(fixture['backup']));
    backup = (file as BackupImportFile).backup;
  });

  // Each test uses its own profile, so rows from other tests do not mix in.
  Future<String> seedTarget() async {
    final profileId = 'merge-${DateTime.now().microsecondsSinceEpoch}';
    for (final row in (target['shows'] as List).cast<Map>()) {
      await database.upsertShow(
        LocalShow(
          id: '${row['id']}-$profileId',
          profileId: profileId,
          title: row['title'] as String,
          status: row['status'] as String,
          updatedAt: row['updatedAt'] as int,
          service: row['service'] as String?,
          isArchived: row['isArchived'] == 1,
          rawJson: jsonEncode({...row, 'profileId': profileId}),
        ),
      );
    }
    for (final row in (target['sources'] as List).cast<Map>()) {
      await database.upsertSource(
        LocalSource(
          id: '${row['id']}-$profileId',
          profileId: profileId,
          name: row['name'] as String,
          type: row['type'] as String,
          isActive: row['isActive'] == 1,
          updatedAt: row['updatedAt'] as int,
        ),
      );
    }
    for (final row in (target['recommendations'] as List).cast<Map>()) {
      await database.upsertRecommendation(
        LocalRecommendation(
          id: '${row['id']}-$profileId',
          profileId: profileId,
          title: row['title'] as String,
          updatedAt: row['updatedAt'] as int,
          notes: row['notes'] as String?,
          rawJson: jsonEncode({...row, 'profileId': profileId}),
        ),
      );
    }
    for (final row in (target['contacts'] as List).cast<Map>()) {
      await database.upsertContact(
        LocalContact(
          id: '${row['id']}-$profileId',
          profileId: profileId,
          name: row['name'] as String,
          updatedAt: row['updatedAt'] as int,
          friendProfileId: row['friendProfileId'] as String?,
          secret: row['secret'] as String?,
        ),
      );
    }
    for (final row in (target['recommenders'] as List).cast<Map>()) {
      final parentId = '${row['parentId']}-$profileId';
      final contactId = row['contactId'] == null
          ? null
          : '${row['contactId']}-$profileId';
      await database.insertRecommender(
        LocalRecommender(
          id: recommenderId(
            parentKind: row['parentKind'] as String,
            parentId: parentId,
            contactId: contactId,
            name: row['name'] as String,
          ),
          profileId: profileId,
          parentKind: row['parentKind'] as String,
          parentId: parentId,
          contactId: contactId,
          name: row['name'] as String,
          createdAt: row['createdAt'] as int,
        ),
      );
    }
    for (final row in (target['episodeMarks'] as List).cast<Map>()) {
      await database.storeEpisodeMark(
        LocalEpisodeMark.read(
          row.cast<String, Object?>(),
          profileId: profileId,
          showId: '${row['showId']}-$profileId',
        )!,
      );
    }
    return profileId;
  }

  // The fixture backup with seedTarget's per-profile suffix on its show
  // ids, so a show it shares with the target matches by id as it does on
  // the server, and on the recommender rows that name them.
  Map<String, Object?> backupFor(String profileId) => {
    ...backup,
    'shows': [
      for (final row in (backup['shows'] as List).cast<Map>())
        {...row, 'id': '${row['id']}-$profileId'},
    ],
    'recommenders': [
      for (final row in (backup['recommenders'] as List).cast<Map>())
        row['parentKind'] == 'show'
            ? {...row, 'parentId': '${row['parentId']}-$profileId'}
            : row,
    ],
    'episodeMarks': [
      for (final row in (backup['episodeMarks'] as List).cast<Map>())
        {...row, 'showId': '${row['showId']}-$profileId'},
    ],
  };

  int byName(String a, String b) => a.toLowerCase().compareTo(b.toLowerCase());

  // A series and a film may share a title, so media type breaks the tie.
  int byTitle(Map<String, Object?> a, Map<String, Object?> b) {
    final byTitleName = byName(a['title'] as String, b['title'] as String);
    return byTitleName != 0
        ? byTitleName
        : (a['mediaType'] as String).compareTo(b['mediaType'] as String);
  }

  // The profile's rows in the fixture's expected shape (see the server's
  // importMergeFixture in server/tests/backupImport.test.ts).
  Future<Map<String, Object?>> fixtureRows(String profileId) async {
    final shows = [
      for (final show in await database.getShows(profileId: profileId))
        serverShowRow(show, 'local'),
    ]..sort(byTitle);
    final sources = await database.getSources(profileId: profileId);
    String? nameOf(String? id) => id == null
        ? null
        : sources
                  .where((source) => source.id == id)
                  .map((source) => source.name)
                  .firstOrNull ??
              'missing $id';
    final recommendations = [
      for (final rec in await database.getRecommendations(profileId: profileId))
        serverRecommendationRow(rec, 'local'),
    ]..sort(byTitle);
    final contacts = await database.getContacts(profileId: profileId)
      ..sort((a, b) => byName(a.name, b.name));
    final showTitles = {
      for (final show in await database.getShows(profileId: profileId))
        show.id: show.title,
    };
    final recTitles = {
      for (final rec in await database.getRecommendations(profileId: profileId))
        rec.id: rec.title,
    };
    final contactNames = {
      for (final contact in contacts) contact.id: contact.name,
    };
    final recommenders =
        [
          for (final row in await database.getRecommenders(
            profileId: profileId,
          ))
            {
              'parentKind': row.parentKind,
              'parent': row.parentKind == 'show'
                  ? showTitles[row.parentId]
                  : recTitles[row.parentId],
              'friend': contactNames[row.contactId],
              'name': row.name,
            },
        ]..sort((a, b) {
          final byParent = byName(a['parent']!, b['parent']!);
          return byParent != 0 ? byParent : byName(a['name']!, b['name']!);
        });
    return {
      'shows': [
        for (final show in shows)
          {
            for (final key
                in (expected['shows'] as List).first.keys as Iterable)
              key: show[key],
          },
      ],
      'sources': [
        for (final source in sources)
          {
            'name': source.name,
            'type': source.type,
            'isActive': source.isActive ? 1 : 0,
            'suspendedAt': source.suspendedAt,
            'sameAs': nameOf(source.aliasForSourceId),
            'providedBy': nameOf(source.providedBySourceId),
          },
      ]..sort((a, b) => byName(a['name'] as String, b['name'] as String)),
      'recommendations': [
        for (final rec in recommendations)
          {
            'title': rec['title'],
            'mediaType': rec['mediaType'],
            'tmdbId': rec['tmdbId'],
            'notes': rec['notes'],
          },
      ],
      'contacts': [
        for (final contact in contacts)
          {
            'name': contact.name,
            'friendProfileId': contact.friendProfileId,
            'secret': contact.secret,
          },
      ],
      'recommenders': recommenders,
      'episodeMarks': [
        for (final mark in await database.getEpisodeMarks(profileId: profileId))
          {
            'show': showTitles[mark.showId],
            'seasonNumber': mark.seasonNumber,
            'episodeNumber': mark.episodeNumber,
            'state': mark.state.name,
          },
      ]..sort((a, b) => '$a'.compareTo('$b')),
    };
  }

  test('a merge follows the shared merge fixture', () async {
    final profileId = await seedTarget();

    await mergeBackupIntoProfile(
      database: database,
      profileId: profileId,
      backup: backupFor(profileId),
    );

    expect(await fixtureRows(profileId), expected);
  });

  test('a device Replace follows the shared merge fixture', () async {
    final profileId = await seedTarget();
    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: 'op-old-$profileId',
        profileId: profileId,
        entityType: 'show',
        entityId: 't-severance-$profileId',
        action: 'update',
        payloadJson: '{}',
        createdAt: 1000,
      ),
    );

    await replaceProfileOnDevice(
      database: database,
      profileId: profileId,
      backup: backup,
    );

    expect(await fixtureRows(profileId), fixture['expectedReplace']);
    // The erased rows' changes are dropped; the restored rows are queued.
    final queued = await database.getQueuedOperations(profileId: profileId);
    expect(queued.every((op) => op.action == 'create'), isTrue);
  });

  test(
    'a device Replace from a shows-only backup keeps everything else',
    () async {
      final profileId = await seedTarget();
      final showsOnly =
          (_loadFixture('backup-export.json')['expected'] as Map)['showsOnly']
              .cast<String, Object?>();
      final before = await fixtureRows(profileId);

      await replaceProfileOnDevice(
        database: database,
        profileId: profileId,
        backup: showsOnly,
      );

      final after = await fixtureRows(profileId);
      expect(
        [for (final show in after['shows'] as List) (show as Map)['title']],
        [
          for (final show in (showsOnly['shows'] as List).cast<Map>())
            show['title'],
        ]..sort((a, b) => byName(a as String, b as String)),
      );
      for (final kept in ['sources', 'recommendations', 'contacts']) {
        expect(after[kept], before[kept], reason: kept);
      }
    },
  );

  test('Delete All My Data on the device empties only this profile', () async {
    final profileId = await seedTarget();
    final otherId = await seedTarget();
    final otherBefore = await fixtureRows(otherId);
    await database.enqueueOperation(
      LocalSyncQueueItem(
        operationId: 'op-old-$profileId',
        profileId: profileId,
        entityType: 'show',
        entityId: 't-severance-$profileId',
        action: 'update',
        payloadJson: '{}',
        createdAt: 1000,
      ),
    );

    await EpisodeMarks(database: database).store(
      LocalEpisodeMark(
        profileId: profileId,
        showId: 't-bear-$profileId',
        seasonNumber: 1,
        episodeNumber: 1,
        state: EpisodeMarkState.skipped,
        updatedAt: 1000,
      ),
    );

    await deleteProfileDataOnDevice(database: database, profileId: profileId);

    expect(await fixtureRows(profileId), {
      'shows': [],
      'sources': [],
      'recommendations': [],
      'contacts': [],
      'recommenders': [],
      'episodeMarks': [],
    });
    expect(await database.getQueuedOperations(profileId: profileId), isEmpty);
    expect(await fixtureRows(otherId), otherBefore);
  });

  test('merged changes are queued for sync, linked sources last', () async {
    final profileId = await seedTarget();

    final result = await mergeBackupIntoProfile(
      database: database,
      profileId: profileId,
      backup: backupFor(profileId),
    );

    expect(result.showsAdded, 2);
    expect(result.showsUpdated, 3);
    expect(result.sourcesAdded, 5);
    expect(result.recommendationsAdded, 1);
    expect(result.friendsAdded, 1);

    final queued = await database.getQueuedOperations(profileId: profileId);
    final sourceNames = [
      for (final op in queued.where((op) => op.entityType == 'source'))
        (jsonDecode(op.payloadJson!) as Map)['name'],
    ];
    expect(sourceNames.indexOf('FX'), greaterThan(sourceNames.indexOf('Hulu')));

    final severanceUpdate = queued.singleWhere(
      (op) =>
          op.entityType == 'show' && op.entityId == 't-severance-$profileId',
    );
    final payload = jsonDecode(severanceUpdate.payloadJson!) as Map;
    // Only what the backup changed is sent: the title stays.
    expect(payload.containsKey('title'), isFalse);
    expect(payload.containsKey('currentEpisode'), isTrue);
    expect(payload['baseVersions'], {'progress': 1});
    // Five recommender rows are new; Severance already had Sid. Three marks
    // are new or newer.
    expect(
      queued.where((op) => op.action == 'create').length,
      2 + 5 + 1 + 1 + 5 + 3,
    );
    for (final op in queued.where((op) => op.entityType == 'recommender')) {
      expect(op.createdAt, isNot(1000), reason: 'dated by the merge');
    }
  });

  test('merging the same backup twice adds nothing new', () async {
    final profileId = await seedTarget();
    await mergeBackupIntoProfile(
      database: database,
      profileId: profileId,
      backup: backupFor(profileId),
    );

    final again = await mergeBackupIntoProfile(
      database: database,
      profileId: profileId,
      backup: backupFor(profileId),
    );

    expect(again.showsUpdated, 0);
    expect(again.sourcesAdded, 0);
    expect(again.recommendationsAdded, 0);
    expect(again.friendsAdded, 0);
    // The hand-entered show the first merge added now matches by title.
    expect(again.showsAdded, 0);
    final recommenderCreates = await database.getQueuedOperations(
      profileId: profileId,
      entityTypes: {'recommender'},
    );
    expect(recommenderCreates, hasLength(5));
    final marks = await database.getQueuedOperations(
      profileId: profileId,
      entityTypes: {'episode_mark'},
    );
    expect(marks, hasLength(3));
  });

  test(
    'a merge keeps the earlier startedAt, whichever copy is newer',
    () async {
      final profileId = 'started-${DateTime.now().microsecondsSinceEpoch}';
      await database.upsertShow(
        LocalShow(
          id: 'show',
          profileId: profileId,
          title: 'Show',
          status: 'watching',
          updatedAt: 1000,
          rawJson: jsonEncode({
            'id': 'show',
            'title': 'Show',
            'status': 'watching',
            'tmdbId': 1,
            'startedAt': 2000,
          }),
        ),
      );
      Future<Object?> merge(int startedAt, int updatedAt) async {
        await mergeBackupIntoProfile(
          database: database,
          profileId: profileId,
          backup: {
            'shows': [
              {
                'title': 'Show',
                'status': 'watching',
                'tmdbId': 1,
                'startedAt': startedAt,
                'updatedAt': updatedAt,
              },
            ],
          },
        );
        final show = await database.getShow(profileId: profileId, id: 'show');
        return jsonDecode(show!.rawJson!)['startedAt'];
      }

      expect(await merge(500, 900), 500);
      final queued = await database.getQueuedOperations(profileId: profileId);
      expect(jsonDecode(queued.single.payloadJson!)['startedAt'], 500);
      expect(await merge(700, 5000), 500);
    },
  );

  group('import as recommendations', () {
    final recsFixture = _loadFixture('backup-recommendations.json');
    final recsTarget = recsFixture['target'] as Map<String, dynamic>;
    final recsBackup = (recsFixture['backup'] as Map).cast<String, Object?>();
    final recommenderName = recsFixture['recommenderName'] as String;

    Future<String> seedRecsTarget() async {
      final profileId = 'recs-${DateTime.now().microsecondsSinceEpoch}';
      for (final row in (recsTarget['shows'] as List).cast<Map>()) {
        await database.upsertShow(
          LocalShow(
            id: '${row['id']}-$profileId',
            profileId: profileId,
            title: row['title'] as String,
            status: row['status'] as String,
            updatedAt: row['updatedAt'] as int,
            service: row['service'] as String?,
            rawJson: jsonEncode({...row, 'profileId': profileId}),
          ),
        );
      }
      for (final row in (recsTarget['recommendations'] as List).cast<Map>()) {
        await database.upsertRecommendation(
          LocalRecommendation(
            id: '${row['id']}-$profileId',
            profileId: profileId,
            title: row['title'] as String,
            updatedAt: row['updatedAt'] as int,
            notes: row['notes'] as String?,
            service: row['service'] as String?,
            rawJson: jsonEncode({...row, 'profileId': profileId}),
          ),
        );
      }
      for (final row in (recsTarget['contacts'] as List).cast<Map>()) {
        await database.upsertContact(
          LocalContact(
            id: '${row['id']}-$profileId',
            profileId: profileId,
            name: row['name'] as String,
            updatedAt: row['updatedAt'] as int,
          ),
        );
      }
      for (final row in (recsTarget['recommenders'] as List).cast<Map>()) {
        final parentId = '${row['parentId']}-$profileId';
        final contactId = row['contactId'] == null
            ? null
            : '${row['contactId']}-$profileId';
        await database.insertRecommender(
          LocalRecommender(
            id: recommenderId(
              parentKind: row['parentKind'] as String,
              parentId: parentId,
              contactId: contactId,
              name: row['name'] as String,
            ),
            profileId: profileId,
            parentKind: row['parentKind'] as String,
            parentId: parentId,
            contactId: contactId,
            name: row['name'] as String,
            createdAt: row['createdAt'] as int,
          ),
        );
      }
      return profileId;
    }

    // The profile's recommender rows in the fixture's expected shape.
    Future<List<Map<String, Object?>>> recommenderRows(String profileId) async {
      final titles = {
        for (final rec in await database.getRecommendations(
          profileId: profileId,
        ))
          rec.id: rec.title,
      };
      final names = {
        for (final contact in await database.getContacts(profileId: profileId))
          contact.id: contact.name,
      };
      return [
        for (final row in await database.getRecommenders(profileId: profileId))
          {
            'parent': titles[row.parentId],
            'friend': names[row.contactId],
            'name': row.name,
          },
      ]..sort((a, b) {
        final byParent = byName(a['parent']! as String, b['parent']! as String);
        return byParent != 0
            ? byParent
            : byName(a['name']! as String, b['name']! as String);
      });
    }

    Future<List<Map<String, Object?>>> recommendationRows(
      String profileId,
    ) async => [
      for (final rec in await database.getRecommendations(profileId: profileId))
        serverRecommendationRow(rec, 'local'),
    ]..sort((a, b) => byName(a['title'] as String, b['title'] as String));

    test('follows the shared fixture', () async {
      final profileId = await seedRecsTarget();

      await importBackupAsRecommendations(
        database: database,
        profileId: profileId,
        backup: recsBackup,
        recommenderName: recommenderName,
      );

      final expectedRows =
          (recsFixture['expected'] as Map)['recommendations'] as List;
      expect([
        for (final rec in await recommendationRows(profileId))
          {for (final key in (expectedRows.first as Map).keys) key: rec[key]},
      ], expectedRows);
      expect(
        await recommenderRows(profileId),
        (recsFixture['expected'] as Map)['recommenders'],
      );
      final shows = await database.getShows(profileId: profileId);
      expect([for (final show in shows) show.title], ['Severance']);
    });

    test('queues each change for sync', () async {
      final profileId = await seedRecsTarget();

      final result = await importBackupAsRecommendations(
        database: database,
        profileId: profileId,
        backup: recsBackup,
        recommenderName: recommenderName,
      );

      expect(result.added, 2);
      // Silo already had Jo.
      expect(result.updated, 3);
      final queued = await database.getQueuedOperations(profileId: profileId);
      expect(queued.every((op) => op.action == 'create'), isTrue);
      expect(
        queued.where((op) => op.entityType == 'recommendation'),
        hasLength(2),
      );
      expect(
        queued.where((op) => op.entityType == 'recommender'),
        hasLength(5),
      );

      final again = await importBackupAsRecommendations(
        database: database,
        profileId: profileId,
        backup: recsBackup,
        recommenderName: recommenderName,
      );
      expect((again.added, again.updated), (0, 0));
    });

    test('a blank name imports as the web default', () async {
      final profileId = await seedRecsTarget();

      await importBackupAsRecommendations(
        database: database,
        profileId: profileId,
        backup: recsBackup,
        recommenderName: '  ',
      );

      final andor = (await recommenderRows(
        profileId,
      )).firstWhere((row) => row['parent'] == 'Andor');
      expect(andor['name'], defaultImportRecommenderName);
    });
  });

  group('readImportFile', () {
    test('accepts a backup the server would accept', () async {
      final file = await readImportFile(jsonEncode(rawBackup));
      expect(file, isA<BackupImportFile>());
      expect((file as BackupImportFile).showCount, 6);
    });

    test('accepts the backups this device exports', () async {
      final exported = _loadFixture('backup-export.json');
      final profile = (exported['expected'] as Map)['profile'];
      expect(
        await readImportFile(jsonEncode(profile)),
        isA<BackupImportFile>(),
      );
    });

    Future<String?> refusal(Map<String, Object?> changed) async {
      final file = await readImportFile(jsonEncode(changed));
      return file is RefusedImportFile ? file.message : null;
    }

    test('refuses a changed file', () async {
      expect(
        await refusal({...rawBackup, 'exportedAt': 1}),
        contains('integrity check failed'),
      );
      expect(
        await refusal({...rawBackup}..remove('integrityHash')),
        contains('missing its integrity hash'),
      );
    });

    test('refuses other format versions', () async {
      expect(
        await refusal({...rawBackup, 'backupFormat': backupFormatVersion + 1}),
        contains('newer version'),
      );
      expect(
        await refusal({...rawBackup}..remove('backupFormat')),
        contains('older version'),
      );
      Future<Map<String, Object?>> withFormat(int format) async {
        final payload = {...rawBackup, 'backupFormat': format}
          ..remove('integrityHash');
        return {
          ...payload,
          'integrityHash': await backupIntegrityHash(payload),
        };
      }

      expect(
        await refusal(await withFormat(oldestRestorableBackupFormat - 1)),
        contains('older version'),
      );
      // Format 3 changed only full backups, so a format 2 profile backup
      // still restores.
      expect(await refusal(await withFormat(2)), isNull);
    });

    Future<Map<String, Object?>> signed(Map<String, Object?> payload) async => {
      ...payload,
      'integrityHash': await backupIntegrityHash(payload),
    };

    test('maps a format 3 backup\'s ratings out of 5 to out of 3', () async {
      final file = await readImportFile(
        jsonEncode(
          await signed({
            'type': 'mytv-backup-shows',
            'backupFormat': 3,
            'shows': [
              {'title': 'A', 'rating': 5},
              {'title': 'B', 'rating': 3},
              {'title': 'C', 'rating': 2},
              {'title': 'D', 'rating': null},
            ],
          }),
        ),
      );
      final shows = (file as BackupImportFile).backup['shows'] as List;
      expect(shows.map((show) => (show as Map)['rating']), [3, 2, 1, null]);
    });

    test('starts the shows a format 9 backup has as started', () async {
      final before = DateTime.now().millisecondsSinceEpoch;
      final file = await readImportFile(
        jsonEncode(
          await signed({
            'type': 'mytv-backup-shows',
            'backupFormat': 9,
            'shows': [
              {'title': 'A', 'status': 'watching'},
              {'title': 'B', 'status': 'want-to-watch'},
              {'title': 'C', 'status': 'watching', 'mediaType': 'movie'},
            ],
          }),
        ),
      );
      final shows = (file as BackupImportFile).backup['shows'] as List;
      final started = [for (final show in shows) (show as Map)['startedAt']];
      expect(started[0], greaterThanOrEqualTo(before));
      expect(started.skip(1), [null, null]);
    });

    test('refuses a rating outside 0 to 3', () async {
      final payload = {
        'type': 'mytv-backup-shows',
        'backupFormat': backupFormatVersion,
        'shows': [
          {'title': 'A', 'rating': 4},
        ],
      };
      expect(await refusal(await signed(payload)), contains('rating'));
    });

    test('sends a full server backup to the web app', () async {
      final payload = <String, Object?>{
        'type': 'mytv-backup-full',
        'backupFormat': backupFormatVersion,
        'profiles': <Object?>[],
      };
      final full = {
        ...payload,
        'integrityHash': await backupIntegrityHash(payload),
      };
      expect(await refusal(full), contains('restores on the server'));
    });

    test('routes friend invites and recommendation files', () async {
      final invite = await readImportFile(
        jsonEncode({
          'type': 'mytv-friend-invite',
          'name': 'Sid',
          'profileId': 'sid-profile',
          'secret': 'SIDSECRT',
        }),
      );
      expect(invite, isA<FriendInviteImportFile>());
      expect((invite as FriendInviteImportFile).secret, 'SIDSECRT');

      final code = await encryptShareBundle(
        const ShareBundle(
          senderName: 'Alice',
          shows: [ShareBundleShow(title: 'Severance', mediaType: MediaType.tv)],
          timestamp: 1,
        ),
        senderId: 'alice-profile',
        secret: 'ALICEKEY',
      );
      final recs = await readImportFile(code);
      expect((recs as RefusedImportFile).message, contains('Recs page'));
    });

    test('refuses a file that is not a backup', () async {
      expect(
        ((await readImportFile('hello')) as RefusedImportFile).message,
        "This file isn't a MyTV backup.",
      );
    });
  });
}

Map<String, dynamic> _loadFixture(String name) {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/$name');
    if (file.existsSync()) {
      return jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/$name');
    }
    directory = parent;
  }
}
