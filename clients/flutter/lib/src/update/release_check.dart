// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../generated/app_metadata.dart';
import '../server/server_connection_service.dart';

/// Where a new release is downloaded. GitHub sends it on to the newest one.
final myTvLatestReleaseUrl = Uri.parse('$myTvRepoUrl/releases/latest');

const releaseCheckInterval = Duration(days: 7);
const releaseRetryInterval = Duration(days: 1);

// The rules below are ported from src/lib/releaseCheck.ts, and
// test/fixtures/release-check.json holds the two together.

List<int>? _parseVersion(String version) {
  final match = RegExp(r'^v?(\d+)\.(\d+)\.(\d+)$').firstMatch(version);
  if (match == null) return null;
  return [for (var i = 1; i <= 3; i++) int.parse(match.group(i)!)];
}

/// The version in GitHub's answer for the latest release, or null when it
/// names no full release.
String? readLatestRelease(Object? answer) {
  if (answer is! Map) return null;
  final tag = answer['tag_name'];
  if (tag is! String) return null;
  if (answer['draft'] == true || answer['prerelease'] == true) return null;
  return _parseVersion(tag)?.join('.');
}

/// False when either version can't be read, since there is then nothing sure
/// to announce.
bool isNewerVersion(String? candidate, String running) {
  final a = candidate == null ? null : _parseVersion(candidate);
  final b = _parseVersion(running);
  if (a == null || b == null) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return a[i] > b[i];
  }
  return false;
}

/// Whether an automatic check is due: a week after GitHub last answered, and
/// a day after it was last asked. The distance counts in both directions, so
/// a time stored while the clock was wrong can't put checks off for good.
bool isReleaseCheckDue({
  required int? checkedAt,
  required int? attemptedAt,
  required int now,
}) {
  bool passed(int? since, Duration interval) =>
      since == null || (now - since).abs() >= interval.inMilliseconds;
  return passed(checkedAt, releaseCheckInterval) &&
      passed(attemptedAt, releaseRetryInterval);
}

/// The newest release GitHub names. Throws when it can't be asked or names
/// none.
Future<String> fetchLatestRelease({http.Client? client}) async {
  final repository = Uri.parse(myTvRepoUrl).path;
  final url = Uri.https('api.github.com', '/repos$repository/releases/latest');
  // GitHub answers a page from any address, so the web build can ask too.
  const headers = {'Accept': 'application/vnd.github+json'};
  final response =
      await (client?.get(url, headers: headers) ??
              http.get(url, headers: headers))
          .timeout(const Duration(seconds: 10));
  if (response.statusCode != 200) {
    throw http.ClientException('GitHub answered ${response.statusCode}', url);
  }
  final version = readLatestRelease(jsonDecode(response.body));
  if (version == null) {
    throw const FormatException('GitHub named no release');
  }
  return version;
}

/// What the server knows about new releases (`ReleaseStatus` in
/// src/lib/releaseCheck.ts).
@immutable
class ServerReleaseStatus {
  const ServerReleaseStatus({
    required this.enabled,
    this.checkedAt,
    this.latestVersion,
    this.serverVersion = '',
    this.checkFailed = false,
  });

  static ServerReleaseStatus parse(Object? json) {
    if (json is! Map || json['enabled'] is! bool) {
      throw const FormatException('Not a release status');
    }
    final checkedAt = json['checkedAt'];
    final latest = json['latestVersion'];
    final server = json['serverVersion'];
    return ServerReleaseStatus(
      enabled: json['enabled'] as bool,
      checkedAt: checkedAt is int ? checkedAt : null,
      latestVersion: latest is String ? latest : null,
      serverVersion: server is String ? server : '',
      checkFailed: json['checkFailed'] == true,
    );
  }

  final bool enabled;
  final int? checkedAt;
  final String? latestVersion;
  final String serverVersion;
  final bool checkFailed;
}

/// The server's side of the check. Each call throws when the server can't be
/// reached.
class ReleaseCheckServer {
  const ReleaseCheckServer(this._connection);

  final ServerConnectionService _connection;

  /// Whether this device has a server, reachable now or not.
  Future<bool> isKnown() async =>
      (await _connection.expectedInstanceId() ?? '').isNotEmpty;

  Future<ServerReleaseStatus> status() => _send('GET', '/api/release-check');

  Future<ServerReleaseStatus> setEnabled(bool enabled) =>
      _send('PUT', '/api/release-check', body: {'enabled': enabled});

  /// Has the server ask GitHub, so waits longer than the server does.
  Future<ServerReleaseStatus> checkNow() => _send(
    'POST',
    '/api/release-check/now',
    timeout: const Duration(seconds: 15),
  );

  Future<ServerReleaseStatus> _send(
    String method,
    String path, {
    Map<String, Object?>? body,
    Duration timeout = const Duration(seconds: 5),
  }) async {
    final server = await _connection.settledClient();
    final request = http.Request(method, server.uri(path));
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final response = await server.httpClient
        .send(request)
        .then(http.Response.fromStream)
        .timeout(timeout);
    if (response.statusCode != 200) {
      throw http.ClientException(
        'The server answered ${response.statusCode}',
        request.url,
      );
    }
    return ServerReleaseStatus.parse(jsonDecode(response.body));
  }
}

/// Whether there is a newer MyTV release, for the banner and About
/// (docs/architecture.md, "Checking for a new release").
///
/// - The setting belongs to the household: a device with a server shows and
///   changes the server's, and only a device without one has its own.
/// - The server does the looking. A device asks GitHub itself only when
///   the newest answer it has, the server's or its own, is over a week old,
///   as when it has been away from the server.
/// - A release is news only when it is newer than both this app and the
///   server: once the server has it, the web build offers the reload instead
///   (`WebBuildUpdate`).
/// - The banner is dismissed per release. About goes on showing it.
class ReleaseCheck extends ChangeNotifier {
  ReleaseCheck({
    required this.runningVersion,
    required this._server,
    required this._fetchLatest,
    required this._readSetting,
    required this._writeSetting,
    this._now = DateTime.now,
  });

  static const settingKey = 'releaseCheck';

  final String runningVersion;
  final ReleaseCheckServer _server;
  final Future<String> Function() _fetchLatest;
  final Future<String?> Function(String key) _readSetting;
  final Future<void> Function(String key, String value) _writeSetting;
  final DateTime Function() _now;

  bool _enabled = false;
  int? _checkedAt;
  int? _attemptedAt;
  String? _latestVersion;
  String _serverVersion = '';
  String? _dismissedVersion;
  bool _disposed = false;
  Future<void>? _loading;
  Future<void>? _refreshing;

  /// Raised by each change of the setting, so a status read before it is not
  /// taken after it.
  int _changes = 0;

  bool get enabled => _enabled;

  DateTime? get checkedAt => _checkedAt == null
      ? null
      : DateTime.fromMillisecondsSinceEpoch(_checkedAt!);

  /// The newest release, while neither this app nor the server has it.
  String? get available =>
      isNewerVersion(_latestVersion, runningVersion) &&
          (_serverVersion.isEmpty ||
              isNewerVersion(_latestVersion, _serverVersion))
      ? _latestVersion
      : null;

  /// Whether this app is at least the newest release found.
  bool get upToDate =>
      _latestVersion != null && !isNewerVersion(_latestVersion, runningVersion);

  bool get showBanner =>
      _enabled && available != null && available != _dismissedVersion;

  /// Reads the server's status, when there is a server and it answers, then
  /// asks GitHub if a check is still due. Failures are quiet: nobody asked.
  Future<void> refresh() =>
      _refreshing ??= _refresh().whenComplete(() => _refreshing = null);

  Future<void> _refresh() async {
    await _load();
    final changes = _changes;
    try {
      if (await _server.isKnown()) {
        final status = await _server.status();
        if (changes == _changes) await _take(status);
      }
    } catch (error) {
      debugPrint('Reading the server\'s release check failed: $error');
    }
    final due = isReleaseCheckDue(
      checkedAt: _checkedAt,
      attemptedAt: _attemptedAt,
      now: _now().millisecondsSinceEpoch,
    );
    if (_enabled && due) await _askGitHub();
  }

  /// Throws, changing nothing, when this device's server can't be reached.
  Future<void> setEnabled(bool enabled) async {
    await _load();
    _changes++;
    if (await _server.isKnown()) {
      await _take(await _server.setEnabled(enabled));
      _changes++;
    } else {
      _enabled = enabled;
      await _save();
    }
  }

  /// Checks now, whatever the setting, and resolves to whether GitHub
  /// answered. Through the server when it can, so the whole household has the
  /// answer.
  Future<bool> checkNow() async {
    await _load();
    try {
      if (await _server.isKnown()) {
        final changes = _changes;
        final status = await _server.checkNow();
        if (changes == _changes) await _take(status);
        if (!status.checkFailed) return true;
      }
    } catch (error) {
      debugPrint('Checking for a release through the server failed: $error');
    }
    return _askGitHub();
  }

  /// Starts again from nothing, for when the device's data was cleared.
  void forget() {
    _enabled = false;
    _checkedAt = null;
    _attemptedAt = null;
    _latestVersion = null;
    _serverVersion = '';
    _dismissedVersion = null;
    _changes++;
    _notify();
  }

  Future<void> dismiss() async {
    if (available == null) return;
    _dismissedVersion = available;
    await _save();
  }

  Future<bool> _askGitHub() async {
    _attemptedAt = _now().millisecondsSinceEpoch;
    try {
      _latestVersion = await _fetchLatest();
      _checkedAt = _now().millisecondsSinceEpoch;
      return true;
    } catch (error) {
      debugPrint('Checking for a new release failed: $error');
      return false;
    } finally {
      await _save();
    }
  }

  /// The newer of the two answers from GitHub is kept, since this device may
  /// have asked after the server did.
  Future<void> _take(ServerReleaseStatus status) async {
    _enabled = status.enabled;
    _serverVersion = status.serverVersion;
    final checkedAt = status.checkedAt;
    if (checkedAt != null && checkedAt > (_checkedAt ?? 0)) {
      _checkedAt = checkedAt;
      _latestVersion = status.latestVersion;
    }
    await _save();
  }

  Future<void> _load() => _loading ??= () async {
    try {
      final json = jsonDecode(await _readSetting(settingKey) ?? '{}');
      if (json is! Map) return;
      _enabled = json['enabled'] == true;
      _checkedAt = json['checkedAt'] as int?;
      _attemptedAt = json['attemptedAt'] as int?;
      _latestVersion = json['latestVersion'] as String?;
      _serverVersion = json['serverVersion'] as String? ?? '';
      _dismissedVersion = json['dismissedVersion'] as String?;
      _notify();
    } catch (error) {
      // Only what the next check finds again, and the setting, which stays
      // off until the server or the user says otherwise.
      debugPrint('Reading the saved release check failed: $error');
    }
  }();

  Future<void> _save() async {
    _notify();
    await _writeSetting(
      settingKey,
      jsonEncode({
        'enabled': _enabled,
        'checkedAt': _checkedAt,
        'attemptedAt': _attemptedAt,
        'latestVersion': _latestVersion,
        'serverVersion': _serverVersion,
        'dismissedVersion': _dismissedVersion,
      }),
    );
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
