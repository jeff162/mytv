// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../scheduler/task_error_policy.dart';

/// Runs sync when something asks for it: a local change, a tab switch,
/// the app coming back, the scheduled task. Requests close together are
/// debounced into one run.
///
/// After a run fails because the server cannot be reached, requests wait
/// out a fixed gap ([offlineRetryGap]): requests during it make one attempt
/// when it ends, so the app reconnects within the gap of the server coming
/// back as long as it is in use. A fixed gap rather than a growing one,
/// because every attempt comes from something the user did, so nothing
/// retries on its own and grows the traffic; a growing gap would instead
/// ignore the user for many minutes after the server is back. With no
/// requests, nothing is tried.
class OpportunisticSyncService {
  OpportunisticSyncService({
    required this._synchronize,
    this._debounceDelay = const Duration(seconds: 2),
    this.offlineRetryGap = const Duration(seconds: 30),
  });

  final Future<void> Function() _synchronize;
  final Duration _debounceDelay;

  /// The least time between attempts while the server cannot be reached.
  final Duration offlineRetryGap;

  Timer? _timer;
  bool _isRunning = false;
  bool _requestPendingAfterCurrentRun = false;
  DateTime? _nextAllowedAttemptAt;

  bool get isRunning => _isRunning;

  /// When the next requested attempt may run after an offline failure;
  /// null when the last run reached the server.
  DateTime? get nextAllowedAttemptAt => _nextAllowedAttemptAt;

  void requestSync({Duration? initialDebounceDelay}) {
    if (_isRunning) {
      // A local mutation can happen while its predecessor is syncing. Keep a
      // follow-up request so that operation is not stranded until another app
      // lifecycle event happens to trigger sync.
      _requestPendingAfterCurrentRun = true;
      return;
    }

    final nextAllowed = _nextAllowedAttemptAt;
    if (nextAllowed != null && DateTime.now().isBefore(nextAllowed)) {
      // During the gap, any number of requests make one attempt when it
      // ends. If that fails too, a new gap starts with nothing pending.
      _timer ??= Timer(nextAllowed.difference(DateTime.now()), () {
        unawaited(_runFromTimer());
      });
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
    _timer = null;
    // A timer can fire a moment before the gap ends (the clock can step
    // back); wait for the end rather than lose the attempt.
    if (!_canAttemptNow()) {
      requestSync();
      return;
    }
    try {
      await runNow();
    } on Object catch (error, stackTrace) {
      debugPrint('Background sync failed: $error\n$stackTrace');
    }
  }

  Future<void> runNow({
    bool bypassRetryGap = false,
    bool suppressOfflineErrors = true,
  }) async {
    if (_isRunning) return;
    if (!bypassRetryGap && !_canAttemptNow()) return;

    _timer?.cancel();
    _timer = null;
    _isRunning = true;
    try {
      await _synchronize();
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
      // After a failed run this waits for the gap to end.
      if (shouldScheduleFollowUp) requestSync();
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
    _nextAllowedAttemptAt = DateTime.now().add(offlineRetryGap);
  }
}
