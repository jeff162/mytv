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
        expect(service.waitingOutRetryGap, isTrue);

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

    test(
      'a background run that fails is reported once, until a run succeeds',
      () async {
        Object? failure = StateError('server failed');
        final reported = <Object>[];
        final service = OpportunisticSyncService(
          debounceDelay: const Duration(milliseconds: 1),
          onBackgroundFailure: reported.add,
          synchronize: () async {
            if (failure case final error?) throw error;
          },
        );
        Future<void> backgroundRun() async {
          service.requestSync();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }

        await backgroundRun();
        await backgroundRun();
        expect(reported, hasLength(1));

        failure = null;
        await backgroundRun();
        failure = StateError('server failed again');
        await backgroundRun();
        expect(reported, hasLength(2));

        // Being offline is not reported: it is expected, and waited out.
        failure = null;
        await backgroundRun();
        failure = http.ClientException('Connection refused');
        await backgroundRun();
        expect(reported, hasLength(2));
        service.dispose();
      },
    );

    test(
      'a failure handed back is reported once, or whenever the user asked',
      () {
        final reported = <Object>[];
        final service = OpportunisticSyncService(
          onBackgroundFailure: reported.add,
          synchronize: () async {},
        );
        final failure = StateError('server failed');
        service.reportFailure(failure);
        service.reportFailure(failure);
        expect(reported, hasLength(1));
        service.reportFailure(failure, userAsked: true);
        expect(reported, hasLength(2));
        service.reportFailure(failure);
        expect(reported, hasLength(2));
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
      expect(service.waitingOutRetryGap, isTrue);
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
      expect(service.waitingOutRetryGap, isFalse);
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
      expect(service.waitingOutRetryGap, isFalse);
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
      expect(service.waitingOutRetryGap, isFalse);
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
      expect(service.waitingOutRetryGap, isTrue);
      service.dispose();
    });

    test('exclusive work waits for a run under way to end', () async {
      final runCanFinish = Completer<void>();
      final events = <String>[];
      final service = OpportunisticSyncService(
        debounceDelay: const Duration(milliseconds: 5),
        synchronize: () async {
          events.add('sync started');
          await runCanFinish.future;
          events.add('sync ended');
        },
      );

      final run = service.runNow();
      await Future<void>.delayed(Duration.zero);
      final work = service.runExclusive(() async => events.add('work'));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(events, ['sync started']);

      runCanFinish.complete();
      await run;
      await work;
      expect(events, ['sync started', 'sync ended', 'work']);
      service.dispose();
    });

    test('a sync asked for during exclusive work runs after it', () async {
      final workCanFinish = Completer<void>();
      final events = <String>[];
      final service = OpportunisticSyncService(
        debounceDelay: const Duration(milliseconds: 5),
        synchronize: () async => events.add('sync'),
      );

      final work = service.runExclusive(() async {
        events.add('work started');
        await workCanFinish.future;
        events.add('work ended');
      });
      await Future<void>.delayed(Duration.zero);
      service.requestSync();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(events, ['work started']);

      workCanFinish.complete();
      await work;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(events, ['work started', 'work ended', 'sync']);
      service.dispose();
    });

    test('a sync run now during exclusive work waits and then runs', () async {
      final workCanFinish = Completer<void>();
      final events = <String>[];
      final service = OpportunisticSyncService(
        debounceDelay: const Duration(milliseconds: 5),
        synchronize: () async => events.add('sync'),
      );

      final work = service.runExclusive(() async {
        events.add('work started');
        await workCanFinish.future;
        events.add('work ended');
      });
      await Future<void>.delayed(Duration.zero);
      service.requestSync();
      var ranNow = false;
      final now = service.runNow().then((_) => ranNow = true);
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(events, ['work started']);
      expect(ranNow, isFalse);

      workCanFinish.complete();
      await work;
      await now;
      await Future<void>.delayed(const Duration(milliseconds: 20));
      // One sync: the run now covers the request made during the work.
      expect(events, ['work started', 'work ended', 'sync']);
      service.dispose();
    });

    test('a sync run now during a run waits and then runs again', () async {
      final firstCanFinish = Completer<void>();
      var runs = 0;
      final service = OpportunisticSyncService(
        synchronize: () async {
          runs++;
          if (runs == 1) await firstCanFinish.future;
        },
      );

      final first = service.runNow();
      await Future<void>.delayed(Duration.zero);
      final second = service.runNow();
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(runs, 1);

      firstCanFinish.complete();
      await first;
      await second;
      expect(runs, 2);
      service.dispose();
    });

    test('a sync waiting on its timer runs after exclusive work', () async {
      final events = <String>[];
      final service = OpportunisticSyncService(
        debounceDelay: const Duration(milliseconds: 20),
        synchronize: () async => events.add('sync'),
      );

      service.requestSync();
      await service.runExclusive(() async {
        await Future<void>.delayed(const Duration(milliseconds: 40));
        events.add('work');
      });
      await Future<void>.delayed(const Duration(milliseconds: 40));
      expect(events, ['work', 'sync']);
      service.dispose();
    });
  });
}
