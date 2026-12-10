import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

// A database from before the baseline starts again empty at the current
// schema, and every timestamp column of that schema stores integers.
void main() {
  late Database raw;

  setUpAll(() async {
    sqfliteFfiInit();
    final directory = await Directory.systemTemp.createTemp(
      'mytv_flutter_schema_test_',
    );
    await databaseFactoryFfi.setDatabasesPath(directory.path);
    final path = p.join(directory.path, 'mytv_flutter_local.db');
    final old = await databaseFactoryFfi.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: LocalDatabase.baselineSchemaVersion - 1,
        onCreate: (db, version) async {
          await db.execute(
            'CREATE TABLE shows (id TEXT PRIMARY KEY, title TEXT, updatedAt TEXT)',
          );
          await db.execute(
            "INSERT INTO shows VALUES ('old', 'Old', '2026-01-01 00:00:00')",
          );
          await db.execute('CREATE TABLE leftover (id TEXT)');
        },
      ),
    );
    await old.close();
    await LocalDatabase.instance.initialize();
    raw = await databaseFactoryFfi.openDatabase(path);
  });

  test('a database from before the baseline starts again empty', () async {
    expect(await raw.getVersion(), LocalDatabase.schemaVersion);
    expect(await raw.query('shows'), isEmpty);
    final leftover = await raw.rawQuery(
      "SELECT name FROM sqlite_master WHERE name = 'leftover'",
    );
    expect(leftover, isEmpty);
    final columns = await raw.rawQuery('PRAGMA table_info(shows)');
    expect(columns.map((column) => column['name']), contains('profileId'));
  });

  test('every timestamp column is an integer', () async {
    // Derived from the schema so a timestamp column added later is checked
    // without anyone remembering to list it here.
    final tables = await raw.rawQuery(
      "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'",
    );
    var checked = 0;
    for (final table in tables) {
      final name = table['name'] as String;
      final columns = await raw.rawQuery('PRAGMA table_info($name)');
      for (final column in columns) {
        final columnName = column['name'] as String;
        if (!columnName.endsWith('At')) continue;
        checked++;
        expect(column['type'], 'INTEGER', reason: '$name.$columnName');
      }
    }
    expect(checked, greaterThan(0));
  });
}
