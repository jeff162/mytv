import 'package:flutter_test/flutter_test.dart';
import 'package:mytv_flutter/src/scheduler/scheduled_task.dart';
import 'package:mytv_flutter/src/scheduler/scheduler_service.dart';

import 'support/test_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'a stored task takes a changed interval and keeps its last run',
    () async {
      final database = await initializeTestDatabase();
      final scheduler = SchedulerService(database: database);
      final lastRun = DateTime(2026, 11, 2, 8);
      // A device that stored the TMDB refresh when it ran every 6 hours.
      await scheduler.saveTasks([
        ScheduledTask(
          id: 'tmdb-refresh',
          interval: const Duration(hours: 6),
          lastRunAt: lastRun,
        ),
      ]);

      await scheduler.ensureStandardTasks();

      final tasks = await scheduler.loadTasks();
      final refresh = tasks.singleWhere((t) => t.id == 'tmdb-refresh');
      expect(refresh.interval, const Duration(hours: 24));
      expect(refresh.lastRunAt, lastRun);
      expect(tasks.map((t) => t.id), containsAll(['sync', 'date-rollover']));
    },
  );
}
