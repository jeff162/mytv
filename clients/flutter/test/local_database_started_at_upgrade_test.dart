import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The version-16 upgrade gives a show already started the time of the upgrade
// as when it was started, as the server's migration 40 does, with the shows
// of the `started` cases in test/fixtures/show-status.json.
void main() {
  test('starts the shows already started, and changes nothing else', () async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp(
      'mytv_flutter_started_at_upgrade_test_',
    );
    await databaseFactoryFfi.setDatabasesPath(directory.path);
    final path = p.join(directory.path, 'mytv_flutter_local.db');
    final cases = _startedCases();

    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 15,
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
    for (final (index, row) in cases.indexed) {
      final show = row['show'] as Map<String, dynamic>;
      await old.insert('shows', {
        'id': 'show-$index',
        'profileId': 'profile',
        'title': row['id'],
        'status': show['status'],
        'updatedAt': 7,
        'rawJson': jsonEncode(show),
      });
    }
    await old.insert('shows', {
      'id': 'kept',
      'profileId': 'profile',
      'title': 'kept',
      'status': 'watching',
      'updatedAt': 7,
      'rawJson': jsonEncode({'status': 'watching', 'startedAt': 5}),
    });
    await old.close();

    final before = DateTime.now().millisecondsSinceEpoch;
    final database = LocalDatabase.instance;
    await database.initialize();

    for (final (index, row) in cases.indexed) {
      final show = await database.getShow(
        profileId: 'profile',
        id: 'show-$index',
      );
      final startedAt = jsonDecode(show!.rawJson!)['startedAt'] as int?;
      final reason = row['id'] as String;
      if (row['expected'] == true) {
        expect(startedAt, greaterThanOrEqualTo(before), reason: reason);
      } else {
        expect(startedAt, isNull, reason: reason);
      }
      expect(show.updatedAt, 7, reason: reason);
    }
    final kept = await database.getShow(profileId: 'profile', id: 'kept');
    expect(jsonDecode(kept!.rawJson!)['startedAt'], 5);
  });
}

List<Map<String, dynamic>> _startedCases() {
  var directory = Directory.current;
  while (true) {
    final file = File('${directory.path}/test/fixtures/show-status.json');
    if (file.existsSync()) {
      final fixture = jsonDecode(file.readAsStringSync()) as Map;
      return (fixture['started'] as List).cast<Map<String, dynamic>>();
    }
    final parent = directory.parent;
    if (parent.path == directory.path) {
      throw StateError('Unable to find test/fixtures/show-status.json');
    }
    directory = parent;
  }
}
