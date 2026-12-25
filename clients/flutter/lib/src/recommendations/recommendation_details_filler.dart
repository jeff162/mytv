// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:async';

import '../local/local_models.dart';

/// Fetches TMDB details for recommendation cards that have none stored yet,
/// such as a recommendation just added or imported. Title refreshes
/// (`shows/title_refresh.dart`) keep them current after that.
///
/// Each recommendation is fetched once at a time. One that fails (offline,
/// or no TMDB key) is not tried again for [retryAfter], so redrawing the
/// page does not retry at once. [onFilled] runs once a batch of cards has
/// finished, not once per card, so the page reloads one time.
class RecommendationDetailsFiller {
  RecommendationDetailsFiller({
    required this.fill,
    required this.onFilled,
    this.retryAfter = const Duration(minutes: 5),
  });

  /// Fetches and stores one recommendation's details. Returns whether they
  /// were stored; throws when TMDB cannot answer.
  final Future<bool> Function(LocalRecommendation recommendation) fill;
  final void Function() onFilled;
  final Duration retryAfter;

  // A monotonic clock, because the wall clock can step backwards.
  final _clock = Stopwatch()..start();
  final _inFlight = <String>{};
  final _failedAt = <String, Duration>{};
  var _filledInBatch = false;

  void request(LocalRecommendation recommendation) {
    final id = recommendation.id;
    if (_inFlight.contains(id)) return;
    final failedAt = _failedAt[id];
    if (failedAt != null && _clock.elapsed - failedAt < retryAfter) return;
    _failedAt.remove(id);
    _inFlight.add(id);
    unawaited(_run(recommendation));
  }

  Future<void> _run(LocalRecommendation recommendation) async {
    try {
      if (await fill(recommendation)) _filledInBatch = true;
    } catch (_) {
      _failedAt[recommendation.id] = _clock.elapsed;
    } finally {
      _inFlight.remove(recommendation.id);
      if (_inFlight.isEmpty && _filledInBatch) {
        _filledInBatch = false;
        onFilled();
      }
    }
  }
}
