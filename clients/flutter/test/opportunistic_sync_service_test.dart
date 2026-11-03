import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:mytv_flutter/src/sync/opportunistic_sync_service.dart';

void main() {
  group('OpportunisticSyncService', () {
    test('debounces multiple sync requests into one run', () async {
      var runs = 0;
      final service = OpportunisticSyncService(
        debounceDelay: const Duration(milliseconds: 5),
        synchronize: () async {
          runs++;
        },
      );

      service.requestSync();
      service.requestSync();
      service.requestSync();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      expect(runs, 1);
      service.dispose();
    });

    test('uses fast delay only for the first pending request', () async {
      var runs = 0;
      final service = OpportunisticSyncService(
        debounceDelay: const Duration(milliseconds: 30),
        synchronize: () async {
          runs++;
        },
      );

      service.requestSync(
        initialDebounceDelay: const Duration(milliseconds: 5),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(runs, 1);

      service.requestSync(
        initialDebounceDelay: const Duration(milliseconds: 5),
      );
      await Future<void>.delayed(const Duration(milliseconds: 2));
      service.requestSync(
        initialDebounceDelay: const Duration(milliseconds: 5),
      );
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(runs, 1);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(runs, 2);
      service.dispose();
    });

    test(
      'schedules a follow-up when a local change arrives during sync',
      () async {
        final firstRunCanFinish = Completer<void>();
        final secondRunStarted = Completer<void>();
        var runs = 0;
        final service = OpportunisticSyncService(
          debounceDelay: const Duration(milliseconds: 30),
          synchronize: () async {
            runs++;
            if (runs == 1) {
              await firstRunCanFinish.future;
              return;
            }
            secondRunStarted.complete();
          },
        );

        service.requestSync(
          initialDebounceDelay: const Duration(milliseconds: 1),
        );
        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(runs, 1);
        expect(service.isRunning, isTrue);

        service.requestSync(
          initialDebounceDelay: const Duration(milliseconds: 1),
        );
        firstRunCanFinish.complete();

        await Future<void>.delayed(const Duration(milliseconds: 10));
        expect(runs, 1);
        await secondRunStarted.future.timeout(const Duration(seconds: 1));
        expect(runs, 2);
        service.dispose();
      },
    );

    test(
      'retains a local change during a manual sync that clears the retry gap',
      () async {
        final manualRunCanFinish = Completer<void>();
        final followUpRunStarted = Completer<void>();
        var runs = 0;
        final service = OpportunisticSyncService(
          debounceDelay: const Duration(milliseconds: 10),
          offlineRetryGap: const Duration(minutes: 5),
          synchronize: () async {
            runs++;
            if (runs == 1) {
              throw http.ClientException('Connection refused');
            }
            if (runs == 2) {
              await manualRunCanFinish.future;
              return;
            }
            followUpRunStarted.complete();
          },
        );

        await service.runNow();
        expect(service.nextAllowedAttemptAt, isNotNull);

        final manualSync = service.runNow(bypassRetryGap: true);
        await Future<void>.delayed(const Duration(milliseconds: 1));
        expect(service.isRunning, isTrue);
        service.requestSync();
        manualRunCanFinish.complete();
        await manualSync;

        await followUpRunStarted.future.timeout(const Duration(seconds: 1));
        expect(runs, 3);
        service.dispose();
      },
    );

    test('offline failures hold requests for the retry gap', () async {
      var runs = 0;
      final service = OpportunisticSyncService(
        debounceDelay: const Duration(milliseconds: 1),
        offlineRetryGap: const Duration(minutes: 5),
        synchronize: () async {
          runs++;
          throw http.ClientException('Connection refused');
        },
      );

      await service.runNow();
      service.requestSync();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(runs, 1);
      expect(service.nextAllowedAttemptAt, isNotNull);
      service.dispose();
    });

    test('manual sync bypasses the retry gap', () async {
      var shouldFail = true;
      var runs = 0;
      final service = OpportunisticSyncService(
        offlineRetryGap: const Duration(minutes: 5),
        synchronize: () async {
          runs++;
          if (shouldFail) {
            throw http.ClientException('Connection refused');
          }
        },
      );

      await service.runNow();
      shouldFail = false;
      await service.runNow(bypassRetryGap: true);

      expect(runs, 2);
      expect(service.nextAllowedAttemptAt, isNull);
      service.dispose();
    });

    // The gap does not grow with repeated failures, so the first request
    // after it reconnects however long the server was down.
    test('the retry gap stays the same after repeated failures', () async {
      var runs = 0;
      var serverUp = false;
      final service = OpportunisticSyncService(
        debounceDelay: const Duration(milliseconds: 1),
        offlineRetryGap: const Duration(milliseconds: 50),
        synchronize: () async {
          runs++;
          if (!serverUp) throw http.ClientException('Connection refused');
        },
      );

      for (var failures = 0; failures < 4; failures++) {
        await service.runNow();
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
      expect(runs, 4);

      serverUp = true;
      service.requestSync();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(runs, 5);
      expect(service.nextAllowedAttemptAt, isNull);
      service.dispose();
    });

    // Something done during the gap is not lost: one attempt runs when the
    // gap ends, however many requests came in. If it fails as well, nothing
    // more is pending until the next request.
    test('requests during the gap make one attempt when it ends', () async {
      var runs = 0;
      var serverUp = false;
      final service = OpportunisticSyncService(
        debounceDelay: const Duration(milliseconds: 1),
        offlineRetryGap: const Duration(milliseconds: 80),
        synchronize: () async {
          runs++;
          if (!serverUp) throw http.ClientException('Connection refused');
        },
      );

      await service.runNow();
      service.requestSync();
      service.requestSync();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(runs, 1);

      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(runs, 2);
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(runs, 2);

      serverUp = true;
      service.requestSync();
      await Future<void>.delayed(const Duration(milliseconds: 120));
      expect(runs, 3);
      expect(service.nextAllowedAttemptAt, isNull);
      service.dispose();
    });

    test('a request during a failing attempt runs after the gap', () async {
      final attemptCanFail = Completer<void>();
      var runs = 0;
      final service = OpportunisticSyncService(
        debounceDelay: const Duration(milliseconds: 1),
        offlineRetryGap: const Duration(milliseconds: 60),
        synchronize: () async {
          runs++;
          if (runs == 1) {
            await attemptCanFail.future;
            throw http.ClientException('Connection refused');
          }
        },
      );

      final first = service.runNow();
      service.requestSync();
      attemptCanFail.complete();
      await first;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(runs, 1);
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(runs, 2);
      service.dispose();
    });

    test('manual sync can surface offline failures', () async {
      final service = OpportunisticSyncService(
        synchronize: () async {
          throw http.ClientException('Connection refused');
        },
      );

      await expectLater(
        service.runNow(bypassRetryGap: true, suppressOfflineErrors: false),
        throwsA(isA<http.ClientException>()),
      );
      expect(service.nextAllowedAttemptAt, isNotNull);
      service.dispose();
    });
  });
}
