// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi_web/sqflite_ffi_web.dart';

/// Sets up SQLite for the browser and returns the name to open [fileName]
/// under. The database is kept in the browser's storage for this site, so
/// it has a name rather than a path. The engine's files (`sqlite3.wasm`,
/// `sqflite_sw.js`) are fetched into `web/` by `npm run build:flutter-web`.
Future<String> prepareDatabasePath(String fileName) async {
  databaseFactory = databaseFactoryFfiWeb;
  return fileName;
}
