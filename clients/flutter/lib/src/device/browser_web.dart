// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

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

/// Ends Clear Device Data in the web build by reloading, so the page starts
/// again from nothing. In a browser tab the service worker and its saved
/// copies of the app's files go first, so nothing of MyTV is left and the
/// reload is a first visit. The installed app keeps them: they hold only the
/// app's own files, and without them it could not open offline until it next
/// reached the server; removing the app removes them.
Future<void> reloadAfterClearingDevice() async {
  if (!runningAsInstalledApp) {
    final window = web.window;
    if ((window.navigator as JSObject).has('serviceWorker')) {
      final registrations = await window.navigator.serviceWorker
          .getRegistrations()
          .toDart;
      for (final registration in registrations.toDart) {
        await registration.unregister().toDart;
      }
    }
    // `caches` exists only on a secure page.
    if ((window as JSObject).has('caches')) {
      final storage = window.caches;
      for (final name in (await storage.keys().toDart).toDart) {
        await storage.delete(name.toDart).toDart;
      }
    }
  }
  web.window.location.reload();
}
