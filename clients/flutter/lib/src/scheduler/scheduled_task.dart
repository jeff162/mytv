// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

/// Represents a scheduled task with timing and execution state.
class ScheduledTask {
  ScheduledTask({required this.id, required this.interval, DateTime? lastRunAt})
    : lastRunAt = lastRunAt ?? DateTime.fromMillisecondsSinceEpoch(0);

  /// Unique task identifier: the kind ('sync', 'date-rollover'), or
  /// `kind:profileId` for one kept per profile ('tmdb-refresh').
  final String id;

  String get kind => id.split(':').first;

  /// Interval duration (e.g., Duration(hours: 24))
  final Duration interval;

  /// Last time this task ran; epoch if never run
  DateTime lastRunAt;

  /// Check if this task is due to run now
  bool isDue() {
    final now = DateTime.now();
    final elapsed = now.difference(lastRunAt);
    return elapsed >= interval;
  }

  /// Serialize to JSON for storage
  Map<String, dynamic> toJson() => {
    'id': id,
    'intervalMinutes': interval.inMinutes,
    'lastRunAt': lastRunAt.toIso8601String(),
  };

  /// Deserialize from JSON
  factory ScheduledTask.fromJson(Map<String, dynamic> json) {
    return ScheduledTask(
      id: json['id'] as String,
      interval: Duration(minutes: json['intervalMinutes'] as int? ?? 60),
      lastRunAt: json['lastRunAt'] != null
          ? DateTime.parse(json['lastRunAt'] as String)
          : null,
    );
  }

  /// Create a copy with optional field overrides
  ScheduledTask copyWith({DateTime? lastRunAt}) {
    return ScheduledTask(
      id: id,
      interval: interval,
      lastRunAt: lastRunAt ?? this.lastRunAt,
    );
  }

  @override
  String toString() =>
      'ScheduledTask($id, interval=${interval.inMinutes}m, lastRunAt=$lastRunAt)';
}
