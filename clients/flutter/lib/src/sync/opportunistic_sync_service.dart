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
///
/// A run its timer started has no caller to show an error to, so one that
/// fails for another reason than the server being unreachable goes to
/// [onBackgroundFailure]: once, until a run succeeds, since the same failure
/// would otherwise be reported on every request. The changes stay queued
/// either way. A caller of [runNow] with nowhere of its own to show an error
/// hands it to [reportFailure], which keeps to the same rule.
class OpportunisticSyncService {
  OpportunisticSyncService({
    required this._synchronize,
    this._debounceDelay = const Duration(seconds: 2),
    this.offlineRetryGap = const Duration(seconds: 30),
    this.onBackgroundFailure,
  });

  final Future<void> Function() _synchronize;
  final Duration _debounceDelay;
  final void Function(Object error)? onBackgroundFailure;

  /// Whether [onBackgroundFailure] was told of a failure since the last run
  /// that succeeded.
  bool _failureReported = false;

  /// The least time between attempts while the server cannot be reached.
  final Duration offlineRetryGap;

  Timer? _timer;
  bool _isRunning = false;

  /// Completes when the run or [runExclusive] work under way ends; null when
  /// nothing is running.
  Future<void>? _running;
  bool _requestPendingAfterCurrentRun = false;

  /// The gap is measured on a monotonic clock, because the wall clock can
  /// step backwards (under WSL by a second or more) and hold requests back
  /// past the gap's end.
  final Stopwatch _clock = Stopwatch()..start();

  /// [_clock]'s reading when the gap ends; null when the last run reached
  /// the server.
  Duration? _gapEndsAt;

  bool get isRunning => _isRunning;

  /// Whether the last run found the server unreachable, so requests wait
  /// out [offlineRetryGap].
  bool get waitingOutRetryGap => _gapEndsAt != null;

  void requestSync({Duration? initialDebounceDelay}) {
    if (_isRunning) {
      // A local mutation can happen while its predecessor is syncing. Keep a
      // follow-up request so that operation is not stranded until another app
      // lifecycle event happens to trigger sync.
      _requestPendingAfterCurrentRun = true;
      return;
    }

    final remaining = _remainingGap();
    if (remaining > Duration.zero) {
      // During the gap, any number of requests make one attempt when it
      // ends. If that fails too, a new gap starts with nothing pending.
      _timer ??= Timer(remaining, () {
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
  /// other than being offline (which [runNow] handles) is reported here
  /// rather than left unhandled.
  Future<void> _runFromTimer() async {
    _timer = null;
    // A timer can fire a moment before the gap ends; wait for the end
    // rather than lose the attempt.
    if (!_canAttemptNow()) {
      requestSync();
      return;
    }
    try {
      await runNow();
    } on Object catch (error, stackTrace) {
      debugPrint('Background sync failed: $error\n$stackTrace');
      reportFailure(error);
    }
  }

  /// Passes a failed run's [error] to [onBackgroundFailure], unless one was
  /// already since the last run that succeeded. With [userAsked] it always
  /// goes, since the user is waiting to hear how the sync went.
  void reportFailure(Object error, {bool userAsked = false}) {
    if (_failureReported && !userAsked) return;
    _failureReported = true;
    onBackgroundFailure?.call(error);
  }

  /// Runs a sync now. One asked for while a run or [runExclusive] work is
  /// under way waits for it to end and then runs, rather than being
  /// dropped: the run under way may have started before the change this one
  /// is for, and the caller may be waiting on its outcome.
  Future<void> runNow({
    bool bypassRetryGap = false,
    bool suppressOfflineErrors = true,
  }) async {
    for (var running = _running; running != null; running = _running) {
      await running;
    }
    if (!bypassRetryGap && !_canAttemptNow()) return;

    _timer?.cancel();
    _timer = null;
    _isRunning = true;
    final done = Completer<void>();
    _running = done.future;
    try {
      await _synchronize();
      _gapEndsAt = null;
      _failureReported = false;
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
      _finishRun(done);
    }
  }

  /// Runs [work] with no sync under way: it waits for a run in progress to
  /// end, and holds back runs until [work] is done, when a request made
  /// meanwhile, or one that was waiting on its timer, runs. For work that
  /// would be undone by a sync landing in the middle, such as removing a
  /// profile, whose rows a sync of it would write back.
  Future<T> runExclusive<T>(Future<T> Function() work) async {
    for (var running = _running; running != null; running = _running) {
      await running;
    }
    if (_timer != null) {
      _timer!.cancel();
      _timer = null;
      _requestPendingAfterCurrentRun = true;
    }
    _isRunning = true;
    final done = Completer<void>();
    _running = done.future;
    try {
      return await work();
    } finally {
      _finishRun(done);
    }
  }

  void _finishRun(Completer<void> done) {
    _isRunning = false;
    _running = null;
    done.complete();
    final shouldScheduleFollowUp = _requestPendingAfterCurrentRun;
    _requestPendingAfterCurrentRun = false;
    // After a failed run this waits for the gap to end.
    if (shouldScheduleFollowUp) requestSync();
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _requestPendingAfterCurrentRun = false;
  }

  Duration _remainingGap() {
    final end = _gapEndsAt;
    return end == null ? Duration.zero : end - _clock.elapsed;
  }

  bool _canAttemptNow() => _remainingGap() <= Duration.zero;

  void _recordFailure() {
    _gapEndsAt = _clock.elapsed + offlineRetryGap;
  }
}
