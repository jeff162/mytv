// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import 'package:flutter/foundation.dart';

/// The id `npm run build:flutter-web` gives each web build (see
/// scripts/flutter-stamped.js). Empty for native builds and for a plain
/// `flutter run`, which then never look for an update.
const myTvWebBuildId = String.fromEnvironment('MYTV_WEB_BUILD_ID');

/// The build the server holds, as its build.json describes it.
@immutable
class ServedBuild {
  const ServedBuild({required this.id, required this.stamp});

  /// Null unless [source] is build.json's shape with an id.
  static ServedBuild? parse(String source) {
    try {
      final json = jsonDecode(source);
      if (json is! Map) return null;
      final id = json['id'];
      if (id is! String || id.isEmpty) return null;
      final stamp = json['build'];
      return ServedBuild(id: id, stamp: stamp is String ? stamp : '');
    } on FormatException {
      return null;
    }
  }

  final String id;

  /// `git describe` of the commit it came from; empty when unknown.
  final String stamp;
}

/// Whether the server holds a different web build from the one running,
/// so the app can offer to reload into it.
///
/// - The service worker normally delivers a new build by the next launch.
///   This is the fallback for when it does not, so it only offers: a
///   reload would lose whatever is on screen (a half-filled dialog), and a
///   bad deploy would make an automatic one repeat on every launch.
/// - Any difference counts, not only a newer build, because the build on
///   the server is the one meant to be running.
/// - The banner can be dismissed until a different build appears or the
///   app starts again. About keeps showing the update either way.
/// - A failed check keeps what the last one found: being offline says
///   nothing about which build the server holds.
class WebBuildUpdate extends ChangeNotifier {
  WebBuildUpdate({
    required this.runningId,
    required this._fetchServed,
    required this._reload,
  });

  final String runningId;
  final Future<ServedBuild?> Function() _fetchServed;
  final Future<void> Function() _reload;

  ServedBuild? _available;
  String? _dismissedId;
  bool _checking = false;
  bool _reloading = false;

  /// The server's build, while it differs from the running one.
  ServedBuild? get available => _available;

  bool get showBanner => _available != null && _available!.id != _dismissedId;

  bool get reloading => _reloading;

  /// Whether this is a web build, which can reload into the server's build.
  bool get canReload => runningId.isNotEmpty;

  Future<void> check() async {
    if (runningId.isEmpty || _checking) return;
    _checking = true;
    try {
      final served = await _fetchServed();
      if (served == null) return;
      final next = served.id == runningId ? null : served;
      if (next?.id == _available?.id) return;
      _available = next;
      notifyListeners();
    } finally {
      _checking = false;
    }
  }

  void dismiss() {
    if (_available == null) return;
    _dismissedId = _available!.id;
    notifyListeners();
  }

  /// Rethrows a failed download, after which the running build carries on.
  ///
  /// [evenIfCurrent] reloads when no other build was found: About's Reload
  /// app, for an app that will not start afresh on its own (an iPhone keeps
  /// a Home Screen app's page alive), or whose check cannot tell.
  Future<void> reload({bool evenIfCurrent = false}) async {
    if (_reloading || !canReload) return;
    if (_available == null && !evenIfCurrent) return;
    _reloading = true;
    notifyListeners();
    try {
      await _reload();
    } catch (_) {
      _reloading = false;
      notifyListeners();
      rethrow;
    }
  }
}

/// What Reload to update does with a file the app had saved, by the status
/// the server answered when it was fetched again.
enum RefetchOutcome {
  /// The new copy, kept.
  keep,

  /// Not part of the new build, so the saved copy is deleted.
  drop,

  /// The update stops, and the old build stays as it was.
  fail,
}

/// A 404 for a saved file means the new build no longer has it: builds drop
/// and rename files (Flutter's own fallback font went when the app brought
/// its own), and failing over one left every install unable to update. The
/// page's own files ([isShellFile]) are another matter: a 404 for one of
/// those means the server has no build to reload into.
RefetchOutcome refetchOutcome(int status, {required bool isShellFile}) {
  if (status >= 200 && status < 300) return RefetchOutcome.keep;
  if (status == 404 && !isShellFile) return RefetchOutcome.drop;
  return RefetchOutcome.fail;
}

/// Why downloading the server's files failed, for the user.
class WebBuildDownloadError implements Exception {
  /// The server could not be reached for [url].
  const WebBuildDownloadError.unreachable(this.url) : status = null;

  /// The server answered [status] for [url].
  const WebBuildDownloadError.status(this.url, int this.status);

  final String url;
  final int? status;

  @override
  String toString() => status == null
      ? 'Could not reach the server for $url'
      : 'The server answered $status for $url';
}

/// What to tell the user when a reload failed, with [serverHost] being the
/// address the app came from.
///
/// A browser reports a certificate it does not trust exactly as it reports
/// a server that is down, so an unreachable server mentions both: an
/// installed app opens from its saved files either way, and a new
/// certificate otherwise leaves no clue (docs/backlog/https-setup.md, "When
/// Caddy's certificate changes").
String describeReloadFailure(Object error, String serverHost) {
  if (error is WebBuildDownloadError) {
    final status = error.status;
    if (status == null) {
      return "Couldn't reach the server at $serverHost. If it's running, "
          "this device may not trust the server's certificate.";
    }
    final file = Uri.tryParse(error.url)?.pathSegments.lastOrNull;
    final name = file == null || file.isEmpty ? 'the app' : file;
    return 'The server answered with an error ($status) for $name.';
  }
  return "Couldn't download the app: $error";
}
