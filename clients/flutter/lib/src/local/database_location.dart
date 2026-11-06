// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Picks the SQLite engine and file location for this platform. The web
// build runs SQLite compiled to WebAssembly, which cannot be imported by
// native builds, so the choice is made at compile time.
export 'database_location_io.dart'
    if (dart.library.js_interop) 'database_location_web.dart';
