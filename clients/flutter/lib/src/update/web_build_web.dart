// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:web/web.dart' as web;

import 'web_build_update.dart';

/// The files the page loads first. Without a service worker (an HTTP page)
/// there is no cache to list, so these are the ones refetched.
const _shellFiles = [
  './',
  'index.html',
  'flutter_bootstrap.js',
  'main.dart.js',
  'manifest.json',
];

/// The build the server holds, read from the build.json written beside it.
/// Null when the server cannot be reached or has no build.json.
Future<ServedBuild?> fetchServedBuild() async {
  try {
    // 'no-store' so neither the browser cache nor a proxy can answer with
    // an old copy; the service worker leaves this file alone (web/sw.js).
    final response = await web.window
        .fetch('build.json'.toJS, web.RequestInit(cache: 'no-store'))
        .toDart;
    if (!response.ok) return null;
    return ServedBuild.parse((await response.text().toDart).toDart);
  } catch (_) {
    return null;
  }
}

/// Downloads the server's files again and reloads the page.
///
/// A plain reload is not enough: the browser cache can keep handing out the
/// old main.dart.js when the server does not send `Cache-Control: no-cache`,
/// and the service worker fetches through that cache. Each file the app
/// loaded is refetched with cache 'reload', which skips the browser cache
/// and replaces both its copy and the service worker's (web/sw.js). The
/// database is kept elsewhere and is not touched.
///
/// Throws when a file cannot be downloaded, before the page reloads, so the
/// old build stays whole and still opens offline. A file the new build no
/// longer has is forgotten instead ([refetchOutcome]).
Future<void> reloadToServedBuild() async {
  final base = Uri.parse(web.document.baseURI);
  final urls = {for (final file in _shellFiles) base.resolve(file).toString()};
  // `caches` exists only on a secure page.
  final caches = <web.Cache>[];
  if ((web.window as JSObject).has('caches')) {
    final storage = web.window.caches;
    for (final name in (await storage.keys().toDart).toDart) {
      final cache = await storage.open(name.toDart).toDart;
      caches.add(cache);
      for (final request in (await cache.keys().toDart).toDart) {
        if (Uri.parse(request.url).origin == base.origin) {
          urls.add(request.url);
        }
      }
    }
  }
  await Future.wait(
    urls.map((url) async {
      final web.Response response;
      try {
        response = await web.window
            .fetch(url.toJS, web.RequestInit(cache: 'reload'))
            .toDart;
      } catch (_) {
        throw WebBuildDownloadError.unreachable(url);
      }
      final isShellFile = _shellFiles.any(
        (file) => base.resolve(file).toString() == url,
      );
      switch (refetchOutcome(response.status, isShellFile: isShellFile)) {
        case RefetchOutcome.drop:
          for (final cache in caches) {
            await cache.delete(url.toJS).toDart;
          }
        case RefetchOutcome.fail:
          throw WebBuildDownloadError.status(url, response.status);
        case RefetchOutcome.keep:
          // Read to the end, so the browser has the whole file cached
          // before the page reloads.
          await response.arrayBuffer().toDart;
      }
    }),
  );
  web.window.location.reload();
}
