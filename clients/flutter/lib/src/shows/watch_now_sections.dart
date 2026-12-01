// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../local/local_models.dart';
import '../sources/source_helper.dart';
import 'library_ordering.dart';
import 'movie_availability.dart';
import 'show_payload_helper.dart';
import 'show_status.dart';
import 'upcoming.dart';

/// What a caught-up show waits for.
enum CaughtUpGroup { coming, noDate, ended }

typedef WatchNowSectionLists = ({
  List<LocalShow> newReleases,
  List<LocalShow> availableNow,
});

/// Watch Now membership and ordering, mirroring the web `watchNowSections.ts`.
///
/// The shared fixture `test/fixtures/show-parity.json` holds both clients to
/// the same result, so change them together.
/// - Available: watching shows that are not archived or suspended and
///   are not caught up, most recently watched (else added) first. A caught-up
///   show comes back by itself, however many episodes have aired.
/// - Caught Up: watching shows that are not archived or suspended and have
///   nothing to watch, grouped by what they wait for. A future date is Coming,
///   even for a show TMDB calls ended; then Ended; the rest have No date yet.
///   Coming is by date then title, the others by title, ties by id.
/// - New Releases: archived shows, and watching shows on a paused source,
///   with something new (see [ShowPayloadHelper.hasNewContent]); a suspended
///   show counts only what aired after the suspension. Listed in the order
///   given, which is most recently changed first.
/// - Movies are in none of them: they have their own view
///   (`movie_availability.dart`).
class WatchNowSections {
  const WatchNowSections._();

  static bool isActiveWatching(LocalShow show, {required bool suspended}) {
    return !show.isArchived && !suspended && ShowStatus.isWatching(show.status);
  }

  static bool isAvailableNow(LocalShow show, {required bool suspended}) {
    if (MovieAvailabilityRules.isMovie(show) ||
        !isActiveWatching(show, suspended: suspended)) {
      return false;
    }
    return !ShowPayloadHelper.isCaughtUp(
      ShowPayloadHelper.decodeObjectMap(show.rawJson),
    );
  }

  static bool isWaiting(LocalShow show, {required bool suspended}) =>
      !MovieAvailabilityRules.isMovie(show) &&
      isActiveWatching(show, suspended: suspended) &&
      ShowPayloadHelper.isCaughtUp(
        ShowPayloadHelper.decodeObjectMap(show.rawJson),
      );

  /// [today] is the local calendar date
  /// ([MovieAvailabilityRules.todayCalendarDate]).
  static CaughtUpGroup caughtUpGroup(LocalShow show, String today) {
    final raw = ShowPayloadHelper.decodeObjectMap(show.rawJson);
    if (UpcomingRules.upcoming(raw, today)?.date != null) {
      return CaughtUpGroup.coming;
    }
    return switch (ShowPayloadHelper.extractTmdbData(raw)?['status']) {
      'Ended' || 'Canceled' => CaughtUpGroup.ended,
      _ => CaughtUpGroup.noDate,
    };
  }

  static Map<CaughtUpGroup, List<LocalShow>> caughtUpGroups(
    Iterable<LocalShow> shows,
    List<LocalSource> sources,
    String today,
  ) {
    final waiting = [
      for (final show in shows)
        if (isWaiting(
          show,
          suspended: SourceHelper.isShowSuspended(show, sources),
        ))
          (
            show: show,
            date:
                UpcomingRules.upcoming(
                  ShowPayloadHelper.decodeObjectMap(show.rawJson),
                  today,
                )?.date ??
                '',
          ),
    ];
    waiting.sort((a, b) {
      final byDate = a.date.compareTo(b.date);
      if (byDate != 0) return byDate;
      final byTitle = LibraryOrdering.compareNames(a.show.title, b.show.title);
      return byTitle != 0 ? byTitle : a.show.id.compareTo(b.show.id);
    });
    return {
      for (final group in CaughtUpGroup.values)
        group: [
          for (final (:show, date: _) in waiting)
            if (caughtUpGroup(show, today) == group) show,
        ],
    };
  }

  /// [suspendedSince] is when the show's source was suspended, if it is.
  static bool isNewRelease(
    LocalShow show, {
    required bool suspended,
    int? suspendedSince,
  }) {
    if (MovieAvailabilityRules.isMovie(show) ||
        isActiveWatching(show, suspended: suspended)) {
      return false;
    }
    return ShowPayloadHelper.hasNewContent(
      ShowPayloadHelper.decodeObjectMap(show.rawJson),
      since: suspended ? suspendedSince : null,
    );
  }

  static List<LocalShow> sortAvailableNow(Iterable<LocalShow> shows) {
    int time(LocalShow show) => ShowPayloadHelper.sortTimestamp(
      ShowPayloadHelper.decodeObjectMap(show.rawJson),
      show.updatedAt,
    );
    return shows.toList()..sort((a, b) => time(b).compareTo(time(a)));
  }

  static WatchNowSectionLists sections(
    Iterable<LocalShow> shows,
    List<LocalSource> sources,
  ) {
    final newReleases = <LocalShow>[];
    final availableNow = <LocalShow>[];
    for (final show in shows) {
      final suspended = SourceHelper.isShowSuspended(show, sources);
      if (isAvailableNow(show, suspended: suspended)) {
        availableNow.add(show);
      } else if (isNewRelease(
        show,
        suspended: suspended,
        suspendedSince: SourceHelper.suspendedAtForShow(show, sources),
      )) {
        newReleases.add(show);
      }
    }
    return (
      newReleases: newReleases,
      availableNow: sortAvailableNow(availableNow),
    );
  }
}
