import 'package:mytv_flutter/src/update/release_check.dart';

/// The server's side of the release check, held in memory.
class FakeReleaseServer implements ReleaseCheckServer {
  FakeReleaseServer({
    this.known = true,
    this.reachable = true,
    this.enabled = false,
    this.checkedAt,
    this.latestVersion,
    this.serverVersion = '0.6.0',
  });

  bool known;
  bool reachable;
  bool enabled;
  int? checkedAt;
  String? latestVersion;
  String serverVersion;

  /// What the server's own check finds; null when GitHub doesn't answer it.
  ({int at, String version})? finds;

  @override
  Future<bool> isKnown() async => known;

  @override
  Future<ServerReleaseStatus> status() async => _answer();

  @override
  Future<ServerReleaseStatus> setEnabled(bool enabled) async {
    final answer = _answer;
    if (reachable) this.enabled = enabled;
    return answer();
  }

  @override
  Future<ServerReleaseStatus> checkNow() async {
    if (finds case final found? when reachable) {
      checkedAt = found.at;
      latestVersion = found.version;
    }
    return _answer(checkFailed: finds == null);
  }

  ServerReleaseStatus _answer({bool checkFailed = false}) {
    if (!reachable) throw Exception('unreachable');
    return ServerReleaseStatus(
      enabled: enabled,
      checkedAt: checkedAt,
      latestVersion: latestVersion,
      serverVersion: serverVersion,
      checkFailed: checkFailed,
    );
  }
}

/// A check for an app at 0.6.0, saving into [settings].
ReleaseCheck fakeReleaseCheck(
  ReleaseCheckServer server, {
  Future<String> Function()? fetchLatest,
  Map<String, String>? settings,
  DateTime Function()? now,
}) {
  final saved = settings ?? <String, String>{};
  return ReleaseCheck(
    runningVersion: '0.6.0',
    server: server,
    fetchLatest: fetchLatest ?? () async => throw Exception('no network'),
    readSetting: (key) async => saved[key],
    writeSetting: (key, value) async => saved[key] = value,
    now: now ?? DateTime.now,
  );
}
