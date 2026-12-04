import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The version-19 upgrade clears the share secrets, as the server's migration
// 44 drops its own: share codes are readable with an integrity hash, so no
// profile has one and no friend keeps one.
void main() {
  test('clears profiles and friends of their secrets', () async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp(
      'mytv_flutter_share_secret_removal_test_',
    );
    await databaseFactoryFfi.setDatabasesPath(directory.path);
    final path = p.join(directory.path, 'mytv_flutter_local.db');
    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 18,
        onCreate: (db, version) async {
          await db.execute('''
            CREATE TABLE app_settings (
              key TEXT PRIMARY KEY, value TEXT NOT NULL,
              updatedAt INTEGER NOT NULL
            )
          ''');
          await db.execute('''
            CREATE TABLE contacts (
              id TEXT PRIMARY KEY, profileId TEXT NOT NULL, name TEXT NOT NULL,
              friendProfileId TEXT, secret TEXT, updatedAt INTEGER NOT NULL,
              rawJson TEXT
            )
          ''');
        },
      ),
    );
    for (final (key, value) in [
      ('profile.shareSecret.jo', 'JOSECRET'),
      ('session.activeProfileId', 'jo'),
    ]) {
      await old.insert('app_settings', {
        'key': key,
        'value': value,
        'updatedAt': 1,
      });
    }
    await old.insert('contacts', {
      'id': 'c',
      'profileId': 'jo',
      'name': 'Sid',
      'friendProfileId': 'sid',
      'secret': 'SIDSECRT',
      'updatedAt': 7,
      'rawJson': jsonEncode({'name': 'Sid', 'secret': 'SIDSECRT'}),
    });
    await old.close();

    final database = LocalDatabase.instance;
    await database.initialize();

    expect(await database.getSetting('profile.shareSecret.jo'), isNull);
    expect(await database.getSetting('session.activeProfileId'), 'jo');
    final contact = await database.getEntityRow(table: 'contacts', id: 'c');
    expect(contact?['secret'], isNull);
    expect(jsonDecode(contact!['rawJson'] as String), {'name': 'Sid'});
    expect(contact['friendProfileId'], 'sid');
    expect(contact['updatedAt'], 7);
  });
}
