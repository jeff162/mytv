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
      // A device that stored the TMDB refresh when it ran every 6 hours.
      await scheduler.saveTasks([
        ScheduledTask(
          id: 'tmdb-refresh:a',
          interval: const Duration(hours: 6),
          lastRunAt: lastRun,
        ),
      ]);

      await scheduler.ensureStandardTasks();
      await scheduler.checkDueAndReturn(profileId: 'a');

      final tasks = await scheduler.loadTasks();
      final refresh = tasks.singleWhere((t) => t.id == 'tmdb-refresh:a');
      expect(refresh.interval, const Duration(hours: 24));
      expect(refresh.lastRunAt, lastRun);
      expect(tasks.map((t) => t.id), containsAll(['sync', 'date-rollover']));
    },
  );

  test('each profile has its own TMDB refresh, due once a day', () async {
    final scheduler = SchedulerService(database: database);
    await scheduler.saveTasks([]);
    // Stored before the refresh was kept per profile.
    await scheduler.ensureTask('tmdb-refresh', const Duration(hours: 24));
    Future<List<String>> due(String? profileId) async => [
      for (final task in await scheduler.checkDueAndReturn(
        profileId: profileId,
      ))
        if (task.kind == SchedulerService.tmdbRefreshKind) task.id,
    ];

    expect(await due(null), isEmpty);
    expect(await due('a'), ['tmdb-refresh:a']);
    await scheduler.markTaskComplete('tmdb-refresh:a');
    expect(await due('a'), isEmpty);
    expect(await due('b'), ['tmdb-refresh:b']);
  });
}
