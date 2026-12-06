// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'package:flutter_test/flutter_test.dart';

import 'package:mytv_flutter/src/update/web_build_update.dart';

void main() {
  group('ServedBuild.parse', () {
    test('reads what the build script writes', () {
      final build = ServedBuild.parse(
        '{"id":"2026-11-14T10:00:00.000Z","build":"v0.6.0-3-gabc1234"}\n',
      );
      expect(build?.id, '2026-11-14T10:00:00.000Z');
      expect(build?.stamp, 'v0.6.0-3-gabc1234');
    });

    test('an unstamped build still has an id', () {
      expect(ServedBuild.parse('{"id":"x","build":""}')?.stamp, '');
    });

    test('anything without an id is no build', () {
      for (final source in [
        '',
        'not json',
        '<!doctype html><html></html>',
        '[]',
        '{"build":"v1"}',
        '{"id":""}',
        '{"id":3}',
      ]) {
        expect(ServedBuild.parse(source), isNull, reason: source);
      }
    });
  });

  group('WebBuildUpdate', () {
    late ServedBuild? served;
    late int reloads;
    late Object? reloadError;

    WebBuildUpdate make({String runningId = 'running'}) {
      final update = WebBuildUpdate(
        runningId: runningId,
        fetchServed: () async => served,
        reload: () async {
          reloads++;
          if (reloadError != null) throw reloadError!;
        },
      );
      addTearDown(update.dispose);
      return update;
    }

    setUp(() {
      served = null;
      reloads = 0;
      reloadError = null;
    });

    test('offers a build that differs from the running one', () async {
      final update = make();
      served = const ServedBuild(id: 'newer', stamp: 'v2');
      await update.check();
      expect(update.available?.id, 'newer');
      expect(update.showBanner, isTrue);
    });

    test('offers nothing while the server holds the running build', () async {
      final update = make();
      served = const ServedBuild(id: 'running', stamp: 'v1');
      await update.check();
      expect(update.available, isNull);
      expect(update.showBanner, isFalse);
    });

    test('a build without an id never checks', () async {
      final update = make(runningId: '');
      served = const ServedBuild(id: 'newer', stamp: 'v2');
      await update.check();
      expect(update.available, isNull);
    });

    test('a failed check keeps what the last one found', () async {
      final update = make();
      served = const ServedBuild(id: 'newer', stamp: 'v2');
      await update.check();
      served = null;
      await update.check();
      expect(update.available?.id, 'newer');
    });

    test('the update clears once the server holds the running build', () async {
      final update = make();
      served = const ServedBuild(id: 'newer', stamp: 'v2');
      await update.check();
      served = const ServedBuild(id: 'running', stamp: 'v1');
      await update.check();
      expect(update.available, isNull);
    });

    test(
      'dismissing hides the banner until a different build appears',
      () async {
        final update = make();
        served = const ServedBuild(id: 'newer', stamp: 'v2');
        await update.check();
        update.dismiss();
        expect(update.showBanner, isFalse);
        // About still offers it.
        expect(update.available?.id, 'newer');

        await update.check();
        expect(update.showBanner, isFalse);

        served = const ServedBuild(id: 'newest', stamp: 'v3');
        await update.check();
        expect(update.showBanner, isTrue);
      },
    );

    test('a failed reload leaves the update on offer to try again', () async {
      final update = make();
      served = const ServedBuild(id: 'newer', stamp: 'v2');
      await update.check();
      reloadError = StateError('offline');

      await expectLater(update.reload(), throwsStateError);
      expect(update.reloading, isFalse);
      expect(update.available?.id, 'newer');
    });

    test('a second tap while reloading does not reload twice', () async {
      final update = make();
      served = const ServedBuild(id: 'newer', stamp: 'v2');
      await update.check();
      final first = update.reload();
      expect(update.reloading, isTrue);
      await update.reload();
      await first;
      expect(reloads, 1);
    });
  });

  test(
    'a saved file the new build no longer has is dropped, not a failure',
    () {
      expect(refetchOutcome(200, isShellFile: false), RefetchOutcome.keep);
      expect(refetchOutcome(404, isShellFile: false), RefetchOutcome.drop);
      // Without its own page files there is no build to reload into.
      expect(refetchOutcome(404, isShellFile: true), RefetchOutcome.fail);
      expect(refetchOutcome(500, isShellFile: false), RefetchOutcome.fail);
      expect(refetchOutcome(502, isShellFile: true), RefetchOutcome.fail);
    },
  );
}
