import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/local/local_models.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The version-14 upgrade adds episode marks, with the trigger that removes
// them with their show.
void main() {
  test('adds the table and its trigger', () async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp(
      'mytv_flutter_episode_marks_upgrade_test_',
    );
    await databaseFactoryFfi.setDatabasesPath(directory.path);
    final old = await databaseFactoryFfi.openDatabase(
      p.join(directory.path, 'mytv_flutter_local.db'),
      options: OpenDatabaseOptions(
        version: 13,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE shows (
              id TEXT PRIMARY KEY, profileId TEXT NOT NULL, title TEXT NOT NULL,
              service TEXT, status TEXT NOT NULL,
              isArchived INTEGER NOT NULL DEFAULT 0, updatedAt INTEGER NOT NULL,
              rawJson TEXT
            )
          ''');
          // Read by the later upgrades.
          await db.execute('''
            CREATE TABLE sync_queue (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              operationId TEXT NOT NULL UNIQUE, profileId TEXT NOT NULL,
              entityType TEXT NOT NULL, entityId TEXT, action TEXT NOT NULL,
              payloadJson TEXT, createdAt INTEGER NOT NULL, appliedAt INTEGER,
              collisionJson TEXT
            )
          ''');
        },
      ),
    );
    for (final id in ['a', 'b']) {
      await old.insert('shows', {
        'id': id,
        'profileId': 'profile',
        'title': id,
        'status': 'watching',
        'updatedAt': 1,
      });
    }
    await old.close();

    final database = LocalDatabase.instance;
    await database.initialize();
    for (final showId in ['a', 'b']) {
      await database.storeEpisodeMark(
        LocalEpisodeMark(
          profileId: 'profile',
          showId: showId,
          seasonNumber: 1,
          episodeNumber: 1,
          state: EpisodeMarkState.skipped,
          updatedAt: 1,
        ),
      );
    }
    await database.deleteEntity(table: 'shows', id: 'a');
    final left = await database.getEpisodeMarks(profileId: 'profile');
    expect(left.map((mark) => mark.id), ['b:1:1']);
  });
}
