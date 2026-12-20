// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../local/local_database.dart';
import '../local/title_freshness.dart';
import '../tmdb/tmdb_models.dart';
import '../tmdb/tmdb_service.dart';
import 'fetched_titles.dart';
import 'title_identity.dart';

/// Brings a profile's titles up to date from TMDB with this device's key, by
/// the age of each (`local/title_freshness.dart`). The server's
/// `server/services/titleRefresh.ts` does the same there.
///
/// - Opening the app fetches the titles that are out of date, which some are
///   after a day and some after a week, as the profile uses them, and
///   Settings' Refresh all but those just fetched.
/// - One refresh runs at a time, and each title is looked at again just
///   before it is fetched, so a title is fetched once however many ask for
///   it. One at a time also keeps under TMDB's rate limit.
/// - Each title is stored as it is fetched, so a refresh that stops partway
///   goes on from there next time.
/// - When TMDB is failing, the refresh stops, and nothing [isDue] for
///   [retryAfterFailure], or longer when TMDB asks for it. A rate limit that
///   ends within [longestRateLimitWait] is waited out instead, once for each
///   title.
class TitleRefresh {
  TitleRefresh({
    required this.database,
    required this.tmdbService,
    Duration Function()? elapsed,
  }) : _elapsed = elapsed ?? _sinceStart;

  final LocalDatabase database;
  final TmdbService tmdbService;

  static const retryAfterFailure = Duration(minutes: 15);
  static const longestRateLimitWait = Duration(seconds: 10);

  // Only goes up, where the wall clock can step back.
  final Duration Function() _elapsed;
  static final _clock = Stopwatch()..start();
  static Duration _sinceStart() => _clock.elapsed;

  Duration? _waitUntil;
  Future<void> _last = Future<void>.value();

  /// Whether opening the app should refresh [profileId]'s titles.
  Future<bool> isDue(String profileId) async {
    if (!await tmdbService.isConfigured()) return false;
    final waitUntil = _waitUntil;
    if (waitUntil != null && _elapsed() < waitUntil) return false;
    final copies = await database.getTitleCopies();
    for (final title in await database.getProfileTitles(profileId: profileId)) {
      if (await _needsFetch(profileId, title, copies) != null) return true;
    }
    return false;
  }

  /// Returns how many titles were fetched. Throws when TMDB is failing.
  Future<int> refresh(String profileId, {bool all = false}) {
    final run = _last.then((_) => _refresh(profileId, all: all));
    _last = run.then<void>((_) {}, onError: (_) {});
    return run;
  }

  Future<int> _refresh(String profileId, {required bool all}) async {
    if (!await tmdbService.isConfigured()) return 0;
    var updated = 0;
    for (final title in await database.getProfileTitles(profileId: profileId)) {
      final needed = await _needsFetch(
        profileId,
        title,
        await database.getTitleCopies(only: title),
        all: all,
      );
      if (needed == null) continue;
      final TmdbShowBundle bundle;
      try {
        bundle = await _fetch(title, needed.viewers);
      } catch (error) {
        if (TmdbServiceException.affectsOnlyThisTitle(error)) continue;
        final asked = error is TmdbServiceException ? error.retryAfter : null;
        _waitUntil =
            _elapsed() +
            (asked != null && asked > retryAfterFailure
                ? asked
                : retryAfterFailure);
        rethrow;
      }
      _waitUntil = null;
      final stored = await storeFetchedDetails(
        database,
        mediaType: title.mediaType,
        tmdbId: title.tmdbId,
        details: bundle.rawDetails,
        posterUrl: bundle.posterUrl,
      );
      if (stored) updated++;
    }
    return updated;
  }

  Future<TmdbShowBundle> _fetch(
    ({MediaType mediaType, int tmdbId}) title,
    List<int>? viewers,
  ) async {
    final stored = await database.usedTitle(title.mediaType, title.tmdbId);
    Future<TmdbShowBundle> fetchOnce() => tmdbService.fetchTitleForRefresh(
      title.mediaType,
      title.tmdbId,
      viewers,
      stored: stored?.details,
    );
    try {
      return await fetchOnce();
    } on TmdbServiceException catch (error) {
      final wait = error.statusCode == 429 ? error.retryAfter : null;
      if (wait == null || wait > longestRateLimitWait) rethrow;
      await Future<void>.delayed(wait);
      return fetchOnce();
    }
  }

  /// The seasons to fetch [title] for (its viewers', null when it is only
  /// recommended), or null when it is up to date, or its last row was
  /// deleted while the refresh ran.
  Future<({List<int>? viewers})?> _needsFetch(
    String profileId,
    ({MediaType mediaType, int tmdbId}) title,
    Map<String, TitleCopy> copies, {
    bool all = false,
  }) async {
    final copy = copies[tmdbTitleKey(title.mediaType, title.tmdbId)];
    if (copy == null) return null;
    final region = await tmdbService.watchRegion();
    bool isOlderThan(Duration age) => isOutOfDate(
      copy,
      watchRegion: region,
      maxAge: age,
      now: DateTime.now().millisecondsSinceEpoch,
    );
    final viewers = await database.getViewerSeasons(
      title.mediaType,
      title.tmdbId,
    );
    if (all) return isOlderThan(justFetchedAge) ? (viewers: viewers) : null;
    if (isOlderThan(maxWeeklyTitleAge) ||
        (isOlderThan(maxTitleAge) &&
            !await _isRefreshedWeekly(profileId, title, copy.fetchedAt))) {
      return (viewers: viewers);
    }
    // Not when just fetched: a season TMDB lists and cannot give would
    // otherwise be asked for at every opening.
    if (title.mediaType == MediaType.tv &&
        viewers != null &&
        isOlderThan(justFetchedAge) &&
        await _lacksEpisodes(title.tmdbId, copy.fetchedAt, viewers)) {
      return (viewers: viewers);
    }
    return null;
  }

  Future<bool> _isRefreshedWeekly(
    String profileId,
    ({MediaType mediaType, int tmdbId}) title,
    int? fetchedAt,
  ) async => isRefreshedWeekly(
    title.mediaType,
    await database.getTitleUses(
      title.mediaType,
      title.tmdbId,
      profileId: profileId,
    ),
    ended:
        title.mediaType == MediaType.tv &&
        (_ended['${title.tmdbId} $fetchedAt'] ??= hasEnded(
          (await database.usedTitle(title.mediaType, title.tmdbId))?.details,
        )),
  );

  Future<bool> _lacksEpisodes(
    int tmdbId,
    int? fetchedAt,
    List<int> viewers,
  ) async {
    final question = '$tmdbId $fetchedAt $viewers';
    if (_hasEpisodes.contains(question)) return false;
    final stored = await database.usedTitle(MediaType.tv, tmdbId);
    if (TmdbService.lacksEpisodeDates(stored?.details, viewers)) return true;
    _hasEpisodes.add(question);
    return false;
  }

  /// The shows found to have their viewers' episodes, so opening the app
  /// does not read every show's details each time.
  final _hasEpisodes = <String>{};

  /// Whether each show has ended, for the same reason.
  final _ended = <String, bool>{};
}
