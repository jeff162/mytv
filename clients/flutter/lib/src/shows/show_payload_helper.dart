// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import 'dart:convert';
import 'dart:math';

import '../local/local_models.dart';
import '../tmdb/tmdb_models.dart';
import 'show_status.dart';
import 'title_identity.dart';

/// A show's new-release badge: `season` with the new season's number,
/// `episode` with how many new episodes, or `special`.
typedef NewReleaseBadge = ({String type, int? season, int? count});

/// A special that has aired, with its state.
typedef AiredSpecial = ({int episode, String airDate, EpisodeMarkState state});

/// A mark on one episode, as the rules read it.
typedef EpisodeMark = ({int season, int episode, EpisodeMarkState state});

class ShowPayloadHelper {
  const ShowPayloadHelper._();

  static Map<String, Object?> decodeObjectMap(String? rawJson) {
    if (rawJson == null || rawJson.isEmpty) {
      return <String, Object?>{};
    }

    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is Map<String, dynamic>) {
        return decoded.cast<String, Object?>();
      }
      if (decoded is Map) {
        return decoded.cast<String, Object?>();
      }
    } catch (_) {
      return <String, Object?>{};
    }

    return <String, Object?>{};
  }

  static const _monthNames = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  /// Formats like the web `formatDate` ("May 2, 2026"). An epoch-millisecond
  /// instant shows its local date, so a late-evening watch keeps its local
  /// day; a calendar date string such as a season air date is shown as
  /// written.
  static String? formatDate(Object? value) {
    final date = switch (value) {
      int ms => DateTime.fromMillisecondsSinceEpoch(ms),
      String text => DateTime.tryParse(text),
      _ => null,
    };
    if (date == null) return null;
    return '${_monthNames[date.month - 1]} ${date.day}, ${date.year}';
  }

  static int? asIntValue(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static String? asStringValue(Object? value) {
    if (value == null) return null;
    final text = value.toString().trim();
    if (text.isEmpty) {
      return null;
    }
    return text;
  }

  static bool? asBoolValue(Object? value) {
    if (value is bool) return value;
    if (value is num) return value != 0;
    if (value is String) {
      final normalized = value.trim().toLowerCase();
      if (normalized == 'true' || normalized == '1') return true;
      if (normalized == 'false' || normalized == '0') return false;
    }
    return null;
  }

  static Map<String, Object?>? extractTmdbData(Map<String, Object?> payload) {
    final tmdbData = payload['tmdbData'];
    if (tmdbData is Map<String, dynamic>) {
      return tmdbData.cast<String, Object?>();
    }
    if (tmdbData is Map) {
      return tmdbData.cast<String, Object?>();
    }
    return null;
  }

  /// The poster address to load for a show, or null for the placeholder.
  ///
  /// Only TMDB image addresses are loaded ([readPosterUrl] says why); any
  /// other stored address falls through to the TMDB `poster_path`. Shows
  /// created by the web server store `posterUrl` as a path on that server
  /// (`/api/image-proxy?url=<TMDB address>`), which only works in a browser
  /// served from it. Flutter must work with no server, so it unwraps the
  /// TMDB address instead of prefixing the server's.
  ///
  /// [tmdbSize] rewrites a TMDB address to that image width (for example
  /// [cardPosterSize]), because stored addresses are usually `w500`, about
  /// twice the data a card needs.
  static String? posterUrl(
    Map<String, Object?> payload,
    String? Function(String? path) posterUrlForPath, {
    String? tmdbSize,
  }) {
    String? sized(String? url) => url == null || tmdbSize == null
        ? url
        : withTmdbImageSize(url, tmdbSize);

    for (final key in const ['posterUrl', 'poster', 'image', 'imageUrl']) {
      final resolved = _loadableImageUrl(asStringValue(payload[key]));
      if (resolved != null) return sized(resolved);
    }
    return sized(
      posterUrlForPath(
            asStringValue(extractTmdbData(payload)?['poster_path']),
          ) ??
          posterUrlForPath(asStringValue(payload['poster_path'])),
    );
  }

  /// TMDB width for 64x96pt card posters: about 192x288px on a 3x phone
  /// screen. `w185` would be slightly soft there.
  static const cardPosterSize = 'w342';

  static final _tmdbImageSizeSegment = RegExp(
    r'^(https?://image\.tmdb\.org/t/p/)[^/]+/',
  );

  static String withTmdbImageSize(String url, String size) {
    return url.replaceFirstMapped(
      _tmdbImageSizeSegment,
      (match) => '${match[1]}$size/',
    );
  }

  static String? _loadableImageUrl(String? value) {
    if (value == null) return null;
    if (_tmdbImageUrl.hasMatch(value)) return value;
    // The proxy's own host is never contacted, so any server's proxy will do.
    final uri = Uri.tryParse(value);
    if (uri == null || !uri.path.endsWith('/api/image-proxy')) return null;
    final inner = uri.queryParameters['url'];
    return inner != null && _tmdbImageUrl.hasMatch(inner) ? inner : null;
  }

  // TMDB's image base, a size and a `poster_path`, matched as the address is
  // built, so nothing that parses differently gets through.
  static final _tmdbImageUrl = RegExp(
    r'^https://image\.tmdb\.org/t/p/[a-z0-9_]+/[A-Za-z0-9_-]+\.(jpe?g|png|webp|svg)$',
  );

  static const _imageProxyPrefix = '/api/image-proxy?url=';

  /// [value] when it is a poster address MyTV keeps, otherwise null: a TMDB
  /// image address, or the server's image proxy for one, exactly as built.
  /// A share code or household send carries the sender's poster address, and
  /// every device would load whatever they chose, including addresses on the
  /// household network. Mirrors the web's `readPosterUrl`
  /// (src/lib/posterUrl.ts); test/fixtures/poster-addresses.json holds both.
  static String? readPosterUrl(String? value) {
    if (value == null) return null;
    if (!value.startsWith(_imageProxyPrefix)) {
      return _tmdbImageUrl.hasMatch(value) ? value : null;
    }
    final String inner;
    try {
      inner = Uri.decodeComponent(value.substring(_imageProxyPrefix.length));
    } on ArgumentError {
      return null;
    } on FormatException {
      return null;
    }
    final exact = value == _imageProxyPrefix + Uri.encodeComponent(inner);
    return exact && _tmdbImageUrl.hasMatch(inner) ? value : null;
  }

  static int? extractTmdbIdFromShow(LocalShow show) {
    final payload = decodeObjectMap(show.rawJson);
    return asIntValue(payload['tmdbId']) ??
        asIntValue(extractTmdbData(payload)?['id']);
  }

  /// A show or recommendation payload's media type. A stored row only holds
  /// one MyTV wrote, which the server checks, so anything else reads as TV
  /// like a missing one.
  static MediaType mediaTypeOf(Map<String, Object?> payload) =>
      readMediaType(payload['mediaType']) ?? MediaType.tv;

  static MediaType extractMediaTypeFromShow(LocalShow show) =>
      mediaTypeOf(decodeObjectMap(show.rawJson));

  /// What identifies the show across profiles (`title_identity.dart`).
  static TitleKey titleKeyOfShow(LocalShow show) => (
    title: show.title,
    mediaType: extractMediaTypeFromShow(show),
    tmdbId: extractTmdbIdFromShow(show),
  );

  static int? estimateEpisodesRemaining(Map<String, Object?> payload) =>
      watchProgress(payload)?.unwatched;

  /// The marks on regular episodes that say something, which the rules read. The web's
  /// `episodeMarks.ts` says what they are.
  static List<EpisodeMark> regularMarks(Map<String, Object?> payload) =>
      _marks(payload).where((mark) => mark.season > 0).toList();

  /// Every mark that says something, specials' too.
  static List<EpisodeMark> _marks(Map<String, Object?> payload) {
    final rows = payload['marks'];
    if (rows is! List) return const [];
    return [
      for (final row in rows.whereType<Map>())
        if ((
              asIntValue(row['seasonNumber']),
              asIntValue(row['episodeNumber']),
              EpisodeMarkState.values
                  .where((value) => value.name == row['state'])
                  .firstOrNull,
            )
            case (final season?, final episode?, final state?)
            when season >= 0 && state != EpisodeMarkState.cleared)
          (season: season, episode: episode, state: state),
    ];
  }

  /// An episode's state, a special's too: its mark, or else what the
  /// position says, which is unwatched for a special. The web's
  /// `shownEpisodeState`.
  static EpisodeMarkState _shownState(
    Map<String, Object?> payload,
    int season,
    int episode,
  ) =>
      _marks(payload)
          .where((m) => m.season == season && m.episode == episode)
          .firstOrNull
          ?.state ??
      (season > 0 && !_isPast(payload, season, episode)
          ? EpisodeMarkState.watched
          : EpisodeMarkState.unwatched);

  static bool isPastPosition(
    int season,
    int episode, {
    required int currentSeason,
    required int currentEpisode,
  }) =>
      season > currentSeason ||
      (season == currentSeason && episode > currentEpisode);

  static bool _isPast(Map<String, Object?> payload, int season, int episode) =>
      isPastPosition(
        season,
        episode,
        currentSeason: asIntValue(payload['currentSeason']) ?? 1,
        currentEpisode: asIntValue(payload['currentEpisode']) ?? 0,
      );

  static EpisodeMarkState episodeState(
    Map<String, Object?> payload,
    int season,
    int episode,
  ) =>
      regularMarks(payload)
          .where((m) => m.season == season && m.episode == episode)
          .firstOrNull
          ?.state ??
      (_isPast(payload, season, episode)
          ? EpisodeMarkState.unwatched
          : EpisodeMarkState.watched);

  static bool _hasEpisodeAired(
    Map<String, Object?>? season,
    int episodeNumber, {
    DateTime? now,
  }) {
    if (!_hasEpisodeDates(season)) {
      return episodeNumber <= _airedEpisodeCount(season, now: now);
    }
    final episode = _episodeByNumber(season, episodeNumber);
    return _hasAiredByDate(
      asStringValue(episode?['air_date']) ?? asStringValue(episode?['airDate']),
      now: now,
    );
  }

  /// Aired episodes against what has been watched: regular ones, and
  /// specials not set aside ([_pendingSpecials]). The web's
  /// `getWatchProgress`.
  static ({int aired, int watched, int unwatched})? watchProgress(
    Map<String, Object?> payload,
  ) {
    final regular = _regularProgress(payload);
    if (regular == null) return null;
    final pending = _pendingSpecials(payload).length;
    final (:aired, :watched, :skipped) = regular;
    return (
      aired: aired + pending,
      watched: watched,
      unwatched: max(0, aired - watched - skipped) + pending,
    );
  }

  /// Whether no regular episode that has aired is left to watch.
  static bool _regularDone(Map<String, Object?> payload) {
    final regular = _regularProgress(payload);
    return regular != null &&
        regular.aired - regular.watched - regular.skipped <= 0;
  }

  static ({int aired, int watched, int skipped})? _regularProgress(
    Map<String, Object?> payload,
  ) {
    final seasonsValue = extractTmdbData(payload)?['seasons'];
    if (seasonsValue is! List<dynamic>) return null;

    final currentSeason = asIntValue(payload['currentSeason']) ?? 1;
    final currentEpisode = asIntValue(payload['currentEpisode']) ?? 0;
    final marks = regularMarks(payload);
    final now = DateTime.now();
    var aired = 0;
    var watched = 0;
    var skipped = 0;

    for (final season in seasonsValue.whereType<Map>()) {
      final seasonMap = season.cast<String, Object?>();
      final seasonNumber =
          asIntValue(seasonMap['season_number']) ??
          asIntValue(seasonMap['seasonNumber']);
      if (seasonNumber == null || seasonNumber < 1) continue;

      final airedCount = _airedEpisodeCount(seasonMap, now: now);
      if (airedCount == 0) continue;

      aired += airedCount;
      if (seasonNumber < currentSeason) {
        watched += airedCount;
      } else if (seasonNumber == currentSeason) {
        watched += currentEpisode.clamp(0, airedCount);
      }

      // The position counted each marked episode by where it is.
      for (final mark in marks) {
        if (mark.season != seasonNumber ||
            !_hasEpisodeAired(seasonMap, mark.episode, now: now)) {
          continue;
        }
        if (!isPastPosition(
          mark.season,
          mark.episode,
          currentSeason: currentSeason,
          currentEpisode: currentEpisode,
        )) {
          watched--;
        }
        if (mark.state == EpisodeMarkState.watched) watched++;
        if (mark.state == EpisodeMarkState.skipped) skipped++;
      }
    }
    return (aired: aired, watched: watched, skipped: skipped);
  }

  // Specials: the web's `utils.ts` has the rules and their reasons, and the
  // show-parity fixture holds both clients to them. Every unwatched special
  // that has aired is remaining, and Up Next once no regular episode is left,
  // except while they are set aside: becoming caught up records the newest
  // thing that has aired in `lastAcknowledgedEpisode` ([progressRecord]),
  // and they stay aside until something newer airs, unless the user is going
  // through them (`watchingSpecials`).

  /// The specials that have aired, oldest first, with their state.
  static List<AiredSpecial> airedSpecials(Map<String, Object?> payload) {
    final seasons = extractTmdbData(payload)?['seasons'];
    if (seasons is! List<dynamic>) return const [];
    final episodes = _seasonByNumber(seasons, 0)?['episodes'];
    if (episodes is! List<dynamic>) return const [];
    final now = DateTime.now();
    return [
      for (final episode in episodes.whereType<Map>())
        if ((
              asIntValue(episode['episode_number']) ??
                  asIntValue(episode['episodeNumber']),
              asStringValue(episode['air_date']) ??
                  asStringValue(episode['airDate']),
            )
            case (final number?, final airDate?)
            when _hasAiredByDate(airDate, now: now))
          (
            episode: number,
            airDate: airDate,
            state: _shownState(payload, 0, number),
          ),
    ]..sort(
      (a, b) => a.airDate != b.airDate
          ? a.airDate.compareTo(b.airDate)
          : a.episode.compareTo(b.episode),
    );
  }

  /// The unwatched specials that are remaining: none while they are set
  /// aside.
  static List<AiredSpecial> _pendingSpecials(Map<String, Object?> payload) {
    if (_specialsSetAside(payload)) return const [];
    return [
      for (final special in airedSpecials(payload))
        if (special.state == EpisodeMarkState.unwatched) special,
    ];
  }

  /// Caught up with what had aired, nothing newer since, and not going
  /// through the specials.
  static bool _specialsSetAside(Map<String, Object?> payload) {
    if (_isWatchingSpecials(payload)) return false;
    final newest = newestEpisode(payload);
    return newest != null &&
        asStringValue(payload['lastAcknowledgedEpisode']) == _key(newest);
  }

  static String _key(({int season, int episode}) episode) =>
      'S${episode.season}E${episode.episode}';

  static bool _isWatchingSpecials(Map<String, Object?> payload) =>
      asBoolValue(payload['watchingSpecials']) ?? false;

  /// Going through the specials with no regular episode left: the card counts
  /// the specials as what remains, and has no separate line for them.
  static bool _inSpecials(Map<String, Object?> payload) =>
      _isWatchingSpecials(payload) && _regularDone(payload);

  /// What a card says remains, and what Fewest Left sorts by: the regular
  /// episodes left, or the unwatched specials while the user is going
  /// through them. The web's `getRemainingCount`.
  static int remainingCount(Map<String, Object?> payload) {
    if (_inSpecials(payload)) return _pendingSpecials(payload).length;
    final regular = _regularProgress(payload);
    return regular == null
        ? 0
        : max(0, regular.aired - regular.watched - regular.skipped);
  }

  /// The record of becoming caught up for a show with no regular episode
  /// left: the newest thing that has aired. The web's `getCaughtUpRecord`.
  static String? caughtUpRecord(Map<String, Object?> payload) {
    if (!hasAiredSeasonData(extractTmdbData(payload)) ||
        !_regularDone(payload)) {
      return null;
    }
    final newest = newestEpisode(payload);
    return newest == null ? null : _key(newest);
  }

  /// What an edit of what has been watched, leaving the show as [after],
  /// writes to the specials' record: only the fields that change. The web's
  /// `getProgressRecord` has the rules and their reasons.
  static Map<String, Object?> progressRecord(
    Map<String, Object?> after, {
    required bool watched,
    required bool watchedSpecial,
    required bool caughtUp,
  }) {
    final record = <String, Object?>{};
    final caughtUpAt = watched || caughtUp ? caughtUpRecord(after) : null;
    if (caughtUpAt != null && caughtUpAt != after['lastAcknowledgedEpisode']) {
      record['lastAcknowledgedEpisode'] = caughtUpAt;
    }
    final anyUnwatched = airedSpecials(
      after,
    ).any((special) => special.state == EpisodeMarkState.unwatched);
    final watching = caughtUp || !anyUnwatched
        ? false
        : watchedSpecial || _isWatchingSpecials(after);
    if (watching != _isWatchingSpecials(after)) {
      record['watchingSpecials'] = watching;
    }
    return record;
  }

  /// The unwatched episodes New Releases weighs: the regular ones, and the
  /// specials that aired after the newest thing acknowledged (all of them
  /// while nothing is).
  static int _newUnwatchedCount(Map<String, Object?> payload) {
    final regular = _regularProgress(payload);
    final regularLeft = regular == null
        ? 0
        : max(0, regular.aired - regular.watched - regular.skipped);
    final match = RegExp(
      r'^S(\d+)E(\d+)$',
    ).firstMatch(asStringValue(payload['lastAcknowledgedEpisode']) ?? '');
    final since = match == null
        ? null
        : _airDate(
            extractTmdbData(payload),
            int.parse(match.group(1)!),
            int.parse(match.group(2)!),
          );
    final specials = airedSpecials(payload).where(
      (special) =>
          special.state == EpisodeMarkState.unwatched &&
          (match == null ||
              (since != null && special.airDate.compareTo(since) > 0)),
    );
    return regularLeft + specials.length;
  }

  static String? _airDate(
    Map<String, Object?>? tmdbData,
    int seasonNumber,
    int episodeNumber,
  ) {
    final seasons = tmdbData?['seasons'];
    if (seasons is! List<dynamic>) return null;
    final episode = _episodeByNumber(
      _seasonByNumber(seasons, seasonNumber),
      episodeNumber,
    );
    return asStringValue(episode?['air_date']) ??
        asStringValue(episode?['airDate']);
  }

  /// The specials a show's card says are there: aired, neither watched nor
  /// skipped, set aside or not, on a show being watched, leaving out one that
  /// is Up Next. The web's `getCardSpecialCount` has the reasons.
  static int cardSpecialCount(Map<String, Object?> payload) {
    final archived = asBoolValue(payload['isArchived']) ?? false;
    if (archived ||
        !ShowStatus.isWatching(asStringValue(payload['status'])) ||
        _inSpecials(payload)) {
      return 0;
    }
    final next = nextWatchableEpisode(payload);
    return airedSpecials(payload)
        .where(
          (special) =>
              special.state == EpisodeMarkState.unwatched &&
              !(next?.season == 0 && next?.episode == special.episode),
        )
        .length;
  }

  /// "3 specials" for [cardSpecialCount], or null for none.
  static String? cardSpecialsLabel(Map<String, Object?> payload) {
    final count = cardSpecialCount(payload);
    if (count == 0) return null;
    return '$count special${count == 1 ? '' : 's'}';
  }

  /// The newest episode to have aired: the latest regular one, or a special
  /// if it aired after that. What New Releases says is new, and what Dismiss
  /// and becoming caught up record.
  static ({int season, int episode})? newestEpisode(
    Map<String, Object?> payload,
  ) {
    final tmdbData = extractTmdbData(payload);
    final aired = latestAiredEpisode(tmdbData);
    final latest = aired != null && aired.season >= 1 ? aired : null;
    final special = airedSpecials(payload).lastOrNull;
    if (special == null) return latest;
    if (latest == null) return (season: 0, episode: special.episode);
    final latestDate = _airDate(tmdbData, latest.season, latest.episode);
    return latestDate != null && special.airDate.compareTo(latestDate) > 0
        ? (season: 0, episode: special.episode)
        : latest;
  }

  /// Whether TMDB data shows an aired episode. The web's
  /// `hasAiredSeasonData` explains why a show without TMDB data is not
  /// caught up.
  static bool hasAiredSeasonData(Map<String, Object?>? tmdbData) {
    if (tmdbData == null) return false;
    final seasonsValue = tmdbData['seasons'];
    if (seasonsValue is! List<dynamic>) return false;

    final now = DateTime.now();
    return seasonsValue.whereType<Map>().any((season) {
      final seasonMap = season.cast<String, Object?>();
      final seasonNumber =
          asIntValue(seasonMap['season_number']) ??
          asIntValue(seasonMap['seasonNumber']) ??
          0;
      if (seasonNumber <= 0) return false;
      return _airedEpisodeCount(seasonMap, now: now) > 0;
    });
  }

  static bool isCaughtUp(Map<String, Object?> payload) {
    final tmdbData = extractTmdbData(payload);
    // Nothing known to have aired: what the user said.
    if (!hasAiredSeasonData(tmdbData)) {
      return asStringValue(payload['status']) == ShowStatus.caughtUp;
    }
    return (watchProgress(payload)?.unwatched ?? 0) == 0;
  }

  /// Whether every regular episode that has aired has been watched or
  /// skipped, which is what archiving calls completed. The web's
  /// `isFullyWatched` explains the rule, an unwatched special included; the
  /// show-parity fixture holds both to it.
  static bool isFullyWatched(Map<String, Object?> payload) {
    if (mediaTypeOf(payload) == MediaType.movie) return true;
    final tmdbData = extractTmdbData(payload);
    final seasonsValue = tmdbData?['seasons'];
    if (seasonsValue is List<dynamic> && seasonsValue.isNotEmpty) {
      return _regularDone(payload) && hasAiredSeasonData(tmdbData);
    }

    final totalSeasons = asIntValue(payload['totalSeasons']);
    if (totalSeasons == null || totalSeasons == 0) return false;
    final currentSeason = asIntValue(payload['currentSeason']) ?? 1;
    return currentSeason >= totalSeasons;
  }

  /// Whether an archived show is listed and badged as Completed rather than
  /// Archived (finished early). Mirrors the web `isCompletedArchive`:
  /// Archive writes `completed` when every aired episode was watched; any
  /// other status was stopped partway. Decided from the stored status, not
  /// from episodes, so it does not change as new ones air.
  static bool isCompletedArchive(String status) =>
      status == ShowStatus.completed;

  /// The status Add Show's search badge names for a show already in the
  /// library: an archived show reads completed or archived by
  /// [isCompletedArchive], the rule that picks its archive group, so search
  /// agrees with the Library. The web's `getTrackedStatus`.
  static String trackedStatus({
    required String status,
    required bool isArchived,
  }) {
    if (!isArchived) return status;
    return isCompletedArchive(status) ? 'completed' : 'archived';
  }

  /// The Library card's status badge: `new`, `completed`, `archived`,
  /// `want-to-watch`, `caught-up` or `watching`. Mirrors the web
  /// `getLibraryBadgeStatus`: an archived show reads completed or archived
  /// by [isCompletedArchive], the rule that picks its archive group, so the
  /// badge always agrees with the group; never caught up, because caught up
  /// means waiting on new episodes. [hasNewContent] comes from the caller
  /// since suspended shows only count content that arrived after the
  /// suspension.
  static String libraryBadgeStatus(
    Map<String, Object?> payload, {
    required bool isArchived,
    required String status,
    required bool hasNewContent,
  }) {
    if (hasNewContent) return 'new';
    if (isArchived) {
      return isCompletedArchive(status) ? 'completed' : 'archived';
    }
    if (status == ShowStatus.wantToWatch) return status;
    return isCaughtUp(payload) ? ShowStatus.caughtUp : ShowStatus.watching;
  }

  static bool hasNewContent(Map<String, Object?> payload, {int? since}) {
    final latest = newestEpisode(payload);
    if (latest == null) return false;

    final isArchived = asBoolValue(payload['isArchived']) == true;
    final status = asStringValue(payload['status']);
    if (isArchived && status == ShowStatus.archived) return false;
    // Nothing is new in a show its user has not started following.
    if (!isArchived && status == ShowStatus.wantToWatch) return false;

    if (_shownState(payload, latest.season, latest.episode) !=
        EpisodeMarkState.unwatched) {
      return false;
    }

    final lastAcknowledged = asStringValue(payload['lastAcknowledgedEpisode']);
    if (lastAcknowledged == 'S${latest.season}E${latest.episode}') {
      return false;
    }

    // Specials set aside before do not count.
    if (_newUnwatchedCount(payload) > 1) return false;

    if (since != null) {
      // lastAiredDate is a calendar date, read as local midnight.
      final lastAiredAt = DateTime.tryParse(
        asStringValue(payload['lastAiredDate']) ?? '',
      );
      if (lastAiredAt != null && lastAiredAt.millisecondsSinceEpoch <= since) {
        return false;
      }
    }

    return true;
  }

  /// What is new, as the web's `getNewReleaseBadge`: a new season, how many
  /// new episodes in the current one, or a special. Null when nothing new is
  /// unwatched.
  static NewReleaseBadge? newReleaseBadge(Map<String, Object?> payload) {
    final latest = newestEpisode(payload);
    if (latest == null) return null;
    final currentSeason = asIntValue(payload['currentSeason']) ?? 1;
    final currentEpisode = asIntValue(payload['currentEpisode']) ?? 0;
    if (_shownState(payload, latest.season, latest.episode) !=
        EpisodeMarkState.unwatched) {
      return null;
    }
    if (latest.season == 0) {
      return (type: 'special', season: null, count: null);
    }
    if (latest.season > currentSeason) {
      return (type: 'season', season: latest.season, count: null);
    }
    // The marks past the position that need no watching. The latest set back
    // to unwatched, at or before the position, is one.
    final done = regularMarks(payload)
        .where(
          (m) =>
              m.season == latest.season &&
              m.episode < latest.episode &&
              _isPast(payload, m.season, m.episode) &&
              m.state != EpisodeMarkState.unwatched,
        )
        .length;
    final count = latest.episode - currentEpisode - done;
    return (type: 'episode', season: null, count: count < 1 ? 1 : count);
  }

  static ({int season, int episode})? latestAiredEpisode(
    Map<String, Object?>? tmdbData,
  ) {
    if (tmdbData == null) return null;
    final seasonsValue = tmdbData['seasons'];
    if (seasonsValue is! List<dynamic>) return null;

    final now = DateTime.now();
    final airedSeasons =
        seasonsValue
            .whereType<Map>()
            .map((season) => season.cast<String, Object?>())
            .where((season) {
              final seasonNumber =
                  asIntValue(season['season_number']) ??
                  asIntValue(season['seasonNumber']);
              if (seasonNumber == null) return false;
              return _airedEpisodeCount(season, now: now) > 0;
            })
            .toList()
          ..sort((a, b) {
            final aSeason =
                asIntValue(a['season_number']) ??
                asIntValue(a['seasonNumber']) ??
                0;
            final bSeason =
                asIntValue(b['season_number']) ??
                asIntValue(b['seasonNumber']) ??
                0;
            if (aSeason != bSeason) return aSeason.compareTo(bSeason);
            return _airedEpisodeCount(
              a,
              now: now,
            ).compareTo(_airedEpisodeCount(b, now: now));
          });

    if (airedSeasons.isEmpty) return null;
    final latest = airedSeasons.last;
    return (
      season:
          asIntValue(latest['season_number']) ??
          asIntValue(latest['seasonNumber']) ??
          0,
      episode: _airedEpisodeCount(latest, now: now),
    );
  }

  static String? nextEpisodeLabel(Map<String, Object?> payload) {
    final next = nextWatchableEpisode(payload);
    if (next == null) return null;
    final tmdbData = extractTmdbData(payload);
    return '${seasonLabel(tmdbData, next.season)} E${next.episode}';
  }

  /// Up Next; the web's `getNextWatchableEpisode` has the rule.
  static ({int season, int episode})? nextWatchableEpisode(
    Map<String, Object?> payload,
  ) {
    var next = _episodeAfter(payload);
    while (next != null &&
        episodeState(payload, next.season, next.episode) !=
            EpisodeMarkState.unwatched) {
      final from = next;
      final after = _episodeAfter({
        ...payload,
        'currentSeason': from.season,
        'currentEpisode': from.episode,
      });
      // A season with no episodes listed names its first again.
      next =
          after != null &&
              isPastPosition(
                after.season,
                after.episode,
                currentSeason: from.season,
                currentEpisode: from.episode,
              )
          ? after
          : null;
    }
    if (next != null) return next;

    final seasons = extractTmdbData(payload)?['seasons'];
    if (seasons is! List) return null;
    final earlier =
        [
          for (final mark in regularMarks(payload))
            if (mark.state == EpisodeMarkState.unwatched &&
                !_isPast(payload, mark.season, mark.episode) &&
                _hasEpisodeAired(
                  _seasonByNumber(seasons, mark.season),
                  mark.episode,
                ))
              mark,
        ]..sort(
          (a, b) => a.season != b.season
              ? a.season.compareTo(b.season)
              : a.episode.compareTo(b.episode),
        );
    final first = earlier.firstOrNull;
    if (first != null) return (season: first.season, episode: first.episode);

    final special = _pendingSpecials(payload).firstOrNull;
    return special == null ? null : (season: 0, episode: special.episode);
  }

  /// The episode Update Progress opens at: Up Next, or with nothing up next
  /// the position (episode null). The web's `getProgressOpening`, held to
  /// the fixture's `opensAt`.
  static ({int season, int? episode}) progressOpening(
    Map<String, Object?> payload,
  ) {
    final next = nextWatchableEpisode(payload);
    if (next != null) return (season: next.season, episode: next.episode);
    return (season: asIntValue(payload['currentSeason']) ?? 1, episode: null);
  }

  /// The episode after the position, whatever its mark, or null when it has
  /// not aired.
  static ({int season, int episode})? _episodeAfter(
    Map<String, Object?> payload,
  ) {
    final tmdbData = extractTmdbData(payload);
    var nextSeason = asIntValue(payload['currentSeason']) ?? 1;
    var nextEpisode = (asIntValue(payload['currentEpisode']) ?? 0) + 1;

    final seasonsValue = tmdbData?['seasons'];
    if (seasonsValue is List<dynamic>) {
      final currentSeasonData = _seasonByNumber(seasonsValue, nextSeason);
      final episodeCount = _hasEpisodeDates(currentSeasonData)
          ? _airedEpisodeCount(currentSeasonData)
          : asIntValue(currentSeasonData?['episode_count']) ??
                asIntValue(currentSeasonData?['episodeCount']) ??
                0;
      if (currentSeasonData != null &&
          episodeCount > 0 &&
          nextEpisode > episodeCount) {
        final nextSeasonData = _seasonByNumber(seasonsValue, nextSeason + 1);
        final nextSeasonEpisodeCount = _hasEpisodeDates(nextSeasonData)
            ? _airedEpisodeCount(nextSeasonData)
            : asIntValue(nextSeasonData?['episode_count']) ??
                  asIntValue(nextSeasonData?['episodeCount']) ??
                  0;
        if (nextSeasonData != null && nextSeasonEpisodeCount > 0) {
          nextSeason += 1;
          nextEpisode = 1;
        } else {
          return null;
        }
      } else if (currentSeasonData != null && episodeCount == 0) {
        nextEpisode = 1;
      }

      final nextSeasonData = _seasonByNumber(seasonsValue, nextSeason);
      if (_hasEpisodeDates(nextSeasonData)) {
        final episode = _episodeByNumber(nextSeasonData, nextEpisode);
        if (episode == null ||
            !_hasAiredByDate(
              asStringValue(episode['air_date']) ??
                  asStringValue(episode['airDate']),
            )) {
          return null;
        }
      } else {
        final airDate =
            asStringValue(nextSeasonData?['air_date']) ??
            asStringValue(nextSeasonData?['airDate']);
        if (airDate != null && !_hasAiredByDate(airDate)) return null;
      }
    }

    return (season: nextSeason, episode: nextEpisode);
  }

  static String lastWatchedEpisodeLabel(Map<String, Object?> payload) {
    final tmdbData = extractTmdbData(payload);
    final season = asIntValue(payload['currentSeason']) ?? 1;
    final episode = asIntValue(payload['currentEpisode']) ?? 0;
    final label = seasonLabel(tmdbData, season);
    if (episode <= 0) return '$label Not started';
    return '$label E$episode';
  }

  static String seasonLabel(
    Map<String, Object?>? tmdbData,
    int seasonNumber, {
    bool long = false,
  }) {
    final seasonsValue = tmdbData?['seasons'];
    if (seasonsValue is List<dynamic>) {
      final season = _seasonByNumber(seasonsValue, seasonNumber);
      final name = asStringValue(season?['name']);
      if (name != null &&
          !RegExp(r'^Season \d+$', caseSensitive: false).hasMatch(name)) {
        return name;
      }
    }
    return long ? 'Season $seasonNumber' : 'S$seasonNumber';
  }

  static Map<String, Object?> watchedProgressUpdates(
    Map<String, Object?> payload, {
    required int watchedAt,
  }) {
    final found = nextWatchableEpisode(payload);
    // An earlier episode is watched with a mark, which never moves the
    // position.
    final next = found != null && _isPast(payload, found.season, found.episode)
        ? found
        : null;
    final nextSeason =
        next?.season ?? asIntValue(payload['currentSeason']) ?? 1;
    final nextEpisode =
        next?.episode ?? asIntValue(payload['currentEpisode']) ?? 0;

    return {
      'currentSeason': nextSeason,
      'currentEpisode': nextEpisode,
      'status': ShowStatus.watching,
      'isArchived': false,
      'lastWatchedAt': watchedAt,
    };
  }

  /// Epoch milliseconds Watch Now sorts by: last watched, else created,
  /// else the row's updatedAt.
  static int sortTimestamp(Map<String, Object?> payload, int updatedAt) {
    return asIntValue(payload['lastWatchedAt']) ??
        asIntValue(payload['createdAt']) ??
        updatedAt;
  }

  static Map<String, Object?>? _seasonByNumber(
    List<dynamic> seasons,
    int seasonNumber,
  ) {
    for (final season in seasons.whereType<Map>()) {
      final seasonMap = season.cast<String, Object?>();
      final candidate =
          asIntValue(seasonMap['season_number']) ??
          asIntValue(seasonMap['seasonNumber']);
      if (candidate == seasonNumber) return seasonMap;
    }
    return null;
  }

  /// TMDB's id for an episode in the stored data, which a mark keeps.
  static int? storedEpisodeId(
    Map<String, Object?>? tmdbData,
    int seasonNumber,
    int episodeNumber,
  ) {
    final seasons = tmdbData?['seasons'];
    if (seasons is! List<dynamic>) return null;
    final id = asIntValue(
      _episodeByNumber(
        _seasonByNumber(seasons, seasonNumber),
        episodeNumber,
      )?['id'],
    );
    return id != null && id > 0 ? id : null;
  }

  static Map<String, Object?>? _episodeByNumber(
    Map<String, Object?>? season,
    int episodeNumber,
  ) {
    final episodes = season?['episodes'];
    if (episodes is! List<dynamic>) return null;
    for (final episode in episodes.whereType<Map>()) {
      final episodeMap = episode.cast<String, Object?>();
      final candidate =
          asIntValue(episodeMap['episode_number']) ??
          asIntValue(episodeMap['episodeNumber']);
      if (candidate == episodeNumber) return episodeMap;
    }
    return null;
  }

  static bool _hasEpisodeDates(Map<String, Object?>? season) {
    final episodes = season?['episodes'];
    return episodes is List<dynamic> && episodes.isNotEmpty;
  }

  static int _airedEpisodeCount(Map<String, Object?>? season, {DateTime? now}) {
    if (season == null) return 0;
    final episodes = season['episodes'];
    if (episodes is List<dynamic> && episodes.isNotEmpty) {
      return episodes.whereType<Map>().where((episode) {
        final episodeMap = episode.cast<String, Object?>();
        final airDate =
            asStringValue(episodeMap['air_date']) ??
            asStringValue(episodeMap['airDate']);
        return _hasAiredByDate(airDate, now: now);
      }).length;
    }

    final airDate =
        asStringValue(season['air_date']) ?? asStringValue(season['airDate']);
    if (airDate == null || _hasAiredByDate(airDate, now: now)) {
      return asIntValue(season['episode_count']) ??
          asIntValue(season['episodeCount']) ??
          0;
    }
    return 0;
  }

  static bool _hasAiredByDate(String? airDate, {DateTime? now}) {
    if (airDate == null || airDate.isEmpty) return false;
    final parts = airDate.split('-').map(int.tryParse).toList();
    if (parts.length < 3 ||
        parts[0] == null ||
        parts[1] == null ||
        parts[2] == null) {
      return false;
    }
    final localAirDate = DateTime(parts[0]!, parts[1]!, parts[2]!);
    return !localAirDate.isAfter(now ?? DateTime.now());
  }

  /// Show fields a sync update can change, as the server's sync applier
  /// accepts them (`normalizeShowUpdatePayload` in
  /// `server/services/syncApplier.ts`).
  static const syncedShowFields = [
    'title',
    'service',
    'tmdbId',
    'status',
    'posterUrl',
    'nextEpisodeReleaseDate',
    'lastAiredDate',
    'totalSeasons',
    'totalEpisodes',
    'tmdbData',
    'isArchived',
    'lastAcknowledgedEpisode',
    'rating',
    'suggestToOthers',
    'comments',
    'lastWatchedAt',
    'watchingSpecials',
  ];

  /// The sync update for a show edit from [before] to [after], both whole
  /// show payloads, or null when nothing the server keeps changed.
  ///
  /// It carries only the fields that changed, because the server applies
  /// every field it is sent: a whole row would write this device's copy of
  /// fields it did not touch over newer changes from elsewhere (an offline
  /// rating would wind progress back). Season and episode are one position,
  /// so a change to either sends both, with the progress version the edit
  /// started from.
  static Map<String, Object?>? showUpdateOperation({
    required Map<String, Object?> before,
    required Map<String, Object?> after,
  }) {
    final changes = <String, Object?>{
      for (final field in syncedShowFields)
        if (!sameShowValue(field, before[field], after[field]))
          field: after[field],
    };
    if (changesProgress(before: before, after: after)) {
      changes['currentSeason'] = asIntValue(after['currentSeason']) ?? 1;
      changes['currentEpisode'] = asIntValue(after['currentEpisode']) ?? 0;
      changes['baseVersions'] = {
        'progress': asIntValue(before['progressVersion']) ?? 1,
      };
      // The server takes a progress edit as watching when it says nothing
      // else (server/showProgress.ts), so one that means Want to Watch, such
      // as an undo, says so.
      if (after['status'] == ShowStatus.wantToWatch) {
        changes['status'] = ShowStatus.wantToWatch;
      }
    } else if (changes['status'] == ShowStatus.wantToWatch) {
      // Watch Later loses to a Watched it was made without seeing, so it
      // carries the version it was made against.
      changes['baseVersions'] = {
        'progress': asIntValue(before['progressVersion']) ?? 1,
      };
    }
    if (changes.isEmpty) return null;
    return {
      'id': after['id'],
      'profileId': after['profileId'],
      'updatedAt': after['updatedAt'],
      ...changes,
    };
  }

  /// Whether the watch position differs between two show payloads.
  static bool changesProgress({
    required Map<String, Object?> before,
    required Map<String, Object?> after,
  }) =>
      (asIntValue(before['currentSeason']) ?? 1) !=
          (asIntValue(after['currentSeason']) ?? 1) ||
      (asIntValue(before['currentEpisode']) ?? 0) !=
          (asIntValue(after['currentEpisode']) ?? 0);

  /// Whether [a] and [b] are the same value of a show's [field]. Server rows
  /// and device edits spell some values differently: flags as 0/1 or a
  /// bool, TMDB data as JSON text or a map, a rating as 3 or 3.0.
  static bool sameShowValue(String field, Object? a, Object? b) {
    if (field == 'isArchived' ||
        field == 'suggestToOthers' ||
        field == 'watchingSpecials') {
      return (asBoolValue(a) ?? false) == (asBoolValue(b) ?? false);
    }
    if (field == 'tmdbData') return _jsonText(a) == _jsonText(b);
    if (a is num && b is num) return a == b;
    if (a is Map || a is List || b is Map || b is List) {
      return jsonEncode(a) == jsonEncode(b);
    }
    return a == b;
  }

  static String? _jsonText(Object? value) {
    if (value is String) {
      try {
        return jsonEncode(jsonDecode(value));
      } on FormatException {
        return value;
      }
    }
    return value == null ? null : jsonEncode(value);
  }

  static Map<String, Object?> buildShowPayload({
    required String id,
    required String profileId,
    required String title,
    required String? service,
    required String status,
    required bool isArchived,
    required int updatedAt,
    required Map<String, Object?> existingPayload,
    TmdbShowBundle? tmdbBundle,
    Map<String, Object?> payloadUpdates = const <String, Object?>{},
  }) {
    final payload = <String, Object?>{...existingPayload};
    final currentSeason = asIntValue(payload['currentSeason']) ?? 1;
    final currentEpisode = asIntValue(payload['currentEpisode']) ?? 0;

    payload['id'] = id;
    payload['profileId'] = profileId;
    payload['title'] = title;
    payload['service'] = service;
    payload['status'] = status;
    payload['isArchived'] = isArchived;
    payload['updatedAt'] = updatedAt;
    payload['currentSeason'] = currentSeason;
    payload['currentEpisode'] = currentEpisode;

    if (tmdbBundle != null) {
      payload['tmdbId'] = tmdbBundle.tmdbId;
      payload['posterUrl'] = tmdbBundle.posterUrl;
      payload['tmdbData'] = tmdbBundle.rawDetails;
      payload['totalSeasons'] = asIntValue(
        tmdbBundle.rawDetails['number_of_seasons'],
      );
      payload['totalEpisodes'] = asIntValue(
        tmdbBundle.rawDetails['number_of_episodes'],
      );
      payload['nextEpisodeReleaseDate'] = asStringValue(
        (tmdbBundle.rawDetails['next_episode_to_air'] as Map?)?['air_date'],
      );
      payload['lastAiredDate'] = asStringValue(
        (tmdbBundle.rawDetails['last_episode_to_air'] as Map?)?['air_date'],
      );
    }

    payload.addAll(payloadUpdates);

    final remaining = estimateEpisodesRemaining(payload);
    if (remaining != null) {
      payload['episodesRemaining'] = remaining;
    }

    return payload;
  }
}
