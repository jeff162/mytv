// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

/// When a reload's loading spinner should appear, and how long it stays.
///
/// A spinner that appears and vanishes within a moment reads as a flash,
/// so it waits [showAfter] before appearing, and once shown stays at
/// least [minVisible]. Most reloads finish inside [showAfter] and never
/// show it. Time comes from a monotonic stopwatch because the wall clock
/// can step backwards (docs/agent-profile.md, "Environment").
class ReloadSpinnerTiming {
  ReloadSpinnerTiming({
    this.showAfter = const Duration(milliseconds: 300),
    this.minVisible = const Duration(milliseconds: 500),
    Duration Function()? elapsed,
  }) : _elapsed = elapsed ?? _stopwatchElapsed();

  final Duration showAfter;
  final Duration minVisible;
  final Duration Function() _elapsed;

  Duration _startedAt = Duration.zero;
  Duration? _shownAt;

  static Duration Function() _stopwatchElapsed() {
    final stopwatch = Stopwatch()..start();
    return () => stopwatch.elapsed;
  }

  /// Starts timing a new reload.
  void start() {
    _startedAt = _elapsed();
    _shownAt = null;
  }

  /// Whether the reload has run long enough to show the spinner.
  bool get spinnerDue => _elapsed() - _startedAt >= showAfter;

  /// Records that the spinner is on screen. Later calls keep the first time.
  void markShown() {
    _shownAt ??= _elapsed();
  }

  /// How much longer a spinner already on screen must stay, so it is not
  /// a flash. Zero when it was never shown.
  Duration get remainingVisible {
    final shownAt = _shownAt;
    if (shownAt == null) return Duration.zero;
    final remaining = shownAt + minVisible - _elapsed();
    return remaining.isNegative ? Duration.zero : remaining;
  }
}
