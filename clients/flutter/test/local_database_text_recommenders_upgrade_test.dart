import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/shows/title_identity.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The version-11 upgrade turns recommenders kept as text into rows, as the
// server's migration 34 does, and queues the rows of a show or
// recommendation whose own change is still waiting to sync. Version 12
// makes the received and sent rows TV, as the server's migration 35 does.
void main() {
  late LocalDatabase database;

  setUpAll(() async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp(
      'mytv_flutter_text_recommenders_upgrade_test_',
    );
    await databaseFactoryFfi.setDatabasesPath(directory.path);
    await _writeVersion10Database(
      p.join(directory.path, 'mytv_flutter_local.db'),
    );
    database = LocalDatabase.instance;
    await database.initialize();
  });

  test('makes rows from the free text and the Accept line', () async {
    final rows = await database.getRecommenders(profileId: 'p');
    expect(rows.map((row) => (row.id, row.contactId, row.name)).toSet(), {
      ('recommendation:r-synced:contact:c-sid', 'c-sid', 'Sid'),
      ('recommendation:r-synced:name:uncle bob', null, 'Uncle Bob'),
      // Two friends are called Dave, so the name stays text.
      ('recommendation:r-queued:name:dave', null, 'Dave'),
      ('show:s1:contact:c-sid', 'c-sid', 'Sid'),
    });
  });

  test('takes the text out of the rows it came from', () async {
    final recs = await database.getRecommendations(profileId: 'p');
    for (final rec in recs) {
      expect(jsonDecode(rec.rawJson!), isNot(contains('recommender')));
    }
    final show = await database.getShow(profileId: 'p', id: 's1');
    expect(jsonDecode(show!.rawJson!)['comments'], 'Watch it\nMine.');
  });

  test('makes the received and sent rows TV', () async {
    final received = await database.getReceivedRecommendations(
      profileId: 'p',
      friendProfileId: 'sid-profile',
    );
    final sent = await database.getSentRecommendations(profileId: 'p');
    expect(received.map((row) => row.mediaType), [MediaType.tv]);
    expect(sent.map((row) => row.mediaType), [MediaType.tv]);
  });

  test('queues the rows of a parent with a waiting change, after it', () async {
    final queued = await database.getQueuedOperations(profileId: 'p');
    expect(queued.map((op) => (op.entityType, op.action, op.entityId)), [
      ('recommendation', 'create', 'r-queued'),
      ('recommender', 'create', 'recommendation:r-queued:name:dave'),
      ('show', 'update', 's1'),
      ('recommender', 'create', 'show:s1:contact:c-sid'),
    ]);
    expect(jsonDecode(queued[0].payloadJson!), {
      'id': 'r-queued',
      'title': 'Silo',
    });
    expect(jsonDecode(queued[2].payloadJson!), {
      'id': 's1',
      'comments': 'Watch it\nMine.',
    });
  });
}

Future<void> _writeVersion10Database(String path) async {
  final db = await databaseFactoryFfi.openDatabase(
    path,
    options: OpenDatabaseOptions(
      version: 10,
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
          CREATE TABLE recommenders (
            id TEXT PRIMARY KEY, profileId TEXT NOT NULL,
            parentKind TEXT NOT NULL, parentId TEXT NOT NULL,
            contactId TEXT, name TEXT NOT NULL, createdAt INTEGER NOT NULL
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
        await db.insert('received_recommendations', {
          'id': 'received-1',
          'profileId': 'p',
          'contactId': 'c-sid',
          'friendProfileId': 'sid-profile',
          'receivedAt': 1,
          'tmdbId': 125988,
          'title': 'Silo',
        });
        await db.insert('sent_recommendations', {
          'id': 'sent-1',
          'profileId': 'p',
          'friendProfileId': 'sid-profile',
          'title': 'Silo',
          'sentAt': 1,
          'tmdbId': 125988,
        });
        for (final (id, name) in [
          ('c-sid', 'Sid'),
          ('c-dave1', 'Dave'),
          ('c-dave2', 'dave'),
        ]) {
          await db.insert('contacts', {
            'id': id,
            'profileId': 'p',
            'name': name,
            'updatedAt': 1,
          });
        }
        Future<void> rec(String id, String title, String recommender) =>
            db.insert('recommendations', {
              'id': id,
              'profileId': 'p',
              'title': title,
              'recommender': recommender,
              'updatedAt': 5,
              'rawJson': jsonEncode({
                'id': id,
                'title': title,
                'recommender': recommender,
              }),
            });
        await rec('r-synced', 'Shogun', 'sid, Uncle Bob');
        await rec('r-queued', 'Silo', 'Dave');
        const comments = 'Recommended by Sid\n\n"Watch it"\nMine.';
        await db.insert('shows', {
          'id': 's1',
          'profileId': 'p',
          'title': 'Severance',
          'status': 'watching',
          'updatedAt': 9,
          'rawJson': jsonEncode({'id': 's1', 'comments': comments}),
        });
        Future<void> queue(
          String operationId,
          String entityType,
          String action,
          Map<String, Object?> payload,
          int createdAt,
        ) => db.insert('sync_queue', {
          'operationId': operationId,
          'profileId': 'p',
          'entityType': entityType,
          'entityId': payload['id'],
          'action': action,
          'payloadJson': jsonEncode(payload),
          'createdAt': createdAt,
        });
        await queue('op-rec', 'recommendation', 'create', {
          'id': 'r-queued',
          'title': 'Silo',
          'recommender': 'Dave',
        }, 100);
        await queue('op-show', 'show', 'update', {
          'id': 's1',
          'comments': comments,
        }, 200);
      },
    ),
  );
  await db.close();
}
