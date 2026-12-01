// SPDX-License-Identifier: PolyForm-Noncommercial-1.0.0
// SPDX-FileCopyrightText: 2026 Jeffrey Orlin

import '../local/local_models.dart';
import '../sources/source_helper.dart';
import 'movie_availability.dart';
import 'show_payload_helper.dart';
import 'show_status.dart';

typedef WatchNowSectionLists = ({
  List<LocalShow> newReleases,
  List<LocalShow> availableNow,
});

/// Watch Now membership and ordering, mirroring the web `watchNowSections.ts`.
///
/// The shared fixture `test/fixtures/show-parity.json` holds both clients to
/// the same result, so change them together.
/// - Available Now: watching shows that are not archived or suspended and
///   are not caught up, most recently watched (else added) first. A caught-up
///   show comes back by itself, however many episodes have aired.
/// - New Releases: archived shows, and watching shows on a paused source,
///   with something new (see [ShowPayloadHelper.hasNewContent]); a suspended
///   show counts only what aired after the suspension. Listed in the order
///   given, which is most recently changed first.
/// - Movies are in neither: they have their own view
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
