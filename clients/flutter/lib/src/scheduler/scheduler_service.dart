// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';

import '../local/local_database.dart';
import 'scheduled_task.dart';

/// Manages a queue of scheduled tasks that execute on intervals.
/// Tasks are persisted to app_settings; check isDue() and update lastRunAt
/// when the app gains focus.
class SchedulerService {
  SchedulerService({required this.database});

  final LocalDatabase database;
  static const String _queueKey = 'scheduler.taskQueue';

  /// Load all tasks from storage
  Future<List<ScheduledTask>> loadTasks() async {
    final stored = await database.getSetting(_queueKey);
    if (stored == null || stored.isEmpty) {
      return [];
    }

    try {
      final list = jsonDecode(stored) as List<dynamic>;
      return list
          .map((item) => ScheduledTask.fromJson(item as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Save all tasks to storage
  Future<void> saveTasks(List<ScheduledTask> tasks) async {
    final json = jsonEncode(tasks.map((t) => t.toJson()).toList());
    await database.setSetting(key: _queueKey, value: json);
  }

  /// Get or create a task by id. A stored task takes the given interval, so
  /// a changed interval reaches devices that already have the task; when it
  /// last ran is kept.
  Future<ScheduledTask> ensureTask(String id, Duration interval) async {
    final tasks = await loadTasks();
    final index = tasks.indexWhere((t) => t.id == id);

    if (index >= 0) {
      final existing = tasks[index];
      if (existing.interval == interval) return existing;
      final updated = ScheduledTask(
        id: id,
        interval: interval,
        lastRunAt: existing.lastRunAt,
      );
      tasks[index] = updated;
      await saveTasks(tasks);
      return updated;
    }

    final newTask = ScheduledTask(id: id, interval: interval);
    await saveTasks([...tasks, newTask]);
    return newTask;
  }

  /// Get tasks that are due to run
  Future<List<ScheduledTask>> getDueTasks() async {
    final tasks = await loadTasks();
    return tasks.where((t) => t.isDue()).toList();
  }

  /// Update a task's lastRunAt timestamp
  Future<void> markTaskComplete(String taskId) async {
    final tasks = await loadTasks();
    final index = tasks.indexWhere((t) => t.id == taskId);

    if (index >= 0) {
      tasks[index] = tasks[index].copyWith(lastRunAt: DateTime.now());
      await saveTasks(tasks);
    }
  }

  /// Defer a task's next run by a retry delay.
  ///
  /// `ScheduledTask.isDue()` uses `now - lastRunAt >= interval`, so to schedule
  /// the next run for `retryDelay` from now we set:
  /// `lastRunAt = now - interval + retryDelay`.
  Future<void> deferTask(String taskId, {required Duration retryDelay}) async {
    final tasks = await loadTasks();
    final index = tasks.indexWhere((t) => t.id == taskId);
    if (index < 0) {
      return;
    }

    final task = tasks[index];
    final boundedDelay = retryDelay < Duration.zero
        ? Duration.zero
        : (retryDelay > task.interval ? task.interval : retryDelay);
    final nextLastRunAt = DateTime.now()
        .subtract(task.interval)
        .add(boundedDelay);
    tasks[index] = task.copyWith(lastRunAt: nextLastRunAt);
    await saveTasks(tasks);
  }

  static const tmdbRefreshKind = 'tmdb-refresh';

  /// The TMDB refresh covers only the active profile, so each has its own
  /// record: one profile's refresh does not stand in for another's.
  static String tmdbRefreshTaskId(String profileId) =>
      '$tmdbRefreshKind:$profileId';

  /// Returns the tasks that need running now with [profileId] active. Does
  /// not execute them; the caller is responsible for that.
  Future<List<ScheduledTask>> checkDueAndReturn({String? profileId}) async {
    String? refreshId;
    if (profileId != null && profileId.isNotEmpty) {
      refreshId = tmdbRefreshTaskId(profileId);
      // TMDB details (air dates, seasons, ratings) change slowly, so once a
      // day is enough.
      await ensureTask(refreshId, const Duration(hours: 24));
    }
    final due = await getDueTasks();
    return due
        .where((t) => t.kind != tmdbRefreshKind || t.id == refreshId)
        .toList();
  }

  /// Ensure standard tasks exist with configured intervals
  Future<void> ensureStandardTasks() async {
    await ensureTask('sync', Duration(minutes: 30));
    await ensureTask('date-rollover', Duration(hours: 24));
  }
}

// Extension method to use firstWhereOrNull on List
extension FirstWhereOrNull<T> on List<T> {
  T? firstWhereOrNull(bool Function(T) test) {
    for (final item in this) {
      if (test(item)) return item;
    }
    return null;
  }
}
