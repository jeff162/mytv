// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

/// What a show's status means and how it changes, mirroring the web
/// `showStatus.ts`, which has the rules. The shared fixture
/// `test/fixtures/show-status.json` holds both clients to the same result, so
/// change them together.
class ShowStatus {
  const ShowStatus._();

  static const wantToWatch = 'want-to-watch';
  static const watching = 'watching';

  /// Only where nothing is known to have aired; otherwise caught up is
  /// worked out.
  static const caughtUp = 'caught-up';
  static const completed = 'completed';
  static const archived = 'archived';

  static bool isWatching(String? status) =>
      status == watching || status == caughtUp;

  static String added({
    bool isMovie = false,
    bool start = false,
    bool caughtUp = false,
    bool hasAired = false,
    int season = 1,
    int episode = 0,
    int firstSeason = 1,
  }) {
    if (isMovie) return wantToWatch;
    if (caughtUp) return hasAired ? watching : ShowStatus.caughtUp;
    return start || episode > 0 || season > firstSeason
        ? watching
        : wantToWatch;
  }

  static String afterProgress({
    required String status,
    bool isArchived = false,
    bool moved = false,
    bool caughtUp = false,
    bool hasAired = false,
  }) {
    if (isArchived) return status;
    if (caughtUp) return hasAired ? watching : ShowStatus.caughtUp;
    return moved ? watching : status;
  }

  /// A status from before want-to-watch (local database 13, backup format 8).
  static String converted({
    String? status,
    bool isArchived = false,
    bool isMovie = false,
    bool hasAired = false,
    int? currentSeason,
    int? currentEpisode,
    int? lastWatchedAt,
  }) {
    final from = status ?? watching;
    if (isArchived) return from == caughtUp ? completed : from;
    if (isMovie) return wantToWatch;
    if (from == caughtUp) return hasAired ? watching : caughtUp;
    final started =
        (currentEpisode ?? 0) > 0 ||
        (currentSeason ?? 1) > 1 ||
        (lastWatchedAt ?? 0) != 0;
    return started ? watching : wantToWatch;
  }
}
