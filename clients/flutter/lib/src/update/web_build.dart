// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// Reading the build the server holds, and reloading into it. Only the web
// build has one; native builds answer that there is none.
export 'web_build_io.dart' if (dart.library.js_interop) 'web_build_web.dart';
