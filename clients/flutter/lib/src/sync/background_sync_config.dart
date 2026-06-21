enum SyncIntervalDuration {
  minutes5(5),
  minutes15(15),
  minutes30(30),
  hours1(60),
  hours4(240),
  hours24(1440);

  const SyncIntervalDuration(this.minutes);
  final int minutes;
}

class BackgroundSyncConfig {
  const BackgroundSyncConfig({
    this.isEnabled = true,
    this.interval = SyncIntervalDuration.minutes15,
    this.requireCharging = false,
    this.requireNetwork = true,
  });

  final bool isEnabled;
  final SyncIntervalDuration interval;
  final bool requireCharging;
  final bool requireNetwork;

  BackgroundSyncConfig copyWith({
    bool? isEnabled,
    SyncIntervalDuration? interval,
    bool? requireCharging,
    bool? requireNetwork,
  }) {
    return BackgroundSyncConfig(
      isEnabled: isEnabled ?? this.isEnabled,
      interval: interval ?? this.interval,
      requireCharging: requireCharging ?? this.requireCharging,
      requireNetwork: requireNetwork ?? this.requireNetwork,
    );
  }

  Map<String, Object?> toJson() => {
        'isEnabled': isEnabled,
        'interval': interval.minutes,
        'requireCharging': requireCharging,
        'requireNetwork': requireNetwork,
      };

  static BackgroundSyncConfig fromJson(Map<String, Object?> json) {
    final intervalMinutes = json['interval'] as int? ?? 15;
    final interval = SyncIntervalDuration.values.firstWhere(
      (e) => e.minutes == intervalMinutes,
      orElse: () => SyncIntervalDuration.minutes15,
    );

    return BackgroundSyncConfig(
      isEnabled: json['isEnabled'] as bool? ?? true,
      interval: interval,
      requireCharging: json['requireCharging'] as bool? ?? false,
      requireNetwork: json['requireNetwork'] as bool? ?? true,
    );
  }
}
