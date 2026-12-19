import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/scheduler/scheduler_service.dart';
import 'package:mytv_flutter/src/shows/show_payload_helper.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// Version 20 kept a copy of a title's details in every row. The upgrade has
// to bring each title's copies together and leave every row reading as it did.
void main() {
  final database = LocalDatabase.instance;
  late Database raw;

  Map<String, Object?> details(
    String lastAired, {
    required List<int> seasonsWithEpisodes,
  }) => {
    'id': 1,
    'name': 'Shared',
    'last_episode_to_air': {'air_date': lastAired},
    'seasons': [
      for (final number in [1, 2])
        {
          'season_number': number,
          if (seasonsWithEpisodes.contains(number))
            'episodes': [
              {'name': '$lastAired S$number'},
            ],
        },
    ],
  };

  setUpAll(() async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp(
      'mytv_flutter_titles_migration_test_',
    );
    addTearDown(() async {
      try {
        await directory.delete(recursive: true);
      } on FileSystemException {
        // Windows refuses while the database is open.
      }
    });
    await databaseFactoryFfi.setDatabasesPath(directory.path);
    final path = p.join(directory.path, 'mytv_flutter_local.db');
    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 20,
        onCreate: (db, version) async {
          // As version 20 created them.
          await db.execute('''
            CREATE TABLE shows (
              id TEXT PRIMARY KEY, profileId TEXT NOT NULL, title TEXT NOT NULL,
              service TEXT, status TEXT NOT NULL,
              isArchived INTEGER NOT NULL DEFAULT 0,
              updatedAt INTEGER NOT NULL, rawJson TEXT
            )
          ''');
          await db.execute('''
            CREATE TABLE recommendations (
              id TEXT PRIMARY KEY, profileId TEXT NOT NULL, title TEXT NOT NULL,
              notes TEXT, service TEXT, updatedAt INTEGER NOT NULL, rawJson TEXT
            )
          ''');
          await db.execute('''
            CREATE TABLE episode_marks (
              id TEXT PRIMARY KEY, profileId TEXT NOT NULL, showId TEXT NOT NULL,
              seasonNumber INTEGER NOT NULL, episodeNumber INTEGER NOT NULL,
              state TEXT NOT NULL, tmdbEpisodeId INTEGER, updatedAt INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE sync_queue (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              operationId TEXT NOT NULL UNIQUE, profileId TEXT NOT NULL,
              entityType TEXT NOT NULL, entityId TEXT, action TEXT NOT NULL,
              payloadJson TEXT, createdAt INTEGER NOT NULL, appliedAt INTEGER,
              collisionJson TEXT
            )
          ''');
          await db.execute('''
            CREATE TABLE app_settings (
              key TEXT PRIMARY KEY, value TEXT NOT NULL,
              updatedAt INTEGER NOT NULL
            )
          ''');
          for (final (entityType, payload) in [
            (
              'show',
              {
                'rating': 3,
                'totalSeasons': 2,
                'tmdbData': details('x', seasonsWithEpisodes: []),
              },
            ),
            ('recommendation', {'title': 'Rec', 'posterUrl': 'poster'}),
            ('source', {'name': 'Netflix'}),
            ('show', null),
          ]) {
            await db.insert('sync_queue', {
              'operationId': '$entityType ${payload == null}',
              'profileId': 'a',
              'entityType': entityType,
              'action': 'update',
              'payloadJson': payload == null ? null : jsonEncode(payload),
              'createdAt': 1,
            });
          }
          await db.insert('app_settings', {
            'key': 'scheduler.taskQueue',
            'value': jsonEncode([
              for (final id in ['sync', 'tmdb-refresh', 'tmdb-refresh:a'])
                {'id': id, 'intervalMinutes': 30},
            ]),
            'updatedAt': 1,
          });
          Future<void> add(
            String table,
            String id,
            String profileId,
            Map<String, Object?>? payload,
          ) => db.insert(table, {
            'id': id,
            'profileId': profileId,
            'title': 'Own $id',
            if (table == 'shows') 'status': 'watching',
            'updatedAt': 1000,
            'rawJson': payload == null ? null : jsonEncode(payload),
          });
          await add('shows', 'older', 'a', {
            'tmdbId': 1,
            'posterUrl': 'poster',
            'currentEpisode': 4,
            'tmdbData': details('2026-01-01', seasonsWithEpisodes: [1, 2]),
          });
          // The server's rows held the details as text.
          await add('shows', 'newer', 'b', {
            'mediaType': 'tv',
            'tmdbId': 1,
            'lastAiredDate': '2026-02-01',
            'tmdbData': jsonEncode(
              details('2026-02-01', seasonsWithEpisodes: [2]),
            ),
          });
          await add('recommendations', 'rec', 'c', {'tmdbId': 1});
          await add('shows', 'film', 'a', {'mediaType': 'movie', 'tmdbId': 1});
          await add('shows', 'typed', 'a', {'title': 'Own typed', 'rating': 3});
          await add('shows', 'bare', 'a', null);
        },
      ),
    );
    await old.close();
    await database.initialize();
    raw = await databaseFactoryFfi.openDatabase(path);
  });

  Future<Map<String, Object?>> payload(String profileId, String id) async =>
      ShowPayloadHelper.decodeObjectMap(
        (await database.getShow(profileId: profileId, id: id))!.rawJson,
      );

  test('the copy that knows the latest episode is kept, with the episodes '
      'only others have', () async {
    final title = (await database.usedTitle(MediaType.tv, 1))!;
    expect(title.fetchedAt, isNull, reason: 'its age is unknown');
    expect(
      [
        for (final season in title.details!['seasons'] as List)
          ((season as Map)['episodes'] as List).single['name'],
      ],
      ['2026-01-01 S1', '2026-02-01 S2'],
    );
    final older = await payload('a', 'older');
    expect(older['tmdbData'], title.details);
    expect(older['lastAiredDate'], '2026-02-01');
    expect(older['posterUrl'], 'poster');
    expect(older['currentEpisode'], 4);
    final rec = (await database.getRecommendations(profileId: 'c')).single;
    expect(rec.title, 'Shared');
    expect(rec.tmdbData, title.details);
  });

  test('a movie with the same number is another title, and rows without a '
      'TMDB id are as they were', () async {
    expect((await payload('a', 'film'))['tmdbData'], isNull);
    expect(await payload('a', 'typed'), {'title': 'Own typed', 'rating': 3});
    final bare = await database.getShow(profileId: 'a', id: 'bare');
    expect((bare!.title, bare.rawJson), ('Own bare', null));
    expect(await raw.query('titles'), hasLength(2));
  });

  test('no row keeps a copy', () async {
    for (final table in ['shows', 'recommendations']) {
      for (final row in await raw.query(table)) {
        expect(row['rawJson'], isNot(contains('tmdbData')));
      }
    }
  });

  test('queued changes lose the details, and the refresh tasks go', () async {
    expect(
      {
        for (final row in await raw.query('sync_queue'))
          row['operationId']: jsonDecode(
            row['payloadJson'] as String? ?? 'null',
          ),
      },
      {
        'show false': {'rating': 3},
        'recommendation false': {'title': 'Rec'},
        'source false': {'name': 'Netflix'},
        'show true': null,
      },
    );
    expect(
      [
        for (final task in await SchedulerService(
          database: database,
        ).loadTasks())
          task.id,
      ],
      ['sync'],
    );
  });

  test('an upgraded database has the objects a new one has', () async {
    final fresh = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(singleInstance: false),
    );
    addTearDown(fresh.close);
    await LocalDatabase.createSchemaForTest(fresh);
    Future<Set<String>> objects(Database db) async => {
      for (final row in await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE name LIKE '%title%'",
      ))
        row['name'] as String,
      for (final table in ['shows', 'recommendations'])
        for (final column in await db.rawQuery('PRAGMA table_info($table)'))
          '$table.${column['name']} ${column['type']} ${column['notnull']} '
              '${column['dflt_value']}',
    };
    expect(await objects(raw), await objects(fresh));
  });
}
