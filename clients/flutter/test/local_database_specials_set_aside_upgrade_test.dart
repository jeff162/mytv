import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The version-17 upgrade has a show with no regular episode left record the
// newest thing that has aired, as the server's migration 41 does, so none
// comes back for specials it already had.
void main() {
  test(
    'records the newest episode for a show with none left to watch',
    () async {
      sqfliteFfiInit();
      final directory = await Directory.systemTemp.createTemp(
        'mytv_flutter_specials_set_aside_upgrade_test_',
      );
      await databaseFactoryFfi.setDatabasesPath(directory.path);
      final path = p.join(directory.path, 'mytv_flutter_local.db');

      Map<String, Object?> tmdbData(String specialAired) => {
        'seasons': [
          {
            'season_number': 0,
            'episode_count': 1,
            'episodes': [
              {'episode_number': 1, 'air_date': specialAired},
            ],
          },
          {
            'season_number': 1,
            'episode_count': 2,
            'episodes': [
              {'episode_number': 1, 'air_date': '2020-01-01'},
              {'episode_number': 2, 'air_date': '2020-01-08'},
            ],
          },
        ],
      };
      // Caught up, caught up with a special newest, partway, caught up by
      // skipping the last episode, and a movie.
      final shows = {
        'done': (2, tmdbData('2019-06-01'), 'S1E2'),
        'special': (2, tmdbData('2022-06-01'), 'S0E1'),
        'partway': (1, tmdbData('2019-06-01'), 'S1E1'),
        'skipped': (1, tmdbData('2019-06-01'), 'S1E2'),
        'movie': (0, null, 'S1E1'),
      };

      final old = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 16,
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
      for (final MapEntry(key: id, value: (episode, data, _))
          in shows.entries) {
        await old.insert('shows', {
          'id': id,
          'profileId': 'profile',
          'title': id,
          'status': 'watching',
          'updatedAt': 7,
          'rawJson': jsonEncode({
            'currentSeason': 1,
            'currentEpisode': episode,
            'lastAcknowledgedEpisode': 'S1E1',
            if (id == 'movie') 'mediaType': 'movie',
            'tmdbData': ?data,
          }),
        });
      }
      await old.insert('episode_marks', {
        'id': 'skipped:1:2',
        'profileId': 'profile',
        'showId': 'skipped',
        'seasonNumber': 1,
        'episodeNumber': 2,
        'state': 'skipped',
        'updatedAt': 1,
      });
      await old.close();

      final database = LocalDatabase.instance;
      await database.initialize();

      for (final MapEntry(key: id, value: (_, _, expected)) in shows.entries) {
        final show = await database.getShow(profileId: 'profile', id: id);
        expect(
          jsonDecode(show!.rawJson!)['lastAcknowledgedEpisode'],
          expected,
          reason: id,
        );
        expect(show.updatedAt, 7, reason: id);
      }
    },
  );
}
