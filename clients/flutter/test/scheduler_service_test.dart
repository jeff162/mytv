import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/local/local_database.dart';
import 'package:mytv_flutter/src/scheduler/scheduled_task.dart';
import 'package:mytv_flutter/src/scheduler/scheduler_service.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late LocalDatabase database;
  setUpAll(() async => database = await initializeTestDatabase());

  test(
    'a stored task takes a changed interval and keeps its last run',
    () async {
      final scheduler = SchedulerService(database: database);
      final lastRun = DateTime(2026, 11, 2, 8);
      await scheduler.saveTasks([
        ScheduledTask(
          id: 'sync',
          interval: const Duration(hours: 6),
          lastRunAt: lastRun,
        ),
      ]);

      await scheduler.ensureStandardTasks();

      final tasks = await scheduler.loadTasks();
      final sync = tasks.singleWhere((t) => t.id == 'sync');
      expect(sync.interval, const Duration(minutes: 30));
      expect(sync.lastRunAt, lastRun);
      expect(tasks.map((t) => t.id), containsAll(['sync', 'date-rollover']));
    },
  );
}
