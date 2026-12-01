import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The version-13 upgrade makes a show's status what its user decided, as the
// server's migration 37 does: in stored shows, and in shows not yet sent,
// which the server would otherwise store under the old meaning.
void main() {
  late LocalDatabase database;

  setUpAll(() async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp(
      'mytv_flutter_status_upgrade_test_',
    );
    await databaseFactoryFfi.setDatabasesPath(directory.path);
    // A version-12 database, with the tables this upgrade reads.
    final path = p.join(directory.path, 'mytv_flutter_local.db');
    final db = await databaseFactoryFfi.openDatabase(path);
    await db.execute('''
      CREATE TABLE shows (
        id TEXT PRIMARY KEY, profileId TEXT NOT NULL, title TEXT NOT NULL,
        service TEXT, status TEXT NOT NULL,
        isArchived INTEGER NOT NULL DEFAULT 0, updatedAt INTEGER NOT NULL,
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
    for (final (id, status, archived, payload) in [
      ('new', 'watching', 0, {'currentEpisode': 0}),
      ('partway', 'watching', 0, {'currentEpisode': 2}),
      ('said', 'caught-up', 0, {'currentEpisode': 2}),
      ('done', 'caught-up', 1, {'currentEpisode': 2}),
    ]) {
      await db.insert('shows', {
        'id': id,
        'profileId': 'profile',
        'title': id,
        'status': status,
        'isArchived': archived,
        'updatedAt': 1,
        'rawJson': jsonEncode({...payload, 'id': id, 'status': status}),
      });
    }
    for (final action in ['create', 'update']) {
      await db.insert('sync_queue', {
        'operationId': 'op-$action',
        'profileId': 'profile',
        'entityType': 'show',
        'entityId': 'new',
        'action': action,
        'payloadJson': jsonEncode({'id': 'new', 'status': 'watching'}),
        'createdAt': 1,
      });
    }
    await db.setVersion(12);
    await db.close();
    database = LocalDatabase.instance;
    await database.initialize();
  });

  test('converts stored shows, in the column and the payload', () async {
    const expected = {
      'new': 'want-to-watch',
      'partway': 'watching',
      'said': 'caught-up',
      'done': 'completed',
    };
    for (final MapEntry(key: id, value: status) in expected.entries) {
      final show = await database.getShow(profileId: 'profile', id: id);
      expect(show!.status, status, reason: id);
      expect(jsonDecode(show.rawJson!)['status'], status, reason: id);
      expect(show.updatedAt, 1);
    }
  });

  test('converts a queued create, and leaves an edit as it was made', () async {
    final queued = {
      for (final item in await database.getQueuedOperations(
        profileId: 'profile',
      ))
        item.operationId: jsonDecode(item.payloadJson!)['status'],
    };
    expect(queued, {'op-create': 'want-to-watch', 'op-update': 'watching'});
  });
}
