// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../scheduler/task_error_policy.dart';

class OpportunisticSyncService {
  OpportunisticSyncService({
    required this._synchronize,
    this._debounceDelay = const Duration(seconds: 2),
    this._retryDelays = defaultRetryDelays,
  });

  static const defaultRetryDelays = <Duration>[
    Duration(seconds: 30),
    Duration(minutes: 2),
    Duration(minutes: 5),
    Duration(minutes: 15),
    Duration(minutes: 30),
  ];

  final Future<void> Function() _synchronize;
  final Duration _debounceDelay;
  final List<Duration> _retryDelays;

  Timer? _timer;
  bool _isRunning = false;
  bool _requestPendingAfterCurrentRun = false;
  int _failureCount = 0;
  DateTime? _nextAllowedAttemptAt;

  bool get isRunning => _isRunning;
  int get failureCount => _failureCount;
  DateTime? get nextAllowedAttemptAt => _nextAllowedAttemptAt;

  void requestSync({Duration? initialDebounceDelay}) {
    if (_isRunning) {
      // A local mutation can happen while its predecessor is syncing. Keep a
      // follow-up request so that operation is not stranded until another app
      // lifecycle event happens to trigger sync.
      _requestPendingAfterCurrentRun = true;
      return;
    }

    if (!_canAttemptNow()) {
      return;
    }

    final hasPendingRequest = _timer != null;
    final delay = hasPendingRequest
        ? _debounceDelay
        : initialDebounceDelay ?? _debounceDelay;
    _timer?.cancel();
    _timer = Timer(delay, () {
      unawaited(_runFromTimer());
    });
  }

  /// A timer-started run has no caller to hand an error to, so an error
  /// other than being offline (which [runNow] handles) is logged here
  /// rather than left unhandled.
  Future<void> _runFromTimer() async {
    try {
      await runNow();
    } on Object catch (error, stackTrace) {
      debugPrint('Background sync failed: $error\n$stackTrace');
    }
  }

  Future<void> runNow({
    bool bypassBackoff = false,
    bool suppressOfflineErrors = true,
  }) async {
    if (_isRunning) return;
    if (!bypassBackoff && !_canAttemptNow()) return;

    _timer?.cancel();
    _timer = null;
    _isRunning = true;
    try {
      await _synchronize();
      _failureCount = 0;
      _nextAllowedAttemptAt = null;
    } catch (error) {
      if (TaskErrorPolicy.isLikelyOfflineError(error)) {
        _recordFailure();
        if (!suppressOfflineErrors) {
          rethrow;
        }
        return;
      }
      rethrow;
    } finally {
      _isRunning = false;
      final shouldScheduleFollowUp = _requestPendingAfterCurrentRun;
      _requestPendingAfterCurrentRun = false;
      if (shouldScheduleFollowUp && _canAttemptNow()) {
        _schedule(_debounceDelay);
      }
    }
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _requestPendingAfterCurrentRun = false;
  }

  bool _canAttemptNow() {
    final nextAllowed = _nextAllowedAttemptAt;
    return nextAllowed == null || !DateTime.now().isBefore(nextAllowed);
  }

  void _recordFailure() {
    final delay =
        _retryDelays[_failureCount.clamp(0, _retryDelays.length - 1).toInt()];
    _failureCount++;
    _nextAllowedAttemptAt = DateTime.now().add(delay);
  }

  void _schedule(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, () {
      unawaited(_runFromTimer());
    });
  }
}
