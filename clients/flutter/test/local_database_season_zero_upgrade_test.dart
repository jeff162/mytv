import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/shows/episode_marks.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The version-15 upgrade turns a season 0 position into marks, in the shows
// and in what is still queued, as the server's migration 39 does.
void main() {
  test('converts positions and queued changes', () async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp(
      'mytv_flutter_season_zero_upgrade_test_',
    );
    await databaseFactoryFfi.setDatabasesPath(directory.path);
    final path = p.join(directory.path, 'mytv_flutter_local.db');
    final database = LocalDatabase.instance;

    Map<String, Object?> payload(int season, int episode) => {
      'currentSeason': season,
      'currentEpisode': episode,
      'progressVersion': 4,
    };
    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 14,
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
            CREATE TABLE sync_queue (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              operationId TEXT NOT NULL UNIQUE, profileId TEXT NOT NULL,
              entityType TEXT NOT NULL, entityId TEXT, action TEXT NOT NULL,
              payloadJson TEXT, createdAt INTEGER NOT NULL, appliedAt INTEGER,
              collisionJson TEXT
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
    for (final (id, season, episode) in [
      ('synced', 0, 2),
      ('edited', 0, 1),
      ('created', 0, 1),
      ('regular', 2, 3),
    ]) {
      await old.insert('shows', {
        'id': id,
        'profileId': 'profile',
        'title': id,
        'status': 'watching',
        'updatedAt': 7,
        'rawJson': jsonEncode(payload(season, episode)),
      });
    }
    for (final (id, action, body) in [
      (
        'edited',
        'update',
        {
          'id': 'edited',
          'status': 'watching',
          'currentSeason': 0,
          'currentEpisode': 1,
          'baseVersions': {'progress': 3},
        },
      ),
      ('created', 'create', payload(0, 1)),
    ]) {
      await old.insert('sync_queue', {
        'operationId': 'op-$id',
        'profileId': 'profile',
        'entityType': 'show',
        'entityId': id,
        'action': action,
        'payloadJson': jsonEncode(body),
        'createdAt': 10,
      });
    }
    await old.close();

    await database.initialize();
    final shows = {
      for (final show in await database.getShows(profileId: 'profile'))
        show.id: jsonDecode(show.rawJson!) as Map<String, dynamic>,
    };
    List<Object?> position(String id) => [
      shows[id]!['currentSeason'],
      shows[id]!['currentEpisode'],
      shows[id]!['progressVersion'],
    ];
    expect(position('synced'), [1, 0, 4]);
    expect(position('edited'), [1, 0, 3]);
    expect(position('created'), [1, 0, 4]);
    expect(position('regular'), [2, 3, 4]);
    final marks = await database.getEpisodeMarks(profileId: 'profile');
    expect(
      {for (final mark in marks) '${mark.id} ${mark.state.name}'},
      {
        'synced:0:1 watched',
        'synced:0:2 watched',
        'edited:0:1 watched',
        'created:0:1 watched',
      },
    );

    final queued = await database.getQueuedOperations(
      profileId: 'profile',
      limit: null,
    );
    final bodies = {
      for (final item in queued) item.entityId: jsonDecode(item.payloadJson!),
    };
    expect(bodies.keys.toSet(), {
      'edited',
      'created',
      'edited:0:1',
      'created:0:1',
    });
    expect(bodies['edited'], {'id': 'edited', 'status': 'watching'});
    expect(bodies['created']['currentSeason'], 1);
    expect(
      queued.indexWhere((item) => item.entityId == 'created'),
      lessThan(queued.indexWhere((item) => item.entityId == 'created:0:1')),
    );
  });

  test('converts a backup, whose own marks win', () {
    final converted = withoutSeasonZeroPositions({
      'shows': [
        {'id': 'a', 'currentSeason': 0, 'currentEpisode': 2, 'updatedAt': 7},
        {'id': 'b', 'currentSeason': 2, 'currentEpisode': 3},
      ],
      'episodeMarks': [
        {
          'showId': 'a',
          'seasonNumber': 0,
          'episodeNumber': 1,
          'state': 'skipped',
          'updatedAt': 9,
        },
      ],
    });
    final shows = converted['shows'] as List;
    expect(shows[0]['currentSeason'], 1);
    expect(shows[0]['currentEpisode'], 0);
    expect(shows[1]['currentSeason'], 2);
    final marks = converted['episodeMarks'] as List;
    expect(
      [for (final mark in marks) '${mark['episodeNumber']} ${mark['state']}'],
      ['1 skipped', '2 watched'],
    );
  });
}
