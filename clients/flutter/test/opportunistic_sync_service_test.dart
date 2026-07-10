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

    test('offline failures back off later automatic attempts', () async {
      var runs = 0;
      final service = OpportunisticSyncService(
        debounceDelay: const Duration(milliseconds: 1),
        retryDelays: const [Duration(minutes: 5)],
        synchronize: () async {
          runs++;
          throw http.ClientException('Connection refused');
        },
      );

      await service.runNow();
      service.requestSync();
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(runs, 1);
      expect(service.failureCount, 1);
      expect(service.nextAllowedAttemptAt, isNotNull);
      service.dispose();
    });

    test('manual sync bypasses automatic backoff', () async {
      var shouldFail = true;
      var runs = 0;
      final service = OpportunisticSyncService(
        retryDelays: const [Duration(minutes: 5)],
        synchronize: () async {
          runs++;
          if (shouldFail) {
            throw http.ClientException('Connection refused');
          }
        },
      );

      await service.runNow();
      shouldFail = false;
      await service.runNow(bypassBackoff: true);

      expect(runs, 2);
      expect(service.failureCount, 0);
      expect(service.nextAllowedAttemptAt, isNull);
      service.dispose();
    });

    test('manual sync can surface offline failures', () async {
      final service = OpportunisticSyncService(
        synchronize: () async {
          throw http.ClientException('Connection refused');
        },
      );

      await expectLater(
        service.runNow(bypassBackoff: true, suppressOfflineErrors: false),
        throwsA(isA<http.ClientException>()),
      );
      expect(service.failureCount, 1);
      expect(service.nextAllowedAttemptAt, isNotNull);
      service.dispose();
    });
  });
}
