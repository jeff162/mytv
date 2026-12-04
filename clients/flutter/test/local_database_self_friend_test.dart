import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// The version-20 upgrade makes a friend saved with the owner's own profile id
// name-only again, as the server's migration 45 does: a friend added by name
// alone on a phone was saved on the server as the owner, and pulled back.
void main() {
  test('a friend saved as yourself becomes name-only', () async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp(
      'mytv_flutter_self_friend_test_',
    );
    await databaseFactoryFfi.setDatabasesPath(directory.path);
    final path = p.join(directory.path, 'mytv_flutter_local.db');
    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 19,
        onCreate: (db, version) async {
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
    for (final (id, name, friend) in [
      ('colin', 'Colin', 'jamie'),
      ('cathy', 'Cathy', 'cathy'),
    ]) {
      await old.insert('contacts', {
        'id': id,
        'profileId': 'jamie',
        'name': name,
        'friendProfileId': friend,
        'updatedAt': 7,
        'rawJson': jsonEncode({
          'id': id,
          'profileId': 'jamie',
          'name': name,
          'friendProfileId': friend,
        }),
      });
    }
    await old.close();

    final database = LocalDatabase.instance;
    await database.initialize();

    final colin = await database.getEntityRow(table: 'contacts', id: 'colin');
    expect(colin?['friendProfileId'], isNull);
    expect(jsonDecode(colin!['rawJson'] as String), {
      'id': 'colin',
      'profileId': 'jamie',
      'name': 'Colin',
      'friendProfileId': null,
    });
    expect(colin['updatedAt'], 7);
    final cathy = await database.getEntityRow(table: 'contacts', id: 'cathy');
    expect(cathy?['friendProfileId'], 'cathy');
  });
}
