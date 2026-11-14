import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The version-5 upgrade converts every stored timestamp from text to epoch
// milliseconds. The fixture is a version-4 database holding both text
// shapes the app wrote: ISO-8601 from Flutter, and SQLite CURRENT_TIMESTAMP
// copied from server rows.
void main() {
  late LocalDatabase database;
  late Database raw;

  setUpAll(() async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp(
      'mytv_flutter_upgrade_test_',
    );
    await databaseFactoryFfi.setDatabasesPath(directory.path);
    await _writeVersion4Database(
      p.join(directory.path, 'mytv_flutter_local.db'),
    );
    database = LocalDatabase.instance;
    await database.initialize();
    raw = await databaseFactoryFfi.openDatabase(
      p.join(directory.path, 'mytv_flutter_local.db'),
    );
  });

  test('converts timestamp columns, reading zone-less values as UTC', () async {
    final show = await database.getShow(profileId: 'profile', id: 'show-1');
    expect(
      show!.updatedAt,
      DateTime.utc(2026, 11, 1, 0, 1, 12).millisecondsSinceEpoch,
    );

    final sources = await database.getSources(profileId: 'profile');
    expect(
      sources.single.suspendedAt,
      DateTime.utc(2026, 6, 1).millisecondsSinceEpoch,
    );
    expect(
      sources.single.updatedAt,
      DateTime.utc(2026, 10, 31, 23, 50, 34, 357, 662).millisecondsSinceEpoch,
    );

    final queued = await database.getQueuedOperations(profileId: 'profile');
    expect(
      queued.single.createdAt,
      DateTime.utc(2026, 11, 1, 1, 25, 41, 73).millisecondsSinceEpoch,
    );
    expect(queued.single.appliedAt, isNull);
  });

  test(
    'converts timestamps inside cached server rows and queued payloads',
    () async {
      final show = await database.getShow(profileId: 'profile', id: 'show-1');
      final cached = jsonDecode(show!.rawJson!) as Map<String, dynamic>;
      expect(
        cached['createdAt'],
        DateTime.utc(2026, 4, 30, 17, 34, 15).millisecondsSinceEpoch,
      );
      expect(
        cached['lastWatchedAt'],
        DateTime.utc(2026, 10, 31, 23, 48, 13, 198).millisecondsSinceEpoch,
      );
      // TMDB calendar dates are not timestamps and stay as written.
      expect(cached['lastAiredDate'], '2026-10-26');
      expect((cached['tmdbData'] as Map)['first_air_date'], '2013-07-01');

      final queued = await database.getQueuedOperations(profileId: 'profile');
      final payload =
          jsonDecode(queued.single.payloadJson!) as Map<String, dynamic>;
      expect(
        payload['updatedAt'],
        DateTime.utc(2026, 11, 1, 1, 25, 41, 73).millisecondsSinceEpoch,
      );
    },
  );

  test('every timestamp column stores integers', () async {
    // Derived from the schema so a timestamp column added later is checked
    // without anyone remembering to list it here.
    final tables = await raw.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
    );
    var checked = 0;
    for (final table in tables) {
      final name = table['name'] as String;
      final columns = await raw.rawQuery('PRAGMA table_info($name)');
      for (final column in columns) {
        final columnName = column['name'] as String;
        if (!columnName.endsWith('At')) continue;
        checked++;
        expect(column['type'], 'INTEGER', reason: '$name.$columnName');
        final nonInteger = await raw.rawQuery(
          "SELECT COUNT(*) AS n FROM $name WHERE $columnName IS NOT NULL AND typeof($columnName) != 'integer'",
        );
        expect(nonInteger.single['n'], 0, reason: '$name.$columnName');
      }
    }
    expect(checked, greaterThan(0));
  });
}

Future<void> _writeVersion4Database(String path) async {
  final db = await databaseFactoryFfi.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: 4,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE shows (
            id TEXT PRIMARY KEY, profileId TEXT NOT NULL, title TEXT NOT NULL,
            service TEXT, status TEXT NOT NULL,
            isArchived INTEGER NOT NULL DEFAULT 0, updatedAt TEXT NOT NULL,
            rawJson TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE sources (
            id TEXT PRIMARY KEY, profileId TEXT NOT NULL, name TEXT NOT NULL,
            type TEXT NOT NULL, isActive INTEGER NOT NULL, networkName TEXT,
            aliasForSourceId TEXT, providedBySourceId TEXT, suspendedAt TEXT,
            detailsVersion INTEGER NOT NULL DEFAULT 1,
            availabilityVersion INTEGER NOT NULL DEFAULT 1,
            relationshipVersion INTEGER NOT NULL DEFAULT 1,
            updatedAt TEXT NOT NULL, rawJson TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE recommendations (
            id TEXT PRIMARY KEY, profileId TEXT NOT NULL, title TEXT NOT NULL,
            recommender TEXT, notes TEXT, service TEXT,
            updatedAt TEXT NOT NULL, rawJson TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE contacts (
            id TEXT PRIMARY KEY, profileId TEXT NOT NULL, name TEXT NOT NULL,
            friendProfileId TEXT, secret TEXT, updatedAt TEXT NOT NULL,
            rawJson TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE sync_queue (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            operationId TEXT NOT NULL UNIQUE, profileId TEXT NOT NULL,
            entityType TEXT NOT NULL, entityId TEXT, action TEXT NOT NULL,
            payloadJson TEXT, createdAt TEXT NOT NULL, appliedAt TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE app_settings (
            key TEXT PRIMARY KEY, value TEXT NOT NULL, updatedAt TEXT NOT NULL
          )
        ''');

        await db.insert('shows', {
          'id': 'show-1',
          'profileId': 'profile',
          'title': 'Below Deck',
          'status': 'watching',
          'updatedAt': '2026-11-01 00:01:12',
          'rawJson': jsonEncode({
            'id': 'show-1',
            'createdAt': '2026-04-30 17:34:15',
            'updatedAt': '2026-11-01 00:01:12',
            'lastWatchedAt': '2026-10-31T23:48:13.198Z',
            'lastAiredDate': '2026-10-26',
            'tmdbData': {'first_air_date': '2013-07-01'},
          }),
        });
        await db.insert('sources', {
          'id': 'source-1',
          'profileId': 'profile',
          'name': 'fubo',
          'type': 'streaming',
          'isActive': 0,
          'suspendedAt': '2026-06-01T00:00:00.000Z',
          'updatedAt': '2026-10-31T23:50:34.357662Z',
        });
        await db.insert('sync_queue', {
          'operationId': 'op-1',
          'profileId': 'profile',
          'entityType': 'show',
          'entityId': 'show-1',
          'action': 'update',
          'payloadJson': jsonEncode({
            'id': 'show-1',
            'isArchived': true,
            'updatedAt': '2026-11-01T01:25:41.073164Z',
          }),
          'createdAt': '2026-11-01T01:25:41.073164Z',
        });
        await db.insert('app_settings', {
          'key': 'server.baseUrl',
          'value': 'http://mytv.local:3000',
          'updatedAt': '2026-10-22T13:00:38.000Z',
        });
      },
    ),
  );
  await db.close();
}
