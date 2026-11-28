import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The version-10 upgrade adds recommender rows, with the triggers that
// keep them with their show, recommendation and friend.
void main() {
  late LocalDatabase database;

  setUpAll(() async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp(
      'mytv_flutter_recommenders_upgrade_test_',
    );
    await databaseFactoryFfi.setDatabasesPath(directory.path);
    await _writeVersion9Database(
      p.join(directory.path, 'mytv_flutter_local.db'),
    );
    database = LocalDatabase.instance;
    await database.initialize();
  });

  test('adds the table and its triggers', () async {
    for (final row in [
      const LocalRecommender(
        id: 'show:s1:contact:c1',
        profileId: 'profile',
        parentKind: 'show',
        parentId: 's1',
        contactId: 'c1',
        name: 'Sid',
        createdAt: 1,
      ),
      const LocalRecommender(
        id: 'recommendation:r1:contact:c1',
        profileId: 'profile',
        parentKind: 'recommendation',
        parentId: 'r1',
        contactId: 'c1',
        name: 'Sid',
        createdAt: 1,
      ),
    ]) {
      expect(await database.insertRecommender(row), isTrue);
    }

    await database.deleteEntity(table: 'contacts', id: 'c1');
    await database.deleteEntity(table: 'shows', id: 's1');
    final left = await database.getRecommenders(profileId: 'profile');
    expect(left.map((row) => (row.parentId, row.contactId, row.name)), [
      ('r1', null, 'Sid'),
    ]);
  });
}

Future<void> _writeVersion9Database(String path) async {
  final db = await databaseFactoryFfi.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: 9,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE shows (
            id TEXT PRIMARY KEY, profileId TEXT NOT NULL, title TEXT NOT NULL,
            service TEXT, status TEXT NOT NULL,
            isArchived INTEGER NOT NULL DEFAULT 0, updatedAt INTEGER NOT NULL,
            rawJson TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE recommendations (
            id TEXT PRIMARY KEY, profileId TEXT NOT NULL, title TEXT NOT NULL,
            recommender TEXT, notes TEXT, service TEXT,
            updatedAt INTEGER NOT NULL, rawJson TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE contacts (
            id TEXT PRIMARY KEY, profileId TEXT NOT NULL, name TEXT NOT NULL,
            friendProfileId TEXT, secret TEXT, updatedAt INTEGER NOT NULL,
            rawJson TEXT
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
        // The received and sent records, as version 8 left them.
        await db.execute('''
          CREATE TABLE received_recommendations (
            id TEXT PRIMARY KEY, profileId TEXT NOT NULL,
            contactId TEXT NOT NULL, friendProfileId TEXT NOT NULL,
            receivedAt INTEGER NOT NULL, tmdbId INTEGER, title TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE sent_recommendations (
            id TEXT PRIMARY KEY, profileId TEXT NOT NULL,
            friendProfileId TEXT NOT NULL, title TEXT NOT NULL,
            sentAt INTEGER NOT NULL, tmdbId INTEGER
          )
        ''');
        await db.insert('shows', {
          'id': 's1',
          'profileId': 'profile',
          'title': 'Andor',
          'status': 'watching',
          'updatedAt': 1,
        });
        await db.insert('recommendations', {
          'id': 'r1',
          'profileId': 'profile',
          'title': 'Shogun',
          'updatedAt': 1,
        });
        await db.insert('contacts', {
          'id': 'c1',
          'profileId': 'profile',
          'name': 'Sid',
          'updatedAt': 1,
        });
      },
    ),
  );
  await db.close();
}
