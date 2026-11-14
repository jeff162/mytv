// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

// What the web build can learn from the browser it runs in. Native builds
// get answers that say "not a browser", so callers need no kIsWeb check.
export 'browser_io.dart' if (dart.library.js_interop) 'browser_web.dart';
