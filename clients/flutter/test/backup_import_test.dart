import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/backup/backup_export.dart';
import 'package:mytv_flutter/src/backup/backup_import.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:mytv_flutter/src/session/session_bootstrap.dart';
import 'package:mytv_flutter/src/session/session_models.dart';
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

  // The fixture backup with seedTarget's per-profile suffix on its show and
  // recommendation ids, so a row it shares with the target matches by id as
  // it does on the server, and on the recommender rows that name them.
  Map<String, Object?> backupFor(String profileId) => {
    ...backup,
    'shows': [
      for (final row in (backup['shows'] as List).cast<Map>())
        {...row, 'id': '${row['id']}-$profileId'},
    ],
    'recommendations': [
      for (final row in (backup['recommendations'] as List).cast<Map>())
        {...row, 'id': '${row['id']}-$profileId'},
    ],
    'recommenders': [
      for (final row in (backup['recommenders'] as List).cast<Map>())
        {...row, 'parentId': '${row['parentId']}-$profileId'},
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
        serverShowRow(show),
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
        serverRecommendationRow(rec),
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
          {'name': contact.name, 'friendProfileId': contact.friendProfileId},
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

  test('a device Replace restores the name and picture from a backup of the '
      'same profile only', () async {
    final sessions = SessionBootstrapService(database: database);
    Future<(String, String?, String?, bool, bool)> restore(
      Map<String, Object?> from, {
      String type = 'mytv-backup-all',
    }) async {
      final id = (await sessions.createLocalProfile(name: 'Now')).id;
      await sessions.updateLocalProfile(
        profileId: id,
        name: 'Now',
        initials: 'NW',
        color: '2e7d32',
        private: true,
      );
      await restoreBackupProfile(
        sessions: sessions,
        profileId: id,
        backup: {
          'type': type,
          'profile': {'id': id, 'searchForMatches': 0, ...from},
        },
      );
      final saved = (await SessionBootstrapService.storedProfile(
        database,
        id,
      ))!;
      return (
        saved.name,
        saved.initials,
        saved.color,
        saved.searchForMatches,
        saved.private,
      );
    }

    final then = {'name': 'Then', 'initials': 'TH', 'color': 'ad1457'};
    expect(await restore(then), ('Then', 'TH', 'ad1457', false, true));
    // Another profile's backup brings its setting, not who it is.
    expect(await restore({...then, 'id': 'another'}), (
      'Now',
      'NW',
      '2e7d32',
      false,
      true,
    ));
    // Initials left out come from the name; a color left out stays.
    expect(await restore({'name': 'Then'}), (
      'Then',
      null,
      '2e7d32',
      false,
      true,
    ));
    expect(await restore(then, type: 'mytv-backup-shows'), (
      'Now',
      'NW',
      '2e7d32',
      true,
      true,
    ));
  });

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
    expect(result.recommendationsAdded, 2);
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
      2 + 5 + 2 + 1 + 5 + 3,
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

  test('a friend renamed here since the backup is not added again', () async {
    final profileId = 'renamed-${DateTime.now().microsecondsSinceEpoch}';
    await database.upsertContact(
      LocalContact(
        id: 'friend-renamed-$profileId',
        profileId: profileId,
        name: 'Robin B.',
        updatedAt: 1000,
      ),
    );

    final result = await mergeBackupIntoProfile(
      database: database,
      profileId: profileId,
      backup: {
        'contacts': [
          // The same friend, from before it was renamed here.
          {
            'id': 'friend-renamed-$profileId',
            'name': 'Robin',
            'updatedAt': 1000,
          },
          {'id': 'friend-new-$profileId', 'name': 'Alex', 'updatedAt': 1000},
        ],
      },
    );

    expect(result.friendsAdded, 1);
    final names = [
      for (final contact in await database.getContacts(profileId: profileId))
        contact.name,
    ]..sort();
    expect(names, ['Alex', 'Robin B.']);
  });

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
        serverRecommendationRow(rec),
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

  group('household sources', () {
    Map<String, Object?> source(String id, String name, {String? alias}) => {
      'id': id,
      'name': name,
      'type': 'streaming',
      'isActive': 1,
      'aliasForSourceId': alias,
      'updatedAt': 1000,
    };
    List<String> names(List<Map<String, Object?>>? rows) => [
      for (final row in rows!) row['name'] as String,
    ];

    test('a backup says which list its sources are', () {
      final shared = backupSourceLists({
        'profile': {'useHouseholdSources': 1},
        'sources': [source('h', 'Shared')],
        'ownSources': [source('o', 'Own')],
      });
      expect(names(shared.household), ['Shared']);
      expect(names(shared.own), ['Own']);

      // From before profiles chose: the account's setting, moved onto the
      // profile by the format upgrade, and no own list.
      final old = backupSourceLists(
        upgradeBackupFormat({
          'profile': {'id': 'p'},
          'settings': {'householdSources': true},
          'sources': [source('h', 'Shared')],
        }, 11),
      );
      expect(names(old.household), ['Shared']);
      expect(old.own, isNull);

      final own = backupSourceLists(
        upgradeBackupFormat({
          'profile': {'useHouseholdSources': 0},
          'settings': {'householdSources': true},
          'sources': [source('o', 'Own')],
        }, 11),
      );
      expect(names(own.own), ['Own']);
      expect(own.household, isNull);
    });

    test('a restore keeps the target\'s list', () {
      final lists = (
        own: [source('o', 'Own')],
        household: [source('h', 'Shared')],
      );
      List<String> restored(
        ({
          List<Map<String, Object?>>? own,
          List<Map<String, Object?>>? household,
        })
        lists,
        bool shares,
      ) => [
        for (final (scope, rows) in restoreSourceLists(
          lists,
          householdScopeId: shares ? householdSourceScopeId : null,
          profileId: 'p',
        ))
          '$scope: ${names(rows).join(', ')}',
      ];

      expect(restored(lists, true), ['p: Own', '__household__: Shared']);
      expect(restored(lists, false), ['p: Own']);
      // A backup with no own list gives its household list to a profile
      // using its own.
      expect(restored((own: null, household: lists.household), false), [
        'p: Shared',
      ]);
      expect(restored((own: null, household: lists.household), true), [
        '__household__: Shared',
      ]);
    });

    test('Search for Matches is the profile row\'s, or the account\'s', () {
      expect(
        backupSearchForMatches(
          upgradeBackupFormat({
            'profile': {'searchForMatches': 0},
            'settings': {'enableAI': true},
          }, 11),
        ),
        isFalse,
      );
      expect(
        backupSearchForMatches(
          upgradeBackupFormat({
            'profile': {'id': 'p'},
            'settings': {'enableAI': false},
          }, 11),
        ),
        isFalse,
      );
      expect(backupSearchForMatches({'profile': null}), isNull);
    });

    test('a merge into a profile using the household list queues each list '
        'under its own id', () async {
      final profileId = 'sharing-${DateTime.now().microsecondsSinceEpoch}';
      await database.setSetting(
        key: 'session.serverProfilesJson',
        value: jsonEncode([
          {
            'id': profileId,
            'name': 'Sharing',
            'ownerKind': 'server',
            'useHouseholdSources': 1,
          },
        ]),
      );
      await database.upsertSource(
        LocalSource(
          id: 'h-netflix-$profileId',
          profileId: '__household__',
          name: 'Netflix',
          type: 'streaming',
          isActive: true,
          updatedAt: 1000,
        ),
      );

      final result = await mergeBackupIntoProfile(
        database: database,
        profileId: profileId,
        backup: {
          'type': 'mytv-backup-all',
          'profile': {'id': profileId, 'useHouseholdSources': 1},
          'sources': [
            source('b-netflix', 'netflix'),
            source('b-max', 'Max'),
            source('b-hbo', 'HBO', alias: 'b-max'),
          ],
          'ownSources': [source('b-old', 'Old')],
        },
      );

      expect(result.sourcesAdded, 3);
      final household = await database.getSources(profileId: '__household__');
      final max = household.singleWhere((s) => s.name == 'Max');
      expect(
        household.singleWhere((s) => s.name == 'HBO').aliasForSourceId,
        max.id,
      );
      expect(household.where((s) => s.name.toLowerCase() == 'netflix'), [
        isA<LocalSource>().having((s) => s.id, 'id', 'h-netflix-$profileId'),
      ]);
      expect(
        [
          for (final s in await database.getSources(profileId: profileId))
            s.name,
        ],
        ['Old'],
      );
      final householdQueue = await database.getQueuedOperations(
        profileId: '__household__',
        limit: null,
      );
      expect(
        [
          for (final item in householdQueue)
            (jsonDecode(item.payloadJson!) as Map)['name'],
        ],
        ['Max', 'HBO'],
      );
      final ownQueue = await database.getQueuedOperations(
        profileId: profileId,
        limit: null,
        entityTypes: {'source'},
      );
      expect([for (final item in ownQueue) item.action], ['create']);
    });
  });

  group('readImportFile', () {
    test('accepts a backup the server would accept', () async {
      final file = await readImportFile(jsonEncode(rawBackup));
      expect(file, isA<BackupImportFile>());
      expect((file as BackupImportFile).showCount, 7);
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
    });

    Future<Map<String, Object?>> signed(Map<String, Object?> payload) async => {
      ...payload,
      'integrityHash': await backupIntegrityHash(payload),
    };

    test('reads a backup from before the account went without it', () async {
      final file = await readImportFile(
        jsonEncode(
          await signed({
            'type': 'mytv-backup-all',
            'backupFormat': 11,
            'userId': 'p',
            'accountId': 'local',
            'profileId': 'p',
            'shows': [
              {'title': 'A', 'userId': 'local', 'profileId': 'p'},
            ],
            'profile': {'id': 'p', 'accountId': 'local'},
            'settings': {'householdSources': true, 'showRecommendations': true},
          }),
        ),
      );
      final backup = (file as BackupImportFile).backup;
      expect(
        backup.keys,
        isNot(anyOf(contains('userId'), contains('accountId'))),
      );
      expect(backup.containsKey('settings'), isFalse);
      expect((backup['shows'] as List).single, isNot(contains('userId')));
      expect(backup['profile'], {
        'id': 'p',
        'useHouseholdSources': 1,
        'searchForMatches': null,
      });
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
        }),
      );
      expect(invite, isA<FriendInviteImportFile>());
      expect((invite as FriendInviteImportFile).profileId, 'sid-profile');

      final code = await buildShareCode(
        senderId: 'alice-profile',
        bundle: const ShareBundle(
          senderName: 'Alice',
          shows: [ShareBundleShow(title: 'Severance', mediaType: MediaType.tv)],
          timestamp: 1,
        ),
      );
      final recs = await readImportFile(jsonEncode(code));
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
