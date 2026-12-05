// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

/// A starting device name taken from the browser, because a web page cannot
/// read the device's own name. Null when the browser gives no useful hint.
String? browserDeviceName() {
  final navigator = web.window.navigator;
  final agent = navigator.userAgent;
  if (agent.contains('iPhone')) return 'iPhone';
  // iPads ask for desktop pages, so Safari reports a Mac; only the touch
  // screen tells them apart.
  if (agent.contains('iPad') ||
      (navigator.platform == 'MacIntel' && navigator.maxTouchPoints > 1)) {
    return 'iPad';
  }
  if (agent.contains('Android')) return 'Android';
  return null;
}

/// Whether the browser has a share sheet. Desktop Firefox, for one, has
/// none, so its users get Copy alone, as on Linux.
bool get browserHasShareSheet =>
    (web.window.navigator as JSObject).has('share');

/// Whether MyTV was opened as an installed app (from the Home Screen, or
/// installed on a computer) rather than in a browser tab. Browsers keep an
/// installed app's storage far more readily than a tab's.
bool get runningAsInstalledApp {
  final window = web.window;
  if (window.matchMedia('(display-mode: standalone)').matches) return true;
  // Safari on iOS says so only through this, for a Home Screen app.
  final standalone = (window.navigator as JSObject)['standalone'];
  return standalone.isA<JSBoolean>() && (standalone as JSBoolean).toDart;
}

/// Asks the browser to keep this site's storage, which holds the database,
/// until the user removes it, rather than clearing it when the device runs
/// low on space. Returns whether the browser will keep it.
///
/// Browsers decide by their own rules: Safari grants it to a Home Screen
/// app, Chrome to an installed or much-used site, and Firefox asks the
/// user. Asking again once granted changes nothing, so this checks first.
Future<bool> requestPersistentStorage() async {
  // `navigator.storage` exists only on a secure page.
  if (!(web.window.navigator as JSObject).has('storage')) return false;
  try {
    final storage = web.window.navigator.storage;
    if ((await storage.persisted().toDart).toDart) return true;
    return (await storage.persist().toDart).toDart;
  } catch (_) {
    return false;
  }
}
