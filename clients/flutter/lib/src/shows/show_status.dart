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

  /// A show's startedAt once an edit made at [now] has left it as [show], a
  /// whole show payload. The web's `showStatus.ts` has the rules: set the
  /// first time a show is being watched, never changed afterwards, and the
  /// earlier wins where copies disagree.
  static int? startedAtAfter(Map<String, Object?> show, int now) {
    final startedAt = _startedAt(show['startedAt']);
    if (startedAt != null) return startedAt;
    final archived = show['isArchived'] == true || show['isArchived'] == 1;
    final watching =
        show['mediaType'] != 'movie' &&
        !archived &&
        isWatching(show['status'] as String?);
    return watching ? now : null;
  }

  /// The startedAt an edit made at [now] leaves on a [stored] show: the
  /// earlier of the stored one and any the [edit] brings, or else [now] when
  /// the edit leaves the show being watched.
  static int? startedAtOfEdit(
    Map<String, Object?> stored,
    Map<String, Object?> edit,
    int now,
  ) => startedAtAfter({
    ...stored,
    for (final key in const ['status', 'isArchived', 'mediaType'])
      if (edit[key] != null) key: edit[key],
    'startedAt': earlierStartedAt(stored['startedAt'], edit['startedAt']),
  }, now);

  static int? earlierStartedAt(Object? a, Object? b) {
    final first = _startedAt(a);
    final second = _startedAt(b);
    if (first == null) return second;
    if (second == null) return first;
    return first < second ? first : second;
  }

  static int? _startedAt(Object? value) =>
      value is num && value >= 0 && value == value.roundToDouble()
      ? value.toInt()
      : null;

  /// Whether a show from before startedAt had been started, which then gets
  /// the time of the conversion (local database 16, backup format 10).
  static bool startedBeforeStartedAt({
    required String? status,
    String? mediaType,
    int? currentSeason,
    int? currentEpisode,
    int? lastWatchedAt,
  }) {
    if (mediaType == 'movie') return false;
    return status != wantToWatch ||
        (currentEpisode ?? 0) > 0 ||
        (currentSeason ?? 1) > 1 ||
        (lastWatchedAt ?? 0) != 0;
  }
}
