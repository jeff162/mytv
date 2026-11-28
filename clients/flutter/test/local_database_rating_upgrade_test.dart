import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The version-9 upgrade moves ratings from 5 points to 3, as the server's
// migration 32 does: in cached show rows, and in show changes waiting to
// sync, which the server would otherwise refuse.
void main() {
  late LocalDatabase database;

  setUpAll(() async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp(
      'mytv_flutter_rating_upgrade_test_',
    );
    await databaseFactoryFfi.setDatabasesPath(directory.path);
    await _writeVersion8Database(
      p.join(directory.path, 'mytv_flutter_local.db'),
    );
    database = LocalDatabase.instance;
    await database.initialize();
  });

  test('maps cached show ratings out of 5 to out of 3', () async {
    final expected = {
      'r1': 1,
      'r2': 1,
      'r3': 2,
      'r4': 3,
      'r5': 3,
      'zero': 0,
      'unrated': null,
    };
    for (final entry in expected.entries) {
      final show = await database.getShow(profileId: 'profile', id: entry.key);
      final cached = jsonDecode(show!.rawJson!) as Map<String, dynamic>;
      expect(cached['rating'], entry.value, reason: entry.key);
      expect(cached['title'], entry.key, reason: 'other fields stay');
    }
  });

  test(
    'maps ratings in queued show changes, and leaves others alone',
    () async {
      final queued = {
        for (final item in await database.getQueuedOperations(
          profileId: 'profile',
        ))
          item.operationId:
              jsonDecode(item.payloadJson!) as Map<String, dynamic>,
      };
      expect(queued['op-rating'], {'id': 'r5', 'rating': 3, 'updatedAt': 1});
      expect(queued['op-comment'], {'id': 'r1', 'comments': 'hi'});
      // Not a show: a field of the same name is not a show rating.
      expect(queued['op-source'], {'id': 's1', 'rating': 5});
    },
  );
}

Future<void> _writeVersion8Database(String path) async {
  final db = await databaseFactoryFfi.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: 8,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE shows (
            id TEXT PRIMARY KEY, profileId TEXT NOT NULL, title TEXT NOT NULL,
            service TEXT, status TEXT NOT NULL,
            isArchived INTEGER NOT NULL DEFAULT 0, updatedAt INTEGER NOT NULL,
            rawJson TEXT
          )
        ''');
        // Later upgrades add triggers on these.
        await db.execute(
          'CREATE TABLE recommendations (id TEXT PRIMARY KEY, profileId TEXT NOT NULL)',
        );
        await db.execute(
          'CREATE TABLE contacts (id TEXT PRIMARY KEY, profileId TEXT NOT NULL, name TEXT NOT NULL)',
        );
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

        final ratings = {
          'r1': 1,
          'r2': 2,
          'r3': 3,
          'r4': 4,
          'r5': 5,
          'zero': 0,
          'unrated': null,
        };
        for (final entry in ratings.entries) {
          await db.insert('shows', {
            'id': entry.key,
            'profileId': 'profile',
            'title': entry.key,
            'status': 'watching',
            'updatedAt': 1,
            'rawJson': jsonEncode({
              'id': entry.key,
              'title': entry.key,
              'rating': entry.value,
            }),
          });
        }
        Future<void> queue(
          String operationId,
          String entityType,
          Map<String, Object?> payload,
        ) => db.insert('sync_queue', {
          'operationId': operationId,
          'profileId': 'profile',
          'entityType': entityType,
          'entityId': payload['id'],
          'action': 'update',
          'payloadJson': jsonEncode(payload),
          'createdAt': 1,
        });
        await queue('op-rating', 'show', {
          'id': 'r5',
          'rating': 5,
          'updatedAt': 1,
        });
        await queue('op-comment', 'show', {'id': 'r1', 'comments': 'hi'});
        await queue('op-source', 'source', {'id': 's1', 'rating': 5});
      },
    ),
  );
  await db.close();
}
