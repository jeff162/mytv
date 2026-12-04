import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The version-18 upgrade drops a show's startedAt, which no rule reads, as the
// server's migration 42 does, and leaves the rest of the show as it was.
void main() {
  test('drops startedAt and keeps the show', () async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp(
      'mytv_flutter_started_at_removal_test_',
    );
    await databaseFactoryFfi.setDatabasesPath(directory.path);
    final path = p.join(directory.path, 'mytv_flutter_local.db');
    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 17,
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
            CREATE TABLE episode_marks (
              id TEXT PRIMARY KEY, profileId TEXT NOT NULL, showId TEXT NOT NULL,
              seasonNumber INTEGER NOT NULL, episodeNumber INTEGER NOT NULL,
              state TEXT NOT NULL, tmdbEpisodeId INTEGER,
              updatedAt INTEGER NOT NULL
            )
          ''');
        },
      ),
    );
    await old.insert('shows', {
      'id': 's',
      'profileId': 'profile',
      'title': 'S',
      'status': 'watching',
      'updatedAt': 7,
      'rawJson': jsonEncode({'currentEpisode': 3, 'startedAt': 5}),
    });
    await old.close();

    await LocalDatabase.instance.initialize();

    final show = await LocalDatabase.instance.getShow(
      profileId: 'profile',
      id: 's',
    );
    final payload = jsonDecode(show!.rawJson!) as Map<String, dynamic>;
    expect(payload.containsKey('startedAt'), isFalse);
    expect(payload['currentEpisode'], 3);
    expect(show.updatedAt, 7);
  });
}
