// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

/// Opens [LocalDatabase.instance] in a temporary directory owned by the
/// calling test file. Call it from `setUpAll`.
///
/// `flutter test` runs test files in parallel, and each file gets its own
/// copy of the `LocalDatabase` singleton. Left at the default path, every
/// copy opened the same `.dart_tool` file, so files failed with "database is
/// locked", and one file's `resetAllData()` could wipe rows another file was
/// mid-test on. Every test file that touches `LocalDatabase` should open it
/// through this helper rather than calling `initialize()` directly.
Future<LocalDatabase> initializeTestDatabase() async {
  sqfliteFfiInit();
  final directory = await Directory.systemTemp.createTemp('mytv_flutter_test_');
  // LocalDatabase installs databaseFactoryFfi and reads its databases path,
  // and that factory is a shared instance, so the path set here is used.
  await databaseFactoryFfi.setDatabasesPath(directory.path);
  addTearDown(() async {
    // The database stays open until the test process exits, and Windows
    // refuses to delete an open file. A leftover temp directory is harmless.
    try {
      await directory.delete(recursive: true);
    } on FileSystemException {
      // Ignore.
    }
  });

  final database = LocalDatabase.instance;
  await database.initialize();
  return database;
}
