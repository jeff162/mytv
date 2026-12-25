import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/update/release_check.dart';

import 'support/fake_release_server.dart';

// server/tests/releaseCheck.test.ts reads the same fixture.
void main() {
  final fixture =
      jsonDecode(
            File('../../test/fixtures/release-check.json').readAsStringSync(),
          )
          as Map<String, dynamic>;
  List<Map<String, dynamic>> cases(String key) =>
      (fixture[key] as List).cast<Map<String, dynamic>>();

  final now = DateTime.utc(2026, 12);
  int daysAgo(num days) =>
      now.millisecondsSinceEpoch - (days * Duration.millisecondsPerDay).round();

  test('which version is newer', () {
    for (final c in cases('newer')) {
      expect(
        isNewerVersion(c['candidate'] as String?, c['running'] as String),
        c['newer'],
        reason: '$c',
      );
    }
  });

  test("the release in GitHub's answer", () {
    for (final c in cases('releases')) {
      expect(readLatestRelease(c['answer']), c['version'], reason: '$c');
    }
  });

  test('when a check is due', () {
    for (final c in cases('due')) {
      final checked = c['checkedDaysAgo'] as num?;
      final attempted = c['attemptedDaysAgo'] as num?;
      expect(
        isReleaseCheckDue(
          checkedAt: checked == null ? null : daysAgo(checked),
          attemptedAt: attempted == null ? null : daysAgo(attempted),
          now: now.millisecondsSinceEpoch,
        ),
        c['due'],
        reason: '$c',
      );
    }
  });

  group('a device', () {
    late int asked;
    Future<String> github() async {
      asked++;
      return '0.7.0';
    }

    setUp(() => asked = 0);

    test('asks GitHub nothing until the check is on', () async {
      final check = fakeReleaseCheck(
        FakeReleaseServer(known: false),
        fetchLatest: github,
        now: () => now,
      );
      await check.refresh();
      expect(asked, 0);
      expect(check.showBanner, isFalse);

      await check.setEnabled(true);
      await check.refresh();
      expect(asked, 1);
      expect(check.showBanner, isTrue);
    });

    test("takes the server's setting and recent answer", () async {
      final server = FakeReleaseServer(
        enabled: true,
        checkedAt: daysAgo(2),
        latestVersion: '0.7.0',
      );
      final check = fakeReleaseCheck(
        server,
        fetchLatest: github,
        now: () => now,
      );
      await check.refresh();
      expect(check.available, '0.7.0');
      expect(asked, 0);

      server.enabled = false;
      await check.refresh();
      expect(check.showBanner, isFalse);
    });

    test('asks GitHub itself once the server has been away a week', () async {
      final settings = <String, String>{};
      final server = FakeReleaseServer(
        enabled: true,
        checkedAt: daysAgo(6),
        latestVersion: '0.6.0',
      );
      var today = now;
      ReleaseCheck started() => fakeReleaseCheck(
        server,
        settings: settings,
        fetchLatest: github,
        now: () => today,
      );
      await started().refresh();
      server.reachable = false;
      await started().refresh();
      expect(asked, 0);

      today = now.add(const Duration(days: 1));
      final check = started();
      await check.refresh();
      expect(asked, 1);
      expect(check.available, '0.7.0');

      // The server's older answer does not replace the device's own.
      server.reachable = true;
      await check.refresh();
      expect(check.available, '0.7.0');
      expect(asked, 1);
    });

    test('a release the server already has is not announced', () async {
      final check = fakeReleaseCheck(
        FakeReleaseServer(
          enabled: true,
          checkedAt: daysAgo(1),
          latestVersion: '0.7.0',
          serverVersion: '0.7.0',
        ),
        now: () => now,
      );
      await check.refresh();
      expect(check.available, isNull);
      expect(check.upToDate, isFalse);
    });

    test('a dismissed release stays dismissed until the next one', () async {
      final settings = <String, String>{};
      final server = FakeReleaseServer(
        enabled: true,
        checkedAt: daysAgo(2),
        latestVersion: '0.7.0',
      );
      final check = fakeReleaseCheck(
        server,
        settings: settings,
        now: () => now,
      );
      await check.refresh();
      await check.dismiss();
      final restarted = fakeReleaseCheck(
        server,
        settings: settings,
        now: () => now,
      );
      await restarted.refresh();
      expect(restarted.showBanner, isFalse);
      expect(restarted.available, '0.7.0');

      server
        ..checkedAt = daysAgo(1)
        ..latestVersion = '0.8.0';
      await restarted.refresh();
      expect(restarted.showBanner, isTrue);
    });

    test("can't change the setting while its server is away", () async {
      final check = fakeReleaseCheck(FakeReleaseServer(reachable: false));
      await expectLater(check.setEnabled(true), throwsException);
      expect(check.enabled, isFalse);
    });

    test('Check Now asks the server, and GitHub when that fails', () async {
      final server = FakeReleaseServer()
        ..finds = (at: daysAgo(0), version: '0.7.0');
      final check = fakeReleaseCheck(
        server,
        fetchLatest: github,
        now: () => now,
      );
      expect(await check.checkNow(), isTrue);
      expect(check.available, '0.7.0');
      expect(asked, 0);

      server.finds = null;
      expect(await check.checkNow(), isTrue);
      server.reachable = false;
      expect(await check.checkNow(), isTrue);
      expect(asked, 2);
    });
  });
}
